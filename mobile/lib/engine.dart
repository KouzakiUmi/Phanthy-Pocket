import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef _Row = Map<String, dynamic>;

/// Intentionally has no URL, response body, request headers, or cause.
final class EngineException implements Exception {
  const EngineException(this.message, [this.statusCode]);
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Local V1 client for the server started by PCL. Every operation owns its
/// socket so cancellation never affects another session or its event stream.
class Engine {
  Engine({
    required int port,
    required String username,
    required String password,
  }) : _port = port,
       _codeo = username == 'phanthy-codeo' {
    if (port < 1 ||
        port > 65535 ||
        !_codeo ||
        username.contains(':') ||
        password.isEmpty ||
        _controls.hasMatch(username) ||
        _controls.hasMatch(password)) {
      throw const EngineException('本机配对信息无效。');
    }
    _authorization =
        'Basic ' + base64.encode(utf8.encode('$username:$password'));
  }

  final int _port;
  final bool _codeo;
  String? _authorization;
  final _active = <HttpClient>{};
  static final _controls = RegExp(r'[\x00-\x1f\x7f]');
  static final _id = RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,255}$');
  static const _injected = {
    'phanthy_launcher_anthropic',
    'phanthy_launcher_openai',
    'phanthy_launcher_compatible',
  };
  static const _badData = EngineException('本机服务返回的数据格式不兼容。');
  static const _closed = EngineException('本机连接已关闭。');
  static const _limit = 32 * 1024 * 1024;
  static const _timeout = Duration(seconds: 30);

  static String _directory(String value) {
    if (!value.startsWith('/') || value.contains('\x00')) {
      throw const EngineException('请选择 Linux 环境中的绝对路径。');
    }
    return value == '/' ? value : value.replaceFirst(RegExp(r'/+$'), '');
  }

  static String _identifier(String value) {
    if (!_id.hasMatch(value)) throw const EngineException('会话或请求标识无效。');
    return value;
  }

  static EngineException _error(Object exception) {
    if (exception is EngineException) return exception;
    if (exception is TimeoutException) {
      return const EngineException('本机服务响应超时。请刷新确认操作结果。');
    }
    if (exception is FormatException || exception is TypeError) return _badData;
    return const EngineException('无法连接本机服务，请确认服务仍在运行。');
  }

  HttpClient _client() {
    if (_authorization == null) throw _closed;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..findProxy = (_) => 'DIRECT';
    _active.add(client);
    return client;
  }

  void _release(HttpClient client) {
    if (_active.remove(client)) client.close(force: true);
  }

  Future<HttpClientResponse> _open(
    HttpClient client,
    String dir,
    String path, {
    Map<String, String> query = const {},
    bool post = false,
    bool patch = false,
    _Row? body,
    bool sse = false,
  }) async {
    final url = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _port,
      path: path,
      // Codeo 0.2.21 runs decodeURIComponent on the already parsed
      // directory query. Preserve literal %20 and %2F in project names.
      queryParameters: {
        'directory': _directory(dir).replaceAll('%', '%25'),
        ...query,
      },
    );
    final request = await client.openUrl(
      patch
          ? 'PATCH'
          : post
          ? 'POST'
          : 'GET',
      url,
    );
    final auth = _authorization;
    if (auth == null) throw _closed;
    request.followRedirects = false;
    request.persistentConnection = false;
    request.headers
      ..set(HttpHeaders.authorizationHeader, auth)
      ..set(
        HttpHeaders.acceptHeader,
        sse ? 'text/event-stream' : 'application/json',
      );
    if (body != null) {
      final data = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request.contentLength = data.length;
      request.add(data);
    }
    final response = await request.close();
    final code = response.statusCode;
    if (code < 200 || code >= 300) {
      final message = switch (code) {
        >= 300 && < 400 => '已拒绝本机服务的重定向。',
        401 || 403 => '本机配对已失效或访问被拒绝，请重新连接。',
        404 => '会话、请求或本机接口不存在。',
        409 => '当前会话正在处理其他请求。',
        _ => '本机服务请求失败。',
      };
      throw EngineException('$message（HTTP $code）', code);
    }
    return response;
  }

  Future<dynamic> _read(HttpClientResponse response) async {
    if (response.statusCode == 204) return null;
    if (response.contentLength > _limit) throw _badData;
    int bytes = 0;
    final text = await response
        .map((chunk) {
          bytes += chunk.length;
          if (bytes > _limit) throw _badData;
          return chunk;
        })
        .transform(utf8.decoder)
        .join();
    if (text.trim().isEmpty) return null;
    return jsonDecode(text);
  }

  Future<dynamic> _request(
    String dir,
    String path, {
    Map<String, String> query = const {},
    bool post = false,
    bool patch = false,
    _Row? body,
    void Function(String?)? onCursor,
    Duration timeout = _timeout,
  }) async {
    final client = _client();
    try {
      final response = await _open(
        client,
        dir,
        path,
        query: query,
        post: post,
        patch: patch,
        body: body,
      ).timeout(timeout);
      onCursor?.call(response.headers.value('x-next-cursor'));
      return await _read(response).timeout(_timeout);
    } catch (e) {
      throw _authorization == null ? _closed : _error(e);
    } finally {
      _release(client);
    }
  }

  static List<_Row> _rows(dynamic data) {
    if (data is! List || data.any((value) => value is! _Row)) throw _badData;
    return data.cast<_Row>();
  }

  static _Row _object(dynamic data) {
    if (data is! _Row) throw _badData;
    return data;
  }

  static _Row _fields(_Row item, List<String> keys) => {
    for (final key in keys)
      if (item[key] is String || item[key] is num || item[key] is bool)
        key: item[key],
  };

  Future<List<String>> folders(String dir) async {
    final parent = _directory(dir);
    final rows = _rows(await _request(parent, '/file', query: {'path': '.'}));
    final result = <String>{};
    for (final row in rows) {
      if (row['type'] != 'directory') continue;
      final name = row['name'] ?? row['path'];
      if (name is! String ||
          name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\x00'))
        continue;
      result.add(parent == '/' ? '/$name' : '$parent/$name');
    }
    return result.toList()..sort();
  }

  Future<List<_Row>> sessions(String dir) => _sessionList(dir, null);

  Future<List<_Row>> children(String dir, String parent) =>
      _sessionList(dir, _identifier(parent));

  Future<List<_Row>> _sessionList(String dir, String? parent) async {
    final directory = _directory(dir);
    final rows = _rows(
      await _request(
        directory,
        parent == null ? '/session' : '/session/$parent/children',
        query: parent == null ? {'roots': 'true', 'limit': '500'} : const {},
      ),
    );
    final result = <_Row>[];
    for (final row in rows) {
      if (row['parentID'] != parent ||
          row['id'] is! String ||
          row['id'] == parent ||
          !_id.hasMatch(row['id']))
        continue;
      final path = row['directory'];
      if (path is String && _controls.hasMatch(path)) continue;
      if (parent != null && (path is! String || !path.startsWith('/')))
        continue;
      if (path is String && path.isNotEmpty && _directory(path) != directory)
        continue;
      final time = row['time'];
      if (time is _Row && time['archived'] != null) continue;
      result.add({
        ..._fields(row, [
          'id',
          'title',
          'directory',
          'slug',
          'projectID',
          'parentID',
          'agent',
        ]),
        if (time is _Row) 'time': _fields(time, ['created', 'updated']),
        if (row['summary'] is _Row)
          'summary': _fields(row['summary'], [
            'additions',
            'deletions',
            'files',
          ]),
      });
    }
    num updated(_Row row) =>
        row['time']?['updated'] is num ? row['time']['updated'] : 0;
    result.sort((a, b) => updated(b).compareTo(updated(a)));
    return result;
  }

  /// Allows linking an outstanding request to a child without enumerating
  /// every conversation tree. A request ID alone never grants project scope.
  Future<_Row?> session(String dir, String id) async {
    final path = _directory(dir);
    final item = _object(await _request(path, '/session/${_identifier(id)}'));
    final parent = item['parentID'];
    final folder = item['directory'];
    final time = item['time'];
    if (item['id'] != id ||
        folder is! String ||
        !folder.startsWith('/') ||
        _controls.hasMatch(folder) ||
        _directory(folder) != path ||
        (time is _Row && time['archived'] != null) ||
        (parent != null &&
            (parent is! String || !_id.hasMatch(parent) || parent == id)))
      return null;
    return {
      ..._fields(item, ['id', 'title', 'directory', 'parentID', 'agent']),
      if (time is _Row) 'time': _fields(time, ['created', 'updated']),
    };
  }

  Future<void> rename(String dir, String id, String title) async {
    if (title.trim().isEmpty || _controls.hasMatch(title)) {
      throw const EngineException('请输入有效的会话名称。');
    }
    await _request(
      dir,
      '/session/${_identifier(id)}',
      patch: true,
      body: {'title': title.trim()},
    );
  }

  Future<_Row> fork(String dir, String id, String message) async {
    final row = _object(
      await _request(
        dir,
        '/session/${_identifier(id)}/fork',
        post: true,
        body: {'messageID': _identifier(message)},
      ),
    );
    if (row['id'] is! String ||
        row['id'] == id ||
        (row['directory'] != null && row['directory'] != _directory(dir)))
      throw _badData;
    _identifier(row['id']);
    return _fields(row, ['id', 'title']);
  }

  Future<List<_Row>> todos(String dir, String session) async => [
    for (final row in _rows(
      await _request(dir, '/session/${_identifier(session)}/todo'),
    ))
      if (row['content'] is String)
        _fields(row, ['content', 'status', 'priority']),
  ];

  Future<List<_Row>> skills(String dir) => _catalog(dir, '/skill');
  final _projectCommands = <String, Set<String>>{};
  Future<List<_Row>> commands(String dir) async {
    final path = _directory(dir);
    final rows = await _catalog(path, '/command');
    _projectCommands[path] = rows
        .map((e) => e['name'])
        .whereType<String>()
        .toSet();
    return rows;
  }

  Future<List<_Row>> _catalog(String dir, String path) async => [
    for (final row in _rows(await _request(dir, path)))
      if (row['name'] is String)
        _fields(row, ['name', 'description', 'agent', 'source']),
  ];

  static String projectPath(String dir, String path) {
    final root = _directory(dir);
    final prefix = root == '/' ? '/' : '$root/';
    if (path.startsWith(prefix)) path = path.substring(prefix.length);
    while (path.startsWith('./')) {
      path = path.substring(2);
    }
    if (path.contains('\\') ||
        path.contains('://') ||
        _controls.hasMatch(path) ||
        path.split('/').any((v) => v.isEmpty || v == '.' || v == '..')) {
      throw const EngineException('只能预览当前项目内的文件。');
    }
    return path;
  }

  Future<List<_Row>> files(String dir, String folder) async {
    final path = folder.isEmpty ? '.' : projectPath(dir, folder);
    final rows = _rows(await _request(dir, '/file', query: {'path': path}));
    final list = <_Row>[];
    for (final row in rows) {
      final name = row['name'];
      if (name is! String ||
          name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\') ||
          _controls.hasMatch(name) ||
          !const ['directory', 'file'].contains(row['type']))
        continue;
      list.add({
        ..._fields(row, ['name', 'type', 'ignored']),
        'path': folder.isEmpty ? name : '$path/$name',
      });
    }
    list.sort(
      (a, b) => a['type'] == b['type']
          ? (a['name'] as String).toLowerCase().compareTo(
              (b['name'] as String).toLowerCase(),
            )
          : a['type'] == 'directory'
          ? -1
          : 1,
    );
    return list;
  }

  Future<_Row> fileContent(String dir, String path) async {
    final row = _object(
      await _request(
        dir,
        '/file/content',
        query: {'path': projectPath(dir, path)},
      ),
    );
    if (row['type'] != 'text' ||
        row['encoding'] == 'base64' ||
        row['content'] is! String) {
      throw const EngineException('此文件不支持文本预览。');
    }
    return _fields(row, ['content', 'diff']);
  }

  Future<String?> currentBranch(String dir) async {
    final item = await _request(dir, '/vcs');
    if (item is! _Row) return null;
    final branch = item['branch'];
    if (branch is! String ||
        branch.trim().isEmpty ||
        branch.length > 512 ||
        _controls.hasMatch(branch))
      return null;
    return branch;
  }

  Future<List<_Row>> changedFiles(String dir) async {
    final result = <_Row>[];
    for (final row in _rows(await _request(dir, '/file/status'))) {
      if (row['path'] is! String) continue;
      try {
        result.add({
          'path': projectPath(dir, row['path']),
          ..._fields(row, ['added', 'removed', 'status']),
        });
      } on EngineException {
        continue;
      }
    }
    return result;
  }

  Future<String> canonical(String dir) async {
    final path = _object(await _request(dir, '/path'))['directory'];
    if (path is! String) throw _badData;
    return _directory(path);
  }

  Future<List<_Row>> messages(
    String dir,
    String id, {
    String? before,
    void Function(String?)? onCursor,
  }) async {
    final rows = _rows(
      await _request(
        dir,
        '/session/${_identifier(id)}/message',
        query: {'limit': '36', if (before != null) 'before': before},
        onCursor: onCursor,
      ),
    );
    return [
      for (final row in rows)
        {'info': _object(row['info']), 'parts': _rows(row['parts'])},
    ];
  }

  static const effortLabels = <String, String>{
    'none': '关闭',
    'minimal': '极低',
    'low': '低',
    'medium': '中',
    'high': '高',
    'xhigh': '超高',
    'max': '最高',
  };
  // Keep only approved choice names from the live Codeo provider response.
  // Never copy SDK settings, request bodies or provider credentials into UI.
  final _efforts = <(String, String, String), Set<String>>{};
  final _published = <String, int>{};
  int _catalogQuery = 0;

  /// Provider objects may include credentials, options, HTTP headers and raw
  /// environment variables. Never return a provider object or model object.
  Future<List<_Row>> models(String dir) async {
    final request = ++_catalogQuery;
    final data = _object(await _request(dir, '/provider'));
    final providers = _rows(data['all']);
    final defaults = data['default'] is _Row
        ? data['default'] as _Row
        : <String, dynamic>{};
    final connected = data['connected'];
    final result = <_Row>[];
    final native = <_Row>[];
    for (final provider in providers) {
      final pid = provider['id'];
      if (pid is! String ||
          (!_injected.contains(pid) && !(_codeo && pid == 'phanthy')))
        continue;
      if (connected is List && !connected.contains(pid)) continue;
      if (pid == 'phanthy' && connected is! List) continue;
      final entries = provider['models'];
      if (entries is! _Row) continue;
      for (final entry in entries.entries) {
        final model = entry.value;
        if (model is! _Row || model['status'] == 'deprecated') continue;
        final mid = entry.key;
        if (mid.isEmpty || _controls.hasMatch(mid)) continue;
        final rawName = model['name'];
        final name = rawName is String
            ? rawName.replaceFirst('(latest)', '').trim()
            : '';
        final limit = model['limit'];
        final variants = model['variants'];
        final levels = <String>[
          if (variants is _Row)
            for (final level in effortLabels.keys)
              if (variants[level] is _Row &&
                  variants[level]['disabled'] != true)
                level,
        ];
        (pid == 'phanthy' ? native : result).add({
          'providerID': pid,
          'modelID': mid,
          'name': name.isNotEmpty ? name : mid,
          'isDefault': defaults[pid] == mid,
          if (levels.isNotEmpty) 'variants': levels,
          if (limit is _Row && limit['context'] is int)
            'context': limit['context'],
        });
      }
    }
    final rows = result.isNotEmpty ? result : native;
    final directory = _directory(dir);
    if ((_published[directory] ?? 0) > request)
      throw const EngineException('模型目录已更新，请重新打开选择器。');
    _published[directory] = request;
    _efforts.removeWhere((key, _) => key.$1 == directory);
    for (final row in rows) {
      _efforts[(
        directory,
        row['providerID'] as String,
        row['modelID'] as String,
      )] = (row['variants'] as List<String>? ?? const [])
          .toSet();
    }
    return rows;
  }

  Future<String> create(String dir) async {
    final row = _object(await _request(dir, '/session', post: true, body: {}));
    final id = row['id'];
    if (id is! String) throw _badData;
    return _identifier(id);
  }

  Future<void> send(
    String dir,
    String id,
    String text, {
    String? providerID,
    String? modelID,
    String? agent,
    String? variant,
  }) async {
    if ((providerID == null) != (modelID == null) ||
        modelID == '' ||
        (providerID != null &&
            !_injected.contains(providerID) &&
            !(_codeo && providerID == 'phanthy'))) {
      throw const EngineException('请选择当前 Phanthy 目录中的模型。');
    }
    final path = _directory(dir);
    if (providerID != null &&
        _published.containsKey(path) &&
        !_efforts.containsKey((path, providerID, modelID))) {
      throw const EngineException('该模型已不在当前项目的官方目录中，请重新选择。');
    }
    if (variant != null &&
        (providerID == null ||
            modelID == null ||
            _efforts[(_directory(dir), providerID, modelID)]?.contains(
                  variant,
                ) !=
                true)) {
      throw const EngineException('当前模型未提供该思考深度，请重新选择。');
    }
    // A timeout does not imply the server rejected the message. Never replay it.
    await _request(
      dir,
      '/session/${_identifier(id)}/prompt_async',
      post: true,
      body: {
        if (providerID != null)
          'model': {'providerID': providerID, 'modelID': modelID},
        if (agent != null && agent.isNotEmpty) 'agent': agent,
        if (variant != null) 'variant': variant,
        'parts': [
          {'type': 'text', 'text': text},
        ],
      },
    );
  }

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
    final path = _directory(dir);
    if (_projectCommands[path]?.contains(command) != true ||
        command.isEmpty ||
        command.length > 120 ||
        RegExp(r'[\s/\\\x00-\x1f]').hasMatch(command)) {
      throw const EngineException('命令不在当前项目的官方列表中。');
    }
    if ((modelID == null) != (providerID == null) ||
        (providerID != null &&
            (!_injected.contains(providerID) &&
                    !(_codeo && providerID == 'phanthy') ||
                !_efforts.containsKey((path, providerID, modelID)))) ||
        (variant != null &&
            _efforts[(path, providerID, modelID)]?.contains(variant) != true)) {
      throw const EngineException('请重新选择当前 Phanthy 目录中的模型和档位。');
    }
    await _request(
      path,
      '/session/' + _identifier(id) + '/command',
      post: true,
      timeout: const Duration(minutes: 15),
      body: {
        'command': command,
        'arguments': arguments,
        if (providerID != null) 'model': '$providerID/$modelID',
        if (agent != null && agent.isNotEmpty) 'agent': agent,
        if (variant != null) 'variant': variant,
      },
    );
  }

  Future<void> abort(String dir, String id) async {
    await _request(dir, '/session/${_identifier(id)}/abort', post: true);
  }

  Future<List<_Row>> permissions(String dir) async =>
      _rows(await _request(dir, '/permission'));

  Future<void> reply(String dir, String requestID, String answer) async {
    if (!const {'once', 'always', 'reject'}.contains(answer)) {
      throw const EngineException('请选择有效的权限答复。');
    }
    await _request(
      dir,
      '/permission/${_identifier(requestID)}/reply',
      post: true,
      body: {'reply': answer},
    );
  }

  Future<List<_Row>> questions(String dir) async =>
      _rows(await _request(dir, '/question'));

  Future<void> answer(
    String dir,
    String requestID,
    List<List<String>>? answers,
  ) async {
    final action = answers == null ? 'reject' : 'reply';
    await _request(
      dir,
      '/question/${_identifier(requestID)}/$action',
      post: true,
      body: answers == null ? null : {'answers': answers},
    );
  }

  Future<_Row> statuses(String dir) async {
    final data = _object(await _request(dir, '/session/status'));
    return {
      for (final e in data.entries)
        if (e.value is _Row)
          e.key: _fields(e.value, ['type', 'attempt', 'next']),
    };
  }

  Future<List<_Row>> agents(String dir) async {
    final list = _rows(await _request(dir, '/agent'));
    return [
      for (final agent in list)
        if (agent['hidden'] != true && agent['name'] is String)
          _fields(agent, ['name', 'description', 'mode', 'color']),
    ];
  }

  Future<_Row> mcp(String dir) async {
    final data = _object(await _request(dir, '/mcp'));
    return {
      for (final e in data.entries)
        if (e.value is _Row && e.value['status'] is String)
          e.key: {'status': e.value['status']},
    };
  }

  Future<List<String>> plugins(String dir) async {
    final list = _object(await _request(dir, '/config'))['plugin'];
    if (list == null) return [];
    if (list is! List) throw _badData;
    final names = <String>{};
    for (final spec in list) {
      final name = spec is List && spec.isNotEmpty ? spec.first : spec;
      if (name is! String || name.isEmpty || _controls.hasMatch(name)) continue;
      final safe = name.split(RegExp('[?#]')).first;
      // Remote specifiers can embed access credentials. Only expose local file
      // references or npm package names, never their options or a remote URL.
      if (safe.startsWith('file:///') ||
          safe.startsWith('/') ||
          safe.startsWith('./') ||
          safe.startsWith('../') ||
          RegExp(
            r'^(?:npm:)?(?:@[\w.-]+/)?[\w.-]+(?:@[\w~^.*+-]+)?$',
          ).hasMatch(safe)) {
        names.add(safe);
      }
    }
    return names.toList();
  }

  /// Keep the V1 envelope for live updates. Unknown events signal a refresh
  /// without passing through arbitrary provider or configuration structures.
  static _Row _event(String text) {
    final data = _object(jsonDecode(text));
    final type = data['type'];
    if (type is! String) throw _badData;
    final p = data['properties'];
    final props = <String, dynamic>{};
    if (p is _Row) {
      props.addAll(
        _fields(p, ['sessionID', 'messageID', 'partID', 'requestID', 'id']),
      );
      if (type == 'session.error' && p['error'] is _Row) {
        // Never pass provider response bodies or headers to the Flutter banner.
        props['cancelled'] = p['error']['name'] == 'MessageAbortedError';
      }
      if (type == 'message.part.delta')
        props.addAll(_fields(p, ['field', 'delta']));
      if (type == 'message.part.updated' && p['part'] is _Row)
        props['part'] = p['part'];
      if (type == 'message.updated' && p['info'] is _Row)
        props['info'] = p['info'];
      if (type.startsWith('session.') && p['info'] is _Row) {
        props['info'] = _fields(p['info'], [
          'id',
          'title',
          'directory',
          'parentID',
        ]);
      }
      if (type == 'session.status' && p['status'] is _Row) {
        props['status'] = _fields(p['status'], ['type', 'attempt', 'next']);
      }
    }
    return {'type': type, 'properties': props};
  }

  Stream<_Row> events(String dir) {
    late final StreamController<_Row> stream;
    HttpClient? socket;
    var cancelled = false;
    Future<void> read() async {
      try {
        final client = socket = _client();
        final response = await _open(
          client,
          dir,
          '/event',
          sse: true,
        ).timeout(_timeout);
        if (response.headers.contentType?.mimeType != 'text/event-stream')
          throw _badData;
        final data = StringBuffer();
        final lines = response
            .transform(utf8.decoder)
            .transform(const LineSplitter());
        await for (final line in lines.timeout(const Duration(seconds: 90))) {
          if (cancelled || _authorization == null) break;
          if (line.isEmpty) {
            if (data.isNotEmpty) {
              stream.add(_event(data.toString()));
              data.clear();
            }
          } else if (line.startsWith('data:')) {
            if (data.isNotEmpty) data.writeln();
            data.write(line.substring(line.startsWith('data: ') ? 6 : 5));
            if (data.length > _limit) throw _badData;
          }
        }
      } catch (e) {
        if (!cancelled && _authorization != null) stream.addError(_error(e));
      } finally {
        if (socket != null) _release(socket!);
        unawaited(stream.close());
      }
    }

    stream = StreamController<_Row>(
      onListen: () => unawaited(read()),
      onCancel: () {
        cancelled = true;
        if (socket != null) _release(socket!);
      },
    );
    return stream.stream;
  }

  void close() {
    _authorization = null;
    for (final client in _active.toList()) {
      _release(client);
    }
  }
}
