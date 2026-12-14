import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/message_tile.dart';
import 'pocket_test.dart' show snapshot, preview;

const channel = MethodChannel('pocket/pty');
const dir = '/root/workspace/pocket', a = 'Phana-a', b = 'Phano-b';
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
  final saved = <String, String>{}, sent = <Data>[];
  setUp(() {
    saved.clear();
    sent.clear();
    final bus =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bus.setMockMethodCallHandler(bridge, (call) async {
      if (call.method == 'save')
        saved[call.arguments['key']] = call.arguments['value'];
      return true;
    });
    bus.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'write') sent.add(jsonDecode(c.arguments['data']));
      return true;
    });
    addTearDown(() {
      bus.setMockMethodCallHandler(bridge, null);
      bus.setMockMethodCallHandler(channel, null);
    });
  });
  Future<void> emit(WidgetTester t, Data e) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall('data', jsonEncode(e))),
      null,
    );
    await t.pump();
  }

  Future<void> tap(WidgetTester t, Finder f, {bool settle = true}) async {
    await t.ensureVisible(f);
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(f);
    await t.pump();
    if (settle)
      await t.pumpAndSettle();
    else
      await t.pump(const Duration(milliseconds: 350));
  }

  Future<void> state(
    WidgetTester t,
    String id, {
    String? level,
    bool next = false,
    bool automatic = false,
    String? active,
    String? activeEffort,
    String? token,
    bool rolledBack = false,
  }) => emit(t, {
    'type': 'modelState',
    'model': id,
    'defaultModel': a,
    'automatic': automatic,
    'activeModel': active ?? id,
    'effort': level,
    'next': next,
    'activeEffort': activeEffort,
    'threadKey': token,
    'rolledBack': rolledBack,
  });
  Future<void> start(
    WidgetTester t,
    String agent, {
    String project = dir,
    bool delayed = false,
    bool empty = false,
  }) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    sent.clear();
    final p = Prefs({
      'tab': '/' + agent,
      'prefs': {
        ...saved,
        'dir': project,
        'theme': agent == 'codex' ? 'light' : 'dark',
      },
    });
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('开始对话'), settle: false);
    await emit(t, {
      'type': 'models',
      'models': [
        for (final id in [a, if (!empty) b])
          {
            'providerID': 'phanthy_launcher',
            'modelID': id,
            'name': id == a ? '模型甲' : '模型乙',
            'variants': delayed ? [] : ['low', 'high'],
            'unused': 'private-marker',
          },
      ],
    });
    await state(t, a, automatic: true, token: agent == 'codex' ? 'one' : null);
    await emit(t, {'type': 'ready', 'discovery': delayed});
    await t.pump(const Duration(milliseconds: 330));
  }

  Future<void> command(WidgetTester t, String text) async {
    await t.enterText(
      find
          .descendant(
            of: find.byType(AgentChat),
            matching: find.byType(TextField),
          )
          .first,
      text,
    );
    await t.pump();
    await tap(t, find.byTooltip('发送'), settle: false);
  }

  Future<void> ack(
    WidgetTester t,
    String agent,
    String id, {
    String? level,
    bool automatic = false,
    String? token = 'one',
  }) async {
    await state(
      t,
      id,
      level: level,
      automatic: automatic,
      next: agent == 'codex',
      active: a,
      token: agent == 'codex' ? token : null,
    );
    await emit(t, {'type': 'modelResult', 'ok': true});
    await t.pumpAndSettle();
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  Future<void> cycle(WidgetTester t) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      t.binding.handleAppLifecycleStateChanged(state);
    }
    await t.pump();
  }

  for (final agent in ['claude', 'codex']) {
    testWidgets(agent + ' 只有确认后的模型和思考深度可以跨进程恢复，不串项目或程序', (t) async {
      await start(t, agent);
      await command(t, '/model ' + b);
      expect(sent.single, {'type': 'setModel', 'model': b});
      expect(saved, isEmpty);
      await ack(t, agent, b);
      await command(t, '/effort high');
      await ack(t, agent, b, level: 'high');
      expect(saved['modelSelections'], isNot(contains('private-marker')));
      await start(t, agent, project: dir + '/sub');
      expect(sent, isEmpty);
      await start(t, agent == 'claude' ? 'codex' : 'claude');
      expect(sent, isEmpty);
      await start(t, agent);
      expect(sent.single, {'type': 'setModel', 'model': b, 'effort': 'high'});
      expect(find.text('等待确认…'), findsOneWidget);
      await ack(t, agent, b, level: 'high');
      expect(find.text('高'), findsOneWidget);
      await command(t, '/model ' + b);
      expect(sent.last['effort'], 'high');
      await ack(t, agent, b, level: 'high');
      await command(t, '/model ' + a);
      expect(sent.last.containsKey('effort'), isFalse);
      await ack(t, agent, a);
      await command(t, '/model ' + b);
      expect(sent.last['effort'], 'high');
      await emit(t, {'type': 'modelResult', 'ok': false, 'tip': '未确认'});
      await start(t, agent);
      expect(sent.single['model'], a);
      expect(sent.single.containsKey('effort'), isFalse);
      await ack(t, agent, a);
      await command(t, '/model default');
      await ack(t, agent, a, automatic: true);
      await start(t, agent);
      expect(sent, isEmpty);
      await finish(t);
    });
    testWidgets(agent + ' 前台同步只恢复原任务，消息按 ID 去重且草稿不重发', (t) async {
      await start(t, agent);
      await command(t, '已有任务');
      await emit(t, {'type': 'text', 'id': 'r1', 'text': '旧进度'});
      await t.enterText(
        find
            .descendant(
              of: find.byType(AgentChat),
              matching: find.byType(TextField),
            )
            .first,
        '保留草稿',
      );
      await t.pump();
      await cycle(t);
      expect(sent.last, {'type': 'sync', 'seq': 1});
      await emit(t, {
        'type': 'sync',
        'seq': 1,
        'phase': 'busy',
        'pending': ['p1'],
      });
      await emit(t, {'type': 'approval', 'id': 'p1', 'title': '查看目录'});
      await emit(t, {'type': 'approval', 'id': 'p1', 'title': '查看目录'});
      expect(find.text('需要确认权限'), findsOneWidget);
      await cycle(t);
      expect(sent.last, {'type': 'sync', 'seq': 2});
      await emit(t, {'type': 'sync', 'seq': 2, 'phase': 'idle', 'pending': []});
      await emit(t, {'type': 'text', 'id': 'r1', 'text': '后台已完成'});
      await emit(t, {
        'type': 'sync',
        'seq': 1,
        'phase': 'busy',
        'pending': ['p1'],
      });
      await t.pumpAndSettle();
      expect(find.byType(MessageTile), findsNWidgets(2));
      expect(
        find.textContaining('后台已完成', findRichText: true),
        findsAtLeastNWidgets(1),
      );
      expect(find.text('保留草稿'), findsOneWidget);
      expect(find.text('需要确认权限'), findsNothing);
      expect(find.byTooltip('停止生成'), findsNothing);
      expect(sent.where((e) => e['type'] == 'send').length, 1);
      expect(sent.where((e) => e['type'] == 'approval'), isEmpty);
      await finish(t);
    });
  }
  testWidgets('Codex 恢复已保存的档位时等待 model/list，实际模型与下轮选择独立显示', (t) async {
    await start(t, 'codex');
    await command(t, '/model ' + b);
    await ack(t, 'codex', b);
    await command(t, '/effort high');
    await ack(t, 'codex', b, level: 'high');
    await start(t, 'codex', delayed: true);
    expect(sent.every((e) => e['type'] == 'inspect'), isTrue);
    await cycle(t);
    await emit(t, {
      'type': 'modelState',
      'snapshot': 1,
      'model': a,
      'defaultModel': a,
      'automatic': true,
      'activeModel': a,
      'threadKey': 'one',
    });
    await emit(t, {'type': 'sync', 'seq': 1, 'phase': 'idle', 'pending': []});
    expect(sent.where((e) => e['type'] == 'setModel'), isEmpty);
    await emit(t, {
      'type': 'models',
      'models': [
        for (final id in [a, b])
          {
            'providerID': 'phanthy_launcher',
            'name': id == a ? '模型甲' : '模型乙',
            'modelID': id,
            'variants': ['high', 'low'],
          },
      ],
    });
    await state(t, a, automatic: true, token: 'one');
    expect(sent.last, {'type': 'setModel', 'model': b, 'effort': 'high'});
    await ack(t, 'codex', b, level: 'high');
    await state(
      t,
      b,
      level: 'high',
      active: a,
      activeEffort: 'low',
      next: true,
      token: 'one',
    );
    await tap(t, find.byTooltip('会话状态'));
    expect(find.text('当前思考深度'), findsOneWidget);
    expect(find.text('下一轮思考深度'), findsOneWidget);
    await snapshot(t, 'codex-model-status11');
    await tap(t, find.byType(BackButton));
    await state(
      t,
      a,
      level: 'low',
      automatic: true,
      rolledBack: true,
      token: 'one',
    );
    await start(t, 'codex');
    expect(sent.last, {'type': 'setModel', 'model': '', 'effort': 'low'});
    await finish(t);
  });
  testWidgets('Codex 默认思考深度只用原生目录确认过的档位，不用空值假重置', (t) async {
    await start(t, 'codex');
    await state(
      t,
      a,
      automatic: true,
      level: 'high',
      activeEffort: 'high',
      token: 'one',
    );
    await command(t, '/effort default');
    expect(sent, isEmpty);
    expect(find.textContaining('未提供可确认的默认档位'), findsOneWidget);
    await emit(t, {
      'type': 'models',
      'models': [
        {
          'modelID': a,
          'providerID': 'phanthy_launcher',
          'name': '模型甲',
          'defaultEffort': 'low',
          'variants': ['low', 'high'],
        },
      ],
    });
    await command(t, '/effort default');
    expect(sent.single, {'type': 'setModel', 'model': '', 'effort': 'low'});
    await ack(t, 'codex', a, automatic: true, level: 'low');
    await command(t, '/effort');
    await t.pumpAndSettle();
    expect(find.text('恢复默认档 · 低'), findsOneWidget);
    expect(sent.where((e) => e['type'] == 'send'), isEmpty);
    await finish(t);
  });
  testWidgets('CLI 同步失联后可手动复查，旧检查结果不影响当前轮次', (t) async {
    await start(t, 'codex');
    await command(t, '准备任务');
    await cycle(t);
    await t.pump(const Duration(seconds: 7));
    expect(find.textContaining('没有回应进度检查'), findsOneWidget);
    if (preview) {
      // The indeterminate progress indicator keeps scheduling frames.
      await t.pump(const Duration(milliseconds: 240));
      await expectLater(
        find.byKey(const ValueKey('render')),
        matchesGoldenFile('previews/cli-retry11.png'),
      );
    }
    await tap(t, find.byTooltip('刷新进度'), settle: false);
    expect(sent.last, {'type': 'sync', 'seq': 2});
    await emit(t, {'type': 'sync', 'seq': 2, 'phase': 'idle', 'pending': []});
    await t.pumpAndSettle();
    expect(find.textContaining('没有回应进度检查'), findsNothing);
    expect(sent.where((e) => e['type'] == 'send'), hasLength(1));
    await finish(t);
  });

  testWidgets('Codex 的尚未发送选择只在原会话恢复，原生历史深度优先于新会话偏好', (t) async {
    await start(t, 'codex');
    await command(t, '/model ' + b);
    await ack(t, 'codex', b);
    await command(t, '/effort high');
    await ack(t, 'codex', b, level: 'high');
    Future<void> restore(String key, String level) async {
      await command(t, '/resume');
      expect(sent.last, {'type': 'inspect', 'category': 'sessions'});
      await emit(t, {
        'type': 'sessions',
        'sessions': [
          {'key': 'p9', 'title': '历史会话', 'updated': 1797217275},
        ],
      });
      await t.pumpAndSettle();
      await tap(t, find.text('历史会话'));
      await tap(t, find.text('恢复会话').last, settle: false);
      expect(sent.last, {'type': 'resume', 'key': 'p9'});
      await emit(t, {'type': 'resumed', 'history': []});
      await state(t, a, level: level, automatic: true, token: key);
      await t.pump(const Duration(milliseconds: 180));
    }

    await restore('two', 'low');
    expect(sent.last['type'], 'resume');
    await command(t, '/model ' + b);
    expect(sent.last, {'type': 'setModel', 'model': b});
    await ack(t, 'codex', b, token: 'two');
    await command(t, '/model ' + a);
    expect(sent.last, {'type': 'setModel', 'model': a, 'effort': 'low'});
    await ack(t, 'codex', a, level: 'low', token: 'two');
    await restore('three', 'high');
    expect(sent.last['type'], 'resume');
    await restore('two', 'high');
    expect(sent.last, {'type': 'setModel', 'model': a, 'effort': 'low'});
    await ack(t, 'codex', a, level: 'low', token: 'two');
    await restore('one', 'low');
    expect(sent.last, {'type': 'setModel', 'model': b, 'effort': 'high'});
    expect(
      sent.where((e) => e['type'] == 'send' || e['type'] == 'slash'),
      isEmpty,
    );
    await finish(t);
  });
}
