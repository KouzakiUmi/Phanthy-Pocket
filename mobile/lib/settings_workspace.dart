part of 'main.dart';

// Presentation defaults are scoped to this app, guest type and project. Store
// identifiers only. Never persist provider options, command bodies or secrets.
String _scope(Prefs p, String dir) => (p.shared ? 'shared:' : 'local:') + dir;

Data _defaultsMap(Prefs p) {
  try {
    final data = jsonDecode(p.data['chatDefaults'] ?? '{}');
    if (data is Data) return data;
  } on FormatException {}
  return {};
}

Data _savedDefaults(Prefs p, String dir) {
  final saved = _defaultsMap(p)[_scope(p, dir)];
  return saved is Data ? saved : {};
}

typedef _NewChat = ({Data? model, String? agent, String? effort});

List<String> _levels(Data? model) => (model?['variants'] as List? ?? const [])
    .whereType<String>()
    .where(Engine.effortLabels.containsKey)
    .toList();

_NewChat _resolveDefaults(Data saved, List<Data> models, List<Data> agents) {
  final model = models
      .where(
        (m) =>
            m['providerID'] == saved['providerID'] &&
            m['modelID'] == saved['modelID'],
      )
      .firstOrNull;
  final agent = agents
      .where((a) => a['name'] == saved['agent'] && a['mode'] != 'subagent')
      .firstOrNull;
  return (
    model: model,
    agent: agent?['name'] as String?,
    effort: _levels(model).where((v) => v == saved['variant']).firstOrNull,
  );
}

Future<List<Data>?> _readChoices(Future<List<Data>> Function() load) async {
  try {
    return await load();
  } catch (_) {
    return null;
  }
}

Future<void> applyChatDefaults(
  Prefs p,
  String dir,
  void Function(Data? model, String? agent, String? effort) apply,
) async {
  final saved = _savedDefaults(p, dir);
  final api = p.engine;
  if (api == null || saved.isEmpty) return;
  final (models, agents) = await (
    saved['modelID'] is String
        ? _readChoices(() => api.models(dir))
        : Future.value(<Data>[]),
    saved['agent'] is String
        ? _readChoices(() => api.agents(dir))
        : Future.value(<Data>[]),
  ).wait;
  final next = _resolveDefaults(saved, models ?? [], agents ?? []);
  apply(next.model, next.agent, next.effort);
}

class _WorkspaceSettings extends StatefulWidget {
  const _WorkspaceSettings(this.p);
  final Prefs p;
  @override
  State<_WorkspaceSettings> createState() => _WorkspaceSettingsState();
}

class _WorkspaceSettingsState extends State<_WorkspaceSettings> {
  Prefs get p => widget.p;
  late final dir = p.directory;
  List<Data>? models, agents;
  bool loading = false, saving = false;
  @override
  void initState() {
    super.initState();
    if (p.engine != null) refresh();
  }

  Future<void> refresh() async {
    if (loading || saving) return;
    setState(() => loading = true);
    final api = p.engine!;
    final (m, a) = await (
      _readChoices(() => api.models(dir)),
      _readChoices(() => api.agents(dir)),
    ).wait;
    if (mounted)
      setState(() {
        models = m;
        agents = a;
        loading = false;
      });
  }

  // Mutate only the selected field; a failure loading a different catalog
  // must not reset its stored preference.
  Future<void> save(Data changes, {bool clear = false}) async {
    if (saving || !mounted) return;
    final all = _defaultsMap(p);
    final scope = _scope(p, dir);
    final next = <String, dynamic>{..._savedDefaults(p, dir), ...changes}
      ..removeWhere((_, v) => v == null);
    if (clear || next.isEmpty) {
      all.remove(scope);
    } else {
      all[scope] = next;
    }
    final encoded = jsonEncode(all);
    if (encoded.length > 65536) {
      note(context, '本机默认值已满，请先清除不用的项目默认值。');
      return;
    }
    setState(() => saving = true);
    try {
      // Write through before displaying a successfully saved preference.
      await bridge.invokeMethod<void>('save', {
        'key': 'chatDefaults',
        'value': encoded,
      });
      p.data['chatDefaults'] = encoded;
      if (mounted) note(context, clear ? '已清除此项目的默认值' : '已保存，下一次新建会话时生效');
    } catch (_) {
      if (mounted) note(context, '未能保存默认值，请重试。');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> pickModel(_NewChat now) async {
    final choice = await chooseModel(context, p, models!, now.model);
    if (choice == null || !mounted) return;
    final value = models!.where((m) => _modelKey(m) == choice).firstOrNull;
    await save({
      'modelID': value?['modelID'],
      'providerID': value?['providerID'],
      'variant': value == now.model ? now.effort : null,
    });
  }

  Future<void> pickAgent(_NewChat now) async {
    final choice = await chooseOne(context, '默认智能体', {
      '': '由 Codeo 选择',
      for (final a in agents!)
        if (a['mode'] != 'subagent') a['name'] as String: a['name'] as String,
    }, now.agent ?? '');
    if (choice != null) await save({'agent': choice.isEmpty ? null : choice});
  }

  Future<void> pickEffort(_NewChat now) async {
    if (now.model == null) {
      await pickModel(now);
      if (!mounted) return;
      now = _resolveDefaults(
        _savedDefaults(p, dir),
        models ?? [],
        agents ?? [],
      );
      if (now.model == null) return;
    }
    final levels = _levels(now.model);
    if (levels.isEmpty) {
      note(context, '这个模型没有可选的思考档位。');
      return;
    }
    final choice = await chooseOne(context, '默认思考深度', {
      '': '跟随模型默认',
      for (final level in levels) level: Engine.effortLabels[level]!,
    }, now.effort ?? '');
    if (choice != null) await save({'variant': choice.isEmpty ? null : choice});
  }

  Future<void> pickOrder(ModelOrder order) async {
    final choice = await chooseOne(context, '模型排序', {
      for (final entry in _orderNames.entries) entry.key.name: entry.value,
    }, order.name);
    if (choice == null || !mounted) return;
    try {
      await p.change('modelOrder', choice);
    } catch (_) {
      if (mounted) note(context, '本次排序已生效，未能保存为偏好。');
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = colors(context);
    final connected = p.engine != null;
    final saved = _savedDefaults(p, dir);
    final values = _resolveDefaults(saved, models ?? [], agents ?? []);
    final order =
        ModelOrder.values
            .where((o) => o.name == p.data['modelOrder'])
            .firstOrNull ??
        ModelOrder.family;
    final active = !loading && !saving;
    final missing =
        (models != null && saved['modelID'] != null && values.model == null) ||
        (agents != null && saved['agent'] != null && values.agent == null) ||
        (models != null && saved['variant'] != null && values.effort == null);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          MediaQuery.sizeOf(context).width <
                  144 + MediaQuery.textScalerOf(context).scale(166)
              ? '工作区设置'
              : 'Codeo 工作区设置',
        ),
        actions: [
          if (connected)
            IconButton(
              tooltip: '刷新工作区设置',
              icon: const Icon(Icons.refresh),
              onPressed: active ? refresh : null,
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: cs.panel,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    connected ? (p.shared ? '共享工作区' : '独立工作区') : '尚未进入工作区',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (connected)
                    SelectableText(
                      dir,
                      style: TextStyle(
                        fontFamily: p.mono,
                        color: cs.panelDetail,
                      ),
                    )
                  else ...[
                    Text(
                      p.shared
                          ? '先在工作台连接共享环境，再从工作区的设置查看模型、智能体、插件与 MCP。'
                          : '先在工作台选择 Phanthy Code 并启动工作区，再从工作区的设置查看模型、智能体、插件与 MCP。',
                      style: TextStyle(color: cs.panelDetail),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => exitTo('home'),
                      icon: const Icon(Icons.arrow_back),
                      label: const Text('返回工作台'),
                    ),
                  ],
                ],
              ),
            ),
            if (connected) ...[
              section(context, '新会话默认值'),
              if (loading || saving)
                const LinearProgressIndicator(minHeight: 2),
              if (!loading && (models == null || agents == null))
                TextButton.icon(
                  onPressed: active ? refresh : null,
                  icon: const Icon(Icons.refresh),
                  label: const Text('部分选项读取失败，点此重试'),
                ),
              group([
                ListTile(
                  leading: Icon(Icons.auto_awesome_outlined, color: cs.primary),
                  title: const Text('默认模型'),
                  subtitle: Text(
                    models == null
                        ? (loading ? '正在读取…' : '暂不可用')
                        : values.model == null
                        ? '自动选择'
                        : modelLabel(values.model!),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: active && models != null,
                  onTap: () => pickModel(values),
                ),
                ListTile(
                  leading: Icon(Icons.psychology_outlined, color: cs.primary),
                  title: const Text('思考深度'),
                  subtitle: Text(
                    Engine.effortLabels[values.effort] ??
                        (values.model == null ? '选择模型后可设置' : '跟随模型默认'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: active && models != null,
                  onTap: () => pickEffort(values),
                ),
                ListTile(
                  leading: Icon(Icons.person_outline, color: cs.primary),
                  title: const Text('默认智能体'),
                  subtitle: Text(
                    agents == null
                        ? (loading ? '正在读取…' : '暂不可用')
                        : values.agent ?? '由 Codeo 选择',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: active && agents != null,
                  onTap: () => pickAgent(values),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 0),
                child: Text(
                  missing
                      ? '部分已保存选项不在当前目录中，新会话会改用官方默认值。'
                      : '只用于此项目之后新建的会话，不会改变当前对话或项目配置。',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              if (saved.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.restore),
                    onPressed: active ? () => save({}, clear: true) : null,
                    label: const Text('清除此项目的默认值'),
                  ),
                ),
            ],
            section(context, '模型与扩展'),
            group([
              item(
                context,
                Icons.sort_rounded,
                '模型排序',
                () => pickOrder(order),
                detail: _orderNames[order],
              ),
              if (connected)
                for (final catalog in _Catalog.values)
                  item(
                    context,
                    catalog.icon,
                    catalog.title,
                    () => push(context, _CatalogPage(p, catalog)),
                  ),
            ]),
            if (connected) ...[
              section(context, '官方界面'),
              group([
                item(
                  context,
                  Icons.open_in_browser,
                  '打开官方网页界面',
                  () => openWeb(context, dir),
                  detail: '点顶部「网页设置」或网页侧栏的设置，可管理快捷键和提供商。',
                ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

enum _Catalog {
  models('可用模型', Icons.auto_awesome_outlined, '模型 model 思考深度 上下文'),
  agents('智能体与子代理', Icons.groups_outlined, '智能体 agent 子代理'),
  skills('技能', Icons.bolt_outlined, '技能 skill'),
  commands('命令', Icons.terminal_rounded, '命令 command 斜杠'),
  plugins('插件', Icons.extension_outlined, '插件 plugin'),
  mcp('MCP 服务', Icons.hub_outlined, 'MCP 服务 连接状态');

  const _Catalog(this.title, this.icon, this.keywords);
  final String title, keywords;
  final IconData icon;
}

typedef _CatalogRow = ({String title, String detail, String copy});

class _CatalogPage extends StatefulWidget {
  const _CatalogPage(this.p, this.catalog);
  final Prefs p;
  final _Catalog catalog;
  @override
  State<_CatalogPage> createState() => _CatalogPageState();
}

class _CatalogPageState extends State<_CatalogPage> {
  _Catalog get catalog => widget.catalog;
  String query = '';
  late Future<List<_CatalogRow>> content = read();

  Future<List<_CatalogRow>> read() async {
    final p = widget.p;
    final api = p.engine!;
    final dir = p.directory;
    switch (catalog) {
      case _Catalog.models:
        final order =
            ModelOrder.values
                .where((o) => o.name == p.data['modelOrder'])
                .firstOrNull ??
            ModelOrder.family;
        return [
          for (final m in orderModels(await api.models(dir), order))
            (
              title: modelLabel(m),
              detail: [
                if (m['isDefault'] == true) '官方默认',
                if (m['context'] is int) '上下文 ' + m['context'].toString(),
                if (_levels(m).isNotEmpty)
                  '思考 ' +
                      _levels(m).map((s) => Engine.effortLabels[s]!).join('、'),
              ].join(' · '),
              copy: m['modelID'] as String,
            ),
        ];
      case _Catalog.agents:
        return [
          for (final a in await api.agents(dir))
            (
              title: a['name'] as String,
              detail: switch (a['mode']) {
                'subagent' => '子代理',
                'all' => '主智能体与子代理',
                _ => '主智能体',
              },
              copy: a['name'] as String,
            ),
        ];
      case _Catalog.mcp:
        return [
          for (final m in (await api.mcp(dir)).entries)
            (
              title: m.key,
              detail: switch (m.value['status']) {
                'connected' => '已连接',
                'connecting' => '正在连接',
                'disabled' => '已停用',
                'failed' => '连接失败',
                'needs_auth' => '需要登录',
                'needs_client_registration' => '需要注册客户端',
                'disconnected' => '未连接',
                _ => '状态未知',
              },
              copy: m.key,
            ),
        ];
      case _Catalog.plugins:
        return [
          for (final plugin in await api.plugins(dir))
            (
              title: plugin,
              detail:
                  plugin.startsWith('/') ||
                      plugin.startsWith('./') ||
                      plugin.startsWith('../') ||
                      plugin.startsWith('file:///')
                  ? '本地插件'
                  : '已配置',
              copy: plugin,
            ),
        ];
      case _Catalog.skills:
      case _Catalog.commands:
        final commands = catalog == _Catalog.commands;
        final items = commands
            ? await api.commands(dir)
            : await api.skills(dir);
        return [
          for (final item in items)
            (
              title: (commands ? '/' : '') + item['name'],
              detail: item['description'] is String ? item['description'] : '',
              copy: (commands ? '/' : '') + item['name'],
            ),
        ];
    }
  }

  Future<void> copy(String value) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted)
        note(context, catalog == _Catalog.models ? '模型 ID 已复制' : '已复制');
    } catch (_) {
      if (mounted) note(context, '未能复制，请稍后再试。');
    }
  }

  void reload() => setState(() => content = read());

  @override
  Widget build(BuildContext context) {
    final cs = colors(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(catalog.title),
        actions: [
          IconButton(
            tooltip: '刷新目录',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: reload,
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: TextField(
                key: const ValueKey('catalog-query'),
                decoration: InputDecoration(
                  hintText: '搜索' + catalog.title,
                  prefixIcon: const Icon(Icons.search_rounded),
                ),
                onChanged: (value) =>
                    setState(() => query = value.trim().toLowerCase()),
              ),
            ),
            Expanded(
              child: FutureBuilder<List<_CatalogRow>>(
                future: content,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done)
                    return const Center(child: CircularProgressIndicator());
                  if (snapshot.hasError)
                    return Center(
                      child: TextButton.icon(
                        onPressed: reload,
                        icon: const Icon(Icons.refresh),
                        label: const Text('读取失败，点此重试'),
                      ),
                    );
                  final rows = snapshot.requireData;
                  final visible = rows
                      .where(
                        (r) => (r.title + ' ' + r.detail + ' ' + r.copy)
                            .toLowerCase()
                            .contains(query),
                      )
                      .toList();
                  if (visible.isEmpty)
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          rows.isEmpty
                              ? 'Codeo 未返回可显示的' + catalog.title + '。'
                              : '没有匹配的结果。',
                        ),
                      ),
                    );
                  return ListView.separated(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                    itemCount: visible.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (c, i) {
                      final row = visible[i];
                      final details = [
                        if (row.title != row.copy) row.copy,
                        if (row.detail.isNotEmpty) row.detail,
                      ].join('\n');
                      return Surface(
                        child: ListTile(
                          title: SelectableText(row.title),
                          subtitle: details.isEmpty
                              ? null
                              : SelectableText(
                                  details,
                                  style: Theme.of(c).textTheme.bodySmall
                                      ?.copyWith(color: cs.onSurfaceVariant),
                                ),
                          trailing: IconButton(
                            tooltip: catalog == _Catalog.models
                                ? '复制模型 ID'
                                : '复制名称',
                            icon: Icon(
                              Icons.copy_rounded,
                              color: cs.primary,
                              size: 18,
                            ),
                            onPressed: () => copy(row.copy),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
