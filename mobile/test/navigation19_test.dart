import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show snapshot, preview;
import 'ui014_test.dart' show Fixture;

class _Engine extends Fixture {
  final asks = <Data>[];
  @override
  Future<List<Data>> questions(String dir) async => asks;
  @override
  Future<List<Data>> sessions(String dir) async => [
    {'id': 'a', 'title': '检查目录选择器', 'directory': dir, 'agent': 'plan'},
    {'id': 'b', 'title': '整理项目依赖', 'directory': dir, 'agent': 'build'},
  ];
  @override
  Future<Data?> session(String dir, String id) async => id == 'sub'
      ? {'id': id, 'parentID': 'b', 'directory': dir, 'title': '核对依赖清单'}
      : null;
  void event(
    String type, {
    String sid = 'b',
    String? state,
    bool cancelled = false,
    String request = 'req1',
  }) {
    bus.add({
      'type': type,
      'properties': {
        'sessionID': sid,
        'id': request,
        'cancelled': cancelled,
        if (state != null) 'status': {'type': state},
      },
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (key, name) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        await (FontLoader(
          key,
        )..addFont(rootBundle.load('fonts/' + name))).load();
      }
    });
  late Prefs p;
  late _Engine api;
  final calls = <MethodCall>[];
  bool systemAllowed = false;
  Iterable<MethodCall> alerts() => calls.where((m) => m.method == 'taskNotice');
  Future<void> start(
    WidgetTester t, {
    bool enabled = false,
    bool settings = false,
    double width = 390,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    calls.clear();
    systemAllowed = false;
    api = _Engine();
    final mock = t.binding.defaultBinaryMessenger;
    mock.setMockMethodCallHandler(bridge, (c) async {
      calls.add(c);
      if (c.method == 'noticeStatus') return systemAllowed;
      if (c.method == 'taskNotice') return true;
      return null;
    });
    addTearDown(() => mock.setMockMethodCallHandler(bridge, null));
    addTearDown(api.bus.close);
    p = Prefs({
      'tab': settings ? '/settings' : '/',
      'prefs': {
        'dir': '/root/workspace/Pocket',
        'taskNotices': enabled.toString(),
      },
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> lifecycle(WidgetTester t, AppLifecycleState state) async {
    for (final step
        in state == AppLifecycleState.paused
            ? [
                AppLifecycleState.inactive,
                AppLifecycleState.hidden,
                AppLifecycleState.paused,
              ]
            : [
                AppLifecycleState.hidden,
                AppLifecycleState.inactive,
                AppLifecycleState.resumed,
              ]) {
      t.binding.handleAppLifecycleStateChanged(step);
    }
    await t.pump();
  }

  testWidgets('切换区分会话草稿，关闭自动审批，返回只退一层', (t) async {
    await start(t);
    await tap(t, find.text('检查目录选择器'));
    await tap(t, find.byTooltip('审批模式'));
    await tap(t, find.text('开启自动审批'));
    await t.enterText(find.byType(TextField), '草稿 A');
    await tap(t, find.byTooltip('切换会话'));
    await snapshot(t, 'switch-in-chat');
    await tap(t, find.byKey(const ValueKey('pick-b')));
    expect(find.text('手动审批'), findsOneWidget);
    expect(find.text('草稿 A'), findsNothing);
    await t.enterText(find.byType(TextField), '草稿 B');
    await t.dragFrom(const Offset(3, 370), const Offset(315, 0));
    await t.pumpAndSettle();
    expect(find.byType(SessionPanel), findsOneWidget);
    await tap(t, find.byKey(const ValueKey('pick-a')));
    expect(find.text('草稿 A'), findsOneWidget);
    expect(p.drafts[(p.directory, 'b')]?.text, '草稿 B');
    await tap(t, find.byType(BackButton));
    expect(find.byType(Workspace), findsOneWidget);
    expect(api.replies, isEmpty);
    expect(api.sends, 0);
  });
  testWidgets('从任务中心进入指定审批和提问，子会话仅处理请求', (t) async {
    await start(t);
    api.pending.addAll([
      {'id': '1', 'sessionID': 'b', 'permission': '编辑配置'},
      {'id': '2', 'sessionID': 'b', 'permission': '读取项目'},
      {'id': '3', 'sessionID': 'sub', 'permission': '子任务权限'},
    ]);
    api.asks.add({
      'id': '4',
      'sessionID': 'b',
      'questions': [
        {
          'question': '采用哪一种配色？',
          'options': [
            {'label': '深色'},
            {'label': '浅色'},
          ],
        },
      ],
    });
    await tap(t, find.byTooltip('任务中心'));
    await snapshot(t, 'task-center');
    await tap(t, find.byKey(const ValueKey('task-approval-2')));
    await tap(t, find.text('需要确认权限'));
    expect(find.textContaining('读取项目'), findsWidgets);
    expect(find.textContaining('编辑配置'), findsNothing);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, find.byType(BackButton));
    await tap(t, find.byKey(const ValueKey('task-question-4')));
    expect(find.text('有问题等你回答'), findsOneWidget);
    await tap(t, find.byType(BackButton));
    await tap(t, find.byKey(const ValueKey('task-approval-3')));
    expect(find.byType(TextField), findsNothing);
    expect(find.text('需要确认权限'), findsOneWidget);
    expect(api.replies, isEmpty);
    expect(api.sends, 0);
  });
  testWidgets('默认不启用提醒，按需检查系统状态，可独立关闭', (t) async {
    await start(t, settings: true, width: 320);
    await tap(t, find.byTooltip('搜索设置'));
    await t.enterText(find.byKey(const ValueKey('settings-query')), '通知');
    await t.pumpAndSettle();
    expect(calls, isEmpty);
    await tap(t, find.text('后台任务提醒'));
    expect(calls.map((c) => c.method), ['save', 'noticeStatus']);
    expect(find.textContaining('系统通知未开启'), findsOneWidget);
    await tap(t, find.text('系统通知设置'));
    expect(calls.last.method, 'noticeSettings');
    systemAllowed = true;
    await lifecycle(t, AppLifecycleState.paused);
    await lifecycle(t, AppLifecycleState.resumed);
    await t.pumpAndSettle();
    expect(find.text('任务提醒已允许'), findsOneWidget);
    await snapshot(t, 'notification-settings');
    await tap(t, find.text('后台任务提醒'));
    expect(p.yes('taskNotices'), isFalse);
    expect(calls.last.method, 'clearTaskNotices');
  });
  for (final enabled in [true, false]) {
    testWidgets('待处理和结束事件仅在启用后于后台提醒，手动停止无误报 enabled=$enabled', (t) async {
      await start(t, enabled: enabled);
      api.event('permission.asked');
      await t.pumpAndSettle();
      expect(alerts(), isEmpty);
      await lifecycle(t, AppLifecycleState.paused);
      api.event('permission.asked', sid: 'foreign');
      api.event('permission.asked');
      api.event('permission.asked');
      api.event('question.asked', sid: 'sub');
      api.event('session.status', state: 'busy');
      api.event('session.error', cancelled: true);
      api.event('session.idle');
      api.event('session.status', state: 'busy');
      api.event('session.error');
      api.event('session.idle');
      api.event('session.status', state: 'busy');
      api.event('session.status', state: 'idle');
      api.event('session.idle');
      await t.pump();
      await t.pump();
      final parts = alerts().map((c) => c.arguments as Map).toList();
      expect(
        parts.map((item) => item['kind']),
        unorderedEquals(
          enabled ? ['approval', 'question', 'error', 'done'] : [],
        ),
      );
      for (final item in parts) {
        expect(item.keys, unorderedEquals(['kind', 'key']));
        expect(item['key'], matches(r'^t\d+$'));
      }
      expect(p.recentErrors.contains((p.directory, 'b')), enabled);
      await lifecycle(t, AppLifecycleState.resumed);
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('任务中心'));
      if (enabled) {
        expect(find.textContaining('运行异常'), findsWidgets);
        await tap(t, find.byKey(const ValueKey('pick-b')));
        expect(p.recentErrors, isEmpty);
      }
      expect(api.sends, 0);
      expect(api.replies, isEmpty);
    });
  }
  for (final agent in ['claude', 'codex']) {
    testWidgets('$agent 原生事件在后台提醒，不带正文和命令，失败后 idle 不重复通知', (t) async {
      await start(t, enabled: true);
      final messenger = t.binding.defaultBinaryMessenger;
      const pipe = MethodChannel('pocket/pty');
      messenger.setMockMethodCallHandler(pipe, (m) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(pipe, null));
      p = Prefs({
        'tab': '/' + agent,
        'prefs': {'taskNotices': 'true'},
      });
      await t.pumpWidget(Pocket(p));
      await t.pumpAndSettle();
      await t.tap(find.text('开始对话'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 510));
      Future<void> feed(String type) async {
        await messenger.handlePlatformMessage(
          pipe.name,
          pipe.codec.encodeMethodCall(
            MethodCall(
              'data',
              jsonEncode({
                'type': type,
                'id': 'private-request',
                'message': 'private-data',
              }),
            ),
          ),
          null,
        );
        await t.pump();
      }

      await feed('ready');
      await t.enterText(find.byType(TextField), 'test draft');
      await t.pump();
      await t.tap(find.byTooltip('发送'));
      await t.pump();
      await lifecycle(t, AppLifecycleState.paused);
      for (final kind in ['approval', 'approval', 'error', 'idle']) {
        await feed(kind);
      }
      expect(alerts().map((a) => a.arguments['kind']), ['approval', 'error']);
      expect(alerts().toString(), isNot(contains('private')));
      await lifecycle(t, AppLifecycleState.resumed);
      await t.pumpWidget(const SizedBox());
    });
  }
}
