part of 'main.dart';

// Only read local Codeo endpoints in these views. No shell, URL launch or file edits.
Future<void> _copyValue(
  BuildContext c,
  String value, [
  String what = '内容',
]) async {
  try {
    await Clipboard.setData(ClipboardData(text: value));
    if (c.mounted) note(c, '已复制' + what);
  } catch (_) {
    if (c.mounted) note(c, '复制失败，可长按文字选择。');
  }
}

Future<String?> _renameSession(
  BuildContext c,
  Engine engine,
  String dir,
  String id,
  String title,
) async {
  final editor = TextEditingController(text: title);
  final chosen = await showDialog<String>(
    context: c,
    builder: (ctx) => AlertDialog(
      title: const Text('重命名会话'),
      content: TextField(
        controller: editor,
        autofocus: true,
        maxLength: 160,
        decoration: const InputDecoration(hintText: '会话名称'),
        onSubmitted: (value) {
          if (value.trim().isNotEmpty) Navigator.pop(ctx, value.trim());
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: editor,
          builder: (context, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty
                ? null
                : () => Navigator.pop(ctx, value.text.trim()),
            child: const Text('保存'),
          ),
        ),
      ],
    ),
  );
  if (chosen == null || title == chosen || !c.mounted) return null;
  try {
    await engine.rename(dir, id, chosen);
    return chosen;
  } catch (e) {
    if (c.mounted) note(c, fault(e));
    return null;
  }
}

class _PanelHint extends StatelessWidget {
  const _PanelHint(this.text, {this.icon = Icons.inbox_outlined, this.retry});
  final String text;
  final IconData icon;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext c) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 34, color: colors(c).primary),
          const SizedBox(height: 14),
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: colors(c).onSurfaceVariant, height: 1.5),
          ),
          if (retry != null)
            TextButton.icon(
              onPressed: retry,
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
        ],
      ),
    ),
  );
}

class _ReadPage<T extends Object> extends StatefulWidget {
  const _ReadPage(
    this.title,
    this.read,
    this.render, {
    this.actions = const [],
    this.listen,
    this.embedded = false,
  });
  final bool embedded;
  final String title;
  final Future<T> Function() read;
  final Widget Function(BuildContext, T) render;
  final List<Widget> actions;
  final Stream<Data> Function()? listen;
  @override
  State<_ReadPage<T>> createState() => _ReadPageState<T>();
}

class _ReadPageState<T extends Object> extends State<_ReadPage<T>> {
  T? data;
  String? error;
  bool pending = false, dirty = false;
  Timer? tick;
  StreamSubscription<Data>? events;
  @override
  void initState() {
    super.initState();
    load();
    events = widget.listen?.call().listen((event) {
      final type = event['type'];
      if (type == 'todo.updated' ||
          type == 'session.status' ||
          type == 'session.created' ||
          type == 'session.idle' ||
          type == 'session.updated') {
        if (tick?.isActive != true)
          tick = Timer(const Duration(milliseconds: 600), load);
      }
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    tick?.cancel();
    events?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    if (!mounted) return;
    if (pending) {
      dirty = true;
      return;
    }
    setState(() {
      pending = true;
      error = null;
    });
    try {
      final next = await widget.read();
      if (mounted) setState(() => data = next);
    } catch (e) {
      if (mounted) setState(() => error = fault(e));
    } finally {
      if (mounted) {
        setState(() => pending = false);
        if (dirty) {
          dirty = false;
          tick?.cancel();
          tick = Timer(const Duration(milliseconds: 450), load);
        }
      }
    }
  }

  @override
  Widget build(BuildContext c) => Scaffold(
    appBar: widget.embedded
        ? null
        : AppBar(
            title: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              ...widget.actions,
              IconButton(
                onPressed: pending ? null : load,
                tooltip: '重新读取',
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
    body: SafeArea(
      top: false,
      child: Column(
        children: [
          if (pending) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: error != null
                ? _PanelHint(
                    error!,
                    icon: Icons.cloud_off_outlined,
                    retry: load,
                  )
                : data == null
                ? const SizedBox.shrink()
                : widget.render(c, data!),
          ),
        ],
      ),
    ),
  );
}

String _countText(Data row) {
  final plus = row['additions'] ?? row['added'],
      minus = row['deletions'] ?? row['removed'];
  return [
    if (plus is num) '+' + plus.toString(),
    if (minus is num) '−' + minus.toString(),
  ].join('   ');
}

Widget _monoContent(
  BuildContext c,
  Prefs p,
  String value, {
  bool patch = false,
}) {
  if (value.isEmpty)
    return const _PanelHint('没有可显示的文本。', icon: Icons.description_outlined);
  final cs = colors(c);
  final clipped = value.length > 240000;
  final excerpt = clipped ? value.substring(0, 240000) : value;
  final lines = excerpt.split('\n');
  return SelectionArea(
    child: ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 36),
      itemCount: lines.length + (clipped ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (i == lines.length)
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Text('文本较长，仅预览前 24 万字符。顶部可复制全文。'),
          );
        final line = lines[i];
        final add = patch && line.startsWith('+');
        final remove = patch && line.startsWith('-');
        final fg = add
            ? cs.primary
            : remove
            ? cs.error
            : patch && line.startsWith('@@')
            ? cs.tertiary
            : cs.onSurface;
        final style = TextStyle(
          fontFamily: p.mono,
          fontSize: p.codeSize,
          color: fg,
          height: 1.52,
        );
        return ColoredBox(
          color: add || remove ? fg.withValues(alpha: .09) : cs.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!patch)
                  SelectionContainer.disabled(
                    child: SizedBox(
                      width: 46,
                      child: Text(
                        (i + 1).toString(),
                        style: style.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: p.codeSize * .8,
                        ),
                        textScaler: PocketTextScaler.code(ctx),
                      ),
                    ),
                  ),
                Expanded(
                  child: Text(
                    line.isEmpty ? ' ' : line,
                    style: style,
                    textScaler: PocketTextScaler.code(ctx),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _filePreview(
  BuildContext c,
  Prefs p,
  String dir,
  String raw, {
  String? patch,
}) async {
  String path;
  try {
    final name = raw.replaceFirst(RegExp(r'(#L\d+(-L?\d+)?|:\d+(:\d+)?)$'), '');
    path = Engine.projectPath(dir, name);
  } catch (e) {
    note(c, fault(e));
    return;
  }
  await push<void>(
    c,
    _ReadPage<Data>(
      leaf(path),
      () async =>
          patch != null ? {'patch': patch} : p.engine!.fileContent(dir, path),
      (ctx, row) {
        final value = displaySafe((row['patch'] ?? row['content']) as String);
        final diff = row['diff'];
        return Column(
          children: [
            ListTile(
              title: SelectableText(
                path,
                style: TextStyle(fontFamily: p.mono, fontSize: 13),
              ),
              subtitle: Text(patch != null ? '文件变更 · 补丁' : '项目文件 · 只读'),
              trailing: IconButton(
                tooltip: patch != null ? '复制补丁' : '复制全文',
                onPressed: () => _copyValue(ctx, value),
                icon: const Icon(Icons.copy_rounded),
              ),
            ),
            if (patch == null && diff is String && diff.isNotEmpty)
              TextButton.icon(
                onPressed: () => _filePreview(ctx, p, dir, path, patch: diff),
                icon: const Icon(Icons.difference_outlined),
                label: const Text('查看项目差异'),
              ),
            Expanded(child: _monoContent(ctx, p, value, patch: patch != null)),
          ],
        );
      },
      actions: [
        IconButton(
          tooltip: '复制文件路径',
          onPressed: () => _copyValue(c, path, '路径'),
          icon: const Icon(Icons.link),
        ),
      ],
    ),
  );
}

Future<void> _browseProject(
  BuildContext c,
  Prefs p,
  String dir, [
  String folder = '',
]) async {
  String filter = '';
  await push<void>(
    c,
    _ReadPage<List<Data>>(
      folder.isEmpty ? '项目文件' : leaf(folder),
      () => p.engine!.files(dir, folder),
      (ctx, list) => StatefulBuilder(
        builder: (context, rebuild) {
          final shown = list
              .where(
                (f) => f['name'].toString().toLowerCase().contains(
                  filter.toLowerCase(),
                ),
              )
              .toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: TextFormField(
                  initialValue: filter,
                  onChanged: (v) => rebuild(() => filter = v),
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: '筛选此目录',
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SelectableText(
                    folder.isEmpty ? dir : folder,
                    style: TextStyle(
                      fontFamily: p.mono,
                      fontSize: 12,
                      color: colors(context).onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? _PanelHint(filter.isEmpty ? '目录为空' : '没有匹配的文件')
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
                        itemCount: shown.length,
                        itemBuilder: (ctx, i) {
                          final item = shown[i],
                              isDir = item['type'] == 'directory';
                          final path = item['path'] as String;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Surface(
                              child: ListTile(
                                title: Text(
                                  item['name'],
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                leading: Icon(
                                  isDir
                                      ? Icons.folder_rounded
                                      : Icons.insert_drive_file_outlined,
                                  color: isDir
                                      ? colors(ctx).primary
                                      : colors(ctx).onSurfaceVariant,
                                ),
                                trailing: isDir
                                    ? const Icon(Icons.chevron_right)
                                    : IconButton(
                                        tooltip: '复制路径',
                                        icon: const Icon(Icons.link),
                                        onPressed: () =>
                                            _copyValue(ctx, path, '路径'),
                                      ),
                                onLongPress: () => _copyValue(ctx, path, '路径'),
                                onTap: () => isDir
                                    ? _browseProject(ctx, p, dir, path)
                                    : _filePreview(ctx, p, dir, path),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

List<Data> _diffs(List<Data> messages) {
  final changes = <Data>[];
  for (final row in messages.reversed) {
    final info = row['info'];
    if (info is! Data || info['role'] != 'user' || info['summary'] is! Data)
      continue;
    final files = info['summary']['diffs'];
    if (files is! List) continue;
    for (final file in files.whereType<Data>()) {
      if (file['file'] is String) changes.add(file);
    }
  }
  return changes;
}

Widget _projectChanges(Prefs p, String dir, {bool embedded = false}) {
  final api = p.engine!;
  Future<String?> branch() async {
    try {
      return await api.currentBranch(dir).timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  return _ReadPage<(List<Data>, String?)>(
    '项目改动',
    () => (api.changedFiles(dir), branch()).wait,
    (ctx, result) =>
        _changeList(ctx, p, dir, result.$1, project: true, branch: result.$2),
    embedded: embedded,
  );
}

Widget _projectHeader(
  BuildContext c,
  Prefs p,
  String? branch,
  List<Data> files,
) {
  final cs = colors(c);
  String? count(String field, String sign) {
    int sum = 0;
    for (final file in files) {
      final n = file[field];
      if (n is! int || n < 0) return null;
      sum += n;
    }
    return sign + sum.toString();
  }

  return Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: cs.panel,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (branch != null) ...[
                  Row(
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        size: 20,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          displaySafe(branch),
                          style: TextStyle(
                            fontFamily: p.mono,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                ],
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    Text(
                      files.length.toString() + ' 个文件',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (files.isNotEmpty)
                      if (count('added', '+') case final added?)
                        Text(
                          added,
                          style: TextStyle(
                            color: cs.primary,
                            fontFamily: p.mono,
                          ),
                        ),
                    if (files.isNotEmpty)
                      if (count('removed', '−') case final removed?)
                        Text(
                          removed,
                          style: TextStyle(color: cs.error, fontFamily: p.mono),
                        ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 9),
        Text(
          files.isEmpty ? 'Codeo 未报告项目改动。' : '整个项目的当前改动，可能包含其他会话的工作。',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
      ],
    ),
  );
}

Widget _changeList(
  BuildContext ctx,
  Prefs p,
  String dir,
  List<Data> rows, {
  required bool project,
  String? branch,
}) {
  if (rows.isEmpty && !(project && branch != null))
    return _PanelHint(
      project ? 'Codeo 未报告项目改动。' : '当前已加载的对话没有文件变更记录。\n可返回对话加载更早消息，或查看项目改动。',
      icon: Icons.difference_outlined,
    );
  return ListView.builder(
    padding: const EdgeInsets.all(14),
    itemCount: rows.length + 1,
    itemBuilder: (c, i) {
      if (i == 0 && project) return _projectHeader(c, p, branch, rows);
      if (i == 0)
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(
            '已加载消息中的变更，按最近一轮优先显示。',
            style: TextStyle(color: colors(c).onSurfaceVariant),
          ),
        );
      final row = rows[i - 1];
      final path = (row['file'] ?? row['path']) as String;
      final patch = row['patch'];
      final hasPatch = patch is String && patch.isNotEmpty;
      final state = switch (row['status']) {
        'added' => '新增',
        'deleted' => '删除',
        _ => '修改',
      };
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Surface(
          child: ListTile(
            leading: Icon(Icons.difference_outlined, color: colors(c).primary),
            title: Text(
              path,
              style: TextStyle(fontFamily: p.mono, fontSize: 14),
            ),
            subtitle: Text(
              [state, _countText(row), if (hasPatch) '补丁'].join('  '),
            ),
            onLongPress: () => _copyValue(c, path, '路径'),
            onTap: () => !hasPatch && row['status'] == 'deleted'
                ? note(c, '该文件已删除，未提供补丁。')
                : _filePreview(c, p, dir, path, patch: hasPatch ? patch : null),
            trailing: const Icon(Icons.chevron_right),
          ),
        ),
      );
    },
  );
}

Future<void> _changes(
  BuildContext c,
  Prefs p,
  String dir,
  List<Data>? rows,
) async {
  if (rows == null) {
    await push<void>(c, _projectChanges(p, dir));
    return;
  }
  await push<void>(
    c,
    DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('文件变更'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '本次对话'),
              Tab(text: '整个项目'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: TabBarView(
            children: [
              Builder(
                builder: (ctx) =>
                    _changeList(ctx, p, dir, _diffs(rows), project: false),
              ),
              _projectChanges(p, dir, embedded: true),
            ],
          ),
        ),
      ),
    ),
  );
}
