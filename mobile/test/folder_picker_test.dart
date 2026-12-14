import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/folder_picker.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Future<List<String?>> _show(
  WidgetTester tester, {
  String initial = '/root',
  required Future<List<String>> Function(String) list,
  Brightness brightness = Brightness.light,
}) async {
  final results = <String?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorSchemeSeed: const Color(0xff087866),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              final picked = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) =>
                      FolderPicker(initial: initial, listFolders: list),
                ),
              );
              results.add(picked);
            },
            child: const Text('打开选择器'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开选择器'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('依次点进两级子目录，只有底部确认才返回完整路径', (tester) async {
    const tree = <String, List<String>>{
      '/root': ['/root/项目', '/root/项目/'],
      '/root/项目': ['/root/项目/hello world'],
    };
    final calls = <String>[];
    final result = await _show(
      tester,
      list: (path) async {
        calls.add(path);
        return tree[path] ?? [];
      },
    );
    await _tap(tester, _key('folder:/root/项目'));
    expect(result, isEmpty);
    expect(find.text('/root/项目'), findsOneWidget);
    await _tap(tester, _key('folder:/root/项目/hello world'));
    expect(result, isEmpty);
    expect(find.text('没有子文件夹'), findsOneWidget);
    expect(calls, ['/root', '/root/项目', '/root/项目/hello world']);
    await _tap(tester, _key('folder-confirm'));
    expect(result, ['/root/项目/hello world']);
  });

  testWidgets('取消和系统返回均不提交浏览到的目录', (tester) async {
    final result = await _show(
      tester,
      list: (path) async => path == '/root' ? ['/root/a'] : [],
    );
    await _tap(tester, _key('folder:/root/a'));
    await _tap(tester, find.byTooltip('取消'));
    expect(result, [null]);
    await _tap(tester, find.text('打开选择器'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(result, [null, null]);
  });

  testWidgets('先进入慢目录再返回，迟到的响应不会替换列表', (tester) async {
    final delayed = Completer<List<String>>();
    final result = await _show(
      tester,
      list: (path) => path == '/root/slow'
          ? delayed.future
          : Future.value(['/root/slow', '/root/stable']),
    );
    await tester.tap(_key('folder:/root/slow'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      tester.widget<FilledButton>(_key('folder-confirm')).onPressed,
      isNull,
    );
    await _tap(tester, find.byTooltip('上一级'));
    delayed.complete(['/root/slow/stale']);
    await tester.pumpAndSettle();
    expect(_key('folder:/root/stable'), findsOneWidget);
    expect(_key('folder:/root/slow/stale'), findsNothing);
    await _tap(tester, _key('folder-confirm'));
    expect(result, ['/root']);
  });

  testWidgets('目录加载失败可重试，错误详情不会显示，失败时不可确认', (tester) async {
    var attempts = 0;
    final result = await _show(
      tester,
      list: (_) async {
        if (++attempts == 1) throw StateError('private transport details');
        return [];
      },
    );
    expect(find.text('无法读取此目录'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(
      tester.widget<FilledButton>(_key('folder-confirm')).onPressed,
      isNull,
    );
    await _tap(tester, find.text('重试'));
    expect(attempts, 2);
    expect(find.text('没有子文件夹'), findsOneWidget);
    await _tap(tester, _key('folder-confirm'));
    expect(result, ['/root']);
  });

  testWidgets('手动输入路径校验、规范化和面包屑返回', (tester) async {
    final seen = <String>[];
    final result = await _show(
      tester,
      list: (path) async {
        seen.add(path);
        return [];
      },
    );
    await _tap(tester, find.byTooltip('输入路径'));
    await tester.enterText(_key('folder-path'), 'relative');
    await _tap(tester, find.text('前往'));
    expect(find.text('请输入以 / 开头的绝对路径'), findsOneWidget);
    expect(seen, ['/root']);
    await tester.enterText(_key('folder-path'), '/home//work/../代码/./');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(seen.last, '/home/代码');
    await _tap(tester, _key('crumb:/home'));
    await _tap(tester, find.byTooltip('上一级'));
    expect(seen, ['/root', '/home/代码', '/home', '/']);
    final up = find.widgetWithIcon(IconButton, Icons.arrow_upward_rounded);
    expect(tester.widget<IconButton>(up).onPressed, isNull);
    await _tap(tester, _key('folder-confirm'));
    expect(result, ['/']);
  });

  testWidgets('320 像素宽的深色界面可显示隐藏项和筛选长目录', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const base = '/root/工作区/一个长名称的文件夹/这里还有很深很深的目录';
    const long = '$base/LongProject-包含空格和中文字符的长名字 1234567890';
    final result = await _show(
      tester,
      initial: base,
      brightness: Brightness.dark,
      list: (path) async => path == base ? [long, '$base/.hidden'] : [],
    );
    expect(_key('folder:$base/.hidden'), findsNothing);
    await _tap(tester, find.byTooltip('显示隐藏文件夹'));
    expect(_key('folder:$base/.hidden'), findsOneWidget);
    await tester.enterText(_key('folder-filter'), 'missing');
    await tester.pumpAndSettle();
    expect(find.text('未找到匹配的文件夹'), findsOneWidget);
    await tester.enterText(_key('folder-filter'), 'longproject');
    await tester.pumpAndSettle();
    expect(_key('folder:$base/.hidden'), findsNothing);
    await _tap(tester, _key('folder:$long'));
    expect(result, isEmpty);
    expect(tester.takeException(), isNull);
    await _tap(tester, _key('folder-confirm'));
    expect(result, [long]);
  });
}
