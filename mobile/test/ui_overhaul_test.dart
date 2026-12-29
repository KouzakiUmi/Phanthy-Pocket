import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/theme_palettes.dart';
import 'pocket_test.dart' show Local;

class _OverhaulEngine extends Local {
  @override
  Future<List<Data>> sessions(String dir) async => [
    {'id': 'ses_one', 'title': '重构界面配色系统', 'directory': dir},
    {'id': 'ses_two', 'title': '迁移到 tawcroot', 'directory': dir},
  ];

  @override
  Future<List<Data>> models(String dir) async => [
    {
      'modelID': 'Phai-A1',
      'name': 'Phai A1',
      'providerID': 'phanthy_launcher',
      'context': 128000,
      'variants': ['low', 'high'],
    },
    {
      'modelID': 'deepseek-v4.1-flash',
      'name': 'DeepSeek V4.1 Flash',
      'providerID': 'phanthy_launcher',
      'context': 256000,
    },
    {
      'modelID': 'glm-5.4',
      'name': 'GLM 5.4',
      'providerID': 'phanthy_launcher',
      'context': 128000,
    },
  ];

  @override
  Future<List<Data>> files(String dir, String folder) async => folder.isEmpty
      ? [
          {'name': 'lib', 'path': 'lib', 'type': 'directory'},
          {'name': 'README.md', 'path': 'README.md', 'type': 'file'},
        ]
      : [
          {'name': 'main.dart', 'path': 'lib/main.dart', 'type': 'file'},
        ];

  @override
  Future<Data> fileContent(String dir, String path) async => {
    'content': 'void main() {\n  print("tawcroot ready");\n}\n',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          return null;
        });
  });

  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  test('五套配色浅深两色均保持可读对比度', () {
    for (final palette in PocketPalette.values) {
      for (final brightness in Brightness.values) {
        final t = PocketTokens.of(palette, brightness);
        expect(
          contrast(t.ink, t.surface),
          greaterThanOrEqualTo(7.0),
          reason: '$palette $brightness ink/surface',
        );
        expect(
          contrast(t.onPrimary, t.primary),
          greaterThanOrEqualTo(4.5),
          reason: '$palette $brightness onPrimary/primary',
        );
        expect(
          contrast(t.inkMuted, t.paper),
          greaterThanOrEqualTo(4.5),
          reason: '$palette $brightness inkMuted/paper',
        );
      }
    }
  });

  testWidgets('设置页可切换五套配色、触感反馈与减弱动画', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);

    final p = Prefs({'tab': '/settings', 'prefs': {}});
    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    for (final pal in PocketPalette.values) {
      final chip = find.byKey(ValueKey('palette-${pal.id}'));
      await t.ensureVisible(chip);
      await t.tap(chip);
      await t.pumpAndSettle();
      expect(p.palette, pal.id);
    }
    expect(
      calls.where((c) => c.method == 'save' && c.arguments['key'] == 'palette'),
      isNotEmpty,
    );

    final hapticsSwitch = find.text('触感反馈');
    await t.scrollUntilVisible(
      hapticsSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(hapticsSwitch);
    await t.pumpAndSettle();
    await t.tap(hapticsSwitch);
    await t.pumpAndSettle();
    expect(p.haptics, isFalse);

    final motionSwitch = find.text('减弱动画');
    await t.scrollUntilVisible(
      motionSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(motionSwitch);
    await t.pumpAndSettle();
    await t.tap(motionSwitch);
    await t.pumpAndSettle();
    expect(p.reduceMotion, isTrue);
    expect(
      MediaQuery.of(t.element(find.byType(Scaffold).first)).disableAnimations,
      isTrue,
    );
  });

  testWidgets('宽屏聊天页固定显示会话侧栏，窄屏保留抽屉', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(960, 800);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);

    final p = Prefs({'tab': '/', 'prefs': {}})..engine = _OverhaulEngine();
    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    await t.tap(find.text('重构界面配色系统'));
    await t.pumpAndSettle();
    expect(find.byType(SessionPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('pick-ses_two')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('pick-ses_two')));
    await t.pumpAndSettle();
    expect(find.text('迁移到 tawcroot'), findsWidgets);
  });

  testWidgets('模型选择器支持系列筛选胶囊并标注思考深度', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);

    final p = Prefs({'tab': '/', 'prefs': {}})..engine = _OverhaulEngine();
    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    await t.tap(find.text('新会话'));
    await t.pumpAndSettle();
    await t.tap(find.text('自动选择'));
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('family-all')), findsOneWidget);
    expect(find.byTooltip('支持思考深度调节'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('family-DeepSeek')));
    await t.pumpAndSettle();
    expect(find.text('DeepSeek V4.1 Flash'), findsOneWidget);
    expect(find.text('Phai A1'), findsNothing);
    expect(find.text('GLM 5.4'), findsNothing);
  });

  testWidgets('项目文件浏览器支持面包屑跳转与语法高亮预览', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);

    final p = Prefs({'tab': '/', 'prefs': {}})..engine = _OverhaulEngine();
    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    await t.tap(find.text('项目文件'));
    await t.pumpAndSettle();
    await t.tap(find.text('lib'));
    await t.pumpAndSettle();
    expect(find.text('main.dart'), findsOneWidget);
    await t.tap(find.text('main.dart'));
    await t.pumpAndSettle();
    expect(find.text('DART'), findsOneWidget);
    expect(find.text('已高亮'), findsOneWidget);
  });
}
