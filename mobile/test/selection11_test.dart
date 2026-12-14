import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'pocket_test.dart' show snapshot, preview;
import 'ui014_test.dart' show Fixture;

const dir = '/root/workspace/中文',
    first = 'ses_local_01',
    other = 'ses_other_01',
    pid = 'phanthy_launcher_openai';
const one = 'Phano-test', two = 'Phano-2';

class _Choices extends Fixture {
  int reads = 0;
  bool removed = false, offlineControls = false;
  @override
  Future<List<Data>> permissions(String dir) async {
    if (offlineControls) throw const FormatException();
    return super.permissions(dir);
  }

  String lastID = 'msg_01', body = '已查看输入框。切回应用时，会先核对本轮的任务状态。';
  Completer<List<Data>>? blocked;
  @override
  Future<List<Data>> models(String dir) async => [
    for (final id in [one, if (!removed) two])
      {
        'name': id == one ? '测试模型甲' : '测试模型乙',
        'modelID': id,
        'providerID': pid,
        'variants': ['low', 'high'],
        'private': 'provider-secret',
      },
  ];
  @override
  Future<List<Data>> agents(String dir) async => [
    {'name': 'build', 'mode': 'primary'},
    {'name': 'plan', 'mode': 'primary'},
  ];
  @override
  Future<List<Data>> messages(
    String directory,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    reads++;
    if (blocked != null) {
      final waiting = blocked;
      blocked = null;
      return waiting!.future;
    }
    if (id != first) return [];
    return [
      {
        'info': {
          'role': 'user',
          'id': lastID,
          'sessionID': id,
          'agent': 'plan',
          'model': {
            'providerID': pid,
            'modelID': one,
            'variant': 'high',
            'private': 'user-secret',
          },
        },
        'parts': [
          {'type': 'text', 'text': '请检查输入框的进度提示。'},
        ],
      },
      {
        'info': {
          'role': 'assistant',
          'id': 'msg_02',
          'sessionID': id,
          'agent': 'build',
          'modelID': two,
          'providerID': pid,
        },
        'parts': [
          {'type': 'text', 'text': body},
        ],
      },
    ];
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
  late _Choices api;
  late Prefs p;
  late Map<String, String> saved;
  late List<MethodCall> calls;
  Data? result;
  setUp(() {
    api = _Choices();
    saved = {};
    calls = [];
    result = null;
    addTearDown(api.bus.close);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call);
      if (call.method == 'save')
        saved[call.arguments['key']] = call.arguments['value'];
      if (call.method == 'exit' && call.arguments['action'] == 'web')
        return result;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
  });
  Future<void> enter(
    WidgetTester t, {
    String? id = first,
    String path = dir,
    bool shared = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 860);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    await t.pumpWidget(const SizedBox());
    await t.pump();
    p = Prefs({'prefs': saved, 'shared': shared})..engine = api;
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    unawaited(
      t
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  Chat(p: p, dir: path, id: id, title: '检查输入栏和任务状态'),
            ),
          ),
    );
    await t.pumpAndSettle();
  }

  Future<void> click(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pump();
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> pick(WidgetTester t, String title, String id) async {
    await click(t, find.text(title));
    await click(
      t,
      find.byKey(ValueKey('choice-' + (id.isEmpty ? '' : pid + '/' + id))),
    );
  }

  Future<void> depth(WidgetTester t, String level) async {
    await click(t, find.byKey(const ValueKey('effort')));
    await click(t, find.text(level));
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump();
  }

  testWidgets('恢复最新用户消息而非最后一个助手的模型，未发送的手选值跨界面重建保持，发送也一致', (t) async {
    await enter(t);
    expect(find.text('测试模型甲'), findsOneWidget);
    expect(find.text('思考 · 高'), findsOneWidget);
    await pick(t, '测试模型甲', two);
    await depth(t, '低');
    expect(saved['modelSelections'], contains(two));
    expect(saved['modelSelections'], isNot(contains('secret')));
    expect(saved['modelSelections'], isNot(contains('请检查输入框')));
    await enter(t, id: other);
    expect(find.text('自动选择'), findsOneWidget);
    await enter(t);
    expect(find.text('测试模型乙'), findsOneWidget);
    expect(find.text('思考 · 低'), findsOneWidget);
    await t.enterText(find.byType(TextField), '发送测试');
    await t.tap(find.byTooltip('发送'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(api.sentProvider, pid);
    expect(api.sentModel, two);
    expect(api.sentVariant, 'low');
    expect(api.sentAgent, 'plan');
    await finish(t);
  });
  testWidgets('显式自动、目录变化、共享环境以及新消息对待手动模型的优先级', (t) async {
    await enter(t);
    await pick(t, '测试模型甲', two);
    await enter(t, shared: true);
    expect(find.text('测试模型甲'), findsOneWidget);
    await enter(t, path: dir + '/sub');
    expect(find.text('测试模型甲'), findsOneWidget);
    api.lastID = 'msg_web';
    await enter(t);
    expect(find.text('测试模型甲'), findsOneWidget);
    await pick(t, '测试模型甲', '');
    await enter(t);
    expect(find.text('自动选择'), findsOneWidget);
    await pick(t, '自动选择', two);
    api.removed = true;
    await enter(t);
    expect(find.text('请重选模型'), findsOneWidget);
    expect(find.textContaining('不在当前官方目录'), findsOneWidget);
    expect(api.sends, 0);
    await finish(t);
  });
  testWidgets('刚建的会话在重新进入时保留选择，首次发送后移到对应会话', (t) async {
    await enter(t, id: null);
    await pick(t, '自动选择', two);
    await depth(t, '低');
    await enter(t, id: null);
    expect(find.text('测试模型乙'), findsOneWidget);
    await t.enterText(find.byType(TextField), '创建一条');
    await t.tap(find.byTooltip('发送'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await enter(t, id: 'ses_new');
    expect(find.text('测试模型乙'), findsOneWidget);
    expect(find.text('思考 · 低'), findsOneWidget);
    await enter(t, id: null);
    expect(find.text('自动选择'), findsOneWidget);
    expect(api.creates, 1);
    await finish(t);
  });
  testWidgets('网页交接只交换当前会话的选择，保留 Flutter 草稿，网页换模型后校验并同步', (t) async {
    await enter(t);
    await t.enterText(find.byType(TextField), '保留草稿');
    result = {
      'providerID': pid,
      'modelID': two,
      'variant': 'low',
      'agent': 'build',
      'secret': 'private',
    };
    await click(t, find.byTooltip('官方网页界面'));
    final open = calls.where((c) => c.method == 'exit').single.arguments as Map;
    expect(open['selection'], {
      'providerID': pid,
      'modelID': one,
      'variant': 'high',
      'agent': 'plan',
    });
    expect(open.toString(), isNot(contains('保留草稿')));
    expect(open['sessionID'], first);
    expect(find.text('测试模型乙'), findsOneWidget);
    expect(find.text('思考 · 低'), findsOneWidget);
    expect(find.text('保留草稿'), findsOneWidget);
    expect(saved['modelSelections'], isNot(contains('private')));
    result = {'providerID': 'foreign', 'modelID': 'fake'};
    await click(t, find.byTooltip('官方网页界面'));
    expect(find.text('测试模型乙'), findsOneWidget);
    await enter(t);
    expect(find.text('测试模型乙'), findsOneWidget);
    expect(api.creates, 0);
    expect(api.sends, 0);
    await finish(t);
  });
  testWidgets('回到前台立即读取新快照，不等待旧请求，不接受迟到的进度', (t) async {
    await enter(t);
    await t.enterText(find.byType(TextField), '后台草稿');
    final delayed = api.blocked = Completer<List<Data>>();
    final n = api.reads;
    await t.tap(find.byTooltip('刷新'));
    await t.pump();
    expect(api.reads, n + 1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    api.body = '后台任务已经完成';
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(const Duration(milliseconds: 320));
    expect(api.reads, greaterThan(n + 1));
    expect(
      find.textContaining('后台任务已经完成', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    delayed.complete([
      {
        'info': {'role': 'assistant', 'id': 'old'},
        'parts': [
          {'type': 'text', 'text': '过时结果'},
        ],
      },
    ]);
    await t.pumpAndSettle();
    expect(find.textContaining('过时结果', findRichText: true), findsNothing);
    expect(find.text('后台草稿'), findsOneWidget);
    expect(find.text('测试模型甲'), findsOneWidget);
    expect(api.sends, 0);
    await finish(t);
  });

  testWidgets('切换模型再切回能找回会话历史的思考深度，也记住主动清空', (t) async {
    await enter(t);
    await snapshot(t, 'codeo-choice11');
    await click(t, find.byTooltip('会话工具'));
    expect(find.textContaining('上轮回复'), findsOneWidget);
    expect(find.textContaining('下次发送'), findsOneWidget);
    expect(find.textContaining('ID  ' + one), findsOneWidget);
    await snapshot(t, 'codeo-status11');
    await t.tapAt(const Offset(8, 40));
    await t.pumpAndSettle();
    await pick(t, '测试模型甲', two);
    await depth(t, '低');
    await pick(t, '测试模型乙', one);
    expect(find.text('思考 · 高'), findsOneWidget);
    await depth(t, '跟随模型默认');
    await pick(t, '测试模型甲', two);
    expect(find.text('思考 · 低'), findsOneWidget);
    await pick(t, '测试模型乙', one);
    expect(find.text('思考 · 高'), findsNothing);
    expect(api.sends, 0);
    await finish(t);
  });
  testWidgets('切回前台时审批查询失败仍可看到完成的回复，不开放发送，恢复后显示最新请求', (t) async {
    await enter(t);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    api.body = '后台已读到新版进度';
    api.offlineControls = true;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(
      find.textContaining('后台已读到新版进度', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    expect(find.textContaining('正在重试读取'), findsOneWidget);
    await t.enterText(find.byType(TextField), '保留这条草稿');
    await t.pump();
    await snapshot(t, 'codeo-retry11');
    await t.tap(find.byTooltip('发送'));
    await t.pump();
    expect(api.sends, 0);
    api.offlineControls = false;
    api.body = '控制状态也已恢复';
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    expect(find.textContaining('正在重试读取'), findsNothing);
    expect(
      find.textContaining('控制状态也已恢复', findRichText: true),
      findsAtLeastNWidgets(1),
    );
    expect(find.text('保留这条草稿'), findsOneWidget);
    expect(api.sends, 0);
    await finish(t);
  });
}
