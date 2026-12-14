import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/engine.dart';

const dir = '/root/workspace/文 档+%20#1';
const parent = 'ses_project';
const marker = 'private-test-value';
typedef _Call = ({String method, Uri uri, Object? data, bool paired});

void main() {
  late HttpServer local;
  late Engine api;
  late List<_Call> calls;
  late Object? response;
  final rejected = throwsA(isA<EngineException>());
  setUp(() async {
    local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    api = Engine(
      port: local.port,
      username: 'phanthy-codeo',
      password: 'local-fixture',
    );
    calls = [];
    response = {};
    local.listen((req) async {
      final body = await req.cast<List<int>>().transform(utf8.decoder).join();
      calls.add((
        method: req.method,
        uri: req.uri,
        data: body.isEmpty ? null : jsonDecode(body),
        paired:
            req.headers.value(HttpHeaders.authorizationHeader) ==
            'Basic ' + base64Encode(utf8.encode('phanthy-codeo:local-fixture')),
      ));
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(response));
      await req.response.close();
    });
  });

  tearDown(() async {
    api.close();
    await local.close(force: true);
    for (final c in calls) {
      expect(c.paired, isTrue);
      expect(c.uri.queryParameters['directory'], dir.replaceAll('%', '%25'));
      expect(c.uri.toString(), isNot(contains('local-fixture')));
      expect(c.uri.hasFragment, isFalse);
    }
  });

  test('子会话只接受指定父会话、目录及合法标识，按更新时间排列', () async {
    const base = {
      'id': 'ses_1',
      'parentID': parent,
      'directory': dir,
      'title': '检查项目',
    };
    response = [
      {
        ...base,
        'metadata': marker,
        'time': {'updated': 2, 'secret': marker},
      },
      {
        ...base,
        'id': 'ses_2',
        'directory': '$dir/',
        'time': {'updated': 4},
      },
      {...base, 'id': parent},
      {...base, 'id': '../invalid'},
      {...base, 'id': 123},
      {...base, 'id': 'ses_foreign', 'parentID': 'ses_other'},
      {...base, 'id': 'ses_missing', 'parentID': null},
      {...base, 'id': 'ses_subfolder', 'directory': '$dir/sub'},
      {...base, 'id': 'ses_similar', 'directory': '$dir-old'},
      {...base, 'id': 'ses_relative', 'directory': '.'},
      {...base, 'id': 'ses_unknown', 'directory': null},
      {...base, 'id': 'ses_control', 'directory': '$dir\u0000'},
      {
        ...base,
        'id': 'ses_archived',
        'time': {'archived': 4},
      },
    ];
    final rows = await api.children(dir, parent);
    expect(rows.map((r) => r['id']), ['ses_2', 'ses_1']);
    expect(rows.every((r) => r['parentID'] == parent), isTrue);
    expect(jsonEncode(rows), isNot(contains(marker)));
    expect(calls.single.method, 'GET');
    expect(calls.single.uri.path, '/session/$parent/children');
    expect(calls.single.uri.queryParameters.keys, ['directory']);
    expect(() => api.children(dir, '../parent'), rejected);
    expect(calls.length, 1);
  });

  test('重命名只 PATCH 名称，分支只 POST 源消息 ID', () async {
    await api.rename(dir, parent, '  新标题 #1  ');
    expect(calls.single.method, 'PATCH');
    expect(calls.single.uri.path, '/session/$parent');
    expect(calls.single.data, {'title': '新标题 #1'});
    response = {
      'id': 'ses_new',
      'title': '独立分支',
      'directory': dir,
      'auth': marker,
      'metadata': marker,
    };
    expect(await api.fork(dir, parent, 'msg_7'), {
      'id': 'ses_new',
      'title': '独立分支',
    });
    expect(calls.last.method, 'POST');
    expect(calls.last.uri.path, '/session/$parent/fork');
    expect(calls.last.data, {'messageID': 'msg_7'});
    for (final title in ['  ', 'line\nbreak', 'bad\u0000text']) {
      await expectLater(api.rename(dir, parent, title), rejected);
    }
    await expectLater(api.fork(dir, parent, '../msg'), rejected);
    await expectLater(api.rename(dir, '../session', 'new'), rejected);
    expect(calls.length, 2);
  });

  test('不打开返回原会话、跨项目或非法 ID 的分支', () async {
    for (final row in [
      {'id': parent, 'directory': dir},
      {'id': 'ses_new', 'directory': '$dir/other'},
      {'id': 'ses_new?auth=test', 'directory': dir},
      {'id': null},
    ]) {
      response = row;
      await expectLater(api.fork(dir, parent, 'msg_1'), rejected);
    }
    expect(calls.length, 4);
  });

  test('待办、技能、命令只读取展示字段，不透传模板和凭证', () async {
    response = [
      {
        'content': '检查依赖',
        'status': 'pending',
        'priority': 'high',
        'auth': marker,
        'sessionID': 'hidden',
      },
      {
        'content': {'command': marker},
      },
    ];
    expect(await api.todos(dir, parent), [
      {'content': '检查依赖', 'status': 'pending', 'priority': 'high'},
    ]);
    const expected = {
      'name': 'inspect',
      'description': '检查项目',
      'agent': 'plan',
      'source': 'local',
    };
    response = [
      {
        ...expected,
        'template': marker,
        'auth': marker,
        'environment': {'token': marker},
        'body': marker,
        'headers': {'api-key': marker},
      },
      {
        'name': ['wrong'],
        'token': marker,
      },
    ];
    expect(await api.skills(dir), [expected]);
    expect(await api.commands(dir), [expected]);
    expect(calls.map((c) => c.uri.path), [
      '/session/$parent/todo',
      '/skill',
      '/command',
    ]);
    expect(calls.every((c) => c.data == null && c.method == 'GET'), isTrue);
  });

  test('文件路径归一化后限于指定项目，越界、空段、控制字符在发送前拦截', () async {
    expect(Engine.projectPath(dir, '$dir/名字 #.dart'), '名字 #.dart');
    expect(Engine.projectPath('$dir/', '././src/main.dart'), 'src/main.dart');
    expect(Engine.projectPath('/', '/docs/note.txt'), 'docs/note.txt');
    for (final bad in [
      '',
      '.',
      '..',
      '../config',
      './../config',
      'src/../config',
      'src/./config',
      '$dir/../config',
      '$dir-backup/secret',
      '/another/file',
      'src//a',
      'src/',
      r'src\a',
      'src/\u0000file',
      'abc\nfile',
      'http://example.invalid/f',
      'file:///etc/passwd',
    ]) {
      expect(() => Engine.projectPath(dir, bad), rejected, reason: bad);
      await expectLater(api.fileContent(dir, bad), rejected);
      if (bad.isNotEmpty) await expectLater(api.files(dir, bad), rejected);
    }
    expect(calls, isEmpty);
  });

  test('文件浏览使用当前路径和真实子名，目录优先，不接受上游伪造路径', () async {
    response = [
      {
        'name': 'readme.md',
        'type': 'file',
        'path': '../elsewhere',
        'auth': marker,
      },
      {
        'name': 'test',
        'type': 'directory',
        'ignored': true,
        'metadata': marker,
      },
      {'name': 'a.txt', 'type': 'file'},
      for (final bad in ['.', '..', '', '../secret', 'a/b', r'a\b', 'a\nb'])
        {'name': bad, 'type': 'directory'},
      {'name': 'pipe', 'type': 'socket'},
    ];
    final root = await api.files(dir, '');
    expect(calls.single.uri.queryParameters['path'], '.');
    expect(root.map((r) => r['path']), ['test', 'a.txt', 'readme.md']);
    final nested = await api.files(dir, '$dir/src #1');
    expect(calls.last.uri.path, '/file');
    expect(calls.last.uri.queryParameters['path'], 'src #1');
    expect(nested.map((r) => r['path']), [
      'src #1/test',
      'src #1/a.txt',
      'src #1/readme.md',
    ]);
    expect(nested.first['ignored'], isTrue);
    expect(jsonEncode(nested), isNot(contains(marker)));
  });

  test('只预览文本及 diff，拒绝二进制、base64 和缺失正文', () async {
    response = {
      'type': 'text',
      'content': '示例',
      'diff': '+示例',
      'auth': marker,
      'metadata': marker,
    };
    expect(await api.fileContent(dir, '$dir/src/文 档+1#2.dart'), {
      'content': '示例',
      'diff': '+示例',
    });
    expect(calls.single.uri.path, '/file/content');
    expect(calls.single.uri.queryParameters['path'], 'src/文 档+1#2.dart');
    for (final invalid in [
      {'type': 'binary', 'content': marker},
      {'type': 'text', 'encoding': 'base64', 'content': marker},
      {'type': 'text', 'content': 123},
    ]) {
      response = invalid;
      await expectLater(api.fileContent(dir, 'src/file'), rejected);
    }
    expect(calls.every((c) => c.method == 'GET'), isTrue);
  });

  test('工作区变更列表保留增删统计，忽略项目外路径和非展示字段', () async {
    response = [
      {
        'path': 'lib/main.dart',
        'status': 'modified',
        'added': 4,
        'removed': 1,
        'auth': marker,
      },
      {'path': '../other', 'status': 'new'},
      {'path': '/etc/hosts', 'status': 'modified'},
      {'path': './README.md', 'status': 'added', 'content': marker},
      {'path': false},
    ];
    expect(await api.changedFiles(dir), [
      {'path': 'lib/main.dart', 'status': 'modified', 'added': 4, 'removed': 1},
      {'path': 'README.md', 'status': 'added'},
    ]);
    expect(calls.single.method, 'GET');
    expect(calls.single.uri.path, '/file/status');
  });
}
