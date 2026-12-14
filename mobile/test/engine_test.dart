import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/engine.dart';

const dir = '/root/workspace/星 河 #1+%20%2F/资料';
const provider = 'phanthy_launcher_compatible';
const marker = 'private-fixture-never-forward';
typedef RequestLog = ({String method, Uri uri, bool paired, Object? body});

void main() {
  late HttpServer local;
  late Engine engine;
  late List<RequestLog> calls;
  late FutureOr<void> Function(HttpRequest) handle;

  void respond(HttpRequest request, Object? data, {int status = 200}) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    if (status != 204) request.response.write(jsonEncode(data));
  }

  Engine connect([String username = 'phanthy-codeo']) =>
      Engine(port: local.port, username: username, password: 'fixture');

  setUp(() async {
    local = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    calls = [];
    handle = (request) => respond(request, {});
    local.listen((request) async {
      final body = await request
          .cast<List<int>>()
          .transform(utf8.decoder)
          .join();
      final auth = request.headers.value(HttpHeaders.authorizationHeader);
      final paired =
          auth ==
          'Basic ' + base64.encode(utf8.encode('phanthy-codeo:fixture'));
      calls.add((
        method: request.method,
        uri: request.uri,
        paired: paired,
        body: body.isEmpty ? null : jsonDecode(body),
      ));
      await handle(request);
      await request.response.close();
    });
    engine = connect();
  });

  tearDown(() async {
    engine.close();
    await local.close(force: true);
  });

  test(
    'local Codeo command uses discovered name, exact model, no template, no prompt fallback',
    () async {
      handle = (r) {
        if (r.uri.path == '/command')
          return respond(r, [
            {'name': 'lint', 'description': '检查', 'template': marker},
          ]);
        if (r.uri.path == '/provider')
          return respond(r, {
            'all': [
              {
                'id': provider,
                'models': {
                  'm': {
                    'variants': {'high': {}},
                  },
                },
              },
            ],
          });
        respond(r, {
          'info': {'id': 'a'},
        });
      };
      await expectLater(
        engine.runCommand(dir, 's', 'lint', ''),
        throwsA(isA<EngineException>()),
      );
      expect(calls, isEmpty);
      final commands = await engine.commands(dir);
      expect(commands.single, {'name': 'lint', 'description': '检查'});
      await engine.models(dir);
      await engine.runCommand(
        dir,
        's',
        'lint',
        '--mobile',
        modelID: 'm',
        providerID: provider,
        agent: 'plan',
        variant: 'high',
      );
      expect(calls.last.method, 'POST');
      expect(calls.last.uri.path, '/session/s/command');
      expect(calls.last.body, {
        'command': 'lint',
        'arguments': '--mobile',
        'agent': 'plan',
        'model': provider + '/m',
        'variant': 'high',
      });
      final before = calls.length;
      for (final attempt in [
        () => engine.runCommand(
          dir,
          's',
          'lint',
          '',
          modelID: 'm',
          providerID: 'another',
        ),
        () => engine.runCommand(
          dir,
          's',
          'lint',
          '',
          modelID: 'm',
          providerID: provider,
          variant: 'xhigh',
        ),
        () => engine.runCommand(
          dir,
          's',
          'lint',
          '',
          modelID: 'unknown',
          providerID: provider,
        ),
        () => engine.runCommand('/other', 's', 'lint', ''),
        () => engine.runCommand(dir, 's', 'undeclared', ''),
      ]) {
        await expectLater(attempt(), throwsA(isA<EngineException>()));
      }
      expect(calls.length, before);
      handle = (r) => respond(r, {'error': marker}, status: 403);
      await expectLater(
        engine.runCommand(dir, 's', 'lint', ''),
        throwsA(isA<EngineException>()),
      );
      expect(calls.length, before + 1);
      expect(calls.where((e) => e.uri.path.endsWith('prompt_async')), isEmpty);
    },
  );

  test(
    'GET uses loopback Basic and lossless directory query parameters',
    () async {
      handle = (r) => respond(r, [
        {'type': 'directory', 'name': '文 档#2'},
        {'type': 'directory', 'name': '.local'},
        {'type': 'directory', 'name': '..'},
        {'type': 'directory', 'name': '/elsewhere'},
        {'type': 'file', 'name': 'note.txt'},
      ]);
      expect(await engine.folders(dir), ['$dir/.local', '$dir/文 档#2']);
      final call = calls.single;
      expect(call.paired, isTrue);
      expect(call.method, 'GET');
      expect(call.uri.path, '/file');
      expect(call.uri.queryParameters, {
        'directory': dir.replaceAll('%', '%25'),
        'path': '.',
      });
      expect(call.uri.hasFragment, isFalse);
      expect(call.uri.toString().contains('fixture'), isFalse);
      expect(await engine.folders('/'), ['/.local', '/文 档#2']);
    },
  );

  test(
    'direct session lookup filters IDs, archived rows, secrets and foreign folders',
    () async {
      final data = <String, dynamic>{
        'id': 'c',
        'parentID': 'a',
        'directory': dir,
        'metadata': marker,
      };
      handle = (r) => respond(r, data);
      expect(await engine.session(dir, 'c'), {
        'id': 'c',
        'parentID': 'a',
        'directory': dir,
      });
      expect(calls.single.method, 'GET');
      expect(calls.single.uri.path, '/session/c');
      expect(await engine.session(dir, 'other'), isNull);
      data['parentID'] = 'c';
      expect(await engine.session(dir, 'c'), isNull);
      data['parentID'] = 'a';
      data['directory'] = '/other';
      expect(await engine.session(dir, 'c'), isNull);
      data['directory'] = dir;
      data['time'] = {'archived': 2};
      expect(await engine.session(dir, 'c'), isNull);
    },
  );

  test('read-only project branch ignores unexpected or missing data', () async {
    Object? branch = 'feature/ui';
    handle = (r) => respond(r, {'branch': branch, 'other': marker});
    expect(await engine.currentBranch(dir), 'feature/ui');
    expect(calls.single.uri.path, '/vcs');
    expect(calls.single.method, 'GET');
    branch = null;
    expect(await engine.currentBranch(dir), isNull);
    branch = 'bad\nbranch';
    expect(await engine.currentBranch(dir), isNull);
  });
  test(
    'lists only top-level sessions in this directory, preserves message parts',
    () async {
      final message = {
        'info': {'id': 'msg_1', 'role': 'assistant'},
        'parts': [
          {'type': 'text', 'text': '你好'},
          {
            'type': 'tool',
            'state': {'status': 'running'},
          },
        ],
      };
      handle = (r) {
        if (r.uri.path == '/session') {
          respond(r, [
            {
              'id': 'a',
              'title': 'old',
              'directory': dir,
              'time': {'updated': 1},
            },
            {
              'id': 'b',
              'title': 'new',
              'directory': dir,
              'time': {'updated': 4},
              'metadata': marker,
            },
            {'id': 'c', 'directory': dir, 'parentID': 'b'},
            {'id': 'd', 'directory': '$dir/other'},
            {
              'id': 'e',
              'time': {'archived': 5},
            },
          ]);
        } else {
          respond(r, [message]);
        }
      };
      final sessions = await engine.sessions(dir);
      expect(sessions.map((s) => s['id']), ['b', 'a']);
      expect(jsonEncode(sessions).contains(marker), isFalse);
      expect(await engine.messages(dir, 'ses_2'), [message]);
      expect(calls.last.uri.path, '/session/ses_2/message');
    },
  );

  test(
    'POST create, send and abort do not lose the project directory',
    () async {
      handle = (r) {
        if (r.uri.path == '/session') {
          respond(r, {'id': 'ses_1'});
        } else {
          respond(r, null, status: 204);
        }
      };
      final id = await engine.create(dir);
      expect(id, 'ses_1');
      await engine.send(
        dir,
        id,
        '中文 #\nnext',
        providerID: provider,
        modelID: 'm/1',
        agent: 'build',
      );
      await engine.abort(dir, id);
      expect(calls.map((r) => r.uri.path), [
        '/session',
        '/session/ses_1/prompt_async',
        '/session/ses_1/abort',
      ]);
      expect(
        calls.every(
          (c) =>
              c.method == 'POST' &&
              c.paired &&
              c.uri.queryParameters['directory']!.replaceAll('%25', '%') == dir,
        ),
        isTrue,
      );
      expect(calls.first.body, {});
      expect(calls[1].body, {
        'model': {'providerID': provider, 'modelID': 'm/1'},
        'agent': 'build',
        'parts': [
          {'type': 'text', 'text': '中文 #\nnext'},
        ],
      });
      expect(calls.last.body, isNull);
    },
  );

  test('忙碌时只向原会话发送一次 V1 prompt_async，无额外字段或中止请求', () async {
    handle = (r) {
      if (r.uri.path == '/session/status') {
        respond(r, {
          'ses_running': {'type': 'busy'},
        });
      } else {
        respond(r, null, status: 204);
      }
    };
    expect((await engine.statuses(dir))['ses_running']['type'], 'busy');
    await engine.send(dir, 'ses_running', '补充一句', agent: 'plan');
    expect(calls.map((r) => r.uri.path), [
      '/session/status',
      '/session/ses_running/prompt_async',
    ]);
    expect(calls.last.method, 'POST');
    expect(
      calls.last.uri.queryParameters['directory']!.replaceAll('%25', '%'),
      dir,
    );
    expect(calls.last.body, {
      'agent': 'plan',
      'parts': [
        {'type': 'text', 'text': '补充一句'},
      ],
    });
  });

  test(
    'model choices never forward provider options, headers or foreign providers',
    () async {
      Map<String, dynamic> row(String id) => {
        'id': id,
        'name': 'Phanthy',
        'key': marker,
        'options': {'apiKey': marker},
        'models': {
          'm1': {
            'id': 'm1',
            'name': '测试',
            'headers': {'X-Private': marker},
            'limit': {'context': 4096},
            'options': {'url': marker},
          },
          'hidden': {'status': 'deprecated'},
        },
      };
      final data = {
        'all': [
          row('other'),
          row('phanthy'),
          row(provider),
          row('phanthy_launcher_extra'),
        ],
        'default': {provider: 'm1'},
        'connected': ['other', 'phanthy', provider, 'phanthy_launcher_extra'],
      };
      handle = (r) => respond(r, data);
      final list = await engine.models(dir);
      expect(list, [
        {
          'providerID': provider,
          'modelID': 'm1',
          'name': '测试',
          'context': 4096,
          'isDefault': true,
        },
      ]);
      final native = connect('phanthy-codeo');
      addTearDown(native.close);
      expect(await native.models(dir), list);
      data['connected'] = ['phanthy'];
      expect(() => connect('opencode'), throwsA(isA<EngineException>()));
      expect((await native.models(dir)).single['providerID'], 'phanthy');
      expect(calls.every((c) => c.uri.path == '/provider'), isTrue);
    },
  );

  test(
    'agent, MCP, status and plugin projections only expose display data',
    () async {
      handle = (r) => respond(r, switch (r.uri.path) {
        '/agent' => [
          {
            'name': 'build',
            'mode': 'primary',
            'options': marker,
            'prompt': marker,
          },
          {'name': 'hidden', 'hidden': true},
        ],
        '/config' => {
          'provider': {'apiKey': marker},
          'plugin': [
            [
              '@scope/export@1.2.3',
              {'secret': marker},
            ],
            'file:///root/my-plugin.js?private=$marker',
            'https://user:$marker@example.invalid/plugin',
          ],
        },
        '/mcp' => {
          'local': {'status': 'failed', 'error': marker, 'environment': marker},
        },
        '/session/status' => {
          'ses_1': {'type': 'retry', 'attempt': 2, 'message': marker},
        },
        _ => null,
      });
      expect(await engine.agents(dir), [
        {'name': 'build', 'mode': 'primary'},
      ]);
      expect(await engine.plugins(dir), [
        '@scope/export@1.2.3',
        'file:///root/my-plugin.js',
      ]);
      expect(await engine.mcp(dir), {
        'local': {'status': 'failed'},
      });
      expect(await engine.statuses(dir), {
        'ses_1': {'type': 'retry', 'attempt': 2},
      });
    },
  );

  test(
    'permission and question operations use the V1 reply and reject routes',
    () async {
      handle = (r) => respond(
        r,
        r.method == 'GET'
            ? [
                {'id': 'r1'},
              ]
            : true,
      );
      expect((await engine.permissions(dir)).single['id'], 'r1');
      await engine.reply(dir, 'r1', 'once');
      expect((await engine.questions(dir)).single['id'], 'r1');
      await engine.answer(dir, 'r1', [
        ['A', 'B'],
        ['其他'],
      ]);
      await engine.answer(dir, 'r1', null);
      expect(calls.map((c) => c.uri.path), [
        '/permission',
        '/permission/r1/reply',
        '/question',
        '/question/r1/reply',
        '/question/r1/reject',
      ]);
      expect(calls[1].body, {'reply': 'once'});
      expect(calls[3].body, {
        'answers': [
          ['A', 'B'],
          ['其他'],
        ],
      });
      expect(calls[4].body, isNull);
    },
  );

  test(
    'redirects are never followed and failed POST is never retried',
    () async {
      handle = (r) {
        r.response.headers.set(
          'location',
          'http://127.0.0.1:${local.port}/bad?secret=$marker',
        );
        respond(r, {'error': marker}, status: 307);
      };
      await expectLater(
        engine.send(dir, 'ses_2', 'hello'),
        throwsA(
          isA<EngineException>()
              .having((e) => e.statusCode, 'status', 307)
              .having(
                (e) => e.toString().contains(marker),
                'private field present',
                false,
              ),
        ),
      );
      expect(calls.length, 1);
      handle = (r) => respond(r, {'error': marker}, status: 500);
      await expectLater(
        engine.send(dir, 'ses_2', 'hello'),
        throwsA(
          isA<EngineException>().having((e) => e.statusCode, 'status', 500),
        ),
      );
      expect(calls.length, 2);
      expect(
        calls.every((c) => c.uri.path == '/session/ses_2/prompt_async'),
        isTrue,
      );
    },
  );

  test(
    'invalid requests fail before opening a socket and malformed JSON stays private',
    () async {
      await expectLater(
        engine.reply(dir, '../r', 'always'),
        throwsA(isA<EngineException>()),
      );
      await expectLater(
        engine.send(dir, 'id', 't', providerID: 'outside', modelID: 'm'),
        throwsA(isA<EngineException>()),
      );
      await expectLater(
        engine.folders('relative'),
        throwsA(isA<EngineException>()),
      );
      expect(calls, isEmpty);
      handle = (r) => r.response.write('{"config":"$marker"');
      await expectLater(
        engine.models(dir),
        throwsA(
          isA<EngineException>().having(
            (e) => e.toString().contains(marker),
            'private body present',
            false,
          ),
        ),
      );
      engine.close();
      await expectLater(engine.sessions(dir), throwsA(isA<EngineException>()));
      expect(calls.length, 1);
    },
  );

  test(
    'request history one page at a time and normalize aliases via /path',
    () async {
      handle = (r) {
        if (r.uri.path == '/path') {
          respond(r, {'directory': '/root/project'});
          return;
        }
        if (!r.uri.queryParameters.containsKey('before'))
          r.response.headers.set('X-Next-Cursor', 'a/b+c');
        respond(r, []);
      };
      expect(await engine.canonical('/root/alias'), '/root/project');
      String? cursor;
      await engine.messages(dir, 's1', onCursor: (v) => cursor = v);
      expect(cursor, 'a/b+c');
      expect(calls.last.uri.queryParameters['limit'], '36');
      await engine.messages(
        dir,
        's1',
        before: cursor,
        onCursor: (v) => cursor = v,
      );
      expect(cursor, isNull);
      expect(calls.last.uri.queryParameters['before'], 'a/b+c');
    },
  );
  test(
    'only explicit MessageAbortedError is a normal stop and no raw error leaks',
    () async {
      handle = (r) async {
        r.response.headers.contentType = ContentType('text', 'event-stream');
        for (final name in ['MessageAbortedError', 'APIError']) {
          final event = jsonEncode({
            'type': 'session.error',
            'properties': {
              'sessionID': 'ses_1',
              'error': {
                'name': name,
                'data': {'message': marker},
              },
            },
          });
          r.response.write('data: $event\n\n');
        }
      };
      final events = await engine
          .events(dir)
          .toList()
          .timeout(const Duration(seconds: 4));
      expect(events.map((e) => e['properties']['cancelled']), [true, false]);
      expect(jsonEncode(events), isNot(contains(marker)));
    },
  );

  test('event stream preserves split UTF-8, CRLF and multi-line JSON', () async {
    handle = (r) async {
      r.response.headers.contentType = ContentType('text', 'event-stream');
      final bytes = utf8.encode(
        ': ping\r\n\r\ndata: {"type":"message.part.delta",\r\n'
        'data: "properties":{"sessionID":"s","field":"text","delta":"星"}}\r\n\r\n'
        'data: {"type":"config.updated","properties":{"apiKey":"$marker"}}\n\n',
      );
      final split = bytes.indexOf(utf8.encode('星').first) + 1;
      r.response.add(bytes.sublist(0, split));
      await r.response.flush();
      r.response.add(bytes.sublist(split));
    };
    final events = await engine
        .events(dir)
        .toList()
        .timeout(const Duration(seconds: 4));
    expect(events.length, 2);
    expect(events.first['properties']['delta'], '星');
    expect(jsonEncode(events).contains(marker), isFalse);
    expect(calls.single.uri.path, '/event');
    expect(
      calls.single.uri.queryParameters['directory']!.replaceAll('%25', '%'),
      dir,
    );
  });

  test(
    'only declared effort keys are accepted and no provider config is sent',
    () async {
      handle = (r) => respond(
        r,
        r.method == 'POST'
            ? null
            : {
                'connected': [provider],
                'all': [
                  {
                    'id': provider,
                    'models': {
                      'm': {
                        'variants': {
                          'high': {'headers': marker},
                          'max': {'disabled': true},
                          'low': {},
                          'undefined': {},
                          'default': {},
                          'otherKey': {},
                        },
                      },
                    },
                  },
                ],
              },
      );
      final rows = await engine.models(dir);
      expect(rows.single['variants'], ['low', 'high']);
      expect(jsonEncode(rows), isNot(contains(marker)));
      for (final choice in ['medium', 'max', 'none', 'undefined']) {
        await expectLater(
          engine.send(
            dir,
            's',
            'msg',
            providerID: provider,
            modelID: 'm',
            variant: choice,
          ),
          throwsA(isA<EngineException>()),
        );
      }
      expect(calls.length, 1);
      await engine.send(
        dir,
        's',
        'msg',
        providerID: provider,
        modelID: 'm',
        variant: 'high',
      );
      expect(calls.last.body, {
        'model': {'providerID': provider, 'modelID': 'm'},
        'variant': 'high',
        'parts': [
          {'type': 'text', 'text': 'msg'},
        ],
      });
      await engine.send(dir, 's', 'msg', providerID: provider, modelID: 'm');
      expect((calls.last.body as Map).containsKey('variant'), isFalse);
    },
  );
}
