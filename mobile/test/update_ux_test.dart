import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/syntax_preview.dart';
import 'package:pocket_cli/theme_palettes.dart';
import 'package:pocket_cli/ui_kit.dart';
import 'pocket_test.dart' show Local;

class _BusyUserEngine extends Local {
  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async => [
    {
      'info': {'id': 'm1', 'role': 'user'},
      'parts': [
        {'type': 'text', 'text': '请分析一下性能'},
      ],
    },
  ];

  @override
  Future<Data> statuses(String dir) async => {
    'ses_demo': {'type': 'busy'},
  };

  @override
  Future<List<Data>> permissions(String dir) async => [];
}

Future<void> _pushUpdateState(
  WidgetTester t,
  Map<String, Object?> payload,
) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        bridge.name,
        bridge.codec.encodeMethodCall(MethodCall('updateState', payload)),
        (_) {},
      );
  await t.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('在线更新完整流程：不自动请求、检查、下载进度、校验就绪、权限提示与签名不匹配', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);

    final calls = <MethodCall>[];
    String installResult = 'permissionRequired';
    final availableSnap = <String, Object?>{
      'state': 'available',
      'currentVersion': '0.1.13',
      'currentCode': 14,
      'version': '0.1.14',
      'tag': 'v0.1.14',
      'apkName': 'Phanthy-Pocket-0.1.14-arm64.apk',
      'apkSize': 26214400,
      'downloadedBytes': 0,
      'totalBytes': 26214400,
      'sha256': '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      'notes': '### 更新内容\n- 新增在线更新\n- 打磨搜索与对话体验',
      'releaseUrl':
          'https://github.com/KouzakiUmi/Phanthy-Pocket/releases/tag/v0.1.14',
      'hasUpdate': true,
    };

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          return switch (call.method) {
            'checkUpdate' => availableSnap,
            'downloadUpdate' => {
              ...availableSnap,
              'state': 'downloading',
              'downloadedBytes': 13107200,
            },
            'installUpdate' => {
              'status': installResult,
              'snapshot': {
                ...availableSnap,
                'state': 'ready',
                'downloadedBytes': 26214400,
              },
            },
            _ => null,
          };
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridge, null),
    );

    final p = Prefs({
      'version': '0.1.13',
      'tab': '/settings',
      'prefs': {},
    });
    addTearDown(p.dispose);

    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    // Mounting Settings must never call checkUpdate automatically.
    expect(calls.where((c) => c.method == 'checkUpdate'), isEmpty);

    final tile = find.byKey(const ValueKey('check-update-tile'));
    await t.scrollUntilVisible(
      tile,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await t.ensureVisible(tile);
    await t.pumpAndSettle();
    await t.tap(tile);
    await t.pumpAndSettle();

    expect(calls.where((c) => c.method == 'checkUpdate').length, 1);
    expect(find.text('新版本 v0.1.14'), findsOneWidget);
    expect(find.text('25.0 MB'), findsOneWidget);
    expect(find.text('SHA-256 0123456789ab'), findsOneWidget);
    expect(find.textContaining('新增在线更新'), findsOneWidget);

    await t.tap(find.text('下载更新'));
    await t.pumpAndSettle();
    expect(calls.where((c) => c.method == 'downloadUpdate').length, 1);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('12.5 MB / 25.0 MB'), findsOneWidget);

    await _pushUpdateState(t, {
      ...availableSnap,
      'state': 'ready',
      'downloadedBytes': 26214400,
    });
    await t.pumpAndSettle();
    expect(find.text('SHA-256 与安装包签名校验通过'), findsOneWidget);

    await t.tap(find.text('立即安装'));
    await t.pumpAndSettle();
    expect(calls.where((c) => c.method == 'installUpdate').length, 1);
    expect(find.textContaining('允许安装未知应用'), findsOneWidget);

    await _pushUpdateState(t, {
      ...availableSnap,
      'state': 'signatureMismatch',
      'installedCert': 'aaaa1111bbbb2222',
      'apkCert': 'cccc3333dddd4444',
    });
    await t.pumpAndSettle();
    expect(find.text('签名证书不一致，无法直接覆盖升级'), findsOneWidget);
    expect(find.textContaining('aaaa1111bbbb2222'), findsOneWidget);
    expect(find.textContaining('cccc3333dddd4444'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('有可操作更新时底部导航设置图标显示角标', (t) async {
    final p = Prefs({
      'version': '0.1.13',
      'tab': '/',
      'prefs': {},
      'update': {
        'state': 'available',
        'currentVersion': '0.1.13',
        'tag': 'v0.1.14',
        'version': '0.1.14',
        'hasUpdate': true,
      },
    })..engine = Local();
    addTearDown(p.dispose);

    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    final navBadges = find.descendant(
      of: find.byType(NavigationBar),
      matching: find.byType(Badge),
    );
    expect(navBadges, findsOneWidget);
    expect(t.widget<Badge>(navBadges).isLabelVisible, isTrue);
  });

  testWidgets('SyntaxPreview 支持文件内搜索并前后跳转匹配行', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: buildPocketTheme(
          PocketPalette.jade,
          Brightness.light,
          'Noto',
          (_, _) => SystemUiOverlayStyle.dark,
        ),
        home: const Scaffold(
          body: SyntaxPreview(
            content: 'void main() {\n  final alpha = 1;\n  final beta = alpha;\n}',
            path: 'lib/main.dart',
            mono: 'Maple',
            fontSize: 13,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('preview-search')), findsNothing);
    await t.tap(find.byTooltip('文件内搜索'));
    await t.pumpAndSettle();

    expect(find.byKey(const ValueKey('preview-search')), findsOneWidget);
    await t.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('preview-search')),
        matching: find.byType(TextField),
      ),
      'alpha',
    );
    await t.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);

    await t.tap(find.byTooltip('下一处'));
    await t.pumpAndSettle();
    expect(find.text('2/2'), findsOneWidget);

    await t.tap(find.byTooltip('上一处'));
    await t.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);

    await t.tap(find.byTooltip('关闭查找'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('preview-search')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('对话等待助手首条回复时显示安静的思考中状态卡片', (t) async {
    final p = Prefs({
      'version': '0.1.13',
      'tab': '/',
      'prefs': {},
    })..engine = _BusyUserEngine();
    addTearDown(p.dispose);

    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();
    await t.tap(find.text('改进移动端的目录选择体验'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));

    expect(find.text('正在思考…'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('账号页展示 StatusDot 与 tawcroot 标签且不额外发起查询', (t) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          return call.method == 'status' ? ['已登录'] : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridge, null),
    );

    final p = Prefs({'version': '0.1.13', 'tab': '/account', 'prefs': {}});
    addTearDown(p.dispose);

    await t.pumpWidget(Pocket(p));
    await t.pumpAndSettle();

    expect(calls.map((c) => c.method).toList(), ['status']);
    expect(find.byType(StatusDot), findsOneWidget);
    expect(find.text('独立环境 · tawcroot'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
