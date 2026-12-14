import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:pocket_cli/message_tile.dart';

typedef RowData = Map<String, dynamic>;

Future<void> _show(
  WidgetTester tester,
  List<RowData> parts, {
  bool dark = false,
  bool reasoning = true,
  bool compact = false,
  bool wrap = true,
  bool user = false,
  RowData? error,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 300,
            child: SingleChildScrollView(
              child: MessageTile(
                message: {
                  'info': {
                    'role': user ? 'user' : 'assistant',
                    'id': 'm',
                    'error': ?error,
                  },
                  'parts': parts,
                },
                mono: 'Maple',
                codeSize: 14,
                showReasoning: reasoning,
                wrap: wrap,
                compact: compact,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'user text is selectable, right aligned, and excludes hidden input',
    (tester) async {
      await _show(tester, [
        {'type': 'text', 'text': '短消息'},
        {'type': 'text', 'text': 'hidden', 'synthetic': true},
        {'type': 'text', 'text': 'ignored', 'ignored': true},
      ], user: true);
      expect(find.text('短消息'), findsOneWidget);
      expect(find.byType(SelectionArea), findsOneWidget);
      expect(find.text('hidden'), findsNothing);
      expect(find.text('ignored'), findsNothing);
      expect(
        tester.getCenter(find.text('短消息')).dx,
        greaterThan(tester.getCenter(find.byType(MessageTile)).dx),
      );
    },
  );

  testWidgets(
    'Markdown links support explicit actions and SVG/images never use network widgets',
    (tester) async {
      await _show(tester, [
        {
          'type': 'text',
          'text':
              '**说明** [链接](https://example.invalid/test)\n\n![图](https://example.invalid/a.svg)',
        },
        {
          'type': 'file',
          'filename': '图片.jpg',
          'url': 'https://example.invalid/file',
        },
      ]);
      final markdown = tester.widget<GptMarkdown>(find.byType(GptMarkdown));
      expect(markdown.html, isFalse);
      expect(markdown.autolink, isTrue);
      expect(markdown.onLinkTap, isNotNull);
      expect(markdown.imageBuilder, isNotNull);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_not_supported_outlined), findsOneWidget);
      expect(find.text('图片.jpg'), findsOneWidget);
    },
  );

  testWidgets('code respects font and wrap, copy uses only redacted text', (
    tester,
  ) async {
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _show(
      tester,
      [
        {
          'type': 'text',
          'text': '```bash\nexport OPENAI_API_KEY="secret-test"\necho ok\n```',
        },
      ],
      dark: true,
      wrap: false,
      compact: true,
    );
    final code = tester.widget<Text>(find.textContaining('echo ok'));
    expect(code.style?.fontFamily, 'Maple');
    expect(code.style?.fontSize, 14);
    expect(code.softWrap, isFalse);
    expect(
      (code.data ?? code.textSpan!.toPlainText()).contains('secret-test'),
      isFalse,
    );
    await tester.tap(find.byTooltip('复制代码'));
    await tester.pump();
    expect(copied?.contains('echo ok'), isTrue);
    expect(copied?.contains('secret-test'), isFalse);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('reasoning and tool results mount only when opened', (
    tester,
  ) async {
    final parts = <RowData>[
      {'id': 'r', 'type': 'reasoning', 'text': '说明内容'},
      {
        'id': 't',
        'type': 'tool',
        'tool': 'bash',
        'state': {
          'title': '检查目录',
          'status': 'completed',
          'output': 'done',
          'input': {'command': 'ls', 'apiKey': 'not-visible'},
        },
      },
      {
        'id': 't2',
        'type': 'tool',
        'tool': 'read',
        'state': {'status': 'running'},
      },
    ];
    await _show(tester, parts);
    expect(find.byType(GptMarkdown), findsNothing);
    expect(find.text('done'), findsNothing);
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    await tester.tap(find.text('思考过程'));
    await tester.pumpAndSettle();
    expect(tester.widget<GptMarkdown>(find.byType(GptMarkdown)).data, '说明内容');
    await tester.tap(find.text('检查目录'));
    await tester.pumpAndSettle();
    expect(find.text('done'), findsOneWidget);
    expect(find.text('ls'), findsOneWidget);
    expect(find.textContaining('not-visible'), findsNothing);
    await _show(tester, parts, reasoning: false, compact: true);
    expect(find.text('思考过程'), findsNothing);
    expect(find.byType(GptMarkdown), findsNothing);
  });

  testWidgets('provider errors and sensitive command values stay out of UI', (
    tester,
  ) async {
    await _show(
      tester,
      [
        {
          'type': 'text',
          'text':
              'password=hidden\nAuthorization: Bearer hidden\nPCLO-51111-0123456789abcdef01234567',
        },
        {
          'type': 'tool',
          'tool': 'read',
          'state': {'status': 'error', 'error': 'raw-failure'},
        },
      ],
      error: {
        'name': 'APIError',
        'data': {'statusCode': 429, 'message': 'raw-failure'},
      },
    );
    final content = tester.widget<GptMarkdown>(find.byType(GptMarkdown)).data;
    expect(content.contains('hidden'), isFalse);
    expect(content.contains('PCLO-'), isFalse);
    expect(find.textContaining('额度不足'), findsOneWidget);
    await tester.tap(find.text('读取文件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('工具执行失败'), findsOneWidget);
    expect(find.textContaining('raw-failure'), findsNothing);
  });

  testWidgets('手动停止后的回复和中断工具显示中性状态，展开也不报失败', (tester) async {
    await _show(
      tester,
      [
        {
          'type': 'tool',
          'tool': 'bash',
          'state': {
            'status': 'error',
            'error': 'Tool execution aborted',
            'metadata': {'interrupted': true},
          },
        },
        {
          'type': 'tool',
          'tool': 'read',
          'state': {'status': 'running'},
        },
        {
          'type': 'tool',
          'tool': 'list',
          'state': {'status': 'pending'},
        },
        {
          'type': 'tool',
          'tool': 'write',
          'state': {'status': 'completed'},
        },
      ],
      error: {'name': 'MessageAbortedError'},
      dark: true,
    );
    expect(find.text('本次回复已停止。'), findsOneWidget);
    expect(find.text('已完成 1 · 已停止 3'), findsOneWidget);
    await tester.tap(find.text('4 次工具调用'));
    await tester.pumpAndSettle();
    expect(find.text('已停止'), findsNWidgets(3));
    expect(find.text('已完成'), findsOneWidget);
    expect(find.text('运行中'), findsNothing);
    expect(find.text('等待中'), findsNothing);
    final notice = find.text('本次回复已停止。');
    final colors = Theme.of(tester.element(notice)).colorScheme;
    expect(tester.widget<Text>(notice).style?.color, colors.onSurfaceVariant);
    expect(
      tester.widget<Text>(find.text('已停止').first).style?.color,
      colors.onSurfaceVariant,
    );
    await tester.tap(find.text('运行命令'));
    await tester.pumpAndSettle();
    expect(find.textContaining('工具调用已中断'), findsOneWidget);
    expect(find.textContaining('失败'), findsNothing);
    expect(find.textContaining('Tool execution aborted'), findsNothing);
  });

  testWidgets('单独的工具中断可识别，不会误标同一消息中的其他工具', (tester) async {
    await _show(tester, [
      {
        'type': 'tool',
        'tool': 'read',
        'state': {'status': 'error', 'error': 'Tool execution aborted'},
      },
      {
        'type': 'tool',
        'tool': 'bash',
        'state': {
          'status': 'error',
          'metadata': {'interrupted': true},
        },
      },
      {
        'type': 'tool',
        'tool': 'edit',
        'metadata': {'interrupted': true},
        'state': {'status': 'error'},
      },
      {
        'type': 'tool',
        'tool': 'list',
        'state': {'status': 'running'},
      },
    ]);
    expect(find.text('已停止 3'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    await tester.tap(find.text('4 次工具调用'));
    await tester.pumpAndSettle();
    expect(find.text('已停止'), findsNWidgets(3));
    expect(find.text('本次回复已停止。'), findsNothing);
  });

  testWidgets('已停止的回复仍保留此前的权限拒绝和命令错误', (tester) async {
    await _show(
      tester,
      [
        {
          'type': 'tool',
          'tool': 'read',
          'metadata': {'interrupted': true},
          'state': {'status': 'error', 'error': 'Permission denied'},
        },
        {
          'type': 'tool',
          'tool': 'bash',
          'state': {
            'status': 'error',
            'error': 'Command aborted with exit code 1',
          },
        },
      ],
      error: {'name': 'MessageAbortedError'},
    );
    expect(find.text('本次回复已停止。'), findsOneWidget);
    expect(find.text('失败'), findsNWidgets(2));
    expect(find.text('已停止'), findsNothing);
    await tester.tap(find.text('读取文件'));
    await tester.pumpAndSettle();
    expect(find.textContaining('工具执行失败'), findsOneWidget);
    expect(find.textContaining('Permission denied'), findsNothing);
  });
}
