import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';
import 'theme_palettes.dart';

part 'terminal_input.dart';

abstract class TerminalScreen extends StatefulWidget {
  const TerminalScreen({
    super.key,
    required this.directory,
    required this.fontFamily,
    required this.fontSize,
  });

  final String directory, fontFamily;
  final double fontSize;
}

/// A separate foreground PTY owned by this page, never an existing session.
class TerminalPage extends TerminalScreen {
  const TerminalPage({
    super.key,
    required this.port,
    required this.username,
    required this.password,
    required super.directory,
    required super.fontFamily,
    required super.fontSize,
  });

  final int port;
  final String username, password;

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

// WebSocket.connect uses customClient.openUrl for its handshake. Require the
// exact endpoint and turn off redirects before it attaches the Basic header.
final class _UpgradeClient implements HttpClient {
  _UpgradeClient(this.client, this.endpoint);
  final HttpClient client;
  final Uri endpoint;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    // The SDK may reconstruct an empty fragment. Always send our original URI.
    if (method != 'GET' ||
        url.origin != endpoint.origin ||
        url.path != endpoint.path ||
        url.userInfo.isNotEmpty ||
        url.fragment.isNotEmpty)
      throw const _PtyError();
    final request = await client.openUrl(method, endpoint);
    request.followRedirects = false;
    return request;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw const _PtyError();
}

class _PtyError implements Exception {
  const _PtyError();
  @override
  String toString() => '无法连接本机终端。';
}

/// Only the V1 loopback API. There is deliberately no shell command parameter.
final class LocalPty {
  LocalPty({
    required int port,
    required String username,
    required String password,
    required String directory,
    required this.onText,
    required this.onEnd,
  }) : _port = port,
       _directory = directory,
       _auth = 'Basic ' + base64Encode(utf8.encode('$username:$password')) {
    if (port < 1 ||
        port > 65535 ||
        username != 'phanthy-codeo' ||
        password.isEmpty ||
        !directory.startsWith('/') ||
        directory.contains('\x00')) {
      throw const _PtyError();
    }
  }

  final int _port;
  final String _directory, _auth;
  final void Function(String) onText;
  final void Function() onEnd;
  static const _timeout = Duration(seconds: 8);
  static const _host = '127.0.0.1';
  late final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..findProxy = (_) => 'DIRECT';
  String? _id;
  WebSocket? _socket;
  Future<void>? _start;
  Future<bool>? _stop;
  bool _stopping = false;
  bool _uncertain = false;
  bool _reported = false;

  Uri _endpoint(String path, {bool connect = false}) => Uri(
    scheme: 'http',
    host: _host,
    port: _port,
    path: path,
    queryParameters: {
      'directory': _directory.replaceAll('%', '%25'),
      if (connect) 'cursor': '0',
    },
  );

  Future<Object?> _request(String method, String path, [Object? data]) async {
    final request = await _client.openUrl(method, _endpoint(path));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, _auth);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (data != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(data)));
    }
    final response = await request.close();
    final status = response.statusCode;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 128 * 1024) throw const _PtyError();
      bytes.add(chunk);
    }
    if (method == 'DELETE' && status == 404) return true;
    if (status < 200 || status >= 300) {
      if (method == 'POST' && status < 500) _uncertain = false;
      throw const _PtyError();
    }
    if (bytes.isEmpty) return null;
    return jsonDecode(utf8.decode(bytes.takeBytes()));
  }

  Future<void> open() => _start ??= _open();

  Future<void> _open() async {
    if (_stopping) return;
    try {
      _uncertain = true;
      final created = await _request('POST', '/pty', {
        'cwd': _directory,
        'title': '移动终端',
        // Both V1 servers merge the parent environment into the PTY.
        // Do not pass the per-launch service secrets to the new shell.
        'env': {
          'OPENCODE_SERVER_PASSWORD': '',
          'OPENCODE_CONFIG_CONTENT': '',
          'PHANTHY_CODEO_SERVER_PASSWORD': '',
          'PHANTHY_CODEO_CONFIG_CONTENT': '',
          'PHANTHY_CODE_OAUTH_TOKEN': '',
          'PHANTHY_CODEO_OAUTH_TOKEN': '',
          'PHANTHY_LAUNCHER_TOKEN': '',
        },
      }).timeout(_timeout);
      final id = created is Map ? created['id'] : null;
      if (id is! String || !RegExp(r'^[a-zA-Z0-9_-]{1,160}$').hasMatch(id)) {
        throw const _PtyError();
      }
      _id = id;
      _uncertain = false;
      if (_stopping) return;
      final target = _endpoint('/pty/$id/connect', connect: true);
      final ws =
          await WebSocket.connect(
                target.replace(scheme: 'ws').toString(),
                headers: {
                  HttpHeaders.authorizationHeader: _auth,
                  'Origin': target.origin,
                },
                customClient: _UpgradeClient(_client, target),
                compression: CompressionOptions.compressionOff,
              )
              .then((socket) {
                if (_stopping) unawaited(_closeSocket(socket));
                return socket;
              })
              .timeout(_timeout);
      if (_stopping) return;
      _socket = ws;
      ws.listen(
        (message) {
          // V1 text frames carry terminal output. Binary frames carry cursor
          // metadata for replay, which is unnecessary for a single attachment.
          if (!_stopping && message is String) onText(message);
        },
        onDone: _disconnected,
        onError: (Object _) => _disconnected(),
        cancelOnError: true,
      );
    } catch (_) {
      throw const _PtyError();
    }
  }

  void _disconnected() {
    if (_stopping || _reported) return;
    _reported = true;
    onEnd();
  }

  void write(String data) {
    final socket = _socket;
    if (_stopping || socket == null || socket.readyState != WebSocket.open) {
      return;
    }
    try {
      socket.add(data);
    } catch (_) {
      _disconnected();
    }
  }

  Future<bool> resize(int cols, int rows) async {
    if (_stopping || _socket == null || cols < 1 || rows < 1) return false;
    try {
      await _request('PUT', '/pty/$_id', {
        'size': {'cols': cols, 'rows': rows},
      }).timeout(_timeout);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _closeSocket(WebSocket socket) async {
    try {
      await socket
          .close(WebSocketStatus.normalClosure)
          .timeout(const Duration(seconds: 1));
    } catch (_) {
      // The DELETE below, not successful socket closure, confirms termination.
    }
  }

  Future<bool> stop() => _stop ??= _close();

  Future<bool> _close() async {
    _stopping = true;
    try {
      // Even if the page closed during POST, wait for its ID and remove it.
      try {
        await _start;
      } catch (_) {
        // Handshake failure can occur after a successful creation.
      }
      final socket = _socket;
      _socket = null;
      if (socket != null) await _closeSocket(socket);
      final id = _id;
      if (id == null) return !_uncertain;
      final result = await _request('DELETE', '/pty/$id').timeout(_timeout);
      return result == true || result == null;
    } catch (_) {
      return false;
    } finally {
      _client.close(force: true);
    }
  }
}

// xterm only supplies dark presets. Keep ANSI hues distinct and use deeper
// shades on a light surface. Explicit RGB values still belong to the CLI.
TerminalTheme _terminalTheme(ColorScheme colors) {
  final dark = colors.brightness == Brightness.dark;
  Color ansi(MaterialColor hue) => dark ? hue.shade300 : hue.shade900;
  Color bright(MaterialColor hue) => dark ? hue.shade100 : hue.shade800;
  return TerminalTheme(
    background: colors.surface,
    foreground: colors.onSurface,
    cursor: colors.primary.withValues(alpha: .68),
    selection: colors.primary.withValues(alpha: .24),
    black: dark ? Colors.black : colors.onSurface,
    red: ansi(Colors.red),
    green: ansi(Colors.green),
    yellow: dark ? Colors.amber.shade300 : const Color(0xff775000),
    blue: ansi(Colors.blue),
    magenta: ansi(Colors.purple),
    cyan: ansi(Colors.cyan),
    white: dark ? colors.onSurface : const Color(0xff5b7182),
    brightBlack: colors.onSurfaceVariant,
    brightRed: bright(Colors.red),
    brightGreen: bright(Colors.green),
    brightYellow: dark ? Colors.amber.shade100 : const Color(0xff906100),
    brightBlue: bright(Colors.blue),
    brightMagenta: bright(Colors.purple),
    brightCyan: bright(Colors.teal),
    brightWhite: dark ? Colors.white : const Color(0xff475e70),
    searchHitBackground: colors.secondaryContainer,
    searchHitBackgroundCurrent: colors.primaryContainer,
    searchHitForeground: colors.onSurface,
  );
}

/// Shared xterm UI. Both transports keep terminal contents in memory only.
mixin TerminalControls<T extends TerminalScreen> on State<T> {
  static const _families = {
    'Maple': 'Maple Mono',
    'Hei': '霞鹜新晰黑',
    'Wen': '霞鹜文楷',
    'IPA': 'IPAex Gothic',
    'Noto': '思源黑体',
    'monospace': '系统等宽',
  };
  final terminal = Terminal(maxLines: 4000);
  late final _input = _TerminalInput(
    terminal,
    () {
      if (_ctrl && mounted) setState(() => _ctrl = false);
    },
    (message) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 64),
            duration: const Duration(seconds: 2),
          ),
        );
    },
  );
  String get _preferredFamily =>
      widget.fontFamily.isEmpty ? 'Maple' : widget.fontFamily;
  double get _preferredSize => widget.fontSize.clamp(10.0, 26.0).toDouble();
  late String _family = _preferredFamily;
  late double _size = _preferredSize;
  bool _ctrl = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep in-session menu overrides across unrelated preference changes.
    if (widget.fontFamily != oldWidget.fontFamily) _family = _preferredFamily;
    if (widget.fontSize != oldWidget.fontSize) _size = _preferredSize;
  }

  void configureTerminal(ValueChanged<String> send) {
    terminal.onOutput = (text) {
      if (!mounted || text.isEmpty) return;
      if (_ctrl && text.length == 1) {
        setState(() => _ctrl = false);
        final key = text.toUpperCase().codeUnitAt(0);
        if (key >= 64 && key <= 95) text = String.fromCharCode(key & 31);
      }
      send(text);
    };
  }

  void _key(TerminalKey key) {
    _input.flush();
    final ctrl = _ctrl;
    if (ctrl) setState(() => _ctrl = false);
    terminal.keyInput(key, ctrl: ctrl);
  }

  Widget terminalFonts() {
    return PopupMenuButton<String>(
      tooltip: '终端字体',
      icon: const Icon(Icons.text_fields_rounded),
      onSelected: (value) => setState(() {
        if (value == '+' || value == '-') {
          _size = (_size + (value == '+' ? 1 : -1))
              .clamp(10.0, 26.0)
              .toDouble();
        } else {
          _family = value;
        }
      }),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: '+',
          enabled: _size < 26,
          child: Text('放大字号 · ${_size.round()}'),
        ),
        PopupMenuItem(
          value: '-',
          enabled: _size > 10,
          child: const Text('缩小字号'),
        ),
        const PopupMenuDivider(),
        for (final entry in _families.entries)
          CheckedPopupMenuItem(
            value: entry.key,
            checked: _family == entry.key,
            child: Text(entry.value, style: TextStyle(fontFamily: entry.key)),
          ),
      ],
    );
  }

  Widget terminalKeys() {
    final colors = Theme.of(context).colorScheme;
    final t = tokensOf(context);
    const arrows = {
      TerminalKey.arrowLeft: (Icons.arrow_back_rounded, '左移'),
      TerminalKey.arrowUp: (Icons.arrow_upward_rounded, '上移'),
      TerminalKey.arrowDown: (Icons.arrow_downward_rounded, '下移'),
      TerminalKey.arrowRight: (Icons.arrow_forward_rounded, '右移'),
    };
    Widget keycap(String label, VoidCallback onTap, {bool active = false}) =>
        Padding(
          padding: const EdgeInsets.only(right: 5),
          child: Material(
            color: active ? t.primarySoft : t.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: active ? t.primary.withValues(alpha: 0.5) : t.hairline,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                onTap();
              },
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 38, minHeight: 36),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        fontFamily: _family,
                        color: active ? t.onPrimarySoft : t.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    void sendChar(String ch) {
      _input.flush();
      terminal.onOutput?.call(ch);
    }

    return Material(
      color: t.codeHeaderBg,
      shape: Border(top: BorderSide(color: t.hairline)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            ListenableBuilder(
              listenable: _input.selection,
              builder: (_, _) => _input.selection.selection == null
                  ? IconButton(
                      tooltip: '显示键盘',
                      icon: const Icon(Icons.keyboard_outlined),
                      onPressed: _input.show,
                    )
                  : IconButton.filledTonal(
                      tooltip: '复制选区',
                      icon: const Icon(Icons.copy_rounded),
                      onPressed: _input.copy,
                    ),
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '粘贴',
                      icon: const Icon(Icons.content_paste_rounded, size: 19),
                      onPressed: _input.paste,
                    ),
                    keycap(
                      _ctrl ? 'Ctrl ✓' : 'Ctrl',
                      () => setState(() => _ctrl = !_ctrl),
                      active: _ctrl,
                    ),
                    keycap('Esc', () => _key(TerminalKey.escape)),
                    keycap('Tab', () => _key(TerminalKey.tab)),
                    for (final ch in const ['/', '-', '|'])
                      keycap(ch, () => sendChar(ch)),
                    for (final entry in arrows.entries)
                      IconButton(
                        tooltip: entry.value.$2,
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          _key(entry.key);
                        },
                        icon: Icon(entry.value.$1, size: 19),
                      ),
                    IconButton(
                      tooltip: '中断 (Ctrl+C)',
                      icon: Icon(
                        Icons.stop_circle_outlined,
                        size: 20,
                        color: colors.error,
                      ),
                      onPressed: _input.interrupt,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4, right: 8),
              child: FilledButton.icon(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  _input.enter(_EnterSource.button);
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  minimumSize: const Size(60, 38),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                icon: const Icon(Icons.keyboard_return_rounded, size: 17),
                label: const Text('回车', style: TextStyle(fontSize: 13)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget emulator({required bool readOnly}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    _input.configure(!readOnly, theme.brightness);
    return Stack(
      fit: StackFit.expand,
      children: [
        TerminalView(
          terminal,
          readOnly: readOnly,
          focusNode: _input.focus,
          controller: _input.selection,
          scrollController: _input.scroll,
          onTapUp: readOnly ? null : (_, _) => _input.show(),
          onKeyEvent: _input.hardware,
          hardwareKeyboardOnly: true,
          theme: _terminalTheme(colors),
          keyboardAppearance: theme.brightness,
          // Use code size directly, independent of the surrounding UI text scale.
          textScaler: TextScaler.noScaling,
          padding: const EdgeInsets.all(8),
          textStyle: TerminalStyle(
            fontFamily: _family,
            fontFamilyFallback: const [
              'Maple',
              'Noto',
              'monospace',
              'sans-serif',
            ],
            fontSize: _size,
            height: 1.28,
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          bottom: 5,
          child: IgnorePointer(
            child: ValueListenableBuilder<String>(
              valueListenable: _input.composing,
              builder: (_, candidate, _) => candidate.isEmpty
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.bottomLeft,
                      child: Material(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 4,
                            horizontal: 8,
                          ),
                          child: Text(
                            candidate,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.onPrimaryContainer),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _Phase { opening, active, closing, ended }

class _TerminalPageState extends State<TerminalPage>
    with TerminalControls<TerminalPage> {
  static const _uncertain = '未能确认终端是否已停止，请在本机宿主检查。';
  LocalPty? _session;
  Timer? _resize;
  _Phase _phase = _Phase.opening;
  bool _prompt = false;
  String _message = '';

  bool get _active => _phase == _Phase.active;

  @override
  void initState() {
    super.initState();
    configureTerminal((text) {
      if (_active) _session?.write(text);
    });
    terminal.onResize = (cols, rows, width, height) => _syncSize();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final session = LocalPty(
        port: widget.port,
        username: widget.username,
        password: widget.password,
        directory: widget.directory,
        onText: (s) {
          if (mounted) terminal.write(s);
        },
        onEnd: () => unawaited(_finish('终端连接已结束。')),
      );
      _session = session;
      await session.open();
      if (!mounted || _phase != _Phase.opening) return;
      setState(() => _phase = _Phase.active);
      _syncSize();
    } catch (_) {
      await _finish('无法打开本机终端，请检查工作目录和宿主终端支持。');
    }
  }

  void _syncSize() {
    if (!_active) return;
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 140), () async {
      final ok = await _session!.resize(
        terminal.viewWidth,
        terminal.viewHeight,
      );
      if (!mounted || !_active) return;
      setState(() => _message = ok ? '' : '终端尺寸暂未同步。');
    });
  }

  Future<void> _finish(String reason, {bool leave = false}) async {
    if (!mounted || _phase == _Phase.closing || _phase == _Phase.ended) return;
    _resize?.cancel();
    setState(() => _phase = _Phase.closing);
    final stopped = await _session?.stop() ?? true;
    if (!mounted) return;
    setState(() {
      _phase = _Phase.ended;
      _message = stopped ? reason : _uncertain;
    });
    if (leave && stopped) Navigator.of(context).pop();
  }

  Future<void> _leave() async {
    if (_prompt || _phase == _Phase.closing) return;
    if (_phase == _Phase.ended) {
      Navigator.of(context).pop();
      return;
    }
    _prompt = true;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('停止本次终端？'),
        content: const Text('正在运行的命令可能会中断。其他终端和对话会保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续使用'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('停止并退出'),
          ),
        ],
      ),
    );
    _prompt = false;
    if (!mounted || yes != true) return;
    if (_phase == _Phase.ended) {
      Navigator.of(context).pop();
      return;
    }
    await _finish('本次终端已停止。', leave: true);
  }

  @override
  void dispose() {
    _resize?.cancel();
    terminal.onOutput = null;
    terminal.onResize = null;
    unawaited(_session?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = _phase == _Phase.opening || _phase == _Phase.closing;
    return PopScope(
      canPop: _phase == _Phase.ended,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: MediaQuery.textScalerOf(
            context,
          ).scale(kToolbarHeight).clamp(kToolbarHeight, kToolbarHeight * 1.5),
          leading: IconButton(
            tooltip: '退出终端',
            onPressed: _leave,
            icon: const Icon(Icons.close_rounded),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('本机终端', maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                widget.directory,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: _family,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actions: [terminalFonts()],
        ),
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) const LinearProgressIndicator(),
              if (busy || _message.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    busy
                        ? (_phase == _Phase.closing ? '正在停止终端…' : '正在连接本机终端…')
                        : _message,
                  ),
                ),
              Expanded(child: emulator(readOnly: !_active)),
              if (_active) terminalKeys(),
            ],
          ),
        ),
      ),
    );
  }
}
