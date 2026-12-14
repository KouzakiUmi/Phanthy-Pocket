import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/message_tile.dart';
import 'pocket_test.dart' show preview, snapshot;
import 'ui014_test.dart' show Fixture;

Data _tool(
  String name,
  String id,
  String title, {
  String status = 'completed',
  Data? input,
  String? output,
  String? error,
  String? child,
}) => {
  'type': 'tool',
  'tool': name,
  'callID': 'call_$id',
  'id': 'pt_$id',
  'state': {
    'title': title,
    'status': status,
    'input': input ?? <String, String>{},
    if (output != null) 'output': output,
    if (error != null) 'error': error,
    if (child != null) 'metadata': {'sessionId': child},
  },
};

List<Data> _batch({bool running = false}) => [
  _tool(
    'glob',
    'a',
    '查找应用入口',
    input: {'pattern': 'lib/**/*.dart'},
    output: 'lib/app.dart',
  ),
  _tool(
    'read',
    'b',
    'lib/main.dart',
    input: {'filePath': 'lib/main.dart'},
    output: 'void main() => runApp(const App());',
  ),
  _tool('read', 'c', 'lib/routes.dart', input: {'filePath': 'lib/routes.dart'}),
  _tool('grep', 'd', '定位会话路由', input: {'pattern': 'ChatRoute'}),
  _tool('edit', 'e', 'lib/routes.dart', input: {'filePath': 'lib/routes.dart'}),
  _tool(
    'bash',
    'f',
    '检查导航测试',
    status: running ? 'running' : 'completed',
    input: {'command': 'flutter test test/routes_test.dart'},
    output: '12 passed\npassword=masked',
  ),
];

class _Trace extends Fixture {
  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async => [
    {
      'info': {'id': 'msg_user', 'role': 'user'},
      'parts': [
        {'type': 'text', 'text': '修复从设置返回后会话草稿丢失的问题。'},
      ],
    },
    {
      'info': {'id': 'msg_assistant', 'role': 'assistant'},
      'parts': [
        ..._batch(),
        _tool('task', 'child', '检查草稿恢复逻辑', child: 'ses_review'),
        {'type': 'text', 'text': '已保留原会话，关闭设置后能继续输入。导航测试全部通过。'},
      ],
    },
  ];
}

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
        )..addFont(rootBundle.load('fonts/$file'))).load();
      }
    });
  final paths = <String>[];
  final copies = <String>[];
  final children = <String?>[];
  setUp(() {
    paths.clear();
    copies.clear();
    children.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copies.add(call.arguments['text']);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  });
  Future<void> tap(WidgetTester t, Finder f) async {
    if (f.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
    }
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> render(
    WidgetTester t,
    List<Data> items, {
    bool dark = false,
    bool large = false,
    bool compact = false,
    String role = 'assistant',
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(large ? 320 : 390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final p = Prefs({
      'prefs': {'size': large ? '22' : '16'},
    });
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('render'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Pocket(p).style(dark ? Brightness.dark : Brightness.light),
          home: Scaffold(
            appBar: AppBar(title: const Text('执行过程')),
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(p.size / 16)),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: MessageTile(
                  message: {
                    'info': {'id': 'msg', 'role': role},
                    'parts': items,
                  },
                  mono: 'Maple',
                  codeSize: 14,
                  showReasoning: true,
                  wrap: true,
                  compact: compact,
                  onOpenChild: children.add,
                  onFile: paths.add,
                  onDraft: (_, _) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  for (final dark in [false, true]) {
    testWidgets('同条回复合并 6 项工具，子代理入口独立，展开对话保留分组位置，深色 $dark', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = dark ? const Size(414, 920) : const Size(390, 844);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      final api = _Trace();
      addTearDown(api.bus.close);
      final p = Prefs({
        'tab': '/',
        'prefs': {'theme': dark ? 'dark' : 'light'},
      })..engine = api;
      await t.pumpWidget(
        RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
      );
      await t.pumpAndSettle();
      await tap(t, find.text('改进移动端的目录选择体验'));
      final summary = find.text('6 次工具调用');
      expect(summary, findsOneWidget);
      expect(find.text('已完成 6'), findsOneWidget);
      expect(find.text('查看子代理'), findsOneWidget);
      expect(find.text('读取文件'), findsNothing);
      expect(find.byTooltip('复制工具输出'), findsNothing);
      if (!dark) await snapshot(t, 'tool-group');
      await tap(t, summary);
      expect(summary.hitTestable(), findsOneWidget);
      expect(find.text('读取文件'), findsNWidgets(2));
      expect(find.textContaining('password=masked'), findsNothing);
      if (dark) await snapshot(t, 'tool-group-dark');
      await tap(t, find.text('运行命令'));
      await tap(t, find.byTooltip('复制工具输出'));
      expect(copies, ['12 passed\npassword=••••']);
      await tap(t, summary);
      expect(find.text('运行命令'), findsNothing);
      expect(find.text('查看子代理'), findsOneWidget);
      expect(api.creates, 0);
      expect(api.sends, 0);
      expect(api.aborts, 0);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('运行、等待和真正的失败不隐藏，停止和已完成分开统计；大字体可点按', (t) async {
    await render(
      t,
      [
        ..._batch(running: true),
        _tool(
          'bash',
          'stopped',
          '中止前一次检查',
          status: 'error',
          error: 'Tool execution aborted',
        ),
        _tool(
          'read',
          'error',
          '检查可选配置',
          status: 'error',
          error: 'secret-tool-error',
        ),
        _tool('grep', 'waiting', '核对依赖清单', status: 'pending'),
        _tool('task', 'agent', '检查应用启动流程', child: 'ses_detail'),
      ],
      dark: true,
      large: true,
      compact: true,
    );
    expect(find.text('9 次工具调用'), findsOneWidget);
    expect(find.text('已完成 5 · 已停止 1'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('等待中'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.text('secret-tool-error'), findsNothing);
    await snapshot(t, 'tool-status');
    await tap(t, find.text('查看子代理'));
    expect(children, ['ses_detail']);
    await tap(t, find.text('检查可选配置'));
    expect(find.textContaining('工具执行失败'), findsOneWidget);
    expect(find.text('secret-tool-error'), findsNothing);
    await tap(t, find.text('9 次工具调用'));
    expect(find.text('已停止'), findsOneWidget);
    await tap(t, find.text('lib/main.dart'));
    await tap(t, find.byTooltip('查看项目文件'));
    expect(paths, ['lib/main.dart']);
    expect(t.takeException(), isNull);
  });

  testWidgets('连续工具遇到正文、子代理或步骤边界时分开，用户消息不合组', (t) async {
    final group = _batch();
    await render(t, [
      ...group.take(2),
      {'type': 'text', 'text': '已找到入口。'},
      ...group.skip(2).take(3),
      _tool('task', 'agent', '检查应用启动流程', child: 'ses_other'),
      group.last,
      {'type': 'step-finish'},
      _tool('read', 'docs', 'README.md'),
      _tool('read', 'files', 'pubspec.yaml'),
    ]);
    expect(find.text('3 次工具调用'), findsOneWidget);
    expect(find.text('查看子代理'), findsOneWidget);
    expect(find.text('读取文件'), findsNWidgets(3));
    expect(find.text('运行命令'), findsOneWidget);
    await render(t, group, role: 'user');
    expect(find.textContaining('次工具调用'), findsNothing);
    expect(find.text('运行命令'), findsOneWidget);
  });

  testWidgets('打开中的工具完成时保留输出，工具组扩展与追加新项不影响同组详情', (t) async {
    await render(t, _batch(running: true));
    await tap(t, find.text('运行命令'));
    expect(find.byTooltip('复制工具输出'), findsOneWidget);
    await render(t, _batch());
    expect(find.byTooltip('复制工具输出'), findsOneWidget);
    await tap(t, find.text('6 次工具调用'));
    await render(t, [..._batch(), _tool('read', 'readme', 'README.md')]);
    expect(find.text('7 次工具调用'), findsOneWidget);
    expect(find.text('README.md'), findsOneWidget);
    expect(find.byTooltip('复制工具输出'), findsOneWidget);
  });

  testWidgets('前两项已经展开时，后续第三项触发分组也保留进行中的输出', (t) async {
    final active = _batch(running: true).last;
    final reads = _batch().take(2).toList();
    await render(t, [reads.first, active]);
    await tap(t, find.text('运行命令'));
    expect(find.byTooltip('复制工具输出'), findsOneWidget);
    await render(t, [reads.first, active, reads.last]);
    expect(find.text('3 次工具调用'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.byTooltip('复制工具输出'), findsOneWidget);
    await tap(t, find.byTooltip('复制工具输出'));
    expect(copies, ['12 passed\npassword=••••']);
  });

  testWidgets('长记录逐页展开，失败项不会被截断或重复，复制工具不触发请求', (t) async {
    await render(t, [
      for (int i = 0; i < 31; i++) _tool('read', '$i', 'lib/page-$i.dart'),
      _tool('bash', 'error', '构建失败', status: 'error', error: 'failure-details'),
    ]);
    final header = find.text('32 次工具调用');
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('读取文件'), findsNothing);
    await tap(t, header);
    expect(find.text('读取文件'), findsNWidgets(12));
    await tap(t, find.text('继续展开 · 还有 19 项'));
    expect(find.text('读取文件'), findsNWidgets(24));
    await tap(t, find.text('继续展开 · 还有 7 项'));
    expect(find.text('读取文件'), findsNWidgets(31));
    expect(find.text('失败'), findsOneWidget);
    await tap(t, header);
    expect(find.text('读取文件'), findsNothing);
    expect(find.text('失败'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
