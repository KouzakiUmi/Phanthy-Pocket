import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/message_tile.dart';

typedef Data = Map<String, dynamic>;

void main() {
  const bridge = MethodChannel('pocket/frontend');
  final List<String?> children = [];
  final List<String> files = [];
  final List<MethodCall> requests = [];
  final List<(String, bool)> drafts = [];
  final List<String> clipboard = [];
  var forks = 0;

  Future<void> show(
    WidgetTester t, {
    String? text,
    List<Data>? parts,
    bool user = false,
    bool dark = false,
    bool enabled = true,
  }) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      requests.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        clipboard.add(call.arguments['text']);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(bridge, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 760);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: MessageTile(
              message: {
                'info': {'id': 'm', 'role': user ? 'user' : 'assistant'},
                'parts':
                    parts ??
                    [
                      {'id': 'p', 'type': 'text', 'text': text!},
                    ],
              },
              mono: 'Maple',
              codeSize: 14,
              showReasoning: true,
              wrap: true,
              compact: false,
              onOpenChild: enabled ? children.add : null,
              onDraft: enabled
                  ? (text, quote) => drafts.add((text, quote))
                  : null,
              onFile: enabled ? files.add : null,
              onFork: enabled ? () => forks++ : null,
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  // Use a glyph's hitbox, not a builder callback, to exercise selection and
  // the Markdown renderer together on Android.
  Future<void> click(WidgetTester t, String label) async {
    final paragraphs = t.renderObjectList<RenderParagraph>(
      find.byWidgetPredicate((w) => w is RichText),
    );
    for (final p in paragraphs) {
      final text = p.text.toPlainText(includeSemanticsLabels: false);
      final i = text.indexOf(label);
      if (i < 0) continue;
      final boxes = p.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + label.length),
      );
      final local = boxes.first.toRect().center;
      await t.tapAt(p.localToGlobal(local));
      await t.pumpAndSettle();
      return;
    }
    fail('No label $label');
  }

  setUp(() {
    children.clear();
    files.clear();
    clipboard.clear();
    requests.clear();
    drafts.clear();
    forks = 0;
  });

  for (final user in [true, false]) {
    testWidgets('$user 中文裸链接与 Markdown 均可点击，确认后才打开真实地址', (t) async {
      const target = 'https://demo.example:8443/a(b)/b_c?q=42#abc';
      await show(
        t,
        user: user,
        dark: user,
        text: '看这里：$target。再看 [**项目文档**](https://docs.example/v1)。',
      );
      expect(requests, isEmpty);
      await click(t, 'demo.example');
      expect(find.text(target), findsOneWidget);
      expect(requests, isEmpty);
      await tap(t, find.text('复制链接'));
      expect(clipboard, [target]);
      expect(requests, isEmpty);
      await click(t, '项目文档');
      expect(find.text('https://docs.example/v1'), findsOneWidget);
      await tap(t, find.text('在浏览器中打开'));
      expect(requests.single.method, 'openLink');
      expect(requests.single.arguments, {'url': 'https://docs.example/v1'});
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('Markdown 标题本身是 URL 时，以实际目标为准，密钥不会送给浏览器', (t) async {
    await show(
      t,
      text:
          '[https://label.example](https://target.example)\n\n[敏感地址](https://target.example/?token=1234)',
    );
    await click(t, 'label.example');
    expect(find.text('https://target.example'), findsOneWidget);
    await tap(t, find.text('取消'));
    await click(t, '敏感地址');
    expect(find.text('在浏览器中打开'), findsNothing);
    expect(find.textContaining('1234'), findsNothing);
    await tap(t, find.text('取消'));
    expect(requests, isEmpty);
  });

  testWidgets('长按消息可以复制或引用局部文字', (t) async {
    await show(t, user: true, text: 'select word');
    final rect = t.getRect(find.text('select word'));
    await t.longPressAt(rect.centerLeft + Offset(rect.width / 4, 0));
    await t.pumpAndSettle();
    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
    expect(find.text('引用'), findsOneWidget);
    await tap(t, find.text('引用'));
    expect(drafts.single.$1.trim(), isNotEmpty);
    expect(drafts.single.$2, isTrue);
    expect(requests, isEmpty);
  });

  testWidgets('展开文件工具后可以查看项目文件，命令和 URI 不会作为文件路径', (t) async {
    await show(
      t,
      parts: [
        {
          'type': 'tool',
          'tool': 'read',
          'state': {
            'input': {'filePath': 'lib/main.dart'},
          },
        },
        {
          'type': 'tool',
          'tool': 'write',
          'state': {
            'input': {'filePath': 'file:///bad'},
          },
        },
        {
          'type': 'tool',
          'tool': 'bash',
          'state': {
            'input': {'command': 'curl https://example.org'},
          },
        },
      ],
    );
    await tap(t, find.text('读取文件'));
    await tap(t, find.text('写入文件'));
    await tap(t, find.text('运行命令'));
    await tap(t, find.byTooltip('查看项目文件'));
    expect(files, ['lib/main.dart']);
    expect(requests, isEmpty);
  });

  test('消息搜索和写回仅用可见的正文字段，文件预览使用相同脱敏', () {
    expect(
      visibleMessageText({
        'parts': [
          {'type': 'text', 'text': '第一段'},
          {'type': 'text', 'text': 'secret=foo'},
          {'type': 'text', 'text': 'ignored', 'ignored': true},
          {'type': 'text', 'text': 'synthetic', 'synthetic': true},
          {'type': 'reasoning', 'text': 'invisible'},
          {'type': 'tool', 'text': 'invisible'},
          {
            'type': 'text',
            'text': {'anything': true},
          },
        ],
      }),
      '第一段\n\nsecret=••••',
    );
    expect(displaySafe('Authorization: Bearer hidden'), 'Authorization: ••••');
  });

  testWidgets('忽略围栏代码、行内代码和图片地址，取消操作不触发打开', (t) async {
    await show(
      t,
      text:
          '可见 https://example.org，继续\n\n`https://inline.example`\n\n```text\nhttps://block.example\n```\n\n![图片](https://assets.example/test.svg)',
    );
    await click(t, 'example.org');
    await tap(t, find.text('取消'));
    await click(t, 'inline.example');
    expect(find.text('复制链接'), findsNothing);
    await click(t, 'block.example');
    expect(find.text('复制链接'), findsNothing);
    expect(find.byType(Image), findsNothing);
    expect(requests, isEmpty);
  });

  testWidgets('Markdown 项目内链接仅交给文件回调，未知协议没有打开入口', (t) async {
    await show(
      t,
      text:
          '[代码入口](lib/main.dart#L8)  [本地](file:///private/bad)  [脚本](javascript:bad)',
    );
    await click(t, '代码入口');
    await tap(t, find.text('查看项目文件'));
    expect(files, ['lib/main.dart#L8']);
    for (final label in ['本地', '脚本']) {
      await click(t, label);
      expect(find.text('在浏览器中打开'), findsNothing);
      expect(find.text('查看项目文件'), findsNothing);
      await tap(t, find.text('取消'));
    }
    expect(files.length, 1);
    expect(requests, isEmpty);
  });

  testWidgets('复制、引用、草稿与用户分支只取已展示的脱敏正文，不带推理或工具数据', (t) async {
    await show(
      t,
      user: true,
      parts: [
        {'type': 'text', 'text': '第一段 **Markdown**'},
        {'type': 'reasoning', 'text': 'private'},
        {'type': 'text', 'text': 'hidden', 'synthetic': true},
        {'type': 'text', 'text': 'password=secret-value'},
        {'type': 'text', 'text': 'ignored', 'ignored': true},
      ],
    );
    const visible = '第一段 **Markdown**\n\npassword=••••';
    await tap(t, find.byTooltip('复制消息'));
    expect(clipboard, [visible]);
    await tap(t, find.byTooltip('引用'));
    await tap(t, find.byTooltip('消息操作'));
    await tap(t, find.text('填入输入框'));
    expect(drafts, [(visible, true), (visible, false)]);
    await tap(t, find.byTooltip('消息操作'));
    await tap(t, find.text('从这里分支'));
    expect(forks, 1);
    expect(requests, isEmpty);
  });

  testWidgets('助手只支持消息操作，不展示分支。可选择复制完整原文', (t) async {
    await show(t, text: '请看 [文档](https://docs.example/docs)');
    await tap(t, find.byTooltip('消息操作'));
    expect(find.text('从这里分支'), findsNothing);
    await tap(t, find.text('选择文本'));
    expect(find.byType(SelectableText), findsOneWidget);
    await tap(t, find.byTooltip('复制全部'));
    expect(clipboard, ['请看 [文档](https://docs.example/docs)']);
  });

  testWidgets('工具卡片直接打开子代理，兼容大小写和缺失 ID，不把普通工具当作子代理', (t) async {
    await show(
      t,
      parts: [
        for (final metadata in [
          {'sessionId': 'ses_a'},
          {'sessionID': 'ses_b'},
          <String, String>{},
        ])
          {
            'type': 'tool',
            'tool': 'task',
            'state': {
              'status': 'running',
              'metadata': metadata,
              'input': {'description': '检查模块'},
            },
          },
        {
          'type': 'tool',
          'tool': 'bash',
          'state': {
            'status': 'running',
            'metadata': {'sessionID': 'ses_unknown'},
          },
        },
      ],
    );
    expect(find.text('检查模块'), findsNWidgets(3));
    expect(find.text('查看子代理'), findsNWidgets(3));
    for (int i = 0; i < 3; i++) {
      await tap(t, find.text('查看子代理').at(i));
    }
    expect(children, ['ses_a', 'ses_b', null]);
    expect(find.byTooltip('复制消息'), findsNothing);
    expect(requests, isEmpty);
  });

  testWidgets('可以复制完整工具输出，脱敏输入，隐藏无回调的子代理入口', (t) async {
    final long = '${'x' * 8300}\ntail';
    await show(
      t,
      enabled: false,
      parts: [
        {
          'type': 'tool',
          'tool': 'task',
          'state': {'status': 'completed'},
        },
        {
          'type': 'tool',
          'tool': 'bash',
          'state': {
            'title': '检查',
            'status': 'completed',
            'input': {'command': 'echo password=test-secret'},
            'output': long,
          },
        },
      ],
    );
    expect(find.text('查看子代理'), findsNothing);
    await tap(t, find.text('检查'));
    await tap(t, find.byTooltip('复制工具输入'));
    await tap(t, find.byTooltip('复制工具输出'));
    expect(clipboard, ['echo password=••••', long]);
    expect(find.textContaining('tail'), findsNothing);
  });
}
