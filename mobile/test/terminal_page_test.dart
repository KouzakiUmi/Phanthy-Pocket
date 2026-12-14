import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/terminal_page.dart';
import 'package:xterm/xterm.dart';

// A loopback-only HTTP fixture with an in-memory WebSocket. No shell, runtime,
// device, account, or external service is started or contacted.
const _dir = '/root/中文 路径/a+b%2F#';
const _fixture = 'unit-test-value';

class _Loopback extends HttpOverrides {}

Future<void> _serve(
  Future<void> Function(HttpRequest) handler,
  Future<void> Function(int) run,
) async {
  await HttpOverrides.runWithHttpOverrides(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handler);
    try {
      await run(server.port);
    } finally {
      await server.close(force: true);
    }
  }, _Loopback());
}

Future<void> _json(HttpRequest req, Object data, {int status = 200}) async {
  req.response.statusCode = status;
  req.response.headers.contentType = ContentType.json;
  req.response.write(jsonEncode(data));
  await req.response.close();
}

LocalPty _session(
  int port, {
  String user = 'phanthy-codeo',
  void Function(String)? text,
  void Function()? end,
}) => LocalPty(
  port: port,
  username: user,
  password: _fixture,
  directory: _dir,
  onText: text ?? (_) {},
  onEnd: end ?? () {},
);

void main() {
  for (final user in ['phanthy-codeo']) {
    test('$user V1 仅使用本机头部认证，收发中文、调整尺寸并只停止本次 PTY', () async {
      final methods = <String>[];
      final output = Completer<String>();
      final input = Completer<String>();
      final auth = 'Basic ' + base64Encode(utf8.encode('$user:$_fixture'));
      await _serve(
        (req) async {
          methods.add(req.method);
          expect(
            req.headers.value(HttpHeaders.authorizationHeader) == auth,
            isTrue,
          );
          expect(
            req.uri.queryParameters['directory']!.replaceAll('%25', '%'),
            _dir,
          );
          expect(req.uri.toString().contains(_fixture), isFalse);
          if (req.method == 'GET') {
            expect(req.uri.path, '/pty/pty_fixture/connect');
            expect(req.uri.queryParameters.keys.toSet(), {
              'directory',
              'cursor',
            });
            expect(req.uri.queryParameters['cursor'], '0');
            expect(
              req.headers.value('Origin'),
              'http://127.0.0.1:${req.connectionInfo!.localPort}',
            );
            final socket = await WebSocketTransformer.upgrade(req);
            socket.listen((data) {
              if (!input.isCompleted) input.complete(data as String);
            });
            socket.add([0, ...utf8.encode('{"cursor":0}')]);
            socket.add('终端就绪');
            return;
          }
          final body = await utf8.decoder.bind(req).join();
          if (req.method == 'POST') {
            expect(req.uri.path, '/pty');
            final json = jsonDecode(body);
            expect(json['cwd'], _dir);
            expect(json['command'], isNull);
            expect(json['args'], isNull);
            expect(json['env']['PHANTHY_CODE_OAUTH_TOKEN'], isEmpty);
            expect(json['env']['OPENCODE_SERVER_PASSWORD'], isEmpty);
            expect(body.contains(_fixture), isFalse);
            await _json(req, {'id': 'pty_fixture'});
          } else if (req.method == 'PUT') {
            expect(req.uri.path, '/pty/pty_fixture');
            expect(jsonDecode(body), {
              'size': {'rows': 21, 'cols': 55},
            });
            await _json(req, {'id': 'pty_fixture'});
          } else {
            expect(req.uri.path, '/pty/pty_fixture');
            req.response.statusCode = 204;
            await req.response.close();
          }
        },
        (port) async {
          final session = _session(port, user: user, text: output.complete);
          try {
            await Future.wait([session.open(), session.open()]);
            expect(
              await output.future.timeout(const Duration(seconds: 2)),
              '终端就绪',
            );
            session.write('中文输入');
            expect(
              await input.future.timeout(const Duration(seconds: 2)),
              '中文输入',
            );
            expect(await session.resize(55, 21), isTrue);
            expect(await session.stop(), isTrue);
            expect(await session.stop(), isTrue);
            expect(methods, ['POST', 'GET', 'PUT', 'DELETE']);
          } finally {
            await session.stop();
          }
        },
      );
    });
  }

  test('旧版配对不能打开终端', () {
    expect(() => _session(51234, user: 'opencode'), throwsA(anything));
  });
  test('创建响应未到时关闭，拿到 ID 后只清理这一项', () async {
    final posted = Completer<void>();
    final complete = Completer<void>();
    final methods = <String>[];
    await _serve(
      (req) async {
        methods.add(req.method);
        await req.drain<void>();
        if (req.method == 'POST') {
          posted.complete();
          await complete.future;
          await _json(req, {'id': 'pty_late'});
        } else {
          expect(req.uri.path, '/pty/pty_late');
          await _json(req, true);
        }
      },
      (port) async {
        final session = _session(port);
        final starting = session.open();
        await posted.future.timeout(const Duration(seconds: 2));
        final stopped = session.stop();
        complete.complete();
        await starting;
        expect(await stopped, isTrue);
        expect(methods, ['POST', 'DELETE']);
      },
    );
  });

  test('WebSocket 拒绝跳转，握手失败后释放终端，不回显地址和错误正文', () async {
    final hits = <String>[];
    await _serve(
      (req) async {
        hits.add(req.uri.path);
        await req.drain<void>();
        if (req.method == 'GET') {
          req.response.headers.set('Location', '/blocked');
          await _json(req, {'error': _fixture}, status: 302);
        } else if (req.method == 'POST') {
          await _json(req, {'id': 'pty_redirect'});
        } else {
          await _json(req, true);
        }
      },
      (port) async {
        final session = _session(port);
        await expectLater(
          session.open(),
          throwsA(predicate((e) => e.toString() == '无法连接本机终端。')),
        );
        expect(await session.stop(), isTrue);
        expect(hits, [
          '/pty',
          '/pty/pty_redirect/connect',
          '/pty/pty_redirect',
        ]);
      },
    );
  });

  test('服务拒绝删除时保持未确认状态，不针对其他会话发请求', () async {
    final ids = <String>[];
    await _serve(
      (req) async {
        await req.drain<void>();
        if (req.method == 'POST') {
          await _json(req, {'id': 'pty_one'});
        } else {
          ids.add(req.uri.path);
          await _json(req, {'error': _fixture}, status: 403);
        }
      },
      (port) async {
        final session = _session(port);
        await expectLater(session.open(), throwsA(isA<Exception>()));
        expect(await session.stop(), isFalse);
        expect(ids, ['/pty/pty_one/connect', '/pty/pty_one']);
      },
    );
  });

  testWidgets('浅深色和界面缩放即时生效，终端网格只随代码字号变化', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    Future<void> show(Brightness brightness, double scale, double size) async {
      final theme = ThemeData(brightness: brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: TerminalPage(
            port: 0,
            username: 'phanthy-codeo',
            password: _fixture,
            directory: _dir,
            fontFamily: 'Maple',
            fontSize: size,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final view = tester.widget<TerminalView>(find.byType(TerminalView));
      expect(view.theme.background, theme.colorScheme.surface);
      expect(view.theme.foreground, theme.colorScheme.onSurface);
      expect(view.theme.white, isNot(view.theme.background));
      expect(view.theme.brightWhite, isNot(view.theme.background));
      expect(view.keyboardAppearance, brightness);
      expect(view.textScaler, TextScaler.noScaling);
      expect(tester.takeException(), isNull);
    }

    TerminalView grid() =>
        tester.widget<TerminalView>(find.byType(TerminalView));
    await show(Brightness.light, 1, 14);
    final terminal = grid().terminal;
    final width = terminal.viewWidth;
    final lightBlue = grid().theme.blue;
    final titleHeight = tester.getSize(find.text('本机终端')).height;
    await show(Brightness.dark, 22 / 16, 14);
    expect(grid().terminal, same(terminal));
    expect(terminal.viewWidth, width);
    expect(grid().theme.blue, isNot(lightBlue));
    expect(tester.getSize(find.text('本机终端')).height, greaterThan(titleHeight));

    await tester.tap(find.byTooltip('终端字体'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放大字号 · 14'));
    await tester.pumpAndSettle();
    await show(Brightness.light, 1, 14);
    expect(grid().textStyle.fontSize, 15);
    await show(Brightness.light, 1, 20);
    expect(grid().textStyle.fontSize, 20);
    expect(terminal.viewWidth, lessThan(width));
  });

  testWidgets('无效端口不发起连接，窄屏可切换终端字体且不显示密钥', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(
        home: TerminalPage(
          port: 0,
          username: 'phanthy-codeo',
          password: _fixture,
          directory: _dir,
          fontFamily: 'Maple',
          fontSize: 14,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('无法打开本机终端'), findsOneWidget);
    expect(find.textContaining(_fixture), findsNothing);
    await tester.tap(find.byTooltip('终端字体'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<String>, '系统等宽'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TerminalView>(find.byType(TerminalView))
          .textStyle
          .fontFamily,
      'monospace',
    );
    expect(tester.takeException(), isNull);
  });
}
