import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/cli_page.dart';
import 'package:xterm/xterm.dart';

const _channel = MethodChannel('pocket/pty');
const _frontend = MethodChannel('pocket/frontend');
const _dir = '/root/工作区/中文 测试';

Future<void> _visit(
  WidgetTester tester,
  String agent,
  Future<Object?> Function(MethodCall) handler,
) async {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, handler);
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => CliPage(
                  agent: agent,
                  directory: _dir,
                  fontFamily: 'Maple',
                  fontSize: 14,
                ),
              ),
            ),
            child: const Text('打开终端'),
          ),
        ),
      ),
    ),
  );
  await _click(tester, '打开终端');
}

Future<void> _click(WidgetTester tester, String label) async {
  if (label == '备用终端') {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _event(WidgetTester tester, String method, Object data) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    _channel.name,
    _channel.codec.encodeMethodCall(MethodCall(method, data)),
    null,
  );
  await tester.pump();
}

void main() {
  for (final agent in ['claude', 'codex']) {
    testWidgets('$agent 输入法上屏、动作键、硬件回车和固定回车均只送一次 CR', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 610);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writes = <String>[];
      await _visit(tester, agent, (call) async {
        if (call.method == 'write') writes.add(call.arguments['data']);
        return true;
      });
      await _click(tester, '备用终端');
      await tester.tap(find.byTooltip('显示键盘'));
      await tester.pumpAndSettle();
      final ime = tester.testTextInput;
      expect(ime.isVisible, isTrue);
      void edit(String text, {bool composing = false}) =>
          ime.updateEditingValue(
            TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
              composing: composing
                  ? TextRange(start: 1, end: text.length)
                  : TextRange.empty,
            ),
          );
      edit(' pin', composing: true);
      await tester.pump();
      expect(writes, isEmpty);
      expect(find.text('pin'), findsOneWidget);
      edit(' 拼');
      await tester.pump();
      expect(writes, ['拼']);
      expect(find.text('pin'), findsNothing);
      for (final action in [
        TextInputAction.newline,
        TextInputAction.done,
        TextInputAction.send,
        TextInputAction.go,
      ]) {
        writes.clear();
        await ime.receiveAction(action);
        await tester.pump();
        expect(writes, ['\r'], reason: action.name);
      }
      // Some keyboards send both the action and a committed line break.
      edit(' \n');
      await tester.pump();
      expect(writes, ['\r']);
      await tester.pump(const Duration(milliseconds: 120));
      writes.clear();
      edit(' \r\n');
      await ime.receiveAction(TextInputAction.newline);
      await tester.pump();
      expect(writes, ['\r']);
      writes.clear();
      edit('');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pump();
      expect(writes, ['\x7f', '\r', '\r']);
      writes.clear();
      await tester.drag(find.text('Ctrl'), const Offset(-270, 0));
      await tester.pumpAndSettle();
      await _click(tester, '回车');
      expect(writes, ['\r']);
      await _event(tester, 'exit', 0);
      await tester.pumpAndSettle();
      expect(find.text('回车'), findsNothing);
      expect(ime.hasAnyClients, isFalse);
    });
    testWidgets('$agent 启动摘要、路径和快捷键跟随主题，调字号不重启终端', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

      Future<ColorScheme> show(
        Brightness brightness,
        double scale, {
        String font = 'Maple',
        double size = 14,
      }) async {
        final theme = ThemeData(brightness: brightness, fontFamily: 'Noto');
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: CliPage(
              agent: agent,
              directory: _dir,
              fontFamily: font,
              fontSize: size,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        return theme.colorScheme;
      }

      final command = find.byKey(const ValueKey('agent-title'));
      final light = await show(Brightness.light, 1);
      final height = tester.getSize(command).height;
      expect(tester.widget<Text>(command).style?.color, light.primary);
      expect(
        tester.widget<Text>(find.text('官方 PCL')).style?.fontFamily,
        'Noto',
      );
      final dark = await show(Brightness.dark, 22 / 16);
      expect(tester.getSize(command).height, greaterThan(height));
      expect(tester.widget<Text>(command).style?.color, dark.primary);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.style?.fontFamily, 'Maple');
      expect(field.style?.color, dark.onSurface);
      expect(field.keyboardAppearance, Brightness.dark);
      await tester.ensureVisible(find.text('备用终端'));
      await tester.pumpAndSettle();
      await _click(tester, '备用终端');
      await _event(tester, 'data', 'ok');
      final grid = find.byType(TerminalView);
      final original = tester.widget<TerminalView>(grid);
      expect(original.theme.background, dark.surface);
      expect(original.textScaler, TextScaler.noScaling);
      final keyHeight = tester.getSize(find.text('Ctrl')).height;
      await show(Brightness.light, 1, font: 'monospace', size: 18);
      final updated = tester.widget<TerminalView>(grid);
      expect(updated.theme.background, light.surface);
      expect(updated.textStyle.fontSize, 18);
      expect(updated.textStyle.fontFamily, 'monospace');
      expect(updated.terminal, same(original.terminal));
      expect(updated.terminal.buffer.getText(), contains('ok'));
      expect(tester.getSize(find.text('Ctrl')).height, lessThan(keyHeight));
      expect(calls.where((name) => name == 'start'), hasLength(1));
      expect(calls, isNot(contains('stop')));
      await _event(tester, 'exit', 0);
    });

    testWidgets('$agent 可在启动前浏览，只有确认才写入工作区目录', (tester) async {
      final methods = <String>[];
      final reads = <String>[];
      final saved = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_frontend, (call) async {
        saved.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_frontend, null));
      await _visit(tester, agent, (call) async {
        methods.add(call.method);
        if (call.method == 'inspect') return agent == 'codex';
        if (call.method == 'folders') {
          expect(call.arguments['agent'], agent);
          final dir = call.arguments['directory'] as String;
          reads.add(dir);
          return dir == _dir ? ['$_dir/子目录'] : <String>[];
        }
        throw StateError('Unexpected terminal action');
      });
      await _click(tester, '浏览');
      await _click(tester, '子目录');
      expect(saved, isEmpty);
      await tester.tap(find.byTooltip('取消'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        _dir,
      );
      expect(saved, isEmpty);
      await _click(tester, '浏览');
      await _click(tester, '子目录');
      await _click(tester, '选择此目录');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '$_dir/子目录',
      );
      expect(reads, [_dir, '$_dir/子目录', _dir, '$_dir/子目录']);
      expect(saved.single.method, 'save');
      expect(saved.single.arguments, {'key': 'dir', 'value': '$_dir/子目录'});
      expect(methods, ['inspect', 'folders', 'folders', 'folders', 'folders']);
      expect(find.text(agent == 'codex' ? '备用终端' : '确认下载并安装'), findsOneWidget);
    });

    testWidgets('$agent 安装和启动分别确认，交互与退出只走测试通道', (tester) async {
      final calls = <MethodCall>[];
      await _visit(tester, agent, (call) async {
        calls.add(call);
        return call.method != 'inspect';
      });
      expect(calls.map((c) => c.method), ['inspect']);
      expect(calls.first.arguments, {'agent': agent});
      expect(find.textContaining('registry.npmjs.org'), findsOneWidget);
      await _click(tester, '确认下载并安装');
      expect(calls.map((c) => c.method), ['inspect', 'install']);
      expect(calls.last.arguments, {'agent': agent});
      await tester.enterText(find.byType(TextField), '$_dir/子目录');
      await _click(tester, '备用终端');
      final request =
          calls.singleWhere((c) => c.method == 'start').arguments as Map;
      expect(request['agent'], agent);
      expect(request['directory'], '$_dir/子目录');
      expect(request['cols'], greaterThan(0));
      expect(request['rows'], greaterThan(0));
      await tester.pump(const Duration(milliseconds: 170));
      expect(calls.any((c) => c.method == 'resize'), isTrue);
      await _event(tester, 'data', '示例文字');
      final terminal = tester
          .widget<TerminalView>(find.byType(TerminalView))
          .terminal;
      expect(terminal.buffer.getText(), contains('示例文字'));
      terminal.textInput('输入');
      await _click(tester, 'Ctrl');
      terminal.textInput('c');
      await tester.pump();
      await _click(tester, 'Esc');
      await _click(tester, 'Tab');
      await tester.tap(find.byTooltip('上移'));
      await tester.pumpAndSettle();
      final output = calls
          .where((c) => c.method == 'write')
          .map((c) => c.arguments['data'])
          .toList();
      expect(output, ['输入', '\x03', '\x1b', '\t', '\x1b[A']);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('停止本次终端？'), findsOneWidget);
      await _click(tester, '取消');
      expect(calls.where((c) => c.method == 'stop'), isEmpty);
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await _click(tester, '停止并退出');
      expect(calls.where((c) => c.method == 'stop'), hasLength(1));
      expect(find.text('打开终端'), findsOneWidget);
    });
  }

  testWidgets('终端选区复制、粘贴不提交控制键，独立中断不退出', (tester) async {
    final writes = <String>[];
    String clipboard = '';
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData')
          clipboard = call.arguments['text'];
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _visit(tester, 'codex', (call) async {
      if (call.method == 'write') writes.add(call.arguments['data']);
      return true;
    });
    await _click(tester, '备用终端');
    await _event(tester, 'data', 'copy');
    final grid = tester.widget<TerminalView>(find.byType(TerminalView));
    final buffer = grid.terminal.buffer;
    grid.controller!.setSelection(
      buffer.createAnchor(0, 0),
      buffer.createAnchor(4, 0),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('复制选区'));
    await tester.pumpAndSettle();
    expect(clipboard, 'copy');
    expect(writes, isEmpty);
    clipboard = 'one\r\ntwo\n\x03';
    await tester.tap(find.byTooltip('粘贴'));
    await tester.pumpAndSettle();
    expect(writes, ['one two ']);
    await tester.tap(find.byTooltip('中断 (Ctrl+C)'));
    await tester.pumpAndSettle();
    expect(writes, ['one two ', '\x03']);
    expect(find.text('回车'), findsOneWidget);
    await _event(tester, 'exit', 0);
    await tester.pumpAndSettle();
  });

  testWidgets('已安装时不重复下载，工作目录必须为绝对路径，自然退出不二次停止', (tester) async {
    final names = <String>[];
    await _visit(tester, 'codex', (call) async {
      names.add(call.method);
      return true;
    });
    expect(names, ['inspect']);
    await tester.enterText(find.byType(TextField), 'relative');
    await _click(tester, '备用终端');
    expect(names, ['inspect']);
    await tester.enterText(find.byType(TextField), _dir);
    await _click(tester, '备用终端');
    expect(names, contains('start'));
    await _event(tester, 'exit', 7);
    await tester.pumpAndSettle();
    expect(find.textContaining('退出码 7'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(names, isNot(contains('stop')));
  });

  testWidgets('登录提示不显示 Android 异常详情，安装状态不会自动触发启动', (tester) async {
    await _visit(tester, 'claude', (call) async {
      if (call.method == 'start') {
        throw PlatformException(code: 'login', message: 'private metadata');
      }
      return true;
    });
    expect(find.byType(TerminalView), findsNothing);
    await _click(tester, '备用终端');
    expect(find.text('请先回到工作台登录 PCL。'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
  });

  testWidgets('安装失败保留重试入口，未启动时不发送停止命令', (tester) async {
    final calls = <String>[];
    await _visit(tester, 'claude', (call) async {
      calls.add(call.method);
      if (call.method == 'install') {
        throw PlatformException(code: 'network', message: 'private metadata');
      }
      return false;
    });
    await _click(tester, '确认下载并安装');
    expect(find.textContaining('安装未完成'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.text('确认下载并安装'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(calls, ['inspect', 'install']);
  });

  testWidgets('作为根路由时先停止终端，再退出 Android 页面', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') calls.add('exit-host');
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: CliPage(
          agent: 'codex',
          directory: _dir,
          fontFamily: 'Maple',
          fontSize: 14,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _click(tester, '备用终端');
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await _click(tester, '停止并退出');
    expect(
      calls,
      containsAllInOrder(['inspect', 'start', 'stop', 'exit-host']),
    );
  });
}
