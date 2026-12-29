part of 'main.dart';

/// Pause foreground-only work before navigating. A route stays mounted so
/// scroll position, the selected model and the current draft survive.
extension _SessionNavigation on _Chat {
  Future<void> away(Future<void> Function() visit) async {
    if (webOpen ||
        stopping ||
        sending ||
        selecting ||
        responding ||
        configuring)
      return;
    FocusManager.instance.primaryFocus?.unfocus();
    redraw(() {
      webOpen = true;
      approvals.disable();
    });
    detachReads();
    try {
      await visit();
    } catch (e) {
      if (mounted) note(context, fault(e));
    } finally {
      if (mounted) {
        redraw(() => webOpen = false);
        if (id != null && !paused) {
          listen();
          load();
        } else if (id == null &&
            !paused &&
            !choiceLoaded &&
            !selecting &&
            !choseOptions &&
            widget.p.selections.read(selectionKey) != null) {
          unawaited(recallChoice());
        }
      }
    }
  }

  void putDraft(String value, bool quote) {
    if (widget.sub || !mounted || value.trim().isEmpty) return;
    final addition = quote
        ? value.split('\n').map((s) => '> ' + s).join('\n') + '\n\n'
        : value;
    final next = text.text.isEmpty ? addition : text.text + '\n\n' + addition;
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    inputFocus.requestFocus();
  }

  Future<void> openChild(String? requested) => away(() async {
    final parent = id;
    if (parent == null) return;
    final p = widget.p;
    Data? selected;
    if (requested != null) {
      final matches = await api.children(dir, parent);
      if (!mounted || paused || ModalRoute.of(context)?.isCurrent != true)
        return;
      selected = matches.where((s) => s['id'] == requested).firstOrNull;
    }
    if (!mounted) return;
    selected ??= await push<Data>(
      context,
      _ReadPage<List<Data>>(
        '子代理',
        () async {
          final list = await api.children(dir, parent);
          final states = await api.statuses(dir);
          return [
            for (final s in list) {...s, 'state': states[s['id']]?['type']},
          ];
        },
        (ctx, list) {
          if (list.isEmpty)
            return const _PanelHint(
              '这条会话还没有可查看的子代理。\n新任务创建后会在这里出现。',
              icon: Icons.account_tree_outlined,
            );
          return ListView.builder(
            padding: const EdgeInsets.all(14),
            itemCount: list.length + 1,
            itemBuilder: (c, i) {
              if (i == 0)
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 14),
                  child: Text(
                    requested != null
                        ? '未匹配到此任务，请从当前会话的子代理里选择。'
                        : '按最近活动排序 · 点按查看执行过程',
                    style: TextStyle(color: colors(c).onSurfaceVariant),
                  ),
                );
              final item = list[i - 1];
              final state = switch (item['state']) {
                'busy' => '运行中',
                'retry' => '正在重试',
                _ => '空闲',
              };
              final agent = item['agent'];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Surface(
                  child: ListTile(
                    leading: Icon(
                      Icons.account_tree_outlined,
                      color: colors(c).primary,
                    ),
                    title: Text(
                      item['title'] ?? '子代理',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        if (agent is String && agent.isNotEmpty) agent,
                        state,
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(c, item),
                  ),
                ),
              );
            },
          );
        },
        listen: () => api.events(dir),
      ),
    );
    if (selected == null || !mounted) return;
    final target = selected;
    await push<void>(
      context,
      ListenableBuilder(
        listenable: p,
        builder: (_, _) => Chat(
          p: p,
          id: target['id'],
          title: target['title'] ?? '子代理',
          dir: dir,
          sub: true,
        ),
      ),
    );
  });

  Future<void> _branch(Data message) => away(() async {
    final mid = message['info']['id'];
    if (mid is! String || id == null) return;
    if (!await confirm(
          context,
          '从这里分支？',
          '把这条消息之前的历史复制到新会话，并将这条消息填到草稿。原会话保留，不会发送消息或回滚文件。',
          '创建分支',
        ) ||
        !mounted)
      return;
    final target = await api.fork(dir, id!, mid);
    if (!mounted || paused || ModalRoute.of(context)?.isCurrent != true) return;
    final p = widget.p;
    await push<void>(
      context,
      _ChatHost(
        p: p,
        dir: dir,
        row: target,
        draft: visibleMessageText(message),
      ),
    );
  });

  Future<void> settingsPage() => away(() async {
    final p = widget.p;
    await push<void>(
      context,
      ListenableBuilder(
        listenable: p,
        builder: (_, _) => Settings(p, nested: true),
      ),
    );
    if (mounted && id == null && !choseOptions) {
      await initialPreferences();
    }
  });

  Future<void> showTodos() => away(() async {
    if (id == null) return;
    await push<void>(
      context,
      _ReadPage<List<Data>>('待办清单', () => api.todos(dir, id!), (ctx, items) {
        if (items.isEmpty)
          return const _PanelHint(
            '当前会话还没有待办事项。',
            icon: Icons.checklist_rounded,
          );
        final done = items.where((t) => t['status'] == 'completed').length;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              '已完成 ' + done.toString() + ' / ' + items.length.toString(),
              style: Theme.of(ctx).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(
              value: done / items.length,
              minHeight: 5,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 18),
            for (final r in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Surface(
                  child: ListTile(
                    leading: Icon(switch (r['status']) {
                      'completed' => Icons.check_circle,
                      'in_progress' => Icons.timelapse_rounded,
                      'cancelled' => Icons.block,
                      _ => Icons.radio_button_unchecked,
                    }, color: colors(ctx).primary),
                    title: SelectableText(displaySafe(r['content'])),
                    subtitle: Text(switch (r['status']) {
                      'completed' => '已完成',
                      'in_progress' => '进行中',
                      'cancelled' => '已取消',
                      _ => '待处理',
                    }),
                  ),
                ),
              ),
          ],
        );
      }, listen: () => api.events(dir)),
    );
  });

  Future<void> searchChat() => away(() async {
    final p = widget.p;
    final result = await push<(String, bool)>(
      context,
      _SearchMessages(
        p: p,
        dir: dir,
        session: id!,
        messages: rows,
        before: cursor,
        sub: widget.sub,
      ),
    );
    if (mounted && result != null) putDraft(result.$1, result.$2);
  });

  Future<void> more() async {
    if (webOpen || stopping || sending || selecting || responding) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final p = widget.p;
    final assistant = rows.reversed
        .map((r) => r['info'])
        .whereType<Data>()
        .where((i) => i['role'] == 'assistant')
        .firstOrNull;
    final modelId = assistant?['modelID'];
    final usage = _loadedUsage(rows);
    final chosen = model;
    final selectedId = chosen?['modelID'];
    final webName = chosen?['name'];
    final summary = <String>[
      if (modelId is String) modelLabel({'modelID': modelId, 'name': modelId}),
      if (assistant?['agent'] is String) assistant!['agent'],
    ];
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        Widget choice(String key, String label, IconData icon) => ListTile(
          leading: Icon(icon, color: colors(ctx).primary),
          title: Text(label),
          onTap: () => Navigator.pop(ctx, key),
        );
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * .78,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: Theme.of(ctx).textTheme.titleLarge,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (summary.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            '上轮回复 · ' + summary.join(' · '),
                            style: TextStyle(color: colors(ctx).primary),
                          ),
                        ),
                      if (chosen != null && !widget.sub) ...[
                        const SizedBox(height: 6),
                        Text(
                          '下次发送 · ' +
                              modelLabel(chosen) +
                              (effort != null
                                  ? ' · ' +
                                        (Engine.effortLabels[effort] ?? effort!)
                                  : ''),
                          style: TextStyle(color: colors(ctx).primary),
                        ),
                        if (webName is String && webName != modelLabel(chosen))
                          Text(
                            '网页名称 · ' + displaySafe(webName),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        if (selectedId is String)
                          SelectableText(
                            'ID  ' + displaySafe(selectedId),
                            style: TextStyle(fontSize: 12, fontFamily: p.mono),
                          ),
                      ],
                      const SizedBox(height: 6),
                      SelectableText(
                        dir,
                        style: TextStyle(fontFamily: p.mono, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                if (id != null) ...[
                  ListTile(
                    leading: Icon(
                      Icons.data_usage_rounded,
                      color: colors(ctx).primary,
                    ),
                    title: const Text('Token 用量'),
                    subtitle: Text(_usagePreview(usage)),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(ctx, 'usage'),
                  ),
                  choice('search', '搜索对话', Icons.search),
                  if (!widget.sub)
                    choice('rename', '重命名会话', Icons.edit_outlined),
                  choice('children', '子代理', Icons.account_tree_outlined),
                  choice('todo', '待办清单', Icons.checklist_rounded),
                  choice('changes', '文件变更', Icons.difference_outlined),
                ],
                if (switchable)
                  choice('sessions', '切换会话', Icons.view_sidebar_outlined),
                choice('files', '项目文件', Icons.folder_open_outlined),
                if (!widget.sub)
                  choice('terminal', '本机终端', Icons.terminal_outlined),
                choice('settings', '设置', Icons.settings_outlined),
                if (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom <
                    390)
                  choice('web', '官方网页界面', Icons.open_in_browser),
                if (id != null) choice('copy', '复制会话 ID', Icons.copy_rounded),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    switch (action) {
      case 'usage':
        await away(
          () => push<void>(
            context,
            _UsagePage(steps: usage, selected: model, engine: api, dir: dir),
          ),
        );
      case 'sessions':
        showSessions();
      case 'search':
        await searchChat();
      case 'copy':
        await _copyValue(context, id!, '会话 ID');
      case 'children':
        await openChild(null);
      case 'todo':
        await showTodos();
      case 'changes':
        await away(() async {
          await _changes(context, p, dir, rows);
        });
      case 'files':
        await away(() async {
          await _browseProject(context, p, dir);
        });
      case 'settings':
        await settingsPage();
      case 'web':
        await web();
      case 'terminal':
        await away(() async {
          await _openTerminal(context, p, dir);
        });
      case 'rename':
        final name = await _renameSession(context, api, dir, id!, title);
        if (mounted && name != null) redraw(() => title = name);
    }
  }

  Widget sessionHeader(BuildContext c) {
    final t = tokensOf(c);
    final taskCount = rows.fold<int>(
      0,
      (n, row) =>
          n +
          ((row['parts'] as List?)
                  ?.whereType<Data>()
                  .where(
                    (part) => part['type'] == 'tool' && part['tool'] == 'task',
                  )
                  .length ??
              0),
    );
    final changeCount = _diffs(rows).length;
    Widget link(
      String label,
      IconData icon,
      VoidCallback? click, {
      int count = 0,
    }) => Padding(
      padding: const EdgeInsets.only(right: 4),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          minimumSize: const Size(42, 30),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          backgroundColor: count > 0 ? t.primarySoft : Colors.transparent,
          foregroundColor: count > 0 ? t.onPrimarySoft : t.inkMuted,
        ),
        onPressed: click,
        icon: Icon(icon, size: 15, color: count > 0 ? t.primary : t.inkMuted),
        label: Text(
          label + (count > 0 ? ' ' + count.toString() : ''),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
      ),
    );
    return SizedBox(
      height: 40,
      child: Padding(
        padding: const EdgeInsets.only(left: 10, right: 4),
        child: Row(
          children: [
            if (!widget.sub)
              approvalButton(c)
            else
              link(
                '返回上级',
                Icons.subdirectory_arrow_left,
                () => Navigator.maybePop(c),
              ),
            const SizedBox(width: 4),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (id != null) ...[
                      link(
                        '子代理',
                        Icons.account_tree_outlined,
                        () => openChild(null),
                        count: taskCount,
                      ),
                      link('待办', Icons.checklist_rounded, showTodos),
                      link(
                        '变更',
                        Icons.difference_outlined,
                        () => away(() async {
                          await _changes(context, widget.p, dir, rows);
                        }),
                        count: changeCount,
                      ),
                    ] else ...[
                      link(
                        '项目文件',
                        Icons.folder_open,
                        () => away(() async {
                          await _browseProject(context, widget.p, dir);
                        }),
                      ),
                      link(
                        '本机终端',
                        Icons.terminal,
                        () => away(() async {
                          await _openTerminal(context, widget.p, dir);
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '刷新',
              icon: const Icon(Icons.refresh_rounded, size: 19),
              onPressed: id == null || webOpen ? null : load,
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchMessages extends StatefulWidget {
  const _SearchMessages({
    required this.p,
    required this.dir,
    required this.session,
    required this.messages,
    required this.before,
    required this.sub,
  });
  final Prefs p;
  final String dir, session;
  final List<Data> messages;
  final String? before;
  final bool sub;
  @override
  State<_SearchMessages> createState() => _SearchState();
}

class _SearchState extends State<_SearchMessages> {
  late final messages = [...widget.messages];
  late String? cursor = widget.before;
  String filter = '';
  bool loading = false;
  Future<void> earlier() async {
    if (loading || cursor == null) return;
    setState(() => loading = true);
    try {
      String? next;
      final items = await widget.p.engine!.messages(
        widget.dir,
        widget.session,
        before: cursor,
        onCursor: (v) => next = v,
      );
      if (!mounted) return;
      final seen = messages.map((v) => v['info']['id']).toSet();
      setState(() {
        messages.insertAll(
          0,
          items.where((v) => !seen.contains(v['info']['id'])),
        );
        cursor = next == cursor ? null : next;
      });
    } catch (e) {
      if (mounted) note(context, fault(e));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    final term = filter.toLowerCase();
    final matches = messages.reversed.where((m) {
      final visible = visibleMessageText(m);
      return visible.isNotEmpty && visible.toLowerCase().contains(term);
    }).toList();
    final p = widget.p;
    return Scaffold(
      appBar: AppBar(title: const Text('搜索对话')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => filter = v.trim()),
                decoration: const InputDecoration(
                  hintText: '搜索已加载的消息正文',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 18, right: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text('匹配 ' + matches.length.toString() + ' 条'),
                  ),
                  if (cursor != null)
                    TextButton(
                      onPressed: loading ? null : earlier,
                      child: Text(loading ? '读取中…' : '搜索更早消息'),
                    ),
                ],
              ),
            ),
            Expanded(
              child: matches.isEmpty
                  ? const _PanelHint('没有匹配的消息', icon: Icons.search_off)
                  : ListView.separated(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.all(14),
                      separatorBuilder: (_, _) => const Divider(height: 16),
                      itemCount: matches.length,
                      itemBuilder: (ctx, i) => MessageTile(
                        key: ValueKey(matches[i]['info']['id']),
                        message: matches[i],
                        mono: p.mono,
                        codeSize: p.codeSize,
                        showReasoning: false,
                        wrap: p.yes('codeWrap', true),
                        compact: true,
                        onFile: (path) =>
                            _filePreview(ctx, p, widget.dir, path),
                        onDraft: widget.sub
                            ? null
                            : (value, quote) =>
                                  Navigator.pop(ctx, (value, quote)),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
