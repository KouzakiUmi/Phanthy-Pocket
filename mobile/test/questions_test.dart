import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/main.dart' show Data, Questions;

typedef _Answer = List<List<String>>;

Data _prompt({
  bool? multiple,
  bool? custom,
  List<String> names = const ['甲', '乙', '丙'],
}) => {
  'header': '项目',
  'question': '希望包含哪些内容？',
  'options': [
    for (final name in names) {'label': name, 'description': '$name 的说明'},
  ],
  if (multiple != null) 'multiple': multiple,
  if (custom != null) 'custom': custom,
};

Future<List<_Answer?>> _open(WidgetTester tester, List<Data> prompts) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final results = <_Answer?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              results.add(
                await Navigator.of(context).push<_Answer>(
                  MaterialPageRoute(builder: (_) => Questions(prompts)),
                ),
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, '打开');
  return results;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String value) async {
  final field = find.byType(TextField);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

bool _canReview(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byType(FilledButton)).onPressed != null;

void main() {
  testWidgets('原生多选保留多个标签和补充回答，可撤选并在核对后修改', (tester) async {
    final results = await _open(tester, [_prompt(multiple: true)]);
    expect(find.text('多选'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(3));
    expect(find.text('组合回答'), findsNothing);
    expect(_canReview(tester), isFalse);
    await _tap(tester, '甲');
    await _type(tester, '  补充  ');
    await _tap(tester, '乙');
    expect(find.text('已选 3 项'), findsOneWidget);
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .map((tile) => tile.value),
      [true, true, false],
    );
    await _tap(tester, '核对回答');
    expect(results, isEmpty);
    expect(find.text('• 甲'), findsOneWidget);
    expect(find.text('• 乙'), findsOneWidget);
    expect(find.text('• 补充'), findsOneWidget);
    await _tap(tester, '返回修改');
    await _tap(tester, '乙');
    await _tap(tester, '丙');
    await _tap(tester, '核对回答');
    await _tap(tester, '确认提交');
    expect(results.single, [
      ['甲', '丙', '补充'],
    ]);
  });

  testWidgets('未声明 multiple 的五选项题默认单选，组合时预览并只交一条自定义答案', (tester) async {
    final results = await _open(tester, [
      _prompt(names: ['甲', '乙', '丙', '丁', '戊']),
    ]);
    expect(find.text('单选'), findsOneWidget);
    expect(find.byType(RadioListTile<String>), findsNWidgets(5));
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    await _tap(tester, '甲');
    await _tap(tester, '乙');
    await _tap(tester, '组合回答');
    expect(find.text('将以一条自定义回答提交'), findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNWidgets(5));
    await _tap(tester, '戊');
    await _type(tester, '也要文档');
    expect(find.text('乙、戊、也要文档'), findsOneWidget);
    await _tap(tester, '核对回答');
    expect(results, isEmpty);
    expect(find.text('• 乙、戊、也要文档'), findsOneWidget);
    await _tap(tester, '确认提交');
    expect(results.single, [
      ['乙、戊、也要文档'],
    ]);
  });

  testWidgets('关闭组合时内容保留在自定义框，普通单选与自定义回答互斥', (tester) async {
    final results = await _open(tester, [_prompt(multiple: false)]);
    await _tap(tester, '组合回答');
    await _tap(tester, '甲');
    await _tap(tester, '乙');
    await _tap(tester, '组合回答');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '甲、乙');
    await _tap(tester, '丙');
    expect(field.controller!.text, isEmpty);
    await _type(tester, '其他');
    await _tap(tester, '核对回答');
    await _tap(tester, '确认提交');
    expect(results.single, [
      ['其他'],
    ]);
  });

  testWidgets('custom 为 false 不允许组合或补充，所有题答完后按题目顺序提交', (tester) async {
    final results = await _open(tester, [
      _prompt(custom: false, names: ['甲', '乙']),
      _prompt(multiple: true, custom: false, names: ['一', '二']),
    ]);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('组合回答'), findsNothing);
    await _tap(tester, '一');
    await _tap(tester, '二');
    expect(_canReview(tester), isFalse);
    await _tap(tester, '甲');
    await _tap(tester, '乙');
    expect(_canReview(tester), isTrue);
    await _tap(tester, '核对回答');
    await _tap(tester, '确认提交');
    expect(results.single, [
      ['乙'],
      ['一', '二'],
    ]);
  });

  testWidgets('空白无效，取消拒绝和系统返回都不发送回答或拒绝', (tester) async {
    final results = await _open(tester, [_prompt()]);
    await _type(tester, '  ');
    expect(_canReview(tester), isFalse);
    await _tap(tester, '拒绝回答');
    await _tap(tester, '返回修改');
    expect(results, isEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(results, [null]);
    await _tap(tester, '打开');
    await _tap(tester, '拒绝回答');
    await _tap(tester, '确认拒绝');
    expect(results.last, isEmpty);
  });
}
