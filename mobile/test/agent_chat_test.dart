import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart';
import 'package:pocket_cli/message_tile.dart';
import 'package:xterm/xterm.dart';
import 'pocket_test.dart' show preview, snapshot;

const _pipe = MethodChannel('pocket/pty');
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  if (preview)
    setUpAll(() async {
      for (final (key, file) in [
        ('MaterialIcons', 'MaterialIcons-Regular.otf'),
        ('Noto', 'NotoSansSC-VF.ttf'),
        ('Maple', 'MapleMono-NF-CN-Regular.ttf'),
      ]) {
        final loader = FontLoader(key)
          ..addFont(rootBundle.load('fonts/' + file));
        await loader.load();
      }
    });
  late List<MethodCall> calls;
  late List<Data> sent;
  bool fail = false;
  Future<void> present(
    WidgetTester t,
    String agent, {
    bool enter = false,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(agent == 'codex' ? 390 : 320, 844);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final messenger = t.binding.defaultBinaryMessenger;
    calls = [];
    sent = [];
    fail = false;
    messenger.setMockMethodCallHandler(_pipe, (call) async {
      calls.add(call);
      if (call.method == 'write') {
        sent.add(jsonDecode(call.arguments['data']) as Data);
        return !fail;
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_pipe, null));
    final p = Prefs({
      'tab': '/' + agent,
      'prefs': {
        'dir': '/root/workspace/app',
        'theme': agent == 'codex' ? 'light' : 'dark',
        'enter': enter.toString(),
      },
    });
    await t.pumpWidget(
      RepaintBoundary(key: const ValueKey('render'), child: Pocket(p)),
    );
    await t.pumpAndSettle();
    expect(calls.map((c) => c.method), ['inspect']);
    await snapshot(t, agent + '-entry');
    await t.tap(find.text('开始对话'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 510));
    expect(find.byType(TerminalView), findsNothing);
    expect(find.byType(AgentChat), findsOneWidget);
    expect(calls.last.method, 'start');
    expect(calls.last.arguments['conversation'], true);
    expect(calls.last.arguments['directory'], '/root/workspace/app');
    expect(calls.last.arguments['agent'], agent);
  }

  Future<void> event(WidgetTester t, Data data) async {
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      _pipe.name,
      _pipe.codec.encodeMethodCall(MethodCall('data', jsonEncode(data))),
      null,
    );
    await t.pump();
  }

  Future<void> send(WidgetTester t, String value) async {
    await t.enterText(find.byType(TextField), value);
    await t.pump();
    await t.tap(find.byTooltip('发送'));
    await t.pump();
  }

  for (final agent in ['claude', 'codex']) {
    testWidgets(agent + ' 通过移动对话发送，增量不重复，审批前等待，停止后继续，退出后释放进程', (t) async {
      await present(t, agent);
      await send(t, '未就绪不发送');
      expect(sent, isEmpty);
      await event(t, {'type': 'ready'});
      await t.pumpAndSettle();
      await send(t, '检查一下移动端的主题设置。');
      expect(sent, [
        {'type': 'send', 'text': '检查一下移动端的主题设置。'},
      ]);
      await event(t, {'type': 'text', 'id': 'a', 'text': '我会先'});
      await event(t, {'type': 'text', 'id': 'a', 'text': '我会先核对主题和字号，再检查输入框。'});
      await event(t, {
        'type': 'tool',
        'id': 'b',
        'title': '读取设置',
        'status': 'running',
      });
      await event(t, {
        'type': 'approval',
        'id': 'req',
        'title': '读取文件',
        'detail': 'lib/settings.dart',
      });
      await t.pump(const Duration(milliseconds: 560));
      expect(find.byType(MessageTile), findsNWidgets(3));
      expect(find.text('需要确认权限'), findsOneWidget);
      expect(sent, hasLength(1));
      await t.tap(find.text('需要确认权限'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 410));
      expect(find.text('允许一次'), findsOneWidget);
      expect(sent, hasLength(1));
      await t.tap(find.text('拒绝'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 410));
      expect(sent.last, {'type': 'approval', 'id': 'req', 'allow': false});
      await event(t, {
        'type': 'tool',
        'id': 'b',
        'title': '读取设置',
        'status': 'error',
        'output': '本次未获授权。',
      });
      await t.tap(find.byTooltip('停止生成'));
      await t.pump();
      expect(sent.last, {'type': 'stop'});
      await event(t, {'type': 'idle'});
      await t.pumpAndSettle();
      await send(t, '先说说排查思路。');
      expect(sent, hasLength(4));
      await event(t, {
        'type': 'text',
        'id': 'a',
        'text': '先看偏好是否保存，再检查页面有没有跟随系统主题。',
      });
      await event(t, {'type': 'idle'});
      await t.pumpAndSettle();
      expect(find.byType(MessageTile), findsNWidgets(5));
      await snapshot(t, agent + '-chat');
      await t.tap(find.byType(BackButton));
      await t.pumpAndSettle();
      expect(find.text('会话概览'), findsOneWidget);
      expect(calls.where((c) => c.method == 'stop'), isEmpty);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('结束本次对话？'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(calls.where((c) => c.method == 'stop'), isEmpty);
      await t.tap(find.text('继续对话'));
      await t.pumpAndSettle();
      expect(find.byType(MessageTile), findsNWidgets(5));
      await t.tap(find.byTooltip('结束对话'));
      await t.pumpAndSettle();
      await t.tap(find.text('结束并返回'));
      await t.pumpAndSettle();
      expect(find.text('开始对话'), findsOneWidget);
      expect(calls.where((c) => c.method == 'stop'), hasLength(1));
    });
    testWidgets(agent + ' 忙时回车保留草稿，收起后仍接收审批，恢复不新开或重发', (t) async {
      await present(t, agent, enter: true);
      await event(t, {'type': 'ready'});
      await t.pumpAndSettle();
      await send(t, '检查一下移动端的主题设置。');
      await event(t, {'type': 'text', 'id': 'r', 'text': '先核对设置页和项目列表。'});
      final field = find.byType(TextField);
      const draft = '再看看深色模式下的代码块。';
      await t.enterText(field, draft);
      await t.pump();
      expect(find.text('草稿保留，本轮结束后手动发送'), findsOneWidget);
      expect(t.widget<TextField>(field).textInputAction, TextInputAction.done);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(find.textContaining('未发送，草稿已保留'), findsOneWidget);
      expect(sent, hasLength(1));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(field, findsNothing);
      expect(find.text('会话概览'), findsOneWidget);
      expect(find.text('处理中'), findsOneWidget);
      expect(find.text(draft), findsOneWidget);
      await event(t, {
        'type': 'text',
        'id': 'r',
        'text': '发现设置页和项目列表使用了不同的背景色。我想先读取主题配置。',
      });
      await event(t, {
        'type': 'approval',
        'id': 'req',
        'title': '读取文件',
        'detail': 'lib/settings.dart',
      });
      await t.pumpAndSettle();
      expect(find.textContaining('不同的背景色'), findsOneWidget);
      expect(find.text('待审批'), findsOneWidget);
      expect(find.text('有 1 项等待你处理'), findsOneWidget);
      if (agent == 'codex') await snapshot(t, 'codex-overview');
      await t.tap(find.text('继续对话'));
      await t.pump();
      expect(find.text('需要确认权限'), findsOneWidget);
      expect(t.widget<TextField>(field).controller!.text, draft);
      await event(t, {'type': 'resolved', 'id': 'req'});
      await event(t, {'type': 'idle'});
      await t.pumpAndSettle();
      expect(t.widget<TextField>(field).controller!.text, draft);
      expect(sent, hasLength(1));
      expect(calls.where((c) => c.method == 'start'), hasLength(1));
      expect(calls.where((c) => c.method == 'stop'), isEmpty);
      await t.tap(find.byTooltip('发送'));
      await t.pump();
      expect(sent.last, {'type': 'send', 'text': draft});
      expect(sent, hasLength(2));
      await event(t, {'type': 'idle'});
      await t.pumpWidget(const SizedBox.shrink());
    });
    testWidgets(agent + ' 仅对当前请求确认，撤销旧请求与多选核对', (t) async {
      Future<void> press(String label) async {
        final target = find.text(label);
        await t.ensureVisible(target);
        await t.pump(const Duration(milliseconds: 340));
        await t.tap(target);
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      }

      await present(t, agent);
      await event(t, {'type': 'ready'});
      await send(t, '选择测试范围');
      await event(t, {'type': 'approval', 'id': 'old', 'title': '已撤销操作'});
      await event(t, {'type': 'resolved', 'id': 'old'});
      expect(find.text('需要确认权限'), findsNothing);
      await event(t, {
        'type': 'approval',
        'id': 'new',
        'scope': 'turn',
        'title': '读取目录',
      });
      await press('需要确认权限');
      expect(find.text('允许一次'), findsNothing);
      await press('本轮允许');
      expect(sent.last, {'type': 'approval', 'id': 'new', 'allow': true});
      await event(t, {
        'type': 'question',
        'id': 'choice',
        'questions': [
          {
            'multiple': true,
            'question': '测试哪些模块？',
            'options': [
              {'label': '设置', 'description': '主题和字体'},
              {'label': '会话', 'description': '子代理列表'},
            ],
          },
        ],
      });
      await press('有问题等你回答');
      await press('设置');
      await press('会话');
      await press('核对回答');
      expect(sent, hasLength(2));
      await press('确认提交');
      expect(sent.last, {
        'type': 'answer',
        'id': 'choice',
        'answers': [
          ['设置', '会话'],
        ],
      });
      await event(t, {'type': 'idle'});
      await t.pumpWidget(const SizedBox.shrink());
    });
    testWidgets(agent + ' 操作送达失败保留草稿，不自动重试，不展示通道原文', (t) async {
      await present(t, agent);
      await event(t, {'type': 'ready'});
      await event(t, {'type': 'raw', 'text': 'NO_RAW_TERMINAL'});
      fail = true;
      await send(t, '保留我的草稿');
      await t.pumpAndSettle();
      expect(sent, hasLength(1));
      expect(find.text('保留我的草稿'), findsOneWidget);
      expect(find.textContaining('未能确认操作'), findsOneWidget);
      expect(find.textContaining('NO_RAW_TERMINAL'), findsNothing);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('上滑阅读时保留视口，收起后新消息可手动回到底部', (t) async {
    await present(t, 'codex');
    await event(t, {'type': 'ready'});
    await send(t, '给我一份检查清单');
    for (int i = 0; i < 16; i++) {
      await event(t, {
        'type': 'text',
        'id': i.toString(),
        'text': '检查步骤 ' + i.toString() + '，核对页面上的所有操作。',
      });
    }
    await t.pump(const Duration(milliseconds: 550));
    final list = find
        .descendant(of: find.byType(AgentChat), matching: find.byType(ListView))
        .first;
    final position = t.widget<ListView>(list).controller!;
    expect(position.position.maxScrollExtent, greaterThan(320));
    position.jumpTo(320);
    await t.pump();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(position.offset, closeTo(320, 1));
    await event(t, {'type': 'text', 'id': 'next', 'text': '完成检查。'});
    await event(t, {'type': 'idle'});
    await t.tap(find.text('继续对话'));
    await t.pumpAndSettle();
    expect(position.offset, closeTo(320, 1));
    expect(find.byTooltip('回到最新消息'), findsOneWidget);
    await t.tap(find.byTooltip('回到最新消息'));
    await t.pumpAndSettle();
    expect(position.offset, closeTo(0, 1));
    await t.pumpWidget(const SizedBox.shrink());
  });
}
