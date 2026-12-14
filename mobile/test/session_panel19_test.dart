import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/engine.dart' show Engine;
import 'pocket_test.dart' show preview, snapshot;

const dir = '/root/workspace/Phanthy-Pocket';

class _PanelApi extends Fake implements Engine {
  final eventsBus = StreamController<Data>.broadcast();
  final selected = <Data?>[];
  final lookups = <String>[];
  bool broken = false;
  int reads = 0;
  final permissionsList = <Data>[
    {'sessionID': 'a', 'id': 'p1', 'permission': '编辑设置页'},
    {'sessionID': 'a', 'id': 'p1', 'permission': '重复'},
    {'sessionID': 'a', 'id': 'p2', 'permission': '运行界面测试'},
    {'sessionID': 'outside', 'id': 'other', 'permission': '他处请求'},
    {'sessionID': 'unknown', 'id': 'gone', 'permission': '不存在'},
  ];
  final questionsList = <Data>[
    {
      'sessionID': 'child',
      'id': 'q1',
      'questions': [
        {'question': '需要同时核对深色模式吗？'},
      ],
    },
  ];
  @override
  Future<List<Data>> sessions(String path) async {
    reads++;
    return [
      for (final r in [
        ('a', '检查主题切换'),
        ('b', '优化工作区的目录选择'),
        ('c', '整理图标资源'),
        ('d', '运行构建检查'),
        ('e', '整理变更说明'),
      ])
        {'directory': path, 'id': r.$1, 'title': r.$2, 'agent': 'build'},
      {'id': 'outside', 'directory': '/other', 'title': '跨项目会话'},
    ];
  }

  @override
  Future<Data?> session(String path, String id) async {
    lookups.add(id);
    if (id == 'unknown') return null;
    return {
      'id': id,
      'directory': id == 'outside' ? '/other' : path,
      'title': id == 'child' ? '核对界面配色' : '其他项目',
      'parentID': 'a',
    };
  }

  @override
  Future<Data> statuses(String dir) async {
    if (broken) throw Exception('internal');
    return {
      'c': {'type': 'retry'},
      'd': {'type': 'busy'},
    };
  }

  @override
  Future<List<Data>> permissions(String dir) async => permissionsList;
  @override
  Future<List<Data>> questions(String dir) async => questionsList;
  @override
  Stream<Data> events(String dir) => eventsBus.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (family, file) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        final loader = FontLoader(family)
          ..addFont(rootBundle.load('fonts/' + file));
        await loader.load();
      }
    });
  late _PanelApi api;
  late Prefs prefs;
  Future<void> open(
    WidgetTester t, {
    bool tasks = false,
    bool narrow = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(narrow ? 320 : 390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    api = _PanelApi();
    addTearDown(api.eventsBus.close);
    prefs = Prefs({
      'prefs': {
        'dir': dir,
        'size': narrow ? '22' : '16',
        'pinnedSessions': jsonEncode({
          'local:' + dir: ['b'],
          'shared:' + dir: ['d'],
        }),
      },
    })..engine = api;
    prefs.drafts[(dir, 'e')] = const TextEditingValue(text: '不显示草稿原文');
    prefs.drafts[('/other', 'b')] = const TextEditingValue(text: '其他项目草稿');
    if (tasks)
      prefs.recentErrors.addAll({
        (dir, 'b'),
        ('/other', 'a'),
        (dir, 'outside'),
      });
    final view = SessionPanel(
      p: prefs,
      dir: dir,
      tasks: tasks,
      currentId: tasks ? null : 'c',
      onSelect: api.selected.add,
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('render'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Pocket(
            prefs,
          ).style(narrow ? Brightness.dark : Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(prefs.size / 16)),
            child: child!,
          ),
          home: Scaffold(
            appBar: AppBar(
              title: Text(tasks ? '任务中心' : '整理图标资源'),
              leading: tasks ? BackButton(onPressed: () {}) : null,
            ),
            drawer: tasks
                ? null
                : Drawer(width: narrow ? 292 : 362, child: view),
            body: tasks ? view : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    if (!tasks) t.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
    await t.pumpAndSettle();
  }

  testWidgets('按请求计数，跳到已验证的子会话，不回答、审批或打开其他项目', (t) async {
    await open(t, tasks: true);
    expect(find.text('待处理 4'), findsOneWidget);
    expect(find.textContaining('待审批  2'), findsOneWidget);
    expect(find.textContaining('待回答  1'), findsOneWidget);
    expect(find.text('运行异常  1'), findsOneWidget);
    expect(find.textContaining('他处请求'), findsNothing);
    expect(find.text('跨项目会话'), findsNothing);
    expect(find.text('检查主题切换'), findsNWidgets(2));
    expect(find.textContaining('需要同时核对深色模式吗？'), findsOneWidget);
    expect(api.lookups, contains('child'));
    expect(api.lookups, isNot(contains('a')));
    await snapshot(t, 'session-tasks');
    await t.tap(find.text('核对界面配色'));
    expect(api.selected.single, containsPair('id', 'child'));
    expect(api.selected.single, containsPair('parentID', 'a'));
    expect(api.selected.single, containsPair('requestType', 'question'));
    expect(api.selected.single, containsPair('requestID', 'q1'));
    expect(api.selected.single!.containsKey('questions'), isFalse);
    await t.tap(find.text('编辑设置页'));
    expect(api.selected.last, containsPair('requestID', 'p1'));
    expect(api.selected.last, containsPair('requestType', 'permission'));
    await t.tap(find.text('优化工作区的目录选择'));
    expect(api.selected.last!['id'], 'b');
    expect(api.selected.last!.containsKey('requestType'), isFalse);
    expect(prefs.recentErrors.contains((dir, 'b')), isTrue);
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final narrow in [false, true]) {
    testWidgets('抽屉显示项目会话、草稿和置顶，筛选与新建只回传选择 (大字 $narrow)', (t) async {
      await open(t, narrow: narrow);
      expect(find.text('项目会话'), findsOneWidget);
      expect(find.text('整理图标资源'), findsWidgets);
      expect(find.textContaining('等待重试'), findsOneWidget);
      expect(find.textContaining('置顶  1'), findsOneWidget);
      expect(find.textContaining('草稿原文'), findsNothing);
      expect(api.selected, isEmpty);
      await snapshot(t, narrow ? 'session-drawer-large' : 'session-drawer');
      await t.tap(find.byKey(const ValueKey('pick-c')));
      await t.pumpAndSettle();
      expect(api.selected.single!['id'], 'c');
      expect(find.byType(SessionPanel), findsOneWidget);
      await t.enterText(find.byType(TextField), '变更');
      await t.pumpAndSettle();
      expect(find.text('整理变更说明'), findsOneWidget);
      expect(find.textContaining('草稿 · build'), findsOneWidget);
      await t.tap(find.text('整理变更说明'));
      await t.pumpAndSettle();
      expect(api.selected.last!['id'], 'e');
      await t.tap(find.text('新会话'));
      expect(api.selected.last, isNull);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('事件合并刷新，状态读取失败仍可导航，离开后取消监听', (t) async {
    await open(t, tasks: true);
    api.permissionsList.clear();
    api.questionsList.clear();
    api.broken = true;
    for (int i = 0; i < 5; i++) {
      api.eventsBus.add({'type': 'permission.replied'});
    }
    api.eventsBus.add({
      'type': 'session.error',
      'properties': {'sessionID': 'a', 'cancelled': true},
    });
    api.eventsBus.add({
      'type': 'session.error',
      'properties': {'sessionID': 'd'},
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(api.reads, 2);
    expect(find.text('运行异常  2'), findsOneWidget);
    expect(prefs.recentErrors.contains((dir, 'a')), isFalse);
    expect(find.textContaining('部分状态未能读取'), findsOneWidget);
    expect(find.textContaining('internal'), findsNothing);
    await t.tap(find.text('全部'));
    await t.pumpAndSettle();
    expect(find.text('检查主题切换'), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
    expect(api.eventsBus.hasListener, isFalse);
  });
}
