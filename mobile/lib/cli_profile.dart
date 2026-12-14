part of 'main.dart';

/// State belongs to the live native process, never to the Android preferences.
class _CliProfile extends ChangeNotifier {
  _CliProfile(this.agent);
  final String agent;
  final startup = <(String, String)>[];
  int removedStartup = 0;

  // Only merge adjacent plain lines from the same stream. All JSON records
  // keep their source, order and independent copy action.
  List<(String, String)> get startupGroups {
    final groups = <(String, String)>[];
    for (final (source, body) in startup) {
      if (groups.isNotEmpty &&
          groups.last.$1 == source &&
          const {
            'pcl status',
            'stdout',
            'stderr',
            'app-server',
          }.contains(source)) {
        final prev = groups.removeLast();
        groups.add((source, prev.$2 + '\n' + body));
      } else {
        groups.add((source, body));
      }
    }
    return groups;
  }

  String get startupText => startupGroups.map((v) => v.$2).join('\n\n');

  final details = <String, dynamic>{};
  final unavailable = <String>{};
  List<Data> models = [];
  final localEfforts = <String, String?>{};
  List<_SlashEntry> native = [];
  Data usage = {}, contextUsage = {};
  List<Data>? sessions;
  String? id, active, defaultId, effort, activeEffort, threadKey;
  String diff = '';
  bool automatic = true, next = false, readingSkills = false;
  Data? get model => models.where((m) => m['modelID'] == id).firstOrNull;
  String get label => model == null ? 'PCL 默认' : modelLabel(model!);
  List<String> get levels => _levels(model);
  List<String> names(String field) => (details[field] is List
      ? (details[field] as List)
            .whereType<String>()
            .map(displaySafe)
            .where((s) => s.isNotEmpty)
            .toList()
      : <String>[]);
  String field(String key) =>
      details[key] is String ? displaySafe(details[key]) : '';
  String get permissionLabel => switch (field('permissions')) {
    'on-request' => '按需询问',
    'on-failure' => '失败后询问',
    'untrusted' => '仅信任的命令免审批',
    'never' => '不询问',
    'default' => '默认',
    'acceptEdits' => '自动接受编辑',
    'plan' => '计划模式',
    'dontAsk' => '不询问',
    'bypassPermissions' => '跳过权限确认',
    _ => field('permissions'),
  };
  String get sandboxLabel => switch (field('sandbox')) {
    'readOnly' => '只读',
    'workspaceWrite' => '工作区可写',
    'dangerFullAccess' => '完全访问',
    'externalSandbox' => '外部沙箱',
    _ => field('sandbox'),
  };
  void accept(Data e) {
    switch (e['type']) {
      case 'startup':
        final content = e['text'];
        if (content is String && content.isNotEmpty) {
          // Keep the original startup when system/init changes repeatedly.
          final safe = displaySafe(content);
          var length = startup.fold<int>(
            safe.length,
            (n, x) => n + x.$2.length,
          );
          while (startup.isNotEmpty &&
              (startup.length >= 60 || length > 768 * 1024)) {
            final update = startup.indexWhere(
              (item) => item.$1 == 'system/init',
            );
            length -= startup.removeAt(update < 0 ? 0 : update).$2.length;
            removedStartup++;
          }
          startup.add((
            displaySafe(e['source'] is String ? e['source'] : 'CLI'),
            safe,
          ));
        }
      case 'details':
        for (final key in [
          'agents',
          'style',
          'version',
          'tools',
          'mcp',
          'plugins',
          'sandbox',
          'permissions',
        ]) {
          if (e.containsKey(key)) {
            details[key] = e[key];
            unavailable.remove(key);
          }
        }
      case 'models':
        final available = e['models'];
        if (available is List)
          models = available
              .whereType<Data>()
              .where(
                (m) =>
                    m['modelID'] is String &&
                    m['providerID'] == 'phanthy_launcher',
              )
              .toList();
      case 'modelState':
        id = e['model'] as String?;
        active = e['activeModel'] as String?;
        activeEffort = e['activeEffort'] as String?;
        threadKey = e['threadKey'] as String?;
        defaultId = e['defaultModel'] as String?;
        effort = e['effort'] as String?;
        automatic = e['automatic'] == true;
        next = e['next'] == true;
      case 'commands':
        readingSkills = false;
        unavailable.remove('skills');
        if (e['commands'] is List) {
          native = [
            for (final row in (e['commands'] as List).whereType<Data>())
              if (row['name'] is String && (row['name'] as String).isNotEmpty)
                _SlashEntry(
                  row['name'],
                  displaySafe(row['description'] as String? ?? ''),
                  source: row['source'] == 'terminal'
                      ? '仅终端'
                      : agent == 'claude'
                      ? 'Claude Code'
                      : '技能',
                  hint: displaySafe(row['hint'] as String? ?? ''),
                ),
          ];
        }
      case 'sessions':
        unavailable.remove('sessions');
        if (e['sessions'] is List)
          sessions = (e['sessions'] as List)
              .whereType<Data>()
              .where((s) => s['key'] is String && s['title'] is String)
              .toList();
      case 'context':
        unavailable.remove('context');
        if (e['values'] is Data) contextUsage = e['values'];
      case 'usage':
        if (e['usage'] is Data) usage = e['usage'];
      case 'diff':
        if (e['text'] is String) diff = displaySafe(e['text']);
      case 'unavailable':
        if (e['category'] is String) unavailable.add(e['category']);
        if (e['category'] == 'skills') readingSkills = false;
      default:
        return;
    }
    notifyListeners();
  }

  List<_SlashEntry> get commands {
    final builtins = [
      ..._localCommands,
      const _SlashEntry('output', '查看启动原文与初始化信息'),
      if (agent == 'claude') const _SlashEntry('context', '从本机程序读取上下文摘要'),
      _SlashEntry(
        'resume',
        agent == 'claude' ? '在官方终端选择历史会话' : '恢复同项目的 Codex 会话',
      ),
      const _SlashEntry('skills', '浏览可用技能和原生命令'),
      if (levels.isNotEmpty) const _SlashEntry('effort', '选择思考深度'),
      if (agent == 'codex') ...[
        const _SlashEntry('compact', '压缩当前对话上下文', source: 'Codex'),
        const _SlashEntry(
          'review',
          '检查未提交改动，或指定审查要求',
          source: 'Codex',
          hint: '[审查要求]',
        ),
        const _SlashEntry('diff', '查看最近一次返回的文件差异'),
      ],
      const _SlashEntry('mcp', '查看 MCP 服务'),
      const _SlashEntry('plugins', '查看插件'),
      if (agent == 'claude') const _SlashEntry('agents', '查看子代理'),
      const _SlashEntry('clear', '结束当前会话并新建'),
      const _SlashEntry('new', '在当前项目开始新会话'),
      const _SlashEntry('terminal', '切换到原版终端'),
      const _SlashEntry('exit', '结束本次对话'),
    ];
    final items = {for (final e in builtins) e.name: e};
    for (final e in native) {
      items.putIfAbsent(e.name, () => e);
    }
    items.putIfAbsent(
      'usage',
      () => const _SlashEntry('usage', '查看最近返回的 Token 用量'),
    );
    const first = [
      'model',
      'status',
      'compact',
      'review',
      'context',
      'skills',
      'resume',
      'help',
      'output',
    ];
    return [
      for (final key in first)
        if (items[key] != null) items[key]!,
      for (final item in items.values)
        if (!first.contains(item.name)) item,
    ];
  }
}

const _detailTitles = <String, String>{
  'context': '上下文摘要',
  'status': '会话状态',
  'output': '启动输出',
  'usage': 'Token 用量',
  'diff': '最近的变更',
  'agents': '子代理',
  'plugins': '插件',
  'mcp': 'MCP 服务',
};

class _CliFacts extends StatelessWidget {
  const _CliFacts({
    required this.info,
    required this.p,
    required this.dir,
    required this.name,
    required this.kind,
    required this.reload,
  });
  final _CliProfile info;
  final Prefs p;
  final String dir, name, kind;
  final VoidCallback reload;
  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: info,
    builder: (context, _) {
      final cs = colors(c);
      final title = _detailTitles[kind] ?? '会话状态';
      final items = <Widget>[];
      Widget pair(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 4,
              child: Text(
                label,
                style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 6,
              child: SelectableText(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      );
      Widget literal(String source, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Surface(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(15, 3, 8, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        source,
                        style: TextStyle(
                          color: cs.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => _copyValue(c, value),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: '复制原文',
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 7),
                  child: SelectableText(
                    value,
                    style: TextStyle(
                      fontFamily: p.mono,
                      fontSize: p.codeSize,
                      height: 1.55,
                    ),
                    textScaler: PocketTextScaler.code(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (kind == 'output') {
        return Scaffold(
          appBar: AppBar(
            title: Text(title),
            actions: [
              if (info.startup.isNotEmpty)
                IconButton(
                  tooltip: '复制全部输出',
                  icon: const Icon(Icons.copy_all_rounded),
                  onPressed: () => _copyValue(c, info.startupText),
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: _StartupLog(
              p: p,
              info: info,
              ready: info.startup.isNotEmpty,
              summary: Text(
                '启动文字与初始化字段已隐藏账号和凭据。完整终端画面可用 /terminal 查看。',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
          ),
        );
      } else if (kind == 'context') {
        final data = info.contextUsage;
        if (info.unavailable.contains('context')) {
          items.add(const _PanelHint('官方程序暂时没有提供上下文摘要。'));
        } else if (data.isEmpty) {
          items.add(const _PanelHint('等待本机上下文摘要…'));
        } else {
          final used = data['totalTokens'],
              max = data['maxTokens'],
              percentage = data['percentage'];
          items.add(
            group([
              if (used is int) pair('已用', _usageNumber(used)),
              if (max is int) pair('上限', _usageNumber(max)),
              if (percentage is num)
                pair('占用比例', percentage.toStringAsFixed(1) + '%'),
            ]),
          );
          items.add(
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                '来自 Claude Code 的本地摘要，可能包含估计值。',
                style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
              ),
            ),
          );
        }
      } else if (kind == 'diff') {
        items.add(
          info.diff.isEmpty
              ? const _PanelHint('当前会话尚未返回差异。')
              : literal('turn/diff/updated', info.diff),
        );
      } else if (['plugins', 'agents', 'mcp'].contains(kind)) {
        final names = info.names(kind);
        if (names.isEmpty) {
          items.add(
            _PanelHint(
              info.unavailable.contains(kind)
                  ? '官方程序暂时没有提供此列表。'
                  : info.details.containsKey(kind)
                  ? '官方程序没有返回可显示的条目。'
                  : kind == 'mcp' || kind == 'plugins' && info.agent == 'codex'
                  ? '正在读取本机程序…'
                  : '程序尚未返回此列表。部分信息会在首次对话时出现。',
            ),
          );
        } else {
          items.add(
            group([
              for (final entry in names)
                ListTile(
                  leading: Icon(Icons.extension_outlined, color: cs.primary),
                  title: SelectableText(entry),
                ),
            ]),
          );
        }
      } else {
        if (kind == 'status') {
          final active = info.models
              .where((m) => m['modelID'] == info.active)
              .firstOrNull;
          final defaultModel = info.models
              .where((m) => m['modelID'] == info.defaultId)
              .firstOrNull;
          items.add(
            group([
              pair(
                '官方程序',
                name +
                    (info.field('version').isEmpty
                        ? ''
                        : ' ' + info.field('version')),
              ),
              pair('工作目录', displaySafe(dir)),
              pair(
                '启动方式',
                'PCL · ' +
                    (info.agent == 'claude' ? 'stream-json' : 'app-server'),
              ),
              if (defaultModel != null)
                pair('PCL 默认模型', modelLabel(defaultModel)),
              if (info.next && active != null) pair('当前模型', modelLabel(active)),
              pair(info.next ? '下一轮模型' : '所选模型', info.label),
              if (info.next && info.activeEffort != null)
                pair(
                  '当前思考深度',
                  Engine.effortLabels[info.activeEffort] ?? info.activeEffort!,
                ),
              if (info.effort != null)
                pair(
                  info.next ? '下一轮思考深度' : '思考深度',
                  Engine.effortLabels[info.effort] ?? info.effort!,
                )
              else if (info.agent == 'codex' && info.levels.isNotEmpty)
                pair(info.next ? '下一轮思考深度' : '思考深度', '按会话设置'),
              if (info.model?['context'] is int)
                pair('目录上下文', info.model!['context'].toString() + ' tokens'),
              if (info.field('permissions').isNotEmpty)
                pair('审批策略', info.permissionLabel),
              if (info.field('sandbox').isNotEmpty)
                pair('沙箱', info.sandboxLabel),
              if (info.field('style').isNotEmpty)
                pair('输出样式', info.field('style')),
              pair('可用命令', info.commands.length.toString()),
            ]),
          );
          items.add(section(c, '最近返回的用量'));
        }
        if (info.usage.isEmpty) {
          items.add(
            const Surface(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text('官方程序尚未返回用量。'),
              ),
            ),
          );
        } else {
          const fields = {
            'input': '输入',
            'output': '输出',
            'reasoning': '推理',
            'cached': '缓存读取',
            'write': '缓存写入',
            'total': '合计',
            'window': '上下文上限',
          };
          items.add(
            group([
              for (final e in fields.entries)
                if (info.usage[e.key] is int)
                  pair(e.value, _usageNumber(info.usage[e.key])),
            ]),
          );
          items.add(
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '仅显示程序返回的数字，分项可能重叠。',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
            ),
          );
        }
        if (kind == 'status' && info.names('tools').isNotEmpty) {
          items.add(section(c, '可用工具'));
          items.add(
            Surface(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(info.names('tools').join(' · ')),
              ),
            ),
          );
        }
      }
      return Scaffold(
        appBar: AppBar(
          title: Text(title),
          actions: [
            if (kind == 'context' ||
                kind == 'mcp' ||
                kind == 'plugins' && info.agent == 'codex')
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: '刷新列表',
                onPressed: reload,
              ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
            children: items,
          ),
        ),
      );
    },
  );
}

class _HistoryPicker extends StatelessWidget {
  const _HistoryPicker(this.info, this.dir, this.refresh);
  final _CliProfile info;
  final String dir;
  final VoidCallback refresh;
  String stamp(Data row) {
    final time = row['updated'];
    if (time is! int || time < 1 || time > 8640000000000) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(time * 1000);
    return d.year.toString() +
        '年' +
        d.month.toString() +
        '月' +
        d.day.toString() +
        '日  ' +
        d.hour.toString().padLeft(2, '0') +
        ':' +
        d.minute.toString().padLeft(2, '0');
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: AppBar(
      title: const Text('恢复会话'),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh),
          onPressed: refresh,
          tooltip: '刷新会话',
        ),
      ],
    ),
    body: SafeArea(
      top: false,
      child: ListenableBuilder(
        listenable: info,
        builder: (ctx, _) {
          final list = info.sessions;
          if (info.unavailable.contains('sessions'))
            return _PanelHint('无法读取 Codex 历史。', retry: refresh);
          if (list == null)
            return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) return const _PanelHint('本项目没有可恢复的 PCL 会话。');
          return ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: list.length + 1,
            itemBuilder: (context, index) {
              if (index == 0)
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
                  child: Text(
                    displaySafe(dir) + '\n只列出最近 50 项中的本项目 PCL 会话。运行中的任务不会显示。',
                    style: TextStyle(
                      color: colors(c).onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                );
              final item = list[index - 1];
              return Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Surface(
                  child: ListTile(
                    title: Text(
                      displaySafe(item['title']),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: stamp(item).isEmpty ? null : Text(stamp(item)),
                    leading: Icon(
                      Icons.history_rounded,
                      color: colors(c).primary,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.pop(c, item),
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}
