import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show preview, snapshot;
import 'ui014_test.dart' show Fixture, session;

const provider = 'phanthy_launcher_compatible';
const model = 'Phai-A1';

class _UsageFixture extends Fixture {
  int reads = 0;
  bool failed = false;
  String returnedProvider = provider;
  List<Data> rows = [];
  @override
  Future<List<Data>> models(String dir) async {
    reads++;
    if (failed) throw Exception('private-failure');
    return [
      {
        'modelID': model,
        'providerID': returnedProvider,
        'context': 131072,
        'apiKey': 'private-key',
      },
    ];
  }

  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    onCursor?.call('earlier');
    return rows;
  }
}

Data step(String id, Data? tokens, {String role = 'assistant'}) => {
  'info': {
    'id': id,
    'role': role,
    'modelID': model,
    'providerID': provider,
    'tokens': tokens,
    'cost': 123456.78,
  },
  'parts': [
    {'type': 'text', 'text': '示例'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (name, path) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        final loader = FontLoader(name)
          ..addFont(rootBundle.load('fonts/' + path));
        await loader.load();
      }
    });
  late _UsageFixture api;
  setUp(() {
    api = _UsageFixture();
    addTearDown(api.bus.close);
  });
  Future<void> show(WidgetTester t, {bool narrow = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(narrow ? 320 : 390, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = Prefs({})..engine = api;
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('render'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: Pocket(p).style(narrow ? Brightness.dark : Brightness.light),
          builder: (c, child) => MediaQuery(
            data: MediaQuery.of(
              c,
            ).copyWith(textScaler: TextScaler.linear(narrow ? 22 / 16 : 1)),
            child: child!,
          ),
          home: Chat(p: p, dir: p.directory, id: session, title: '演示会话'),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('会话工具'));
    await t.pumpAndSettle();
    expect(api.reads, 0);
  }

  Future<void> usage(WidgetTester t) async {
    await t.tap(find.text('Token 用量'));
    await t.pumpAndSettle();
    expect(api.sends, 0);
    expect(api.aborts, 0);
    expect(api.creates, 0);
  }

  Future<void> close(WidgetTester t) async {
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.byType(Chat), findsOneWidget);
    await t.pumpWidget(const SizedBox.shrink());
  }

  for (final narrow in [false, true]) {
    testWidgets('已加载消息的用量与模型上下文独立，窄屏 $narrow', (t) async {
      api.rows = [
        step('u', {'input': 999999}, role: 'user'),
        step('a', {'input': 110000, 'output': 430, 'reasoning': 120}),
        step('a', {'input': 110000, 'output': 430, 'reasoning': 120}),
        step('b', {
          'input': 44000,
          'output': 390,
          'reasoning': 180,
          'cache': {'read': 4096, 'write': 32},
        }),
        step('c', null),
      ];
      await show(t, narrow: narrow);
      expect(find.textContaining('44,000'), findsOneWidget);
      await usage(t);
      expect(find.textContaining('131,072'), findsOneWidget);
      expect(find.textContaining('已加载的 2 步'), findsOneWidget);
      expect(find.text('154,000'), findsOneWidget);
      expect(find.text('820'), findsOneWidget);
      expect(find.text('300'), findsOneWidget);
      expect(find.text('缓存读取'), findsNWidgets(2));
      expect(find.text('仅 1 步'), findsNWidgets(2));
      expect(find.textContaining('123456'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      expect(api.reads, 1);
      await snapshot(t, narrow ? 'usage-dark' : 'usage');
      await close(t);
    });
  }
  testWidgets('缺少可靠记录时不加载模型、不估算总量', (t) async {
    api.rows = [
      step('invalid', {'input': -1, 'output': '123'}),
    ];
    await show(t);
    expect(find.text('尚无用量记录'), findsOneWidget);
    await usage(t);
    expect(find.textContaining('没有 Codeo 返回的用量记录'), findsOneWidget);
    expect(api.reads, 0);
    await close(t);
  });
  for (final fail in [true, false]) {
    testWidgets('目录请求失败或提供商不符时不借用其他窗口 $fail', (t) async {
      api.rows = [
        step('x', {'total': 1234}),
      ];
      api.failed = fail;
      api.returnedProvider = 'other';
      await show(t);
      await usage(t);
      expect(find.textContaining('未提供可核对的上下文上限'), findsOneWidget);
      expect(find.text('1,234'), findsWidgets);
      expect(find.textContaining('131,072'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
      await close(t);
    });
  }
}
