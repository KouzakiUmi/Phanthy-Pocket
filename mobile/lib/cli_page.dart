import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'folder_picker.dart';
import 'main.dart' show Prefs, AgentChat, Settings;
import 'terminal_page.dart' show TerminalControls, TerminalScreen;
import 'theme_palettes.dart';
import 'ui_kit.dart';

/// Uses the Android host's private PTY. It never transmits a shell command,
/// stores terminal output or reads the user's PCL credentials.
class CliPage extends TerminalScreen {
  const CliPage({
    super.key,
    required this.agent,
    this.prefs,
    required super.directory,
    required super.fontFamily,
    required super.fontSize,
  });

  final String agent;
  final Prefs? prefs;

  @override
  State<CliPage> createState() => _CliPageState();
}

enum _Status {
  checking,
  missing,
  installing,
  ready,
  failed,
  starting,
  active,
  stopping,
  exited,
}

class _CliPageState extends State<CliPage> with TerminalControls<CliPage> {
  static const _channel = MethodChannel('pocket/pty');
  static const _preferences = MethodChannel('pocket/frontend');
  // Native events carry no session ID. Only one page can own this channel.
  static _CliPageState? _owner;
  late final _path = TextEditingController(text: widget.directory);
  _Status _status = _Status.checking;
  String _notice = '';
  bool _prompting = false;
  bool _choosing = false;
  bool _started = false;
  Timer? _resize;
  Future<void>? _launch;
  Future<bool>? _stop;

  bool get _supported => const {'claude', 'codex'}.contains(widget.agent);
  bool get _owned => _owner == this;
  bool get _active => _status == _Status.active;
  bool get _terminalVisible =>
      _status == _Status.starting ||
      _active ||
      _status == _Status.stopping ||
      _status == _Status.exited;
  String get _name => widget.agent == 'claude' ? 'Claude Code' : 'Codex';
  String get _package => widget.agent == 'claude'
      ? '@anthropic-ai/claude-code-linux-arm64'
      : '@openai/codex';

  @override
  void initState() {
    super.initState();
    configureTerminal((text) {
      if (_active) unawaited(_send('write', {'data': text}));
    });
    terminal.onResize = (_, _, _, _) => _queueSize();
    unawaited(_inspect());
  }

  void _state(_Status status, [String message = '']) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _notice = message;
    });
  }

  Future<void> _inspect() async {
    if (!_supported) {
      _state(_Status.failed, '此终端类型暂不支持。');
      return;
    }
    _state(_Status.checking);
    try {
      final result = await _channel.invokeMethod<bool>('inspect', {
        'agent': widget.agent,
      });
      if (result == null) throw const FormatException();
      _state(result ? _Status.ready : _Status.missing);
    } catch (_) {
      _state(_Status.failed, '无法检查本机工具，请确认宿主运行环境已就绪。');
    }
  }

  Future<void> _install() async {
    if (!_supported || _choosing || _status != _Status.missing) return;
    _state(_Status.installing);
    try {
      final result = await _channel.invokeMethod<bool>('install', {
        'agent': widget.agent,
      });
      if (result != true) throw const FormatException();
      _state(_Status.ready, '安装完成。请确认工作目录后启动。');
    } catch (_) {
      _state(_Status.missing, '安装未完成，请检查网络、可用空间和宿主环境后重试。');
    }
  }

  bool _validPath(String value) =>
      value.startsWith('/') && !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value);

  Future<List<String>> _folders(String directory) async {
    final paths = await _channel.invokeListMethod<String>('folders', {
      'agent': widget.agent,
      'directory': directory,
    });
    if (paths == null) throw const FormatException();
    return paths.where(_validPath).toList();
  }

  Future<void> _choose() async {
    if (_choosing || !_supported) return;
    FocusScope.of(context).unfocus();
    setState(() => _choosing = true);
    try {
      final initial = _validPath(_path.text) ? _path.text : widget.directory;
      final selected = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => FolderPicker(
            initial: _validPath(initial) ? initial : '/root/workspace',
            listFolders: _folders,
          ),
        ),
      );
      if (!mounted || selected == null || !_validPath(selected)) return;
      _path.value = TextEditingValue(
        text: selected,
        selection: TextSelection.collapsed(offset: selected.length),
      );
      try {
        await _preferences.invokeMethod<void>('save', {
          'key': 'dir',
          'value': selected,
        });
        if (mounted) setState(() => _notice = '');
      } catch (_) {
        if (mounted) setState(() => _notice = '已切换工作目录，但未能保存为默认路径。');
      }
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  Future<void> _chat() async {
    if (_status != _Status.ready || !_supported || _choosing || _owner != null)
      return;
    final directory = _path.text;
    if (!_validPath(directory)) {
      _state(_Status.ready, '请输入以 / 开头的 Linux 绝对路径。');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    final p =
        widget.prefs ??
        Prefs({
          'prefs': {
            'mono': widget.fontFamily,
            'codeSize': widget.fontSize.toString(),
          },
        });
    while (mounted && _owner == null && _status == _Status.ready) {
      final route = MaterialPageRoute<String>(
        builder: (_) => AgentChat(p: p, agent: widget.agent, dir: directory),
      );
      final next = await Navigator.push<String>(context, route);
      // Wait until the old channel handler has actually been detached.
      await route.completed;
      if (!mounted || next == null || _path.text != directory) return;
      if (next == 'terminal' || next == 'resume') {
        _start(history: next == 'resume');
        return;
      }
      if (next != 'new') return;
    }
  }

  void _start({bool history = false}) {
    if (_status != _Status.ready || !_supported || _choosing) return;
    if (_owner != null) {
      _state(_Status.ready, '已有终端在运行，请先关闭原终端。');
      return;
    }
    if (!_validPath(_path.text)) {
      _state(_Status.ready, '请输入以 / 开头的 Linux 绝对路径。');
      return;
    }
    FocusScope.of(context).unfocus();
    _owner = this;
    _channel.setMethodCallHandler(_incoming);
    _state(_Status.starting);
    _launch = _run(history);
  }

  Map<String, int> _dimensions() => {
    'cols': terminal.viewWidth.clamp(1, 1000),
    'rows': terminal.viewHeight.clamp(1, 1000),
  };

  Future<void> _run(bool history) async {
    // Wait until xterm has measured the actual viewport and selected font.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_owned || _status != _Status.starting) return;
    try {
      final result = await _channel.invokeMethod<Object?>('start', {
        'agent': widget.agent,
        'directory': _path.text,
        if (history) 'history': true,
        ..._dimensions(),
      });
      if (!_owned) return;
      if (result == false) throw const FormatException();
      _started = true;
      if (mounted && _status == _Status.starting) {
        _state(_Status.active);
        _queueSize();
      }
    } catch (error) {
      if (!_owned) return;
      _release();
      if (_status == _Status.starting) {
        _state(
          _Status.ready,
          error is PlatformException && error.code == 'login'
              ? '请先回到工作台登录 PCL。'
              : '未能启动。请检查工作目录、PCL 登录状态和终端占用情况。',
        );
      }
    }
  }

  Future<Object?> _incoming(MethodCall call) async {
    if (!_owned) return null;
    if (call.method == 'exit' && call.arguments is int) {
      final code = call.arguments as int;
      _release();
      if (_status != _Status.stopping) {
        _state(_Status.exited, code == 0 ? '终端已退出。' : '终端已退出，退出码 $code。');
      }
    } else if (call.method == 'data' &&
        call.arguments is String &&
        mounted &&
        (_active || _status == _Status.starting)) {
      // Render only in xterm. Do not echo output into host diagnostics.
      terminal.write(call.arguments as String);
    }
    return null;
  }

  Future<void> _send(String method, Map<String, Object> args) async {
    if (!_active || !_owned) return;
    try {
      final result = await _channel.invokeMethod<Object?>(method, args);
      if (result == false) throw const FormatException();
    } catch (_) {
      if (_active && _owned) {
        _state(
          _Status.active,
          method == 'resize' ? '窗口尺寸未同步。' : '输入未送达，请检查终端状态。',
        );
      }
    }
  }

  void _queueSize() {
    if (!_active || !_owned) return;
    _resize?.cancel();
    _resize = Timer(const Duration(milliseconds: 120), () {
      unawaited(_send('resize', _dimensions()));
    });
  }

  void _release() {
    _resize?.cancel();
    _started = false;
    if (!_owned) return;
    _channel.setMethodCallHandler(null);
    _owner = null;
  }

  Future<bool> _shutdown() async {
    _resize?.cancel();
    await _launch;
    if (!_owned || !_started) {
      _release();
      return true;
    }
    try {
      final result = await _channel.invokeMethod<Object?>('stop');
      if (result == false && _owned) return false;
      _release();
      return true;
    } catch (_) {
      return !_owned;
    } finally {
      if (!mounted) _release();
    }
  }

  Future<void> _backToHost() async {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      // The Android launcher can also present this page as MaterialApp.home.
      await SystemNavigator.pop();
    }
  }

  Future<void> _leave() async {
    if (_prompting || _status == _Status.stopping) return;
    final installing = _status == _Status.installing;
    if (!_owned && !installing) {
      await _backToHost();
      return;
    }
    _prompting = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(installing ? '离开安装页面？' : '停止本次终端？'),
        content: Text(
          installing ? '离开会中断本次安装。返回后可以重新下载。' : '正在运行的任务可能中断。退出前请确认已保存需要的内容。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(installing ? '离开' : '停止并退出'),
          ),
        ],
      ),
    );
    _prompting = false;
    if (!mounted || confirmed != true) return;
    if (_owned) {
      _state(_Status.stopping);
      final ok = await (_stop ??= _shutdown());
      if (!mounted) return;
      if (!ok && _owned) {
        _stop = null;
        _state(_Status.active, '未能确认终端已停止，请重试。');
        return;
      }
      _state(_Status.exited, '本次终端已停止。');
    }
    if (mounted) await _backToHost();
  }

  @override
  void dispose() {
    terminal.onOutput = null;
    terminal.onResize = null;
    _resize?.cancel();
    if (_owned) unawaited(_stop ??= _shutdown());
    _path.dispose();
    super.dispose();
  }

  Widget _setup() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final installing = _status == _Status.installing;
    final busy = installing || _status == _Status.checking;
    final missing = _status == _Status.missing || installing;
    final version = widget.agent == 'claude' ? '2.1.346' : '0.177.4';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HairlineCard(
            color: tokensOf(context).panel,
            radius: 22,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.terminal, color: colors.primary),
                          const SizedBox(width: 8),
                          Text(
                            '官方 PCL',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      PillBadge(
                        label: 'tawcroot · ARM64',
                        color: colors.primary,
                        background: colors.surface,
                        borderColor: tokensOf(context).hairline,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _name,
                    key: const ValueKey('agent-title'),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    missing
                        ? '$_name  $version  ·  约 159 MB'
                        : '移动对话  ·  工具进度与手动审批',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: tokensOf(context).panelDetail,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            missing
                ? '从 npm 官方源 registry.npmjs.org 下载 $_package，校验 SHA-512 后安装。安装完成后由你手动启动。'
                : '通过官方 PCL 启动。移动对话支持模型选择和 / 命令，完整交互界面可从备用终端打开。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: _path,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontFamily: widget.fontFamily,
              color: colors.onSurface,
            ),
            keyboardAppearance: theme.brightness,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: '工作目录',
              hintText: '/root/workspace',
              helperText: '确认选择后同步为本机工作区的默认目录。',
              helperMaxLines: 4,
              border: const OutlineInputBorder(),
              suffixIcon: Tooltip(
                message: '选择文件夹',
                child: TextButton.icon(
                  onPressed: busy || _choosing || !_supported ? null : _choose,
                  icon: const Icon(Icons.folder_open_outlined, size: 20),
                  label: const Text('浏览'),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_notice.isNotEmpty) ...[
            Text(_notice),
            const SizedBox(height: 16),
          ],
          if (busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 10),
            Text(installing ? '正在下载并安装…' : '正在检查本机工具…'),
          ] else if (_status == _Status.missing)
            FilledButton.icon(
              onPressed: _choosing ? null : _install,
              icon: const Icon(Icons.download_rounded),
              label: const Text('确认下载并安装'),
            )
          else if (_status == _Status.ready) ...[
            FilledButton.icon(
              onPressed: _choosing ? null : _chat,
              icon: const Icon(Icons.chat_bubble_outline_rounded),
              label: const Text('开始对话'),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _choosing ? null : _start,
              icon: const Icon(Icons.terminal),
              label: const Text('备用终端'),
            ),
          ] else if (_supported)
            OutlinedButton(onPressed: _inspect, child: const Text('重新检查')),
        ],
      ),
    );
  }

  Widget _display() {
    final busy = _status == _Status.starting || _status == _Status.stopping;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (busy) const LinearProgressIndicator(),
        if (busy || _notice.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 16),
            child: Text(
              busy
                  ? (_status == _Status.starting ? '正在启动…' : '正在停止…')
                  : _notice,
            ),
          ),
        Expanded(child: emulator(readOnly: !_active)),
        if (_active) terminalKeys(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop:
          !_owned &&
          _status != _Status.installing &&
          _status != _Status.stopping,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回',
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: _leave,
          ),
          title: Text(
            _supported ? _name : '本机工具',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            if (_terminalVisible) terminalFonts(),
            if (!_terminalVisible && widget.prefs != null)
              IconButton(
                tooltip: '设置',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Settings(widget.prefs!, nested: true),
                  ),
                ),
              ),
          ],
        ),
        body: SafeArea(child: _terminalVisible ? _display() : _setup()),
      ),
    );
  }
}
