import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/engine.dart' show EngineException;
import 'package:pocket_cli/main.dart' show Chat, Data, Pocket, Prefs;

import 'ui014_test.dart' show Fixture, session;

class _SteerFixture extends Fixture {
  final prompts = <(String, String, String)>[];
  final pendingQuestions = <Data>[];
  int answers = 0;
  Completer<void>? delay;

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
    prompts.add((dir, id, text));
    if (delay != null) await delay!.future;
    if (this.fail) throw const EngineException('模拟超时');
  }

  @override
  Future<List<Data>> questions(String dir) async => pendingQuestions.toList();

  @override
  Future<void> answer(
    String dir,
    String requestID,
    List<List<String>>? answers,
  ) async {
    this.answers++;
  }
}

void main() {
  const dir = '/root/workspace/project';
  final field = find.byType(TextField);
  final steer = find.text('插话');
  final stop = find.byTooltip('停止生成');
  late _SteerFixture api;

  setUp(() {
    api = _SteerFixture()..active = true;
    addTearDown(api.bus.close);
  });

  Future<void> open(WidgetTester t, {bool enter = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    final p = Prefs({
      'prefs': {'enter': enter.toString()},
    })..engine = api;
    await t.pumpWidget(
      MaterialApp(
        theme: Pocket(p).style(Brightness.light),
        home: Chat(p: p, dir: dir, id: session, title: '正在工作'),
      ),
    );
    await t.pump();
    expect(stop, findsOneWidget);
  }

  String draft(WidgetTester t) => t.widget<TextField>(field).controller!.text;

  Future<void> pressEnter(WidgetTester t) async {
    await t.showKeyboard(field);
    expect(t.widget<TextField>(field).textInputAction, TextInputAction.send);
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump();
  }

  Future<void> refresh(WidgetTester t) async {
    api.bus.add({
      'type': 'message.updated',
      'properties': {'sessionID': session},
    });
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(seconds: 5));
    await t.pump();
  }

  void expectSinglePrompt(String text) {
    expect(api.prompts, [(dir, session, text)]);
    expect(api.creates, 0);
    expect(api.aborts, 0);
  }

  for (final enter in [false, true]) {
    testWidgets('生成中通过${enter ? '回车' : '插话按钮'}只发往当前会话一次', (t) async {
      await open(t, enter: enter);
      await t.enterText(field, '先看移动端');
      await t.pump();
      expect(steer, findsOneWidget);
      expect(stop, findsOneWidget);
      if (enter) {
        await pressEnter(t);
      } else {
        await t.tap(steer);
        await t.pump();
      }
      expectSinglePrompt('先看移动端');
      expect(draft(t), isEmpty);
      await refresh(t);
      expectSinglePrompt('先看移动端');
      expect(stop, findsOneWidget);
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('空白插话不会发送或停止，独立的停止按钮仍然有效', (t) async {
    await open(t, enter: true);
    await t.enterText(field, '   ');
    await t.pump();
    await t.tap(steer);
    await t.pump();
    await pressEnter(t);
    expect(api.prompts, isEmpty);
    expect(api.aborts, 0);
    await t.tap(stop);
    await t.pump();
    expect(api.aborts, 1);
    expect(api.prompts, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('插话尚未返回时连续点击和回车不会重复发送，成功后保留新草稿', (t) async {
    api.delay = Completer<void>();
    await open(t, enter: true);
    await t.enterText(field, '先做第一步');
    await t.pump();
    await t.tap(steer);
    await t.tap(steer);
    await t.pump();
    await pressEnter(t);
    expectSinglePrompt('先做第一步');
    await t.enterText(field, '下一条草稿');
    await t.pump();
    api.delay!.complete();
    await t.pump();
    await refresh(t);
    expectSinglePrompt('先做第一步');
    expect(draft(t), '下一条草稿');
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('插话超时会提示并留稿，收到更新和恢复空闲时均不重发', (t) async {
    api.fail = true;
    await open(t);
    await t.enterText(field, '不要覆盖配置');
    await t.pump();
    await t.tap(steer);
    await t.pump();
    expect(find.textContaining('模拟超时'), findsOneWidget);
    expect(draft(t), '不要覆盖配置');
    await refresh(t);
    api.active = false;
    await refresh(t);
    expect(stop, findsNothing);
    expectSinglePrompt('不要覆盖配置');
    expect(draft(t), '不要覆盖配置');
    await t.pumpWidget(const SizedBox.shrink());
  });

  for (final permission in [true, false]) {
    final title = permission ? '需要确认权限' : '有问题等你回答';
    testWidgets('生成中显示「$title」时，插话和回车不能绕过或代答', (t) async {
      if (permission) {
        api.pending.add({
          'id': 'r1',
          'sessionID': session,
          'permission': 'read',
        });
      } else {
        api.pendingQuestions.add({
          'id': 'q1',
          'sessionID': session,
          'questions': [
            {'question': '使用哪个目录？'},
          ],
        });
      }
      await open(t, enter: true);
      expect(find.text(title), findsOneWidget);
      await t.enterText(field, '同意');
      await t.pump();
      if (steer.evaluate().isNotEmpty) await t.tap(steer);
      await t.pump();
      await pressEnter(t);
      await refresh(t);
      expect(find.text(title), findsOneWidget);
      expect(api.prompts, isEmpty);
      expect(api.replies, isEmpty);
      expect(api.answers, 0);
      expect(api.aborts, 0);
      expect(draft(t), '同意');
      await t.pumpWidget(const SizedBox.shrink());
    });
  }
}
