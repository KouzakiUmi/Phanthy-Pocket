import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/engine.dart' show EngineException;
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show preview, snapshot;
import 'ui014_test.dart' show Fixture, session;

const _root = '/root/workspace';
const _projectFile = 'lib/main.dart';
const _source = """import 'package:flutter/material.dart';

void main() {
  runApp(const Workspace());
}

class Workspace extends StatelessWidget {
  const Workspace({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Text('Phanthy Pocket'),
    );
  }
}""";
const _patch = '''@@ -1,3 +1,4 @@
 void main() {
-  runApp(const Home());
+  // 打开最近的工作区
+  runApp(const Workspace());
 }''';
const _prompt = '请检查移动端工作区的入口。';
const _draft = '先保留这条草稿';
const _current = '改进移动端的目录选择体验';

class _Projects extends Fixture {
  final dirs = <(String, String)>[];
  final reads = <(String, String)>[];
  final chatReads = <(String, String, String?)>[];
  final projects = <String>[];
  final todoReads = <(String, String)>[];
  bool failListing = false, emptyTodos = false, done = false;
  String body = _source;

  @override
  Future<List<Data>> files(String dir, String folder) async {
    dirs.add((dir, folder));
    if (failListing) throw const EngineException('无法读取此目录。');
    return [
      if (folder.isEmpty) ...[
        {'type': 'directory', 'name': 'lib', 'path': 'lib'},
        {'type': 'directory', 'name': 'test', 'path': 'test'},
        {'type': 'file', 'name': 'README.md', 'path': 'README.md'},
        {'type': 'file', 'name': 'pubspec.yaml', 'path': 'pubspec.yaml'},
      ] else if (folder == 'lib') ...[
        for (final name in ['chat.dart', 'main.dart', 'terminal.dart'])
          {'type': 'file', 'name': name, 'path': 'lib/$name'},
      ],
    ];
  }

  @override
  Future<Data> fileContent(String dir, String path) async {
    reads.add((dir, path));
    return {'content': body, 'diff': _patch};
  }

  @override
  Future<String?> currentBranch(String dir) async => 'feature/mobile-ui';
  @override
  Future<List<Data>> changedFiles(String dir) async {
    projects.add(dir);
    return [
      {
        'path': 'test/mobile_test.dart',
        'added': 16,
        'removed': 0,
        'status': 'added',
      },
      {
        'path': 'lib/legacy.dart',
        'added': 0,
        'removed': 24,
        'status': 'deleted',
      },
    ];
  }

  @override
  Future<List<Data>> todos(String dir, String id) async {
    todoReads.add((dir, id));
    if (emptyTodos) return [];
    return [
      {'content': '核对仓库目录和入口文件', 'status': 'completed'},
      {'content': '验证页面导航与返回手势', 'status': done ? 'completed' : 'in_progress'},
      {'content': '检查小屏字体与输入体验', 'status': 'pending'},
      {'content': '整理测试结果', 'status': 'pending'},
    ];
  }

  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    chatReads.add((dir, id, before));
    onCursor?.call(before == null ? 'older' : null);
    return [
      if (before != null)
        {
          'info': {'id': 'msg_old', 'role': 'user'},
          'parts': [
            {'type': 'text', 'text': '之前讨论过 Android 手势导航。'},
          ],
        },
      {
        'info': {
          'id': 'msg_1',
          'role': 'user',
          'summary': {
            'diffs': [
              {
                'file': _projectFile,
                'status': 'modified',
                'additions': 2,
                'deletions': 1,
                'patch': _patch,
              },
              {
                'file': 'lib/routes.dart',
                'status': 'added',
                'additions': 12,
                'deletions': 0,
              },
              {
                'file': 'test/forms_test.dart',
                'status': 'modified',
                'additions': 5,
                'deletions': 2,
              },
            ],
          },
        },
        'parts': [
          {'type': 'text', 'text': _prompt},
          {'type': 'text', 'text': 'internal note', 'synthetic': true},
          {'type': 'text', 'text': 'internal ignored', 'ignored': true},
        ],
      },
      if (before == null)
        {
          'info': {'id': 'hidden', 'role': 'assistant'},
          'parts': [
            {'type': 'text', 'synthetic': true, 'text': 'private'},
          ],
        },
      if (before == null)
        {
          'info': {'id': 'msg_2', 'role': 'assistant'},
          'parts': [
            {'type': 'reasoning', 'text': 'internal private'},
            {'type': 'text', 'text': '移动端入口在 `lib/main.dart`，已完成工作区启动流程核对。'},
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
  late _Projects api;
  final copied = <String>[];
  final platform = <MethodCall>[];
  setUp(() {
    api = _Projects();
    copied.clear();
    platform.clear();
    addTearDown(api.bus.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      platform.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied.add(call.arguments['text']);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(bridge, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });
  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> back(WidgetTester t) => tap(t, find.byType(BackButton));
  Future<void> open(
    WidgetTester t, {
    bool chat = false,
    bool dark = false,
    double width = 390,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = Prefs({
      'tab': '/',
      'prefs': {'theme': dark ? 'dark' : 'light'},
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    if (chat) {
      await tap(t, find.text(_current));
      await t.enterText(find.byType(TextField), _draft);
      await t.pumpAndSettle();
    }
  }

  Future<void> tools(WidgetTester t, String title) async {
    await tap(t, find.byTooltip('会话工具'));
    await tap(t, find.text(title));
  }

  String draft(WidgetTester t) => t
      .widget<EditableText>(
        find.descendant(
          of: find.byType(TextField),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;
  Future<void> finish(WidgetTester t, {String? expectedDraft}) async {
    if (expectedDraft != null) {
      expect(draft(t), expectedDraft);
      expect(api.chatReads.last, (_root, session, null));
    }
    expect(api.creates, 0);
    expect(api.sends, 0);
    expect(api.aborts, 0);
    expect(api.replies, isEmpty);
    expect(
      platform.where(
        (call) => call.method == 'exit' || call.method == 'openLink',
      ),
      isEmpty,
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox.shrink());
  }

  testWidgets('项目文件分层进入、过滤、预览和查看项目差异，返回保留上级筛选', (t) async {
    await open(t);
    await tap(t, find.byTooltip('项目文件'));
    expect(api.dirs, [(_root, '')]);
    await snapshot(t, 'files');
    await tap(t, find.text('lib'));
    expect(api.dirs.last, (_root, 'lib'));
    await t.enterText(find.byType(TextField), 'MAIN');
    await t.pumpAndSettle();
    expect(find.text('terminal.dart'), findsNothing);
    await tap(t, find.text('main.dart'));
    expect(api.reads, [(_root, _projectFile)]);
    expect(find.text('项目文件 · 只读'), findsOneWidget);
    expect(find.text('void main() {', findRichText: true), findsOneWidget);
    await snapshot(t, 'file-preview');
    await tap(t, find.text('查看项目差异'));
    expect(find.text('文件变更 · 补丁'), findsOneWidget);
    expect(find.text('+  runApp(const Workspace());'), findsOneWidget);
    await snapshot(t, 'file-diff');
    await tap(t, find.byTooltip('复制补丁'));
    expect(copied, [_patch]);
    await back(t);
    await tap(t, find.byTooltip('复制文件路径'));
    expect(copied.last, _projectFile);
    await back(t);
    expect(draft(t), 'MAIN');
    expect(find.text('terminal.dart'), findsNothing);
    await back(t);
    expect(find.text('pubspec.yaml'), findsOneWidget);
    await back(t);
    expect(find.text(_current), findsOneWidget);
    await finish(t);
  });

  testWidgets('从对话查看文件时，空文件夹、读取失败重试与复制全文均不丢草稿和脱敏', (t) async {
    api.failListing = true;
    api.body = 'secret=private-value\nprint(42);';
    await open(t, chat: true, width: 320);
    await tools(t, '项目文件');
    expect(find.text('无法读取此目录。'), findsOneWidget);
    api.failListing = false;
    await tap(t, find.text('重试'));
    await tap(t, find.text('test'));
    expect(find.text('目录为空'), findsOneWidget);
    await back(t);
    await tap(t, find.text('README.md'));
    expect(find.textContaining('private-value'), findsNothing);
    await tap(t, find.byTooltip('复制全文'));
    expect(copied, ['secret=••••\nprint(42);']);
    await back(t);
    await back(t);
    await finish(t, expectedDraft: _draft);
  });

  testWidgets('文件变更分隔已加载对话与项目，查看补丁不读取当前版本，已删除项不请求文件', (t) async {
    await open(t, chat: true, dark: true);
    await tools(t, '文件变更');
    expect(find.text('本次对话'), findsOneWidget);
    expect(find.text('整个项目'), findsOneWidget);
    expect(find.text('lib/routes.dart'), findsOneWidget);
    await snapshot(t, 'changes');
    await tap(t, find.text(_projectFile));
    expect(find.text('文件变更 · 补丁'), findsOneWidget);
    expect(api.reads, isEmpty);
    await back(t);
    await tap(t, find.text('整个项目'));
    expect(api.projects, [_root]);
    expect(find.text('lib/legacy.dart'), findsOneWidget);
    await tap(t, find.text('lib/legacy.dart'));
    expect(find.textContaining('该文件已删除'), findsOneWidget);
    expect(api.reads, isEmpty);
    await tap(t, find.text('test/mobile_test.dart'));
    expect(api.reads, [(_root, 'test/mobile_test.dart')]);
    await back(t);
    await back(t);
    await finish(t, expectedDraft: _draft);
  });

  testWidgets('筛选目录后刷新出错再重试，筛选栏与列表保持一致', (t) async {
    await open(t);
    await tap(t, find.byTooltip('项目文件'));
    await t.enterText(find.byType(TextField), 'readme');
    await t.pumpAndSettle();
    expect(find.text('pubspec.yaml'), findsNothing);
    api.failListing = true;
    await tap(t, find.byTooltip('重新读取'));
    expect(find.text('无法读取此目录。'), findsOneWidget);
    api.failListing = false;
    await tap(t, find.text('重试'));
    expect(find.text('README.md'), findsOneWidget);
    if (draft(t).isEmpty) {
      expect(find.text('pubspec.yaml'), findsOneWidget);
    } else {
      expect(draft(t), 'readme');
      expect(find.text('pubspec.yaml'), findsNothing);
    }
    await finish(t);
  });
  testWidgets('工作区项目改动入口不依赖当前会话', (t) async {
    await open(t, width: 320);
    await tap(t, find.byTooltip('项目改动'));
    expect(api.projects, [_root]);
    expect(find.text('feature/mobile-ui'), findsOneWidget);
    expect(find.text('+16'), findsOneWidget);
    expect(find.text('−24'), findsOneWidget);
    await snapshot(t, 'project-changes');
    expect(find.text('test/mobile_test.dart'), findsOneWidget);
    expect(api.chatReads, isEmpty);
    await back(t);
    await finish(t);
  });

  testWidgets('对话搜索排除隐藏字段，更早页去重后引用只填草稿', (t) async {
    await open(t, chat: true);
    await tools(t, '搜索对话');
    final field = find.byType(TextField);
    await t.enterText(field, 'internal');
    await t.pumpAndSettle();
    expect(find.text('没有匹配的消息'), findsOneWidget);
    await t.enterText(field, '移动端');
    await t.pumpAndSettle();
    expect(find.text('匹配 2 条'), findsOneWidget);
    await snapshot(t, 'search');
    await tap(t, find.text('搜索更早消息'));
    expect(api.chatReads.last, (_root, session, 'older'));
    expect(find.text('匹配 2 条'), findsOneWidget);
    expect(find.text('搜索更早消息'), findsNothing);
    await t.enterText(field, 'android');
    await t.pumpAndSettle();
    expect(find.text('匹配 1 条'), findsOneWidget);
    await tap(t, find.byTooltip('引用'));
    await finish(t, expectedDraft: '$_draft\n\n> 之前讨论过 Android 手势导航。\n\n');
  });
  testWidgets('空搜索词不会把无可见文字的消息计入匹配结果', (t) async {
    await open(t, chat: true);
    await tools(t, '搜索对话');
    expect(find.text('匹配 2 条'), findsOneWidget);
    await back(t);
    await finish(t, expectedDraft: _draft);
  });

  testWidgets('待办清单显示进度，事件刷新后能处理空列表并返回原对话', (t) async {
    await open(t, chat: true, width: 320);
    await tap(t, find.text('待办'));
    expect(api.todoReads, [(_root, session)]);
    expect(find.text('已完成 1 / 4'), findsOneWidget);
    expect(find.text('进行中'), findsOneWidget);
    await snapshot(t, 'todos');
    api.done = true;
    api.bus.add({
      'type': 'todo.updated',
      'properties': {'sessionID': session},
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 750));
    await t.pumpAndSettle();
    expect(find.text('已完成 2 / 4'), findsOneWidget);
    expect(api.todoReads.length, 2);
    api.emptyTodos = true;
    await tap(t, find.byTooltip('重新读取'));
    expect(find.text('当前会话还没有待办事项。'), findsOneWidget);
    await back(t);
    await finish(t, expectedDraft: _draft);
  });
}
