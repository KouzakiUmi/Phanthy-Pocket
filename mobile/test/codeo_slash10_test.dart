import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/engine.dart';
import 'pocket_test.dart' show preview, snapshot;
import 'ui014_test.dart' show Fixture;

class _Calls extends Fixture {
  bool broken = false, removed = false;
  int menus = 0;
  Completer<void>? wait;
  final runs = <(String, String, String, String, String?)>[];
  @override
  Future<List<Data>> commands(String dir) async {
    menus++;
    if (broken) throw const EngineException('offline');
    return [
      if (!removed) {'name': 'verify', 'description': '检查当前项目'},
      {'name': 'init', 'description': '创建项目说明'},
      {'name': 'model', 'description': '与应用同名的命令'},
      {'name': 'plugin:test', 'description': '运行检查'},
    ];
  }

  @override
  Future<void> runCommand(
    String dir,
    String id,
    String command,
    String arguments, {
    String? modelID,
    String? providerID,
    String? agent,
    String? variant,
  }) async {
    runs.add((dir, id, command, arguments, modelID));
    if (wait != null) await wait!.future;
    if (broken) throw const EngineException('offline');
  }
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
        )..addFont(rootBundle.load('fonts/' + file))).load();
      }
    });
  late _Calls api;
  late Prefs p;
  Future<void> tap(WidgetTester t, Finder finder, {bool settle = true}) async {
    await t.ensureVisible(finder);
    await t.pump();
    await t.tap(finder);
    await t.pump();
    if (settle) await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    api = _Calls();
    addTearDown(api.bus.close);
    p = Prefs({
      'tab': '/',
      'prefs': {'theme': 'light', 'enter': 'true'},
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('新会话'));
    expect(api.menus, 0);
  }

  Future<void> type(WidgetTester t, String msg) async {
    await t.enterText(find.byType(TextField).first, msg);
    await t.pumpAndSettle();
  }

  testWidgets('Codeo 菜单输入命令只读本机，用户手动发送才创建会话，走独立命令请求', (t) async {
    await open(t);
    await type(t, '／ver');
    expect(api.menus, 1);
    await snapshot(t, 'codeo-command');
    await tap(t, find.byKey(const ValueKey('slash-verify')));
    expect(find.text('/verify '), findsOneWidget);
    expect(api.creates, 0);
    expect(api.runs, isEmpty);
    await type(t, '/verify 当前模块\n只检查代码');
    await tap(t, find.byTooltip('发送'), settle: false);
    await t.pump(const Duration(milliseconds: 800));
    await t.pumpAndSettle();
    expect(api.runs, [(p.directory, 'ses_new', 'verify', '当前模块\n只检查代码', null)]);
    expect(api.sends, 0);
    expect(api.creates, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('已撤销的 Codeo 命令、目录失败和未知命令绝不退回普通消息', (t) async {
    await open(t);
    await type(t, '/verify abc');
    api.removed = true;
    await tap(t, find.byTooltip('发送'));
    expect(find.text('/verify abc'), findsOneWidget);
    api.broken = true;
    await type(t, '/fake');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pumpAndSettle();
    expect(find.text('/fake'), findsOneWidget);
    expect(api.creates, 0);
    expect(api.runs, isEmpty);
    expect(api.sends, 0);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('命令和应用操作分开，/models 与 /agent 不创建会话', (t) async {
    await open(t);
    await type(t, '/models');
    await tap(t, find.byTooltip('发送'));
    expect(find.text('选择模型'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await type(t, '/agent');
    await tap(t, find.byTooltip('发送'));
    expect(find.text('选择智能体'), findsOneWidget);
    expect(api.runs, isEmpty);
    expect(api.sends, 0);
    expect(api.creates, 0);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('长命令等待期间可以停止，命令失败时保留草稿，不自动重试', (t) async {
    await open(t);
    api.wait = Completer<void>();
    await type(t, '/plugin:test all');
    await tap(t, find.byTooltip('发送'), settle: false);
    await t.pump(const Duration(milliseconds: 320));
    expect(find.byTooltip('停止生成'), findsOneWidget);
    expect(api.runs, hasLength(1));
    api.broken = true;
    api.wait!.complete();
    await t.pump(const Duration(milliseconds: 720));
    await t.pump(const Duration(milliseconds: 720));
    await t.pumpAndSettle();
    expect(find.text('/plugin:test all'), findsOneWidget);
    expect(find.textContaining('请先刷新核对命令结果'), findsOneWidget);
    expect(api.runs, hasLength(1));
    expect(api.sends, 0);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('停止后不等待旧命令返回，迟到的结果不能覆盖新任务', (t) async {
    await open(t);
    final old = api.wait = Completer<void>();
    await type(t, '/plugin:test one');
    await tap(t, find.byTooltip('发送'), settle: false);
    await t.pump(const Duration(milliseconds: 400));
    await tap(t, find.byTooltip('停止生成'), settle: false);
    await t.pump(const Duration(milliseconds: 600));
    expect(api.aborts, 1);
    expect(find.byTooltip('停止生成'), findsNothing);
    final current = api.wait = Completer<void>();
    await type(t, '/plugin:test two');
    await tap(t, find.byTooltip('发送'), settle: false);
    await t.pump(const Duration(milliseconds: 300));
    expect(api.runs, hasLength(2));
    old.completeError(const EngineException('late'));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('核对命令结果'), findsNothing);
    expect(find.byTooltip('停止生成'), findsOneWidget);
    current.complete();
    await t.pump(const Duration(milliseconds: 900));
    await t.pumpAndSettle();
    expect(api.sends, 0);
    await t.pumpWidget(const SizedBox());
  });
}
