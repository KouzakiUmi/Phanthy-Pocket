import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/engine.dart';

class Local extends Fake implements Engine {
  int creates = 0, sends = 0;
  String? working, approval;
  bool fail = false;
  @override
  Future<List<String>> folders(String dir) async => [
    for (final s
        in (dir.endsWith('mobile')
            ? ['android', 'assets', 'lib', 'test']
            : ['desktop', 'docs', 'mobile', 'server']))
      '$dir/$s',
  ];
  @override
  Future<List<Data>> sessions(String dir) async => [
    for (final name in ['改进移动端的目录选择体验', '整理项目依赖与构建脚本', '排查 Android 输入法问题'])
      {'title': name, 'id': 'ses_demo', 'directory': dir},
  ];
  @override
  Future<String> create(String dir) async {
    creates++;
    return 'ses_new';
  }

  @override
  Future<void> send(
    String dir,
    String id,
    String text, {
    String? providerID,
    String? modelID,
    String? agent,
    String? variant,
  }) async {
    working = dir;
    sends++;
    if (fail) throw const EngineException('模拟超时');
  }

  @override
  Future<String> canonical(String dir) async => dir;
  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    if (before != null) {
      onCursor?.call(null);
      return [
        {
          'info': {'id': 'msg_old', 'role': 'user'},
          'parts': [
            {'type': 'text', 'text': '旧的消息'},
          ],
        },
      ];
    }
    onCursor?.call('cursor1');
    return [
      {
        'info': {'id': 'msg_one', 'role': 'user'},
        'parts': [
          {'type': 'text', 'text': '查看当前项目结构'},
        ],
      },
      {
        'info': {'id': 'msg_two', 'role': 'assistant'},
        'parts': [
          {'type': 'text', 'text': '项目的 Flutter 入口在 lib/main.dart。'},
        ],
      },
    ];
  }

  @override
  Future<List<Data>> questions(String dir) async => [];
  @override
  Future<List<Data>> permissions(String dir) async => [
    {'sessionID': 'ses_other', 'permission': '其他会话', 'id': 'perm_other'},
    if (approval == null)
      {
        'sessionID': 'ses_new',
        'permission': '读取文件',
        'patterns': ['./lib/'],
        'id': 'perm_new',
      },
  ];
  @override
  Future<void> reply(String dir, String requestID, String answer) async {
    approval = '$requestID/$answer';
  }

  @override
  Future<Data> statuses(String dir) async => {};
  @override
  Stream<Data> events(String dir) => const Stream.empty();
  @override
  void close() {}
}

const preview = bool.fromEnvironment('PREVIEWS');
Future<void> snapshot(WidgetTester t, String name) async {
  if (!preview) return;
  await t.runAsync(() async {
    await Future.delayed(const Duration(milliseconds: 150));
  });
  await t.pump();
  await t.pumpAndSettle();
  await expectLater(
    find.byKey(const ValueKey('render')),
    matchesGoldenFile('previews/$name.png'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview) {
    setUpAll(() async {
      final icons = FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
      for (final name in ['Noto', 'Maple']) {
        final f = FontLoader(name)
          ..addFont(rootBundle.load('fonts/' + licenses[name]! + '.ttf'));
        await f.load();
      }
    });
  }
  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          return switch (call.method) {
            'status' => ['已登录'],
            'account' => ['账号：demo@example.invalid', '当前套餐：测试', '可用总积分：123'],
            _ => null,
          };
        });
  });
  Future<Prefs> start(
    WidgetTester t,
    String tab, {
    double width = 390,
    bool shared = false,
    String theme = 'light',
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = Prefs({
      'tab': tab,
      'shared': shared,
      'prefs': {'theme': theme},
    });
    if (tab == '/') p.engine = Local();
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    return p;
  }

  testWidgets('工作区先浏览再保存，创建和发送均需用户操作，授权仅限当前会话', (t) async {
    final p = await start(t, '/');
    final local = p.engine! as Local;
    await snapshot(t, 'workspace');
    await t.tap(find.text('切换'));
    await t.pumpAndSettle();
    await t.tap(find.text('mobile').last);
    await t.pumpAndSettle();
    expect(p.directory, '/root/workspace');
    await snapshot(t, 'folders');
    await t.tap(find.text('选择此目录'));
    await t.pumpAndSettle();
    expect(p.directory, '/root/workspace/mobile');
    await t.tap(find.text('新会话'));
    await t.pumpAndSettle();
    expect(local.creates, 0);
    await t.enterText(find.byType(TextField), '查看当前项目结构');
    await t.tap(find.byTooltip('发送'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(local.working, p.directory);
    expect(local.creates, 1);
    expect(local.sends, 1);
    await t.tap(find.text('需要确认权限'));
    await t.pumpAndSettle();
    expect(find.textContaining('其他会话'), findsNothing);
    await t.tap(find.text('仅此一次'));
    await t.pumpAndSettle();
    expect(local.approval, 'perm_new/once');
    await t.tap(find.text('查看更早消息'));
    await t.pumpAndSettle();
    expect(find.text('查看更早消息'), findsNothing);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
  });
  testWidgets('320 宽度下发送超时及返回页面不自动重发', (t) async {
    final p = await start(t, '/', width: 320);
    final e = p.engine! as Local;
    e.fail = true;
    await t.tap(find.text('新会话'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '仅发送一次');
    await t.tap(find.byTooltip('发送'));
    await t.pumpAndSettle();
    expect(find.textContaining('模拟超时'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    expect(e.sends, 1);
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
  });
  testWidgets('账号默认不查积分，点击后遮住身份，再确认退出', (t) async {
    await start(t, '/account');
    expect(calls.map((v) => v.method), ['status']);
    await snapshot(t, 'account');
    await t.tap(find.text('套餐与积分'));
    await t.pumpAndSettle();
    expect(calls.last.method, 'account');
    expect(find.textContaining('example.invalid'), findsNothing);
    await t.tap(find.text('显示账号'));
    await t.pumpAndSettle();
    expect(find.textContaining('example.invalid'), findsOneWidget);
    await t.ensureVisible(find.text('退出登录'));
    await t.tap(find.text('退出登录'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(calls.last.method, 'account');
  });
  for (final name in ['claude', 'codex']) {
    testWidgets('打开 $name 只显示准备页，不自动下载和启动', (t) async {
      final check = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('pocket/pty'), (
            call,
          ) async {
            check.add(call.method);
            return false;
          });
      await start(t, '/' + name);
      expect(check, ['inspect']);
      expect(find.text('确认下载并安装'), findsOneWidget);
      await snapshot(t, name);
    });
  }
  testWidgets('共享环境不查询独立账号', (t) async {
    await start(t, '/account', shared: true);
    expect(calls, isEmpty);
    expect(find.text('由共享环境管理'), findsOneWidget);
  });
  testWidgets('设置切换配色字体和换行，写入偏好', (t) async {
    final p = await start(t, '/settings');
    await snapshot(t, 'settings');
    await t.tap(find.text('深色'));
    await t.pumpAndSettle();
    expect(p.theme, 'dark');
    await snapshot(t, 'dark');
    await t.tap(find.text('界面字体'));
    await t.pumpAndSettle();
    await t.tap(find.text('霞鹜文楷'));
    await t.pumpAndSettle();
    expect(p.ui, 'Wen');
    expect(calls.last.method, 'save');
    await t.ensureVisible(find.text('代码自动换行'));
    await t.pumpAndSettle();
    await t.tap(find.text('代码自动换行'));
    await t.pumpAndSettle();
    expect(p.yes('codeWrap', true), isFalse);
  });
  testWidgets('320 宽度下，深色设置页可滚动至许可', (t) async {
    await start(t, '/settings', width: 320, theme: 'dark');
    await t.scrollUntilVisible(
      find.text('字体许可'),
      280,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('字体许可'));
    await t.pumpAndSettle();
    await t.tap(find.text('字体许可'));
    await t.pumpAndSettle();
    expect(find.text('IPAex Gothic'), findsOneWidget);
  });
  testWidgets('320 宽度设置最大字号，切换账号、工作区和原会话不重复缩放', (t) async {
    final p = await start(t, '/', width: 320);
    Future<void> tab(String label) async {
      await t.tap(
        find
            .descendant(
              of: find.byType(NavigationBar),
              matching: find.text(label),
            )
            .first,
      );
      await t.pumpAndSettle();
    }

    void check(Finder f, Brightness brightness, double base) {
      final ctx = t.element(f.first);
      expect(Theme.of(ctx).brightness, brightness);
      expect(MediaQuery.textScalerOf(ctx).scale(16), base);
    }

    await tab('设置');
    await t.tap(find.text('深色'));
    await t.pumpAndSettle();
    final slider = t.widget<Slider>(find.byKey(const ValueKey('size')));
    slider.onChanged!(22);
    await t.pumpAndSettle();
    expect(p.size, 22);
    expect(calls.last.arguments, {'key': 'size', 'value': '22'});
    check(find.text('界面字体'), Brightness.dark, 22);
    final code = t.widget<Text>(find.textContaining('pcl status'));
    expect(code.textScaler!.scale(code.style!.fontSize!), 14);
    await snapshot(t, 'settings-large');
    await tab('账号');
    check(find.text('本地已登录'), Brightness.dark, 22);
    await snapshot(t, 'account-dark');
    await tab('工作区');
    check(find.text('新会话'), Brightness.dark, 22);
    await snapshot(t, 'workspace-dark');
    await t.tap(find.text('改进移动端的目录选择体验'));
    await t.pumpAndSettle();
    check(find.text('查看当前项目结构'), Brightness.dark, 22);
    final field = find.byType(TextField);
    expect(t.widget<TextField>(field).style!.fontSize, 16);
    check(field, Brightness.dark, 22);
    await snapshot(t, 'chat-large');
    await t.enterText(field, '草稿仍在');
    await p.change('theme', 'light');
    await p.change('size', 14);
    await p.change('ui', 'Wen');
    await t.pumpAndSettle();
    check(field, Brightness.light, 14);
    final ctx = t.element(field);
    expect(Theme.of(ctx).textTheme.bodyLarge?.fontFamily, 'Wen');
    expect(t.widget<TextField>(field).controller!.text, '草稿仍在');
    expect((p.engine! as Local).sends, 0);
    await t.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('跟随系统动态切换，手动主题不被系统覆盖，保留系统字号缩放', (t) async {
    final system = t.platformDispatcher;
    system.platformBrightnessTestValue = Brightness.dark;
    system.textScaleFactorTestValue = 1.2;
    addTearDown(system.clearPlatformBrightnessTestValue);
    addTearDown(system.clearTextScaleFactorTestValue);
    final p = await start(t, '/settings', theme: 'system');
    await p.change('size', 20);
    await p.change('codeSize', 15);
    await t.pumpAndSettle();
    BuildContext ctx() => t.element(find.text('今天想写点什么？'));
    expect(Theme.of(ctx()).brightness, Brightness.dark);
    expect(MediaQuery.textScalerOf(ctx()).scale(16), closeTo(24, 0.01));
    final code = t.widget<Text>(find.textContaining('pcl status'));
    expect(code.textScaler!.scale(code.style!.fontSize!), closeTo(18, 0.01));
    system.platformBrightnessTestValue = Brightness.light;
    await t.pumpAndSettle();
    expect(Theme.of(ctx()).brightness, Brightness.light);
    await t.tap(find.text('深色'));
    await t.pumpAndSettle();
    expect(Theme.of(ctx()).brightness, Brightness.dark);
    system.platformBrightnessTestValue = Brightness.dark;
    await t.pumpAndSettle();
    system.platformBrightnessTestValue = Brightness.light;
    await t.pumpAndSettle();
    expect(Theme.of(ctx()).brightness, Brightness.dark);
    await t.tap(find.text('系统'));
    await t.pumpAndSettle();
    expect(Theme.of(ctx()).brightness, Brightness.light);
  });
}
