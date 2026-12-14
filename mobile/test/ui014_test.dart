import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/model_order.dart';
import 'pocket_test.dart' show Local, snapshot, preview;

const ids = [
  'deepseek-v4.1-flash-1017',
  'glm-5.3',
  'glm-5.3-flash',
  'glm-5.4',
  'kimi-k2.7-code',
  'kimi-k3',
  'kimi-k3.1-pro',
  'Phai-A1',
  'Phana-5.2f',
  'Phana-5.5o',
  'Phana-5.5s',
  'Phano-6.1s',
  'Phano-6.2a',
  'Phano-6.2s',
  'Phano-6a',
  'Phanthy-fast',
  'Phanthy-pro',
  'Phanthy-ultra',
];
const session = 'ses_demo';

class Fixture extends Local {
  final bus = StreamController<Data>.broadcast();
  final List<Data> pending = [];
  final replies = <String>[];
  bool active = false, stopped = false, failReply = false;
  String? sentProvider, sentModel, sentVariant, sentAgent;
  int aborts = 0;
  @override
  Future<List<Data>> agents(String dir) async => [
    {'name': 'plan', 'mode': 'primary'},
  ];
  @override
  Future<List<Data>> models(String dir) async => [
    for (final (i, id) in ids.indexed)
      {
        'modelID': id,
        'name': id,
        if (id == 'Phai-A1') 'variants': <String>['low', 'high', 'max'],
        'providerID': 'phanthy_launcher_compatible',
        'context': i == 5
            ? 524288
            : i % 3 == 0
            ? 262144
            : 131072,
      },
  ];
  @override
  Stream<Data> events(String dir) => bus.stream;
  @override
  Future<List<Data>> permissions(String dir) async => pending.toList();
  @override
  Future<void> reply(String dir, String requestID, String answer) async {
    replies.add('$requestID/$answer');
    if (failReply) throw const PlatformExceptionFixture();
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
    sentProvider = providerID;
    sentModel = modelID;
    sentVariant = variant;
    sentAgent = agent;
    sends++;
  }

  @override
  Future<List<Data>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async => [
    {
      'info': {'id': 'msg1', 'role': 'user'},
      'parts': [
        {'type': 'text', 'text': '看看这个项目的目录结构。'},
      ],
    },
    {
      'info': {
        'id': 'msg2',
        'role': 'assistant',
        if (stopped) 'error': {'name': 'MessageAbortedError'},
      },
      'parts': [
        {'type': 'text', 'text': '项目由移动端界面和本机服务组成。'},
      ],
    },
  ];
  @override
  Future<Data> statuses(String dir) async => {
    if (active) session: {'type': 'busy'},
  };
  @override
  Future<void> abort(String dir, String id) async {
    aborts++;
    active = false;
    stopped = true;
    bus.add({
      'type': 'session.error',
      'properties': {'sessionID': id, 'cancelled': true},
    });
  }
}

class PlatformExceptionFixture implements Exception {
  const PlatformExceptionFixture();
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
        final f = FontLoader(name)..addFont(rootBundle.load('fonts/' + path));
        await f.load();
      }
    });
  late Fixture api;
  late List<MethodCall> calls;
  late Prefs p;
  Future<void> show(
    WidgetTester t, {
    bool dark = false,
    double width = 390,
    bool editing = false,
    bool busy = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    api = Fixture()..active = busy;
    calls = [];
    addTearDown(api.bus.close);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridge, (call) async {
          calls.add(call);
          return null;
        });
    p = Prefs({
      'tab': '/',
      'prefs': {'theme': dark ? 'dark' : 'light'},
    })..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    await t.tap(editing ? find.text('新会话') : find.text('改进移动端的目录选择体验'));
    if (!busy) {
      await t.pumpAndSettle();
    } else {
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<void> enable(WidgetTester t) async {
    await tap(t, find.text('手动审批'));
    expect(find.text('开启自动审批？'), findsOneWidget);
    await tap(t, find.text('开启自动审批'));
    expect(find.text('自动审批'), findsOneWidget);
  }

  test('原始代码转换成产品名及版本，服务器的可读名称优先', () {
    for (final pair in {
      'deepseek-v4.1-flash-1017': 'DeepSeek V4.1 Flash · 1017',
      'kimi-k3.1-pro': 'Kimi K3.1 Pro',
      'Phai-A1': 'Phai A1',
      'Phanthy-fast': 'Phanthy Fast',
      'phano-6.2s': 'Phano 6.2s',
      'glm-5.3-flash': 'GLM 5.3 Flash',
    }.entries) {
      expect(modelLabel({'modelID': pair.key, 'name': pair.key}), pair.value);
    }
    expect(modelLabel({'modelID': 'a/b1', 'name': '外部模型 A'}), '外部模型 A');
  });
  for (final dark in [false, true])
    testWidgets('滚动和搜索不改变自动选项位置，使用易读名称和实际 ID，深色 $dark', (t) async {
      await show(t, dark: dark, width: dark ? 320 : 390, editing: true);
      await tap(t, find.text('自动选择'));
      final pinned = find.byKey(const ValueKey('choice-'));
      final top = t.getRect(pinned);
      expect(find.text('Phai A1'), findsOneWidget);
      expect(find.text('Phai-A1'), findsNothing);
      expect(find.text('Phanthy Fast'), findsOneWidget);
      await snapshot(t, dark ? 'models-dark' : 'models');
      final list = find.byKey(const ValueKey('model-scroll'));
      await t.drag(list, const Offset(0, -440));
      await t.pumpAndSettle();
      expect(t.getRect(pinned), top);
      expect(t.getRect(list).top, greaterThan(top.bottom));
      await snapshot(t, dark ? 'models-dark-scroll' : 'models-scroll');
      await tap(t, find.byTooltip('模型排序'));
      await tap(
        t,
        find.widgetWithText(CheckedPopupMenuItem<ModelOrder>, '上下文从大到小'),
      );
      expect(p.data['modelOrder'], 'context');
      expect(calls.last.arguments['key'], 'modelOrder');
      expect(
        t.getTopLeft(find.text('Kimi K3')).dy,
        lessThan(t.getTopLeft(find.text('GLM 5.4')).dy),
      );
      await tap(t, find.byTooltip('搜索模型'));
      await t.enterText(
        find.byKey(const ValueKey('model-search')),
        'glm-5.3-flash',
      );
      await t.pumpAndSettle();
      expect(find.text('GLM 5.3 Flash'), findsOneWidget);
      await tap(t, find.text('GLM 5.3 Flash'));
      expect(find.text('GLM 5.3 Flash'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'hello');
      await t.tap(find.byTooltip('发送'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(api.sentModel, 'glm-5.3-flash');
      expect(api.sentProvider, 'phanthy_launcher_compatible');
      await tap(t, find.byType(BackButton));
    });
  testWidgets('按当前模型的官方列表选择思考深度，切回自动不保留档位', (t) async {
    await show(t, editing: true);
    await tap(t, find.byKey(const ValueKey('effort')));
    await tap(t, find.text('Phai A1'));
    expect(find.text('跟随模型默认'), findsOneWidget);
    expect(find.text('中'), findsNothing);
    await snapshot(t, 'reasoning');
    await tap(t, find.text('高'));
    expect(find.text('思考 · 高'), findsOneWidget);
    await t.enterText(find.byType(TextField), '示例');
    await t.tap(find.byTooltip('发送'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(api.sentVariant, 'high');
    await tap(t, find.text('Phai A1'));
    await tap(t, find.byKey(const ValueKey('choice-')));
    expect(find.text('思考 · 高'), findsNothing);
    expect(find.text('思考'), findsOneWidget);
    await tap(t, find.byType(BackButton));
  });
  for (final narrow in [false, true]) {
    testWidgets('插话按钮与停止分开，保留已选模型、思考档位和智能体 (窄屏 $narrow)', (t) async {
      await show(t, dark: narrow, width: narrow ? 320 : 390);
      await tap(t, find.byKey(const ValueKey('effort')));
      await tap(t, find.text('Phai A1'));
      await tap(t, find.text('高'));
      await tap(t, find.text('智能体'));
      await tap(t, find.text('plan'));
      api.active = true;
      await t.tap(find.byTooltip('刷新'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField), '先看移动端，暂时别改文件。');
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('停止生成'), findsOneWidget);
      expect(find.text('插话'), findsOneWidget);
      expect(t.takeException(), isNull);
      if (preview) {
        await t.runAsync(() async {
          await Future.delayed(const Duration(milliseconds: 160));
        });
        await t.pump();
        await expectLater(
          find.byKey(const ValueKey('render')),
          matchesGoldenFile(
            narrow ? 'previews/steer-dark.png' : 'previews/steer.png',
          ),
        );
      }
      await t.tap(find.text('插话'));
      await t.pump();
      expect(find.text('插话已提交'), findsOneWidget);
      expect(api.sentModel, 'Phai-A1');
      expect(api.sentProvider, 'phanthy_launcher_compatible');
      expect(api.sentAgent, 'plan');
      expect(api.sentVariant, 'high');
      expect(api.aborts, 0);
      await t.pump(const Duration(seconds: 4));
      expect(find.text('插话已提交'), findsNothing);
      api.active = false;
      await t.tap(find.byTooltip('刷新'));
      await t.pumpAndSettle();
      expect(find.text('插话'), findsNothing);
      expect(find.byTooltip('发送'), findsOneWidget);
      expect(api.sends, 1);
      await tap(t, find.byType(BackButton));
    });
  }
  testWidgets('手动停止时只有中性提示，正常失败仍显示报错', (t) async {
    await show(t, busy: true);
    await t.tap(find.byTooltip('停止生成'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(api.aborts, 1);
    expect(find.text('本次回复已停止。'), findsOneWidget);
    expect(find.textContaining('官方程序报告错误'), findsNothing);
    await snapshot(t, 'stopped');
    api.bus.add({
      'type': 'session.error',
      'properties': {'sessionID': session, 'cancelled': false},
    });
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.textContaining('官方程序报告错误'), findsOneWidget);
    await tap(t, find.byType(BackButton));
  });
  testWidgets('自动审批仅允许当前会话的新请求一次，返回网页后保留草稿并切回手动', (t) async {
    await show(t);
    api.pending.add({'id': 'r0', 'permission': 'read', 'sessionID': session});
    await enable(t);
    api.pending.addAll([
      {'id': 'r1', 'permission': 'edit', 'sessionID': session},
      {'id': 'r2', 'permission': 'read', 'sessionID': 'unrelated'},
    ]);
    await tap(t, find.byTooltip('刷新'));
    await t.pump(const Duration(seconds: 1));
    expect(api.replies, ['r1/once']);
    await tap(t, find.byTooltip('刷新'));
    expect(api.replies, ['r1/once']);
    await t.enterText(find.byType(TextField), '未发送的草稿');
    await tap(t, find.byTooltip('官方网页界面'));
    expect(calls.last.arguments, {
      'action': 'web',
      'directory': '/root/workspace',
      'sessionID': session,
    });
    expect(find.text('未发送的草稿'), findsOneWidget);
    expect(find.text('手动审批'), findsOneWidget);
    expect(api.sends, 0);
    await tap(t, find.byType(BackButton));
  });
  testWidgets('自动审批响应失败停用，重复事件不重放', (t) async {
    await show(t);
    await enable(t);
    api.failReply = true;
    api.pending.add({'id': 'r1', 'permission': 'edit', 'sessionID': session});
    await tap(t, find.byTooltip('刷新'));
    expect(find.text('手动审批'), findsOneWidget);
    await tap(t, find.byTooltip('刷新'));
    expect(api.replies, ['r1/once']);
    await tap(t, find.byType(BackButton));
  });
  testWidgets('工作区手势返回先回工作区标签，再确认返回工作台', (t) async {
    await show(t);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, find.text('设置'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('切换'), findsOneWidget);
    expect(calls, isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('返回工作台？'), findsOneWidget);
    await tap(t, find.text('取消'));
    expect(calls, isEmpty);
  });
}
