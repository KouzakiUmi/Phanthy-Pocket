import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show snapshot, preview;

const pipe = MethodChannel('pocket/pty');
const dir = '/root/workspace/Phanthy-Pocket';
const f = 'Phano-6.2s', g = 'Phana-5.5o';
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
  final calls = <MethodCall>[];
  final sent = <Data>[];
  final copied = <String>[];
  Future<void> emit(WidgetTester t, Data event) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      pipe.name,
      pipe.codec.encodeMethodCall(MethodCall('data', jsonEncode(event))),
      null,
    );
    await t.pump();
  }

  Future<void> type(WidgetTester t, String input) async {
    await t.enterText(find.byType(TextField).first, input);
    await t.pump();
  }

  Future<void> start(
    WidgetTester t,
    String agent, {
    bool narrow = false,
  }) async {
    calls.clear();
    sent.clear();
    copied.clear();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(narrow ? 320 : 390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final binding = t.binding.defaultBinaryMessenger;
    binding.setMockMethodCallHandler(pipe, (call) async {
      calls.add(call);
      if (call.method == 'write') sent.add(jsonDecode(call.arguments['data']));
      return true;
    });
    binding.setMockMethodCallHandler(bridge, (call) async => true);
    binding.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied.add(call.arguments['text']);
      return null;
    });
    addTearDown(() {
      binding.setMockMethodCallHandler(pipe, null);
      binding.setMockMethodCallHandler(bridge, null);
      binding.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    final p = Prefs({
      'tab': '/' + agent,
      'prefs': {
        'dir': dir,
        'theme': agent == 'codex' ? 'light' : 'dark',
        'enter': 'true',
        'size': narrow ? '22' : '16',
      },
    });
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('开始对话'));
    await t.pumpAndSettle();
    await t.tap(find.text('开始对话'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 480));
    expect(calls.last.method, 'start');
    await emit(t, {
      'type': 'startup',
      'source': 'pcl status',
      'text': '登录状态: 已登录',
    });
    await emit(t, {
      'type': 'startup',
      'source': agent == 'claude' ? 'initialize' : 'thread/start',
      'text': const JsonEncoder.withIndent('  ').convert(
        agent == 'claude'
            ? {
                'claude_code_version': '2.1.346',
                'output_style': 'default',
                'commands': ['compact', 'context', 'build:check'],
                'agents': ['Explore'],
                'models': [f, g],
              }
            : {
                'model': f,
                'modelProvider': 'phanthy_launcher',
                'approvalPolicy': 'on-request',
                'cliVersion': '0.177.4',
              },
      ),
    });
    await emit(t, {
      'type': 'models',
      'models': [
        {
          'providerID': 'phanthy_launcher',
          'modelID': f,
          'name': f,
          'context': 256000,
          'variants': ifCodex(agent),
        },
        {
          'providerID': 'phanthy_launcher',
          'modelID': g,
          'name': g,
          'context': 1000000,
          'variants': [],
        },
        {
          'providerID': 'phanthy_launcher',
          'modelID': 'kimi-k3',
          'name': 'Kimi K3',
          'context': 128000,
          'variants': [],
        },
        {'providerID': 'other', 'modelID': 'non-pcl'},
      ],
    });
    await emit(t, {
      'type': 'modelState',
      'model': f,
      'defaultModel': f,
      'activeModel': f,
      'automatic': true,
    });
    await emit(t, {
      'type': 'details',
      if (agent == 'claude') 'agents': ['Explore'],
      if (agent == 'codex') 'sandbox': 'workspaceWrite',
      'plugins': ['Pocket tools'],
      'version': agent == 'claude' ? '2.1.346' : '0.177.4',
      'permissions': agent == 'claude' ? 'default' : 'on-request',
    });
    await emit(t, {'type': 'ready', 'discovery': agent == 'codex'});
    await emit(t, {
      'type': 'commands',
      'commands': [
        if (agent == 'claude') {'name': 'compact', 'description': '压缩上下文'},
        if (agent == 'claude') {'name': 'context', 'description': '查看上下文'},
        {
          'name': agent == 'claude' ? 'build:check' : 'build-check',
          'description': '核对打包结果',
          'hint': '[目录]',
        },
      ],
    });
    await t.pumpAndSettle();
    expect(sent.every((e) => e['type'] == 'inspect'), isTrue);
    sent.clear();
  }

  Future<void> tap(WidgetTester t, Finder f, {bool settle = true}) async {
    await t.ensureVisible(f);
    await t.pump(const Duration(milliseconds: 140));
    await t.tap(f);
    await t.pump();
    if (settle)
      await t.pumpAndSettle();
    else
      await t.pump(const Duration(milliseconds: 460));
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  String input(WidgetTester t) =>
      t.widget<TextField>(find.byType(TextField).first).controller!.text;
  for (final agent in ['claude', 'codex']) {
    final cmd = agent == 'claude' ? 'build:check' : 'build-check';
    testWidgets(agent + ' 启动原文可查看和复制，未发送时就有真实目录和命令', (t) async {
      await start(t, agent);
      expect(find.textContaining('登录状态'), findsOneWidget);
      await snapshot(t, agent + '-welcome');
      await type(t, '/');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('slash-palette')), findsOneWidget);
      await snapshot(t, agent + '-slash');
      await type(t, '');
      await tap(t, find.byTooltip('启动输出'));
      await snapshot(t, agent + '-output');
      await emit(t, {
        'type': 'startup',
        'source': 'stdout',
        'text': '准备就绪\nAUTH_TOKEN=private-value',
      });
      await t.pumpAndSettle();
      expect(find.textContaining('private-value'), findsNothing);
      await tap(t, find.byTooltip('复制全部输出'));
      expect(copied.last, contains('登录状态'));
      expect(copied.last, isNot(contains('private-value')));
      await tap(t, find.byType(BackButton));
      await type(t, '／buil');
      await t.pumpAndSettle();
      await tap(t, find.byKey(ValueKey('slash-' + cmd)));
      expect(input(t), '/' + cmd + ' ');
      expect(sent, isEmpty);
      await type(t, '/' + cmd + ' mobile');
      await tap(t, find.byTooltip('发送'), settle: false);
      expect(sent.single, {'type': 'slash', 'name': cmd, 'args': 'mobile'});
      await emit(t, {'type': 'rejected', 'message': '命令已失效'});
      expect(input(t), '/' + cmd + ' mobile');
      expect(find.text('命令已失效'), findsOneWidget);
      await finish(t);
    });
    testWidgets(agent + ' 搜索模型并等待确认，未确认前不能发请求，草稿不变', (t) async {
      await start(t, agent);
      await type(t, '请先看文件');
      await tap(t, find.byTooltip('选择模型'));
      expect(find.text('PCL 默认'), findsOneWidget);
      expect(find.text('由 Codeo 选择模型'), findsNothing);
      expect(find.text('non-pcl'), findsNothing);
      await snapshot(t, agent + '-models');
      await tap(t, find.byTooltip('搜索模型'));
      await t.enterText(find.byKey(const ValueKey('model-search')), g);
      await t.pumpAndSettle();
      await tap(
        t,
        find.byKey(const ValueKey('choice-phanthy_launcher/' + g)),
        settle: false,
      );
      expect(sent.single, {'type': 'setModel', 'model': g});
      expect(input(t), '请先看文件');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      expect(sent.length, 1);
      await emit(t, {
        'type': 'modelState',
        'model': g,
        'activeModel': agent == 'codex' ? f : g,
        'defaultModel': f,
        'automatic': false,
        'next': agent == 'codex',
      });
      await emit(t, {'type': 'modelResult', 'ok': true});
      await t.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byTooltip('选择模型'),
          matching: find.text(
            agent == 'codex' ? '下轮 · Phana 5.5o' : 'Phana 5.5o',
          ),
        ),
        findsOneWidget,
      );
      expect(input(t), '请先看文件');
      await tap(t, find.byTooltip('发送'), settle: false);
      expect(sent.last, {'type': 'send', 'text': '请先看文件'});
      await emit(t, {'type': 'idle'});
      await finish(t);
    });
    testWidgets(agent + ' 窄屏大字和键盘，斜杠菜单、错误命令及本地状态不会产生模型请求', (t) async {
      await start(t, agent, narrow: true);
      t.view.viewInsets = const FakeViewPadding(bottom: 390);
      addTearDown(t.view.resetViewInsets);
      await type(t, '/mod');
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await snapshot(t, agent + '-slash-narrow');
      await tap(t, find.byKey(const ValueKey('slash-model')));
      expect(find.text('选择模型'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await type(t, '/abcdd');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(input(t), '/abcdd');
      expect(sent, isEmpty);
      t.view.resetViewInsets();
      await t.pumpAndSettle();
      await type(t, '/status');
      await tap(t, find.byTooltip('发送'));
      expect(find.text('启动方式'), findsOneWidget);
      expect(sent, isEmpty);
      await finish(t);
    });
  }
  testWidgets('Codex /review 先确认，可取消；/effort 只展示已声明档位', (t) async {
    await start(t, 'codex');
    await type(t, '/review');
    await tap(t, find.byTooltip('发送'));
    expect(find.text('运行 /review？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(sent, isEmpty);
    expect(input(t), '/review');
    await type(t, '/effort');
    await tap(t, find.byTooltip('发送'));
    expect(find.text('最高'), findsNothing);
    await tap(t, find.text('高'), settle: false);
    expect(sent.single, {'type': 'setModel', 'model': '', 'effort': 'high'});
    await emit(t, {'type': 'modelResult', 'ok': false, 'tip': '未接受'});
    expect(find.text('未接受'), findsOneWidget);
    await finish(t);
  });
  testWidgets('动态插件命令可检索、保留已有草稿，并在下次打开时更新', (t) async {
    await start(t, 'claude');
    await type(t, 'app');
    await tap(t, find.byTooltip('斜杠命令'));
    await snapshot(t, 'cli-menu');
    await t.enterText(find.byKey(const ValueKey('slash-search')), '打包');
    await t.pumpAndSettle();
    await tap(t, find.byKey(const ValueKey('slash-build:check')));
    expect(input(t), '/build:check app');
    await emit(t, {'type': 'commands', 'commands': []});
    await tap(t, find.byTooltip('发送'));
    expect(sent, isEmpty);
    expect(input(t), '/build:check app');
    await finish(t);
  });
  for (final mode in ['new', 'terminal']) {
    testWidgets('/' + mode + ' 确认前不退出，确认后只按当前目录重启一次', (t) async {
      await start(t, 'codex');
      await type(t, '/' + mode);
      await tap(t, find.byTooltip('发送'));
      expect(calls.where((e) => e.method == 'stop'), isEmpty);
      await tap(t, find.text(mode == 'new' ? '结束并新建' : '结束并切换'), settle: false);
      await t.pump(const Duration(milliseconds: 800));
      await t.pump();
      expect(calls.where((e) => e.method == 'stop').length, 1);
      final starts = calls.where((e) => e.method == 'start').toList();
      expect(starts.length, 2);
      expect(starts.last.arguments['directory'], dir);
      expect(starts.last.arguments['conversation'] == true, mode == 'new');
      expect(sent, isEmpty);
      if (mode == 'new') await emit(t, {'type': 'ready'});
      await finish(t);
    });
  }
  testWidgets('恢复非活跃的 Codex 会话，仅确认后切换，保留到达前的草稿', (t) async {
    await start(t, 'codex');
    Future<void> choose() async {
      await type(t, '/resume');
      await tap(t, find.byTooltip('发送'), settle: false);
      expect(sent.last, {'type': 'inspect', 'category': 'sessions'});
      await emit(t, {
        'type': 'sessions',
        'sessions': [
          {'key': 'p8', 'title': '检查设置页面和输入栏的布局', 'updated': 1797217275},
          {'key': 'p9', 'title': '查看工作区中的改动', 'updated': 1797133575},
          {'key': 'p10', 'title': '补充移动端测试', 'updated': 1796937198},
        ],
      });
      await t.pumpAndSettle();
      await snapshot(t, 'codex-resume');
      await tap(t, find.text('检查设置页面和输入栏的布局'));
    }

    await choose();
    await tap(t, find.text('取消'));
    expect(sent.where((v) => v['type'] == 'resume'), isEmpty);
    await choose();
    await tap(t, find.text('恢复会话').last, settle: false);
    expect(sent.last, {'type': 'resume', 'key': 'p8'});
    await emit(t, {'type': 'unavailable', 'category': 'resume'});
    await t.pumpAndSettle();
    expect(find.textContaining('仍停留在原对话'), findsOneWidget);
    await choose();
    await tap(t, find.text('恢复会话').last, settle: false);
    await emit(t, {
      'type': 'resumed',
      'history': [
        {'role': 'user', 'text': '界面有什么问题？'},
        {'role': 'assistant', 'text': '小屏幕下输入框遮住了模型按钮。'},
        {'role': 'tool', 'text': 'private'},
      ],
    });
    await t.pumpAndSettle();
    expect(
      find.textContaining('界面有什么问题', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    expect(
      find.textContaining('小屏幕下', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    expect(find.textContaining('private', findRichText: true), findsNothing);
    expect(
      sent.where((v) => v['type'] == 'send' || v['type'] == 'slash'),
      isEmpty,
    );
    await finish(t);
  });
  testWidgets('恢复菜单取消后保留普通草稿，选择失败仍可继续当前输入', (t) async {
    await start(t, 'codex');
    await type(t, '这是原来的草稿');
    await tap(t, find.byTooltip('斜杠命令'));
    await t.enterText(find.byKey(const ValueKey('slash-search')), 'resume');
    await t.pumpAndSettle();
    await tap(t, find.byKey(const ValueKey('slash-resume')), settle: false);
    await emit(t, {
      'type': 'sessions',
      'sessions': [
        {'key': 'k', 'title': '历史记录'},
      ],
    });
    await t.pumpAndSettle();
    await tap(t, find.text('历史记录'));
    expect(find.textContaining('未发送的草稿会被清空'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(input(t), '这是原来的草稿');
    expect(sent.where((v) => v['type'] == 'resume'), isEmpty);
    await finish(t);
  });
  testWidgets('Claude Code 阅读上下文和使用终端专有命令均不会发送聊天，恢复历史单独确认', (t) async {
    await start(t, 'claude');
    await type(t, '/context');
    await tap(t, find.byTooltip('发送'));
    expect(sent.single, {'type': 'inspect', 'category': 'context'});
    await emit(t, {
      'type': 'context',
      'values': {'totalTokens': 4200, 'maxTokens': 200000, 'percentage': 2.1},
    });
    await t.pumpAndSettle();
    expect(find.text('2.1%'), findsOneWidget);
    await snapshot(t, 'claude-context');
    await tap(t, find.byType(BackButton));
    await emit(t, {
      'type': 'commands',
      'commands': [
        {'name': 'theme', 'source': 'terminal'},
      ],
    });
    await type(t, '/theme');
    await tap(t, find.byTooltip('发送'));
    expect(find.textContaining('只在原版终端可用'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(input(t), '/theme');
    await type(t, '/resume');
    await tap(t, find.byTooltip('发送'));
    expect(find.textContaining('pcl claude --resume'), findsOneWidget);
    await tap(t, find.text('结束并切换'), settle: false);
    await t.pump(const Duration(milliseconds: 800));
    await t.pump();
    final launch = calls.where((e) => e.method == 'start').toList();
    expect(launch.length, 2);
    expect(launch.last.arguments['history'], isTrue);
    expect(launch.last.arguments['directory'], dir);
    expect(launch.last.arguments['conversation'] == true, isFalse);
    expect(sent.length, 1);
    await finish(t);
  });
  testWidgets('非法 /model 和 /effort 的参数在提示后可原地修正', (t) async {
    await start(t, 'codex');
    for (final s in ['/model missing', '/effort invalid']) {
      await type(t, s);
      await tap(t, find.byTooltip('发送'));
      expect(input(t), s);
      expect(sent, isEmpty);
    }
    await type(t, '/model ' + g);
    await tap(t, find.byTooltip('发送'), settle: false);
    expect(sent.single, {'type': 'setModel', 'model': g});
    expect(input(t), '');
    await finish(t);
  });
  testWidgets('Codex 本轮插话必须单独点，成功后清空原草稿，拒绝和新草稿不丢失', (t) async {
    await start(t, 'codex');
    await type(t, '看看项目里的改动');
    await tap(t, find.byTooltip('发送'), settle: false);
    await emit(t, {'type': 'steerReady', 'key': 'turn-a'});
    await type(t, '/model');
    expect(find.text('插话'), findsNothing);
    await type(t, '优先检查设置页面');
    expect(find.text('插话'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 480));
    if (preview)
      await expectLater(
        find.byKey(const ValueKey('render')),
        matchesGoldenFile('previews/codex-steer.png'),
      );
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(sent.length, 1);
    await tap(t, find.text('插话'), settle: false);
    expect(sent.last, {'type': 'steer', 'key': 'turn-a', 'text': '优先检查设置页面'});
    expect(input(t), '优先检查设置页面');
    await emit(t, {'type': 'steerResult', 'key': 'turn-a', 'ok': true});
    expect(input(t), '');
    await type(t, '这是第二次补充');
    await tap(t, find.text('插话'), settle: false);
    await type(t, '已编辑的内容');
    await emit(t, {'type': 'steerResult', 'key': 'turn-a', 'ok': false});
    expect(input(t), '已编辑的内容');
    expect(find.textContaining('本轮未接受插话'), findsOneWidget);
    await emit(t, {'type': 'idle'});
    await t.pumpAndSettle();
    expect(sent.where((e) => e['type'] == 'send'), hasLength(1));
    expect(sent.where((e) => e['type'] == 'steer'), hasLength(2));
    expect(input(t), '已编辑的内容');
    await finish(t);
  });
}

List<String> ifCodex(String agent) => agent == 'codex' ? ['low', 'high'] : [];
