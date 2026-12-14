import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/follow_latest.dart';

void main() {
  late ScrollController scroll;
  late int clicks, leftTaps;
  final jump = find.byKey(const ValueKey('follow-latest'));
  final unread = find.text('有新消息');

  setUp(() {
    scroll = ScrollController();
    clicks = leftTaps = 0;
    addTearDown(scroll.dispose);
  });

  Future<void> show(
    WidgetTester t, {
    Object? revision = 'msg_10',
    int count = 30,
    ScrollController? controller,
    double scale = 1,
    bool dark = false,
    bool defer = false,
  }) async {
    final active = controller ?? scroll;
    await t.pumpWidget(
      MaterialApp(
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              width: 320,
              height: 380,
              child: FollowLatest(
                controller: active,
                revision: revision,
                onLatest: () {
                  clicks++;
                  void go() => active.jumpTo(active.position.minScrollExtent);
                  if (defer) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      go();
                    });
                  } else {
                    go();
                  }
                },
                child: ListView.builder(
                  reverse: true,
                  controller: active,
                  itemCount: count,
                  itemExtent: 72,
                  itemBuilder: (context, index) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => leftTaps++,
                    child: Text('row $index'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> move(WidgetTester t, double distance) async {
    scroll.jumpTo(distance);
    await t.pumpAndSettle();
  }

  testWidgets('离底超过 160 才显示，回到 24 内才收起，不随临界小幅滚动反复切换', (t) async {
    await show(t);
    expect(jump, findsNothing);
    await move(t, 130);
    expect(jump, findsNothing);
    await move(t, 161);
    expect(jump, findsOneWidget);
    expect(unread, findsNothing);
    for (final distance in [159.0, 162.0, 82.0, 25.0]) {
      await move(t, distance);
      expect(jump, findsOneWidget);
    }
    await move(t, 24);
    expect(jump, findsNothing);
    await move(t, 35);
    expect(jump, findsNothing);
    expect(clicks, 0);
  });

  testWidgets('阅读历史时分页和流式增量不误报，新 ID 只显示一次，手动回底消除提示', (t) async {
    await show(t);
    await move(t, 510);
    await show(t, count: 50);
    expect(unread, findsNothing);
    expect(scroll.offset, 510);
    await show(t, count: 51, revision: 'msg_11');
    expect(unread, findsOneWidget);
    await show(t, count: 51, revision: 'msg_11');
    await show(t, count: 52, revision: 'msg_12');
    expect(unread, findsOneWidget);
    expect(scroll.offset, 510);
    await move(t, 0);
    expect(unread, findsNothing);
    await show(t, count: 53, revision: 'msg_13');
    await move(t, 360);
    expect(jump, findsOneWidget);
    expect(unread, findsNothing);
    expect(clicks, 0);
  });

  testWidgets('底部居中的点击范围让开消息两侧，连点仅请求一次并支持帧后回底', (t) async {
    await show(t, scale: 1.375, dark: true, defer: true);
    await move(t, 403);
    await show(t, scale: 1.375, dark: true, defer: true, revision: 'msg_11');
    final center = t.getCenter(jump);
    expect(center.dx, closeTo(160, 1));
    await t.tapAt(Offset(24, center.dy));
    await t.tapAt(Offset(296, center.dy));
    expect(leftTaps, 2);
    expect(clicks, 0);
    expect(unread, findsOneWidget);
    await t.tap(jump);
    await t.tapAt(center);
    await t.pumpAndSettle();
    expect(clicks, 1);
    expect(scroll.offset, scroll.position.minScrollExtent);
    expect(jump, findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('恢复滚动位置不会误报，控制器更换重置状态，内容缩短后正确收起', (t) async {
    final restored = ScrollController(initialScrollOffset: 350);
    addTearDown(restored.dispose);
    await show(t, controller: restored, revision: null);
    expect(jump, findsOneWidget);
    await show(t, controller: restored, revision: 'first');
    expect(unread, findsNothing);
    await show(t, controller: restored, revision: 'later');
    expect(unread, findsOneWidget);
    await show(t);
    // Flutter moves the existing position to the new controller. Retain the
    // reading position and arrow but forget the former feed's unread state.
    expect(scroll.offset, 350);
    expect(jump, findsOneWidget);
    expect(unread, findsNothing);
    await move(t, 415);
    await show(t, count: 2);
    expect(jump, findsNothing);
    expect(unread, findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('短列表也可回底，点击普通箭头不产生新消息提示', (t) async {
    await show(t, count: 7);
    expect(scroll.position.maxScrollExtent, lessThan(160));
    await move(t, scroll.position.maxScrollExtent);
    expect(jump, findsOneWidget);
    expect(unread, findsNothing);
    await t.tap(find.byTooltip('回到最新消息'));
    await t.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(clicks, 1);
    expect(jump, findsNothing);
  });
}
