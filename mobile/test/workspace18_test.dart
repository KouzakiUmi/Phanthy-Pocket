import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'ui014_test.dart' show Fixture;
import 'pocket_test.dart' show preview, snapshot;

class _Demo extends Fixture {
  bool unavailable = false, work = true;
  int checks = 0;
  List<Data> asks = [];
  @override
  Future<List<Data>> sessions(String dir) async {
    final now = DateTime.now();
    return [
      for (final item in [
        ('a', '调整项目首页的会话列表', 'build', 1),
        ('b', '检查登录和授权流程', 'plan', 2),
        ('c', '整理工作区模块依赖', 'build', 3),
        ('d', '验证目录选择器', 'plan', 4),
        ('e', '适配深色主题', 'build', 96),
      ])
        {
          'id': item.$1,
          'title': item.$2,
          'agent': item.$3,
          'directory': dir,
          'time': {
            'updated': now
                .subtract(Duration(hours: item.$4))
                .millisecondsSinceEpoch,
          },
        },
    ];
  }

  @override
  Future<Data> statuses(String dir) async {
    checks++;
    if (unavailable) throw Exception('mock');
    return {
      if (work) ...{
        'd': {'type': 'busy'},
        'c': {'type': 'busy'},
        'b': {'type': 'retry', 'attempt': 2},
      },
      'other': {'type': 'busy'},
    };
  }

  @override
  Future<List<Data>> questions(String dir) async => asks;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (key, file) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        final loader = FontLoader(key)
          ..addFont(rootBundle.load('fonts/' + file));
        await loader.load();
      }
    });
  late Prefs prefs;
  late _Demo api;
  final saves = <MethodCall>[];
  Future<void> start(
    WidgetTester t, {
    bool narrow = false,
    bool idle = false,
    bool shared = false,
  }) async {
    saves.clear();
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (c) async {
      saves.add(c);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    t.view.physicalSize = Size(narrow ? 320 : 390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    api = _Demo()..work = !idle;
    addTearDown(api.bus.close);
    if (!idle) {
      api.asks.add({'sessionID': 'd', 'id': 'one'});
      api.pending.addAll([
        {'sessionID': 'c', 'permission': 'edit', 'id': 'two'},
        {'sessionID': 'other', 'permission': 'edit', 'id': 'x'},
      ]);
    }
    prefs = Prefs({
      'tab': '/',
      'shared': shared,
      'prefs': {
        'dir': '/root/workspace/Phanthy-Pocket',
        'theme': narrow ? 'dark' : 'light',
        'size': narrow ? '22' : '16',
        'pinnedSessions': jsonEncode({
          'local:/root/workspace/Phanthy-Pocket': ['a'],
        }),
      },
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(prefs)),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.pumpAndSettle();
    await t.tap(target);
    await t.pumpAndSettle();
  }

  String input(WidgetTester t) =>
      t.widget<TextField>(find.byType(TextField)).controller!.text;
  for (final narrow in [false, true]) {
    testWidgets('首屏优先审批和问题，状态不跨项目，事件刷新后分组与搜索仍一致 (窄屏 $narrow)', (t) async {
      await start(t, narrow: narrow);
      expect(find.text('待处理 2'), findsOneWidget);
      expect(find.text('运行 1'), findsOneWidget);
      expect(
        t.getTopLeft(find.text('整理工作区模块依赖')).dy,
        lessThan(t.getTopLeft(find.text('调整项目首页的会话列表')).dy),
      );
      if (narrow) {
        final status = t.widget<Text>(find.textContaining('待审批'));
        expect(status.data, matches(r'^待审批 · (\d{2}:\d{2}|\d+月\d+日)$'));
      }
      await snapshot(t, narrow ? 'sessions-compact' : 'sessions');
      await tap(t, find.text('待处理 2'));
      expect(find.text('调整项目首页的会话列表'), findsNothing);
      expect(find.textContaining('待回答'), findsOneWidget);
      expect(find.textContaining('待审批'), findsOneWidget);
      api.pending.clear();
      api.asks.clear();
      api.work = false;
      api.bus.add({
        'type': 'permission.replied',
        'properties': {'sessionID': 'c'},
      });
      await t.pump();
      await t.pump(const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(find.text('显示全部'), findsOneWidget);
      await tap(t, find.text('显示全部'));
      await tap(t, find.byTooltip('搜索会话'));
      await t.enterText(find.byType(TextField), 'Plan');
      await t.pumpAndSettle();
      expect(find.text('验证目录选择器'), findsOneWidget);
      expect(find.text('适配深色主题'), findsNothing);
      expect(api.replies, isEmpty);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('置顶按项目保存，切模式隔离，状态不可用仍能看会话', (t) async {
    await start(t, idle: true, shared: true);
    expect(find.text('置顶'), findsNothing);
    await t.longPress(find.text('检查登录和授权流程'));
    await t.pumpAndSettle();
    await tap(t, find.text('置顶会话'));
    final pins = jsonDecode(prefs.data['pinnedSessions']!);
    expect(pins['shared:/root/workspace'], ['b']);
    expect(pins['local:/root/workspace/Phanthy-Pocket'], ['a']);
    expect(saves.single.arguments['key'], 'pinnedSessions');
    expect(find.text('置顶'), findsOneWidget);
    api.unavailable = true;
    await tap(t, find.byTooltip('刷新会话'));
    expect(find.text('任务状态暂不可用'), findsOneWidget);
    expect(find.text('检查登录和授权流程'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('从列表进入等待重试会话，状态条使用真实次数而不是回复中', (t) async {
    await start(t);
    await t.tap(find.text('检查登录和授权流程'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 550));
    expect(find.text('等待第 2 次重试'), findsOneWidget);
    expect(find.text('正在回复'), findsNothing);
    expect(find.byTooltip('停止生成'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('按会话保留草稿与选区，不写偏好，手动发送后清除，隐藏列表不再订阅状态', (t) async {
    await start(t, idle: true);
    await tap(t, find.text('调整项目首页的会话列表'));
    const raw = '先不要改文件，分析依赖';
    await t.enterText(find.byType(TextField), raw);
    t.widget<TextField>(find.byType(TextField)).controller!.selection =
        const TextSelection.collapsed(offset: 4);
    await tap(t, find.byType(BackButton));
    expect(find.text('草稿 1'), findsOneWidget);
    await tap(t, find.text('检查登录和授权流程'));
    expect(input(t), '');
    await tap(t, find.byType(BackButton));
    await tap(t, find.text('调整项目首页的会话列表'));
    expect(input(t), raw);
    expect(
      t
          .widget<TextField>(find.byType(TextField))
          .controller!
          .selection
          .baseOffset,
      4,
    );
    expect(saves, isEmpty);
    expect(api.sends, 0);
    await tap(t, find.byTooltip('发送'));
    await tap(t, find.byType(BackButton));
    expect(find.text('草稿 1'), findsNothing);
    expect(api.sends, 1);
    await tap(t, find.text('设置'));
    final reads = api.checks;
    api.bus.add({
      'type': 'permission.asked',
      'properties': {'sessionID': 'b'},
    });
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(api.checks, reads);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('起始建议和全屏草稿不会提交，新会话草稿可以恢复和清除', (t) async {
    await start(t, idle: true);
    await tap(t, find.text('新会话'));
    await snapshot(t, 'new-chat');
    await tap(t, find.text('梳理项目'));
    expect(input(t), contains('目录结构'));
    await tap(t, find.byTooltip('展开输入框'));
    expect(
      t.widget<TextField>(find.byType(TextField)).textInputAction,
      TextInputAction.newline,
    );
    const long = '整理本次改动\n\n1. 标出界面入口和对应文件\n2. 检查深色主题下的按钮对比度\n3. 列出还需要真机确认的功能';
    await t.enterText(find.byType(TextField), long);
    await t.pumpAndSettle();
    await snapshot(t, 'draft');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(input(t), long);
    await tap(t, find.byType(BackButton));
    await tap(t, find.text('继续编辑新会话草稿'));
    expect(input(t), long);
    await tap(t, find.byType(BackButton));
    await tap(t, find.byTooltip('清除新草稿'));
    await tap(t, find.text('清除'));
    expect(prefs.drafts, isEmpty);
    expect(saves, isEmpty);
    expect(api.creates, 0);
    expect(api.sends, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });
}
