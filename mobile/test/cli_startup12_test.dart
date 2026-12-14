import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show snapshot, preview;

const pipe = MethodChannel('pocket/pty');
const project = '/root/workspace';
const script = 'claude: /root/.local/share/pocket-cli/claude/bin/claude';
const agents = ['claude', 'Explore', 'general-purpose', 'Plan'];
const commands = ['compact', 'context', 'cost', 'review', 'skills', 'agents'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (name, file) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        await (FontLoader(
          name,
        )..addFont(rootBundle.load('fonts/' + file))).load();
      }
    });
  final sent = <Data>[], copied = <String>[];
  final init = const JsonEncoder.withIndent('  ').convert({
    'claude_code_version': '2.1.346',
    'output_style': 'default',
    'commands': [
      ...commands,
      for (int i = 7; i < 58; i++) 'project:check-$i',
      'workspace:verify',
    ],
    'agents': agents,
    'models': ['Phai-A1', 'Phano-2'],
  });
  Future<void> emit(WidgetTester t, Data e) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      pipe.name,
      pipe.codec.encodeMethodCall(MethodCall('data', jsonEncode(e))),
      null,
    );
    await t.pump();
  }

  Future<void> printLine(WidgetTester t, String source, String value) =>
      emit(t, {'type': 'startup', 'source': source, 'text': value});
  Future<void> start(
    WidgetTester t, {
    String agent = 'claude',
    bool phone = false,
    bool narrow = false,
  }) async {
    copied.clear();
    sent.clear();
    final binding = t.binding.defaultBinaryMessenger;
    t.view.devicePixelRatio = phone ? 3.25 : 1;
    t.view.physicalSize = phone
        ? const Size(1200, 2670)
        : narrow
        ? const Size(320, 700)
        : const Size(390, 844);
    if (phone) {
      t.platformDispatcher.textScaleFactorTestValue = .9;
      t.view.padding = const FakeViewPadding(top: 140);
      t.view.viewPadding = const FakeViewPadding(top: 140);
    }
    addTearDown(() {
      t.view.resetDevicePixelRatio();
      t.view.resetPhysicalSize();
      t.view.resetPadding();
      t.view.resetViewPadding();
      t.view.resetViewInsets();
      t.platformDispatcher.clearTextScaleFactorTestValue();
      binding.setMockMethodCallHandler(pipe, null);
      binding.setMockMethodCallHandler(bridge, null);
      binding.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    binding.setMockMethodCallHandler(pipe, (call) async {
      if (call.method == 'write') sent.add(jsonDecode(call.arguments['data']));
      return true;
    });
    binding.setMockMethodCallHandler(bridge, (call) async => true);
    binding.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied.add(call.arguments['text']);
      return null;
    });
    final p = Prefs({
      'tab': '/' + agent,
      'prefs': {
        'dir': project,
        'size': narrow ? '22' : '16',
        'theme': agent == 'claude' ? 'dark' : 'light',
        'codeSize': narrow ? '19' : '14',
      },
    });
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('开始对话'));
    await t.pumpAndSettle();
    await t.tap(find.text('开始对话'));
    await t.pump(const Duration(milliseconds: 440));
    await printLine(t, 'pcl status', '登录状态: 已登录');
    await printLine(
      t,
      'pcl status',
      agent == 'claude' ? script : script.replaceAll('claude', 'codex'),
    );
    if (agent == 'claude') {
      await printLine(t, 'initialize', init);
      await emit(t, {
        'type': 'details',
        'version': '2.1.346',
        'agents': agents,
      });
      await emit(t, {
        'type': 'commands',
        'commands': [
          for (final name in jsonDecode(init)['commands'])
            {'name': name, 'description': '本机命令'},
        ],
      });
    } else {
      await printLine(
        t,
        'initialize',
        '{\n  "userAgent": "codex_cli_rs/0.177.4"\n}',
      );
      await printLine(
        t,
        'thread/start',
        '{\n  "model": "Phai-A1",\n  "modelProvider": "phanthy_launcher"\n}',
      );
      await emit(t, {
        'type': 'details',
        'version': '0.177.4',
        'permissions': 'on-request',
        'sandbox': 'workspaceWrite',
      });
    }
    await emit(t, {
      'type': 'models',
      'models': [
        {
          'providerID': 'phanthy_launcher',
          'modelID': 'Phai-A1',
          'name': 'Phai A1',
          'variants': ['low', 'high'],
        },
      ],
    });
    await emit(t, {
      'type': 'modelState',
      'model': 'Phai-A1',
      'defaultModel': 'Phai-A1',
      'activeModel': 'Phai-A1',
      'automatic': true,
    });
    await emit(t, {'type': 'ready'});
    await t.pumpAndSettle();
  }

  Future<void> finish(WidgetTester t) async {
    expect(sent.where((e) => e['type'] != 'inspect'), isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  Future<void> click(WidgetTester t, Finder button) async {
    await t.tap(button);
    await t.pumpAndSettle();
  }

  final jump = find.byKey(const ValueKey('startup-jump'));
  final bottom = find.byKey(const ValueKey('startup-end'));
  final log = find.byKey(const ValueKey('startup-scroll'));
  testWidgets('Claude 启动页在 1200×2670、520 dpi 和系统 90% 字号下显示第 58 项和尾括号，页面可滚动复制', (
    t,
  ) async {
    await start(t, phone: true);
    expect(find.text('原生命令 58'), findsOneWidget);
    expect(find.textContaining('登录状态'), findsOneWidget);
    final entry = find.byKey(const ValueKey('startup-entry-1'));
    final output = t.widget<SelectableText>(entry);
    expect(output.maxLines, isNull);
    expect(output.data, init);
    expect(jsonDecode(output.data!)['commands'].last, 'workspace:verify');
    expect(find.byTooltip('跳到末尾'), findsOneWidget);
    await snapshot(t, 'claude-phone12');
    final viewport = t.getRect(log);
    final pos = t.widget<CustomScrollView>(log).controller!;
    await t.dragFrom(
      Offset(viewport.center.dx, viewport.bottom - 18),
      const Offset(0, -130),
    );
    await t.pumpAndSettle();
    expect(pos.offset, greaterThan(30));
    await click(t, jump);
    expect(find.byTooltip('回到顶部'), findsOneWidget);
    expect(t.getBottomLeft(bottom).dy, lessThanOrEqualTo(viewport.bottom));
    expect(t.getBottomLeft(entry).dy, lessThan(t.getTopLeft(bottom).dy));
    await snapshot(t, 'claude-end12');
    await click(t, jump);
    expect(pos.offset, 0);
    await click(t, find.byTooltip('复制原文').last);
    expect(copied.last, init);
    await click(t, find.text('查看全部'));
    expect(find.byTooltip('复制全部输出'), findsOneWidget);
    await click(t, find.byTooltip('复制全部输出'));
    expect(copied.last, '登录状态: 已登录\n' + script + '\n\n' + init);
    await click(t, jump);
    expect(find.byTooltip('回到顶部'), findsOneWidget);
    await click(t, find.byType(BackButton));
    await click(t, find.text('原生命令 58'));
    expect(find.text('原生命令'), findsAtLeastNWidgets(1));
    await t.enterText(
      find.byKey(const ValueKey('slash-search')),
      'workspace:verify',
    );
    await t.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('slash-workspace:verify')),
      findsOneWidget,
    );
    await finish(t);
  });
  testWidgets('Codex 全部来源按顺序保留，晚到的启动信息不会覆盖前面的初始化记录', (t) async {
    await start(t, agent: 'codex');
    for (int i = 0; i < 8; i++) {
      await printLine(t, 'stdout', '第 $i 条启动信息');
    }
    await printLine(
      t,
      'stderr',
      'WARNING: check local directory\nAUTH_TOKEN=private-string',
    );
    await t.pumpAndSettle();
    expect(find.textContaining('codex_cli_rs/0.177.4'), findsOneWidget);
    expect(find.textContaining('phanthy_launcher'), findsOneWidget);
    expect(find.textContaining('第 7 条启动信息'), findsOneWidget);
    expect(find.textContaining('private-string'), findsNothing);
    await click(t, find.text('查看全部'));
    await click(t, find.byTooltip('复制全部输出'));
    expect(copied.last, contains('第 7 条启动信息'));
    expect(copied.last, isNot(contains('private-string')));
    expect(
      copied.last.indexOf('codex_cli_rs'),
      lessThan(copied.last.indexOf('phanthy_launcher')),
    );
    await finish(t);
  });
  testWidgets('长初始化记录和后续更新共存，达到容量时保留最初信息并明确提示', (t) async {
    await start(t, agent: 'codex');
    final wide = const JsonEncoder.withIndent('  ').convert({
      'commands': [for (int i = 1; i <= 350; i++) 'test-$i-' + 'x' * 75],
      'models': ['last-model-in-record'],
    });
    await printLine(t, 'initialize', wide);
    for (int i = 0; i < 65; i++) {
      await printLine(t, 'system/init', jsonEncode({'model': 'model-$i'}));
    }
    await t.pumpAndSettle();
    expect(find.textContaining('已省略较早'), findsOneWidget);
    expect(find.textContaining('last-model-in-record'), findsOneWidget);
    expect(find.textContaining('model-64'), findsOneWidget);
    await click(t, find.text('查看全部'));
    await click(t, find.byTooltip('复制全部输出'));
    expect(copied.last, contains(wide));
    expect(copied.last, contains('登录状态'));
    expect(copied.last, contains('model-64'));
    await click(t, jump);
    expect(find.byTooltip('回到顶部'), findsOneWidget);
    await finish(t);
  });
  testWidgets('小屏大字号和键盘升起仍可查看末尾，保留草稿及全部子代理', (t) async {
    await start(t, narrow: true);
    await emit(t, {
      'type': 'details',
      'agents': [...agents, '测试代理五', '测试代理六'],
    });
    await t.pumpAndSettle();
    expect(find.textContaining('测试代理六'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '保留草稿');
    t.view.viewInsets = const FakeViewPadding(bottom: 290);
    await t.pumpAndSettle();
    // The project card wraps differently under the test font and the phone
    // fonts. Drag the actual viewport until the pinned action is tappable.
    final details = find.text('查看全部').hitTestable();
    for (var i = 0; i < 12 && details.evaluate().isEmpty; i++) {
      await t.drag(log, const Offset(0, -114));
      await t.pumpAndSettle();
    }
    expect(details, findsOneWidget);
    await click(t, find.text('查看全部'));
    await click(t, jump);
    expect(find.byTooltip('回到顶部'), findsOneWidget);
    await click(t, find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.text('保留草稿'), findsOneWidget);
    await finish(t);
  });
}
