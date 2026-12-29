part of 'main.dart';

class Workspace extends StatefulWidget {
  const Workspace(this.p, {super.key, this.foreground = true});
  final Prefs p;
  final bool foreground;
  @override
  State<Workspace> createState() => _Workspace();
}

enum _Attention {
  approval('待审批', Icons.shield_outlined),
  question('待回答', Icons.help_outline_rounded),
  retry('等待重试', Icons.update_rounded),
  busy('进行中', Icons.pending_outlined);

  const _Attention(this.label, this.icon);
  final String label;
  final IconData icon;
  bool get waiting => this == approval || this == question;
}

enum _Group { attention, pinned, running, today, yesterday, earlier }

enum _Filter { all, waiting, working, draft }

class _Workspace extends State<Workspace> with WidgetsBindingObserver {
  Prefs get p => widget.p;
  Engine get api => p.engine!;
  final searchBox = TextEditingController();
  final scroll = ScrollController();
  _Filter filter = _Filter.all;
  bool search = false, paused = false, current = false, watching = false;
  String? error;
  List<Data>? rows;
  int version = 0;
  StreamSubscription<Data>? stream;
  Timer? refreshTick, retry;
  bool stale = false;
  Map<String, _Attention> attention = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(Workspace old) {
    super.didUpdateWidget(old);
    if (old.foreground != widget.foreground) syncVisibility();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    current = ModalRoute.isCurrentOf(context) ?? true;
    syncVisibility();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    paused = state != AppLifecycleState.resumed;
    syncVisibility();
  }

  void syncVisibility() {
    final active = current && !paused && widget.foreground;
    if (watching == active) return;
    if (active) {
      watching = true;
      watch();
      unawaited(load());
    } else {
      disconnect();
    }
  }

  void disconnect() {
    watching = false;
    version++;
    stream?.cancel();
    stream = null;
    refreshTick?.cancel();
    retry?.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    disconnect();
    searchBox.dispose();
    scroll.dispose();
    super.dispose();
  }

  void watch() {
    final dir = p.directory;
    void dropped() {
      if (!mounted || !watching || p.directory != dir) return;
      retry?.cancel();
      retry = Timer(const Duration(seconds: 12), () {
        if (!mounted || !watching || p.directory != dir) return;
        watch();
        unawaited(load());
      });
    }

    stream = api
        .events(dir)
        .listen(
          (event) {
            if (!mounted || !watching || p.directory != dir) return;
            final type = event['type'];
            p.alerts.issue(dir, event);
            if (type is! String ||
                !['permission.', 'question.', 'session.'].any(type.startsWith))
              return;
            if (refreshTick?.isActive == true) return;
            refreshTick = Timer(const Duration(milliseconds: 500), () {
              if (mounted && watching) unawaited(load());
            });
          },
          onError: (Object _) => dropped(),
          onDone: dropped,
          cancelOnError: true,
        );
  }

  Future<Map<String, _Attention>> signals(String dir) async {
    final (states, allow, asks) = await (
      api.statuses(dir),
      api.permissions(dir),
      api.questions(dir),
    ).wait;
    final result = <String, _Attention>{};
    for (final item in states.entries) {
      if (item.value is! Data) continue;
      final type = item.value['type'];
      if (type == 'busy' || type == 'retry')
        result[item.key] = type == 'retry' ? _Attention.retry : _Attention.busy;
    }
    for (final req in asks) {
      if (req['sessionID'] is String)
        result[req['sessionID']] = _Attention.question;
    }
    for (final req in allow) {
      if (req['sessionID'] is String)
        result[req['sessionID']] = _Attention.approval;
    }
    return result;
  }

  Future<void> load() async {
    if (!watching) return;
    final now = ++version;
    final dir = p.directory;
    bool live() => mounted && watching && version == now && p.directory == dir;
    // Status reporting can fail independently. Keep the project navigable.
    Future<void> loadSignals() async {
      try {
        final next = await signals(dir);
        if (live())
          setState(() {
            attention = next;
            stale = false;
          });
      } catch (_) {
        if (live())
          setState(() {
            attention = {};
            stale = true;
          });
      }
    }

    final status = loadSignals();
    try {
      final list = await api.sessions(dir);
      if (live())
        setState(() {
          rows = list;
          error = null;
        });
      if (live() && p.alerts.enabled) {
        await status;
        if (live() && !stale) {
          for (final row in list) {
            final id = row['id'];
            if (id is String && row['directory'] == dir) {
              p.alerts.remember(dir, id, attention[id] != null);
            }
          }
        }
      }
    } catch (e) {
      if (live()) setState(() => error = fault(e));
    }
    await status;
  }

  void resetFilter() {
    setState(() {
      filter = _Filter.all;
      search = false;
      searchBox.clear();
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  // Pin only the session ID in the matching project and runtime.
  Data readPins() {
    try {
      final value = jsonDecode(p.data['pinnedSessions'] ?? '{}');
      if (value is Data) return value;
    } on FormatException {}
    return {};
  }

  Set<String> pins() {
    final value = readPins()[_scope(p, p.directory)];
    return value is List ? value.whereType<String>().toSet() : <String>{};
  }

  bool savingPin = false;
  Future<void> togglePin(String id) async {
    if (savingPin) return;
    final key = _scope(p, p.directory);
    final list = pins();
    if (!list.remove(id)) list.add(id);
    final map = readPins();
    if (list.isEmpty) {
      map.remove(key);
    } else {
      map[key] = list.toList();
    }
    final encoded = jsonEncode(map);
    if (encoded.length > 65536) {
      note(context, '置顶列表已满，请先取消一些置顶。');
      return;
    }
    final old = p.data['pinnedSessions'];
    savingPin = true;
    pocketHaptic(p.haptics);
    try {
      await p.change('pinnedSessions', encoded);
      if (mounted) setState(() {});
    } catch (_) {
      if (old == null) {
        p.data.remove('pinnedSessions');
      } else {
        p.data['pinnedSessions'] = old;
      }
      if (mounted) {
        setState(() {});
        note(context, '未能保存置顶状态。');
      }
    } finally {
      savingPin = false;
    }
  }

  bool draft(String? id) => p.drafts.containsKey((p.directory, id));

  Future<void> choose() async {
    final dir = await push<String>(
      context,
      FolderPicker(initial: p.directory, listFolders: api.folders),
    );
    if (dir == null || dir == p.directory || !mounted) return;
    try {
      final actual = await api.canonical(dir);
      if (!mounted) return;
      await p.change(p.shared ? 'remoteDir' : 'dir', actual);
    } catch (e) {
      if (mounted) note(context, fault(e));
      return;
    }
    if (!mounted) return;
    disconnect();
    rows = null;
    error = null;
    attention = {};
    stale = false;
    resetFilter();
    syncVisibility();
  }

  Future<void> open([Data? row]) async {
    if (RegExp(r'%[a-fA-F0-9]{2}').hasMatch(p.directory)) {
      note(context, '当前版本的 Codeo 可能误读含百分号转义的路径。请改用真实目录名或另选目录。');
      return;
    }
    final prefs = p;
    final directory = p.directory;
    await push<void>(context, _ChatHost(p: prefs, dir: directory, row: row));
  }

  Future<void> taskCenter() async {
    if (RegExp(r'%[a-fA-F0-9]{2}').hasMatch(p.directory)) {
      note(context, '请先选择不含百分号转义的真实目录。');
      return;
    }
    await push<void>(context, _TaskCenter(p, p.directory));
  }

  void term() => _openTerminal(context, p, p.directory);

  Future<void> sessionMenu(Data row) async {
    final title = row['title'] as String? ?? '未命名会话';
    final id = row['id'] as String;
    final action = await chooseOne(context, title, {
      'pin': pins().contains(id) ? '取消置顶' : '置顶会话',
      'rename': '重命名会话',
      'title': '复制会话名称',
      'id': '复制会话 ID',
    }, null);
    if (!mounted) return;
    if (action == 'pin') {
      await togglePin(id);
    } else if (action == 'rename') {
      final changed = await _renameSession(
        context,
        api,
        p.directory,
        id,
        title,
      );
      if (changed != null && mounted) await load();
    } else if (action == 'title' || action == 'id') {
      await _copyValue(context, action == 'title' ? title : id);
    }
  }

  String time(Data row) {
    final millis = row['time']?['updated'];
    if (millis is! int || millis.abs() > 8640000000000000) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(millis), now = DateTime.now();
    if (DateUtils.isSameDay(d, now))
      return d.hour.toString().padLeft(2, '0') +
          ':' +
          d.minute.toString().padLeft(2, '0');
    return d.month.toString() + '月' + d.day.toString() + '日';
  }

  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    final scale = MediaQuery.textScalerOf(c).scale(16);
    final small = MediaQuery.sizeOf(c).width < 360 || scale > 19;
    final pinned = pins();
    final q = searchBox.text.trim().toLowerCase();
    final counts = <_Filter, int>{};
    final grouped = <_Group, List<Data>>{};
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    for (final row in rows ?? const <Data>[]) {
      final id = row['id'] as String;
      final marker = attention[id];
      final hasDraft = draft(id);
      final waiting = marker?.waiting == true;
      final working = marker != null && !waiting;
      final ms = row['time']?['updated'];
      final d = ms is int && ms.abs() <= 8640000000000000
          ? DateTime.fromMillisecondsSinceEpoch(ms)
          : null;
      final group = waiting
          ? _Group.attention
          : pinned.contains(id)
          ? _Group.pinned
          : working
          ? _Group.running
          : d == null
          ? _Group.earlier
          : DateUtils.isSameDay(d, now)
          ? _Group.today
          : DateUtils.isSameDay(d, yesterday)
          ? _Group.yesterday
          : _Group.earlier;
      final tags = [
        _Filter.all,
        if (waiting) _Filter.waiting,
        if (working) _Filter.working,
        if (hasDraft) _Filter.draft,
      ];
      for (final t in tags) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
      if (!tags.contains(filter)) continue;
      if (q.isNotEmpty &&
          ![
            row['title'],
            row['agent'],
          ].whereType<String>().any((s) => s.toLowerCase().contains(q)))
        continue;
      grouped.putIfAbsent(group, () => []).add(row);
    }
    final sections = _Group.values.where(grouped.containsKey).toList();
    final activeFilters = _Filter.values
        .where((f) => f == filter || f == _Filter.all || (counts[f] ?? 0) > 0)
        .toList();
    final searching = search || filter != _Filter.all;
    final showProject = !search;
    const labels = {
      _Group.attention: '等你处理',
      _Group.pinned: '置顶',
      _Group.running: '进行中',
      _Group.today: '今天',
      _Group.yesterday: '昨天',
      _Group.earlier: '更早',
    };
    Widget projectAction(String label, IconData icon, VoidCallback action) =>
        Expanded(
          child: Tooltip(
            message: label,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 46),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                foregroundColor: cs.onSurface,
              ),
              onPressed: action,
              icon: Icon(icon, size: 18, color: cs.primary),
              label: Text(label, style: const TextStyle(fontSize: 13)),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回工作台',
          onPressed: () => exitTo('home'),
          icon: const Icon(Icons.arrow_back),
        ),
        titleSpacing: 5,
        leadingWidth: 48,
        title: Text(
          '工作区',
          maxLines: 1,
          style: small ? const TextStyle(fontSize: 16) : null,
        ),
        actions: [
          IconButton(
            tooltip: '任务中心',
            onPressed: taskCenter,
            icon: Badge(
              // A waiting session can have multiple questions. Only the task
              // center, which checks the child sessions too, shows totals.
              isLabelVisible:
                  (counts[_Filter.waiting] ?? 0) > 0 ||
                  (rows ?? const <Data>[]).any(
                    (row) => p.recentErrors.contains((p.directory, row['id'])),
                  ),
              child: const Icon(Icons.inbox_outlined),
            ),
          ),
          IconButton(
            tooltip: '搜索会话',
            icon: Icon(
              search ? Icons.search_off_rounded : Icons.search_rounded,
            ),
            onPressed: () {
              setState(() {
                search = !search;
                searchBox.clear();
              });
              if (scroll.hasClients) scroll.jumpTo(0);
            },
          ),
          IconButton(
            tooltip: '终端',
            icon: const Icon(Icons.terminal_rounded),
            onPressed: term,
          ),
          IconButton(
            tooltip: '刷新会话',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: load,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: load,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: CustomScrollView(
          controller: scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showProject)
                      HairlineCard(
                        radius: 22,
                        child: Column(
                          children: [
                            Material(
                              color: tokensOf(c).panel,
                              child: InkWell(
                                onTap: choose,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    14,
                                    12,
                                    13,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 40,
                                        height: 40,
                                        decoration: BoxDecoration(
                                          color: cs.surface.withValues(
                                            alpha: 0.72,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            13,
                                          ),
                                          border: Border.all(
                                            color: tokensOf(c).hairline,
                                          ),
                                        ),
                                        child: Center(
                                          child: Image.asset(
                                            'brand.png',
                                            width: 28,
                                            height: 28,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Flexible(
                                                  child: Text(
                                                    leaf(p.directory),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: Theme.of(c)
                                                        .textTheme
                                                        .titleMedium
                                                        ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                  ),
                                                ),
                                                if (!small) ...[
                                                  const SizedBox(width: 6),
                                                  PillBadge(
                                                    label: p.shared
                                                        ? '共享'
                                                        : 'tawcroot',
                                                    color: cs.primary,
                                                    background: cs.surface
                                                        .withValues(
                                                          alpha: 0.8,
                                                        ),
                                                    borderColor:
                                                        tokensOf(c).hairline,
                                                  ),
                                                ],
                                              ],
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              p.directory,
                                              maxLines: small ? 2 : 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: tokensOf(c).panelDetail,
                                                fontFamily: p.mono,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: cs.surface.withValues(
                                            alpha: 0.78,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                          border: Border.all(
                                            color: tokensOf(c).hairline,
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            9,
                                            5,
                                            4,
                                            5,
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                '切换',
                                                style: TextStyle(
                                                  color: cs.primary,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              Icon(
                                                Icons.unfold_more_rounded,
                                                color: cs.primary,
                                                size: 16,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Divider(height: 1, color: tokensOf(c).hairline),
                            Row(
                              children: [
                                projectAction(
                                  '项目文件',
                                  Icons.folder_open_rounded,
                                  () => _browseProject(c, p, p.directory),
                                ),
                                SizedBox(
                                  height: 18,
                                  child: VerticalDivider(
                                    width: 1,
                                    color: tokensOf(c).hairline,
                                  ),
                                ),
                                projectAction(
                                  '项目改动',
                                  Icons.difference_outlined,
                                  () => _changes(c, p, p.directory, null),
                                ),
                              ],
                            ),
                          ],
                        ),
                      )
                    else
                      TextField(
                        controller: searchBox,
                        autofocus: true,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: '搜索标题或智能体',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: IconButton(
                            tooltip: '结束搜索',
                            onPressed: resetFilter,
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '项目会话',
                            style: Theme.of(c).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            minimumSize: const Size(52, 44),
                          ),
                          onPressed: () {
                            pocketHaptic(p.haptics);
                            open();
                          },
                          icon: const Icon(Icons.add_rounded, size: 20),
                          label: const Text('新会话'),
                        ),
                      ],
                    ),
                    if (draft(null) && !searching)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Surface(
                          child: ListTile(
                            leading: Icon(
                              Icons.edit_note_rounded,
                              color: cs.primary,
                            ),
                            title: const Text('继续编辑新会话草稿'),
                            onTap: () => open(),
                            trailing: IconButton(
                              tooltip: '清除新草稿',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () async {
                                if (await confirm(
                                      c,
                                      '清除未发送的草稿？',
                                      '此操作只影响当前项目的新会话草稿。',
                                      '清除',
                                    ) &&
                                    mounted)
                                  setState(
                                    () => p.drafts.remove((p.directory, null)),
                                  );
                              },
                            ),
                          ),
                        ),
                      ),
                    if (activeFilters.length > 1)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final f in activeFilters)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  selected: f == filter,
                                  showCheckmark: false,
                                  shape: const StadiumBorder(),
                                  side: BorderSide(
                                    color: f == filter
                                        ? cs.primaryContainer
                                        : cs.outlineVariant,
                                  ),
                                  selectedColor: cs.primaryContainer,
                                  backgroundColor: cs.surface,
                                  label: Text(
                                    (switch (f) {
                                          _Filter.all => '全部',
                                          _Filter.waiting => '待处理',
                                          _Filter.working => '运行',
                                          _Filter.draft => '草稿',
                                        }) +
                                        ' ' +
                                        (counts[f] ?? 0).toString(),
                                  ),
                                  onSelected: (_) {
                                    pocketHaptic(p.haptics);
                                    setState(() => filter = f);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (error != null || stale)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Surface(
                          child: ListTile(
                            onTap: load,
                            leading: Icon(Icons.sync_problem, color: cs.error),
                            title: Text(error ?? '任务状态暂不可用'),
                            subtitle: const Text('点按重试'),
                          ),
                        ),
                      ),
                    if (rows == null && error == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          children: [
                            for (var sk = 0; sk < 3; sk++)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: HairlineCard(
                                  radius: 18,
                                  child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Row(
                                      children: [
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: tokensOf(c).surfaceElevated,
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: const SizedBox(
                                            width: 30,
                                            height: 30,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: tokensOf(c)
                                                      .surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: const SizedBox(
                                                  height: 13,
                                                  width: 180,
                                                ),
                                              ),
                                              const SizedBox(height: 8),
                                              DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: tokensOf(c)
                                                      .surfaceElevated,
                                                  borderRadius:
                                                      BorderRadius.circular(5),
                                                ),
                                                child: const SizedBox(
                                                  height: 10,
                                                  width: 100,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      )
                    else if (rows != null && sections.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Surface(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              children: [
                                Icon(
                                  searching
                                      ? Icons.search_off_rounded
                                      : Icons.forum_outlined,
                                  size: 30,
                                  color: cs.onSurfaceVariant,
                                ),
                                const SizedBox(height: 12),
                                Text(searching ? '没有符合条件的会话' : '这里还没有会话'),
                                const SizedBox(height: 8),
                                if (searching)
                                  TextButton(
                                    onPressed: resetFilter,
                                    child: const Text('显示全部'),
                                  )
                                else
                                  TextButton.icon(
                                    onPressed: choose,
                                    icon: const Icon(Icons.folder_open),
                                    label: const Text('选择项目目录'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            for (final group in sections) ...[
              if (sections.length > 1 || group != _Group.earlier)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 6),
                    child: Text(
                      labels[group]!,
                      style: Theme.of(c).textTheme.labelLarge?.copyWith(
                        color: group == _Group.attention
                            ? cs.primary
                            : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(14, 5, 14, 5),
                sliver: SliverList.builder(
                  itemCount: grouped[group]!.length,
                  itemBuilder: (ctx, index) {
                    final item = grouped[group]![index];
                    final id = item['id'] as String;
                    final marker = attention[id];
                    final color = marker?.waiting == true
                        ? cs.tertiary
                        : cs.primary;
                    final timestamp = time(item);
                    final labels = [
                      if (marker != null) marker.label,
                      if (draft(id)) '草稿',
                    ];
                    // Keep a whole timestamp next to a status on narrow screens.
                    final detail = [
                      ...labels,
                      if (timestamp.isNotEmpty && (!small || labels.length < 2))
                        timestamp,
                      if (item['agent'] is String &&
                          (!small || labels.isEmpty || timestamp.isEmpty))
                        item['agent'],
                    ].join(small ? ' · ' : '  ·  ');
                    final first = index == 0,
                        last = index + 1 == grouped[group]!.length;
                    final t = tokensOf(ctx);
                    return Material(
                      key: ValueKey('row-' + id),
                      color: cs.surface,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(first ? 18 : 0),
                          bottom: Radius.circular(last ? 18 : 0),
                        ),
                        side: BorderSide(
                          color: group == _Group.attention
                              ? t.statusWarn.withValues(alpha: 0.45)
                              : t.hairline,
                          width: group == _Group.attention ? 1.0 : 0.7,
                        ),
                      ),
                      child: Column(
                        children: [
                          ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 14,
                              right: 4,
                            ),
                            minLeadingWidth: 20,
                            horizontalTitleGap: 12,
                            onTap: () => open(item),
                            onLongPress: () => sessionMenu(item),
                            leading: marker != null
                                ? Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(
                                      marker.icon,
                                      color: color,
                                      size: 17,
                                    ),
                                  )
                                : Icon(
                                    pinned.contains(id)
                                        ? Icons.push_pin_rounded
                                        : draft(id)
                                        ? Icons.edit_note_rounded
                                        : Icons.chat_bubble_outline_rounded,
                                    color: pinned.contains(id)
                                        ? color
                                        : cs.onSurfaceVariant,
                                    size: 20,
                                  ),
                            title: Text(
                              item['title'] ?? '未命名会话',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: marker?.waiting == true
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                            subtitle: detail.isEmpty
                                ? null
                                : Text(
                                    detail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: marker != null
                                          ? color
                                          : cs.onSurfaceVariant,
                                      fontSize: 12,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                            trailing: IconButton(
                              tooltip: '会话操作',
                              icon: const Icon(Icons.more_horiz_rounded),
                              onPressed: () => sessionMenu(item),
                            ),
                          ),
                          if (!last) const Divider(indent: 46),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
          ),
        ),
      ),
    );
  }
}
