import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/appearance.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/message_tile.dart';
import 'pocket_test.dart' show preview, snapshot;

const _table = '''| 模块 | 修改文件 | 测试数 | 状态 |
|:---|:---|---:|:---|
| 会话 | `lib/chat.dart` | 28 | **通过** |
| 设置 | `lib/settings.dart` | 12 | 通过 |
| 终端 | `lib/terminal_page.dart` | 17 | 通过 |''';
const _sample = '''class SessionDraft {
  final String content;
  final String directory;

  const SessionDraft({
    required this.content,
    required this.directory,
  });

  bool get isEmpty =>
      content.trim().isEmpty;

  SessionDraft copyWith(String next) {
    return SessionDraft(
      content: next,
      directory: directory,
    );
  }
}''';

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
  final copies = <String>[], files = <String>[], drafts = <(String, bool)>[];
  final calls = <MethodCall>[];
  setUp(() {
    copies.clear();
    files.clear();
    drafts.clear();
    calls.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copies.add(call.arguments['text']);
      return null;
    });
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      messenger.setMockMethodCallHandler(bridge, null);
    });
  });
  Future<void> show(
    WidgetTester t,
    String source, {
    bool dark = false,
    bool large = false,
    bool user = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(large ? 320 : 390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('render'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Pocket(
            Prefs({}),
          ).style(dark ? Brightness.dark : Brightness.light),
          home: Scaffold(
            appBar: AppBar(title: const Text('工作区检查结果')),
            body: MediaQuery(
              data: MediaQueryData(
                textScaler: PocketTextScaler(
                  TextScaler.noScaling,
                  large ? 22 : 16,
                ),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: MessageTile(
                  message: {
                    'info': {'id': 'msg', 'role': user ? 'user' : 'assistant'},
                    'parts': [
                      {'id': 'part', 'type': 'text', 'text': source},
                    ],
                  },
                  mono: 'Maple',
                  codeSize: 14,
                  showReasoning: true,
                  wrap: true,
                  compact: false,
                  onFile: files.add,
                  onDraft: (value, quote) => drafts.add((value, quote)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    if (f.hitTestable().evaluate().isEmpty) {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
    }
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> click(WidgetTester t, String label) async {
    final paragraphs = t.renderObjectList<RenderParagraph>(
      find.byWidgetPredicate((w) => w is RichText),
    );
    for (final p in paragraphs) {
      final all = p.text.toPlainText(includeSemanticsLabels: false);
      final index = all.indexOf(label);
      if (index < 0) continue;
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: index, extentOffset: index + label.length),
      );
      await t.tapAt(p.localToGlobal(boxes.first.toRect().center));
      await t.pumpAndSettle();
      return;
    }
    fail('Missing $label');
  }

  testWidgets('长代码只渲染开头，折叠时复制完整，展开后可单独切换折行', (t) async {
    await show(
      t,
      '这里是草稿结构，定义在 `lib/session.dart`。\n\n```dart\n$_sample\n```',
      dark: true,
    );
    expect(find.text('Dart'), findsOneWidget);
    expect(find.text('19 行'), findsOneWidget);
    expect(find.textContaining('copyWith'), findsNothing);
    await snapshot(t, 'rich-code');
    await tap(t, find.byTooltip('复制代码'));
    expect(copies.single.trim(), _sample);
    await tap(t, find.text('展开完整代码'));
    final lines = find.textContaining('copyWith');
    expect(lines, findsOneWidget);
    expect(t.widget<Text>(lines).softWrap, isTrue);
    await tap(t, find.byTooltip('取消自动换行'));
    expect(t.widget<Text>(lines).softWrap, isFalse);
    await tap(t, find.text('收起代码'));
    expect(lines, findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('代码高亮随主题切换，字符、独立字号和选区不变，未知语言回退为纯文字', (t) async {
    const source = 'const result = "hello";';
    final finder = find.textContaining('const result');
    final colors = <Color>[];
    for (final dark in [false, true]) {
      await show(t, '```js\n$source\n```', dark: dark, large: true);
      final block = t.widget<Text>(finder);
      final span = block.textSpan! as TextSpan;
      expect(span.toPlainText().trim(), source);
      final tones = span.children!
          .map((s) => s.style?.color)
          .whereType<Color>()
          .toSet();
      expect(tones.length, greaterThan(1));
      colors.add(tones.first);
      expect(block.textScaler!.scale(block.style!.fontSize!), 14);
      expect(
        find.ancestor(of: finder, matching: find.byType(SelectionArea)),
        findsWidgets,
      );
    }
    expect(colors.first, isNot(colors.last));
    await tap(t, find.byTooltip('复制代码'));
    expect(copies.single.trim(), source);
    await show(t, '```unrecognised\n$source\n```');
    expect(t.widget<Text>(finder).data!.trim(), source);
    await show(t, '```js\n$source');
    expect(t.widget<Text>(finder).data!.trim(), source);
    expect(calls, isEmpty);
  });

  testWidgets('多个代码块独立折行，单行很长也折叠且复制脱敏全文', (t) async {
    final text = '${'A' * 1799}🍉 token=demo-key tail';
    await show(t, '```js\n$text\n```\n\n```py\nprint(42)\n```', large: true);
    expect(find.text('JavaScript'), findsOneWidget);
    expect(find.text('Python'), findsOneWidget);
    expect(find.textContaining('tail'), findsNothing);
    await tap(t, find.byTooltip('取消自动换行').first);
    expect(find.byTooltip('取消自动换行'), findsOneWidget);
    await tap(t, find.byTooltip('复制代码').first);
    expect(copies.single.trim(), '${'A' * 1799}🍉 token=•••• tail');
    expect(t.takeException(), isNull);
  });

  testWidgets('表格可以横滑、保留代码路径点击并复制完整制表符文本', (t) async {
    await show(
      t,
      '已完成三个模块的回归验证。\n\n$_table\n\n以下是入口定义。\n\n```dart\nvoid main() {\n  runApp(const App());\n}\n```',
    );
    expect(find.text('4 列 · 3 行数据'), findsOneWidget);
    await snapshot(t, 'rich-table');
    await click(t, 'lib/chat.dart');
    await tap(t, find.text('查看项目文件'));
    expect(files, ['lib/chat.dart']);
    final horizontal = find.byWidgetPredicate(
      (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
    );
    expect(horizontal, findsOneWidget);
    final scroller = t.widget<SingleChildScrollView>(horizontal).controller!;
    expect(scroller.position.maxScrollExtent, greaterThan(0));
    await t.drag(horizontal, const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(scroller.offset, greaterThan(0));
    await tap(t, find.text('复制表格'));
    expect(copies, [
      '模块\t修改文件\t测试数\t状态\n会话\tlib/chat.dart\t28\t通过\n设置\tlib/settings.dart\t12\t通过\n终端\tlib/terminal_page.dart\t17\t通过',
    ]);
    expect(calls, isEmpty);
  });

  testWidgets('多张表格可分别复制；围栏中的表格不会混入，脱敏且保留正常链接', (t) async {
    const input = '''| 名称 | 结果 |
|---|---|
| [文档](https://example.org/docs) | password=private-value |

```markdown
| 代码 | 示例 |
|---|---|
| X | 8 |
```

| 文本 | 状态 |
|---|---|
| **名称** | 完成 |''';
    await show(t, input, large: true);
    await click(t, '文档');
    expect(find.text('https://example.org/docs'), findsOneWidget);
    await tap(t, find.text('取消'));
    await tap(t, find.text('复制表格 1'));
    await tap(t, find.text('复制表格 2'));
    expect(copies, ['名称\t结果\n文档\tpassword=••••', '文本\t状态\n名称\t完成']);
    expect(calls, isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('行内文件路径可以预览，命令、目录穿越和脚本协议无预览入口', (t) async {
    await show(
      t,
      '`lib/views.dart#L12` 和 `cat lib/views.dart`\n\n`../outside.txt`\n\n[上级](lib/../secret.txt)\n\n[链接](javascript:void)\n\n[含空格](lib/hello%20world.dart)',
      user: true,
    );
    await click(t, 'lib/views.dart#L12');
    await tap(t, find.text('查看项目文件'));
    expect(files, ['lib/views.dart#L12']);
    for (final item in ['cat lib/views.dart', '../outside.txt']) {
      await click(t, item);
      expect(find.text('查看项目文件'), findsNothing);
    }
    for (final item in ['上级', '链接']) {
      await click(t, item);
      expect(find.text('查看项目文件'), findsNothing);
      expect(find.text('在浏览器中打开'), findsNothing);
      await tap(t, find.text('取消'));
    }
    await click(t, '含空格');
    await tap(t, find.text('查看项目文件'));
    expect(files.last, 'lib/hello world.dart');
    expect(calls, isEmpty);
  });

  testWidgets('外层 Markdown 链接目标优先于行内代码的路径', (t) async {
    await show(t, '[`lib/main.dart`](https://docs.example/main)');
    await click(t, 'lib/main.dart');
    expect(find.text('https://docs.example/main'), findsOneWidget);
    expect(find.text('查看项目文件'), findsNothing);
    await tap(t, find.text('取消'));
    expect(files, isEmpty);
    expect(calls, isEmpty);
  });

  testWidgets('长按正文选择部分内容，填入输入框不自动发送', (t) async {
    await show(t, 'choose text here', user: true);
    final text = t.getRect(find.text('choose text here'));
    await t.longPressAt(text.centerLeft + Offset(text.width / 5, 0));
    await t.pumpAndSettle();
    final toolbar = t.widget<AdaptiveTextSelectionToolbar>(
      find.byType(AdaptiveTextSelectionToolbar),
    );
    toolbar.buttonItems!
        .singleWhere((item) => item.label == '填入输入框')
        .onPressed!
        .call();
    await t.pumpAndSettle();
    expect(drafts, [('choose', false)]);
    expect(calls, isEmpty);
  });
}
