import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show Local, preview, snapshot;

class _Api extends Local {
  int reads = 0;
  bool unavailable = false;
  @override
  Future<List<Data>> models(String dir) async {
    reads++;
    if (unavailable) throw Exception('do-not-show-api-error');
    return [
      {
        'name': 'Phai-A1',
        'modelID': 'Phai-A1',
        'providerID': 'phanthy_launcher_compatible',
        'variants': ['low', 'high'],
        'context': 131072,
        'headers': 'do-not-save',
      },
    ];
  }

  @override
  Future<List<Data>> agents(String dir) async {
    reads++;
    return [
      {'name': 'plan', 'mode': 'primary', 'prompt': 'do-not-save'},
      {'name': 'scan', 'mode': 'subagent'},
    ];
  }

  @override
  Future<List<Data>> skills(String dir) async => [
    {'name': 'test-skill', 'description': '检查依赖', 'body': 'do-not-show'},
  ];
  @override
  Future<List<Data>> commands(String dir) async => [
    {'name': 'inspect', 'template': 'do-not-show'},
  ];
  @override
  Future<List<String>> plugins(String dir) async => ['@sample/codeo'];
  @override
  Future<Data> mcp(String dir) async => {
    'docs': {'status': 'connected', 'secret': 'do-not-show'},
    'wiki': {'status': 'needs_auth', 'config': 'do-not-show'},
  };
}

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

  late Prefs p;
  late _Api api;
  late List<MethodCall> calls;
  late List<String> copied;
  setUp(() {
    api = _Api();
    calls = [];
    copied = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied.add(call.arguments['text']);
      return null;
    });
  });
  Future<void> open(
    WidgetTester t, {
    bool offline = false,
    bool narrow = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(narrow ? 320 : 390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    p = Prefs({
      'tab': '/settings',
      'prefs': {
        'theme': narrow ? 'dark' : 'light',
        'size': narrow ? '22' : '16',
      },
    });
    if (!offline) p.engine = api;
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

  testWidgets('工作台可找到 Codeo 设置与排序，未连接时不访问目录', (t) async {
    await open(t, offline: true);
    await tap(t, find.text('Codeo 工作区设置'));
    expect(find.text('尚未进入工作区'), findsOneWidget);
    await tap(t, find.text('模型排序'));
    await tap(t, find.text('上下文从大到小'));
    expect(p.data['modelOrder'], 'context');
    await tap(t, find.text('返回工作台'));
    expect(calls.last.arguments, {'action': 'home'});
    expect(api.reads, 0);
  });

  testWidgets('默认值只保存 ID，同项目校验模型、智能体和档位，支持清除', (t) async {
    await open(t);
    expect(api.reads, 0);
    await tap(t, find.text('Codeo 工作区设置'));
    expect(api.reads, 2);
    await snapshot(t, 'codeo-settings');
    await tap(t, find.text('默认模型'));
    await tap(t, find.text('Phai A1'));
    await tap(t, find.text('思考深度'));
    await tap(t, find.text('高'));
    await tap(t, find.text('默认智能体').first);
    expect(find.text('scan'), findsNothing);
    await tap(t, find.text('plan'));
    expect(calls.every((call) => call.method == 'save'), isTrue);
    expect(p.data['chatDefaults'], isNot(contains('do-not-save')));
    String? key;
    await applyChatDefaults(
      p,
      p.directory,
      (model, agent, effort) =>
          key = [model?['modelID'], agent, effort].join('/'),
    );
    expect(key, 'Phai-A1/plan/high');
    await applyChatDefaults(p, '/other', (_, _, _) => fail('other dir'));
    final shared = Prefs({'shared': true, 'prefs': p.data})..engine = api;
    await applyChatDefaults(
      shared,
      p.directory,
      (_, _, _) => fail('other host type'),
    );
    api.unavailable = true;
    await applyChatDefaults(p, p.directory, (model, agent, effort) {
      expect(model, isNull);
      expect(agent, 'plan');
      expect(effort, isNull);
    });
    await tap(t, find.text('清除此项目的默认值'));
    expect(p.data['chatDefaults'], '{}');
    expect(api.sends, 0);
  });

  testWidgets('搜索直达六种安全目录、MCP 翻译和复制，空结果可恢复', (t) async {
    await open(t);
    await tap(t, find.byTooltip('搜索设置'));
    final query = find.byKey(const ValueKey('settings-query'));
    for (final (search, title, hit) in [
      ('模型', '可用模型', 'Phai A1'),
      ('子代理', '智能体与子代理', 'scan'),
      ('技能', '技能', 'test-skill'),
      ('命令', '命令', '/inspect'),
      ('插件', '插件', '@sample/codeo'),
      ('mcp', 'MCP 服务', '已连接'),
    ]) {
      await t.enterText(query, search);
      await t.pumpAndSettle();
      await tap(t, find.widgetWithText(ListTile, title));
      expect(find.text(hit), findsOneWidget);
      expect(find.textContaining('do-not-show'), findsNothing);
      if (search == 'mcp') {
        final filter = find.byKey(const ValueKey('catalog-query'));
        await snapshot(t, 'mcp-settings');
        await t.enterText(filter, 'empty-query');
        await t.pumpAndSettle();
        expect(find.text('没有匹配的结果。'), findsOneWidget);
        await t.enterText(filter, 'wiki');
        await t.pumpAndSettle();
        expect(find.text('需要登录'), findsOneWidget);
        await tap(t, find.byTooltip('复制名称'));
        expect(copied, ['wiki']);
      }
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
    }
    expect(calls, isEmpty);
  });

  testWidgets('新会话回填默认选项，旧会话及失效档位不套用', (t) async {
    await open(t);
    final stored =
        '{"local:/root/workspace":{"modelID":"Phai-A1","providerID":"phanthy_launcher_compatible","agent":"plan","variant":"high"}}';
    p.data['chatDefaults'] = stored;
    final nav = t.state<NavigatorState>(find.byType(Navigator));
    Future<void> chat(String? id) async {
      nav.push(
        MaterialPageRoute<void>(
          builder: (_) => Chat(p: p, dir: p.directory, title: '设置测试', id: id),
        ),
      );
      await t.pumpAndSettle();
    }

    await chat(null);
    expect(find.text('Phai A1'), findsOneWidget);
    expect(find.text('plan'), findsOneWidget);
    expect(find.text('思考 · 高'), findsOneWidget);
    nav.pop();
    await t.pumpAndSettle();
    final before = api.reads;
    await chat('ses_existing');
    expect(api.reads, before);
    expect(find.text('Phai A1'), findsNothing);
    nav.pop();
    await t.pumpAndSettle();
    p.data['chatDefaults'] = stored
        .replaceFirst('high', 'removed')
        .replaceFirst('plan', 'scan');
    await chat(null);
    expect(find.text('Phai A1'), findsOneWidget);
    expect(find.text('scan'), findsNothing);
    expect(find.text('思考'), findsOneWidget);
    expect(api.sends, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('嵌套设置保留上层页面、外观和偏好，返回不会退出应用', (t) async {
    await open(t, narrow: true);
    final navigator = t.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      MaterialPageRoute<void>(builder: (_) => Settings(p, nested: true)),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('浅色'));
    await t.pumpAndSettle();
    await tap(t, find.text('Codeo 工作区设置'));
    await snapshot(t, 'codeo-settings-large');
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(p.theme, 'light');
    expect(calls.every((call) => call.method == 'save'), isTrue);
    expect(t.takeException(), isNull);
  });
}
