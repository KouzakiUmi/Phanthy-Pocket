import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/message_tile.dart';
import 'pocket_test.dart' show preview, snapshot;
import 'ui014_test.dart' show Fixture, session;

const child = 'ses_source';
const nested = 'ses_detail';
const project = '/root/workspace';

class _SessionFixture extends Fixture {
  final reads = <(String, String)>[];
  final lookups = <(String, String)>[];
  final forks = <(String, String, String)>[];
  String? hint = child;
  bool hasChildren = true;

  @override
  Future<List<Data>> children(String dir, String parent) async {
    lookups.add((dir, parent));
    if (!hasChildren || (parent != session && parent != child)) return [];
    return [
      {
        'id': parent == session ? child : nested,
        'parentID': parent,
        'agent': 'explore',
        'directory': dir,
        'title': parent == session ? '整理移动端目录' : '核对启动流程',
      },
    ];
  }

  @override
  Future<Data> fork(String dir, String id, String message) async {
    forks.add((dir, id, message));
    return {'id': 'ses_branch', 'title': '目录分析分支'};
  }

  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    reads.add((dir, id));
    if (id == 'ses_branch') return [];
    return [
      if (id == session)
        {
          'info': {'id': 'msg_prompt', 'role': 'user'},
          'parts': [
            {'type': 'text', 'text': '帮我看一下项目结构。'},
            {'type': 'text', 'synthetic': true, 'text': 'private'},
          ],
        },
      {
        'info': {'id': 'msg_$id', 'role': 'assistant'},
        'parts': [
          {
            'type': 'text',
            'text': switch (id) {
              session => '正在整理目录，可以查看子代理的执行过程。',
              child => '移动端入口在 `lib/main.dart`，我会继续核对启动流程。',
              _ => '已完成启动流程检查。',
            },
          },
          if (id == session || id == child)
            {
              'id': 'task_$id',
              'type': 'tool',
              'tool': 'task',
              'state': {
                'status': 'completed',
                'title': id == session
                    ? '梳理 Android 和 Flutter 文件'
                    : '核对工作区启动参数',
                'metadata': {
                  if (id == child || hint != null)
                    'sessionId': id == child ? nested : hint,
                },
              },
            },
        ],
      },
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview) {
    setUpAll(() async {
      for (final (name, file) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        await (FontLoader(
          name,
        )..addFont(rootBundle.load('fonts/$file'))).load();
      }
    });
  }
  late _SessionFixture api;
  late List<MethodCall> platform;
  setUp(() {
    api = _SessionFixture();
    platform = [];
    addTearDown(api.bus.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      platform.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
  });
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t, {double width = 390}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = Prefs({
      'tab': '/',
      'prefs': {'theme': 'light'},
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('改进移动端的目录选择体验'));
    expect(api.reads.last, (project, session));
  }

  Future<void> finish(WidgetTester t) async {
    expect(api.creates, 0);
    expect(api.sends, 0);
    expect(api.aborts, 0);
    expect(api.replies, isEmpty);
    expect(platform.where((call) => call.method == 'exit'), isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  }

  String draft(WidgetTester t) =>
      t.widget<TextField>(find.byType(TextField)).controller!.text;
  Future<void> enable(WidgetTester t) async {
    await tap(t, find.byTooltip('审批模式'));
    await tap(t, find.text('开启自动审批'));
    expect(find.text('自动审批'), findsOneWidget);
  }

  testWidgets('任务卡从当前会话逐层进入子代理，返回恢复各级内容和父会话草稿', (t) async {
    await open(t);
    await snapshot(t, 'child-entry');
    await t.enterText(find.byType(TextField), '保留我的草稿');
    await tap(t, find.text('查看子代理'));
    expect(api.lookups, [(project, session)]);
    expect(api.reads.last, (project, child));
    expect(find.text('子代理会话'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byTooltip('审批模式'), findsNothing);
    await snapshot(t, 'child-chat');
    await tap(t, find.text('查看子代理'));
    expect(api.lookups.last, (project, child));
    expect(api.reads.last, (project, nested));
    expect(find.byType(TextField), findsNothing);
    await tap(t, find.byType(BackButton));
    expect(api.reads.last, (project, child));
    await tap(t, find.text('返回上级'));
    expect(api.reads.last, (project, session));
    expect(draft(t), '保留我的草稿');
    await finish(t);
  });

  for (final hint in [null, 'ses_wrong']) {
    testWidgets('缺失或无效的任务映射（$hint）回退到当前会话列表，绝不打开未匹配的 ID', (t) async {
      api.hint = hint;
      await open(t, width: 320);
      await tap(t, find.text('查看子代理'));
      expect(find.text('整理移动端目录'), findsOneWidget);
      expect(api.reads.every((entry) => entry.$2 == session), isTrue);
      if (hint == null) await snapshot(t, 'child-list');
      await tap(t, find.text('整理移动端目录'));
      expect(api.reads.last, (project, child));
      expect(api.reads.any((entry) => entry.$2 == 'ses_wrong'), isFalse);
      await tap(t, find.byType(BackButton));
      expect(api.reads.last, (project, session));
      await finish(t);
    });
  }

  testWidgets('没有子代理时显示空态，不自动创建会话', (t) async {
    api.hasChildren = false;
    await open(t);
    await tap(t, find.text('查看子代理'));
    expect(find.textContaining('还没有可查看的子代理'), findsOneWidget);
    await tap(t, find.byType(BackButton));
    expect(api.reads.every((entry) => entry.$2 == session), isTrue);
    await finish(t);
  });

  testWidgets('切入子代理关闭父级自动审批，子代理只看到自己的待审请求，返回不自动批准', (t) async {
    await open(t);
    await enable(t);
    api.pending.add({
      'id': 'sub-req',
      'permission': 'read',
      'sessionID': child,
    });
    await tap(t, find.text('查看子代理'));
    expect(find.text('需要确认权限'), findsOneWidget);
    api.pending.add({
      'id': 'parent-req',
      'permission': 'write',
      'sessionID': session,
    });
    api.bus.add({
      'type': 'permission.asked',
      'properties': {'sessionID': session},
    });
    await t.pump(const Duration(seconds: 1));
    expect(api.replies, isEmpty);
    await tap(t, find.byType(BackButton));
    expect(find.text('手动审批'), findsOneWidget);
    expect(find.text('需要确认权限'), findsOneWidget);
    await tap(t, find.text('需要确认权限'));
    expect(find.textContaining('write'), findsWidgets);
    expect(find.textContaining('read'), findsNothing);
    await finish(t);
  });

  testWidgets('对话设置是独立页面，切换主题后保留消息和草稿，审批回到手动', (t) async {
    await open(t);
    await enable(t);
    await t.enterText(find.byType(TextField), '待补充内容');
    await tap(t, find.byTooltip('对话设置'));
    expect(find.byType(Settings), findsOneWidget);
    await tap(t, find.text('深色'));
    await tap(t, find.byType(BackButton));
    expect(find.byType(Settings), findsNothing);
    expect(find.text('手动审批'), findsOneWidget);
    expect(draft(t), '待补充内容');
    expect(
      Theme.of(t.element(find.byType(TextField))).brightness,
      Brightness.dark,
    );
    expect(api.reads.last, (project, session));
    await finish(t);
  });

  testWidgets('用户分支确认后仅填入可见文字，不发送，返回保留原草稿', (t) async {
    await open(t);
    await t.enterText(find.byType(TextField), '原有草稿');
    await tap(
      t,
      find.descendant(
        of: find.ancestor(
          of: find.text('帮我看一下项目结构。'),
          matching: find.byType(MessageTile),
        ),
        matching: find.byTooltip('消息操作'),
      ),
    );
    await snapshot(t, 'message-menu');
    await tap(t, find.text('从这里分支'));
    expect(api.forks, isEmpty);
    await tap(t, find.text('创建分支'));
    expect(api.forks, [(project, session, 'msg_prompt')]);
    expect(api.reads.last, (project, 'ses_branch'));
    expect(draft(t), '帮我看一下项目结构。');
    await tap(t, find.byType(BackButton));
    expect(api.reads.last, (project, session));
    expect(draft(t), '原有草稿');
    await finish(t);
  });
}
