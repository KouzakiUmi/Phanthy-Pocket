part of 'main.dart';

/// A session picker, shared by the chat drawer and project task page. Opening
/// an entry never answers a request or creates a session on its own.
class SessionPanel extends StatefulWidget {
  const SessionPanel({
    super.key,
    required this.p,
    required this.dir,
    required this.onSelect,
    this.currentId,
    this.tasks = false,
  });
  final Prefs p;
  final String dir;
  final String? currentId;
  final bool tasks;
  final ValueChanged<Data?> onSelect;

  @override
  State<SessionPanel> createState() => _SessionPanelState();
}

typedef _PanelRequest = ({
  String session,
  String id,
  _Attention kind,
  String detail,
});

class _SessionPanelState extends State<SessionPanel>
    with WidgetsBindingObserver {
  final query = TextEditingController();
  final scroll = ScrollController();
  late _Filter filter = widget.tasks ? _Filter.waiting : _Filter.all;
  final rows = <String, Data>{};
  final waiting = <String, List<_PanelRequest>>{};
  final running = <String, _Attention>{};
  StreamSubscription<Data>? events;
  Timer? tick, reconnect;
  int epoch = 0;
  bool active = false, paused = false, loading = false, dirty = false;
  String? warning;

  Prefs get p => widget.p;
  bool valid(int seq) => mounted && active && seq == epoch;
  bool draft(String? id) => p.drafts.containsKey((widget.dir, id));
  String title(Data row) {
    final raw = row['title'];
    final safe = raw is String ? displaySafe(raw).trim() : '';
    return safe.isEmpty ? '未命名会话' : safe;
  }

  bool failed(String id) => p.recentErrors.contains((widget.dir, id));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    sync();
  }

  @override
  void didUpdateWidget(SessionPanel old) {
    super.didUpdateWidget(old);
    if (old.dir != widget.dir || old.p != p || old.tasks != widget.tasks) {
      detach();
      rows.clear();
      waiting.clear();
      running.clear();
      warning = null;
      query.clear();
      filter = widget.tasks ? _Filter.waiting : _Filter.all;
      sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    paused = state != AppLifecycleState.resumed;
    sync();
  }

  void detach() {
    active = dirty = loading = false;
    epoch++;
    tick?.cancel();
    reconnect?.cancel();
    events?.cancel();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    detach();
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void sync() {
    final visible = !paused && (ModalRoute.isCurrentOf(context) ?? true);
    if (active == visible) return;
    if (!visible) return detach();
    active = true;
    watch(epoch);
    unawaited(load());
  }

  void watch(int seq) {
    void lost() {
      if (!valid(seq)) return;
      reconnect?.cancel();
      reconnect = Timer(const Duration(seconds: 10), () {
        if (!valid(seq)) return;
        watch(seq);
        unawaited(load());
      });
    }

    events = p.engine
        ?.events(widget.dir)
        .listen(
          (event) {
            final type = event['type'];
            if (!valid(seq) || type is! String) return;
            if (type == 'session.error') p.alerts.issue(widget.dir, event);
            if (tick?.isActive == true) return;
            if (!['session.', 'permission.', 'question.'].any(type.startsWith))
              return;
            tick = Timer(const Duration(milliseconds: 400), () {
              if (valid(seq)) unawaited(load());
            });
          },
          onDone: lost,
          onError: (Object _) => lost(),
          cancelOnError: true,
        );
  }

  List<_PanelRequest> requests(List<Data> perms, List<Data> asks) {
    final seen = <(String, String, _Attention)>{};
    final items = <_PanelRequest>[];
    for (final kind in [_Attention.approval, _Attention.question]) {
      for (final req in kind == _Attention.approval ? perms : asks) {
        final sid = req['sessionID'], id = req['id'];
        if (sid is! String ||
            sid.isEmpty ||
            id is! String ||
            id.isEmpty ||
            !seen.add((sid, id, kind)))
          continue;
        final list = req['questions'];
        final first = list is List ? list.firstOrNull : null;
        final detail = kind == _Attention.approval
            ? req['permission']
            : first is Data
            ? first['question']
            : null;
        items.add((
          session: sid,
          id: id,
          kind: kind,
          detail: detail is String ? displaySafe(detail).trim() : '',
        ));
      }
    }
    return items;
  }

  Future<void> load() async {
    if (!active) return;
    if (loading) {
      dirty = true;
      return;
    }
    final seq = epoch, dir = widget.dir, api = p.engine;
    if (api == null) {
      setState(() => warning = '本机连接不可用，请返回工作区。');
      return;
    }
    setState(() => loading = true);
    bool incomplete = false;
    Future<T> read<T>(Future<T> Function() request, T fallback) async {
      try {
        return await request();
      } catch (_) {
        incomplete = true;
        return fallback;
      }
    }

    try {
      final (roots, states, perms, asks) = await (
        api.sessions(dir),
        read<Data>(() => api.statuses(dir), {}),
        read<List<Data>>(() => api.permissions(dir), []),
        read<List<Data>>(() => api.questions(dir), []),
      ).wait;
      if (!valid(seq)) return;
      final sessions = <String, Data>{
        for (final s in roots)
          if (s['id'] is String &&
              s['parentID'] == null &&
              s['directory'] == dir)
            s['id']: s,
      };
      final tasks = requests(perms, asks);
      final owners = {
        for (final req in tasks) req.session,
        ?widget.currentId,
        for (final error in p.recentErrors)
          if (error.$1 == dir) error.$2,
      }..removeAll(sessions.keys);
      // /permission and /question can include other projects. Verify the
      // owning session and its ancestry before rendering any such request.
      // Never walk every root's children or trust the request's own title.
      final checks = <String, Future<Data?>>{};
      Future<Data?> findOwner(String id) async {
        if (sessions[id] case final row?) return row;
        final ancestry = <String>{};
        String? cursor = id;
        Data? owner;
        while (cursor != null && !sessions.containsKey(cursor)) {
          if (!valid(seq) || !ancestry.add(cursor) || ancestry.length > 6)
            return null;
          final key = cursor;
          final item = await checks.putIfAbsent(
            key,
            () => read<Data?>(() => api.session(dir, key), null),
          );
          if (item == null ||
              item['id'] != key ||
              item['directory'] != dir ||
              !valid(seq))
            return null;
          owner ??= item;
          final parent = item['parentID'];
          if (parent != null && parent is! String) return null;
          cursor = parent;
        }
        return owner;
      }

      final queue = owners.iterator;
      Future<void> lookup() async {
        while (valid(seq) && queue.moveNext()) {
          final id = queue.current;
          final owner = await findOwner(id);
          if (owner != null) sessions[id] = owner;
        }
      }

      await Future.wait([for (int i = 0; i < 4; i++) lookup()]);
      if (!valid(seq)) return;
      setState(() {
        rows
          ..clear()
          ..addAll(sessions);
        running.clear();
        waiting.clear();
        for (final id in sessions.keys) {
          final state = states[id];
          if (state is! Data) continue;
          if (state['type'] == 'busy') running[id] = _Attention.busy;
          if (state['type'] == 'retry') running[id] = _Attention.retry;
        }
        for (final req in tasks) {
          if (sessions.containsKey(req.session))
            waiting.putIfAbsent(req.session, () => []).add(req);
        }
        warning = incomplete ? '部分状态未能读取，请刷新核对。' : null;
      });
    } catch (_) {
      if (valid(seq)) setState(() => warning = '未能刷新当前项目会话，请重试。');
    } finally {
      if (valid(seq)) {
        setState(() => loading = false);
        if (dirty) {
          dirty = false;
          unawaited(load());
        }
      }
    }
  }

  Set<String> pins() {
    try {
      final map = jsonDecode(p.data['pinnedSessions'] ?? '{}');
      final ids = map is Data ? map[_scope(p, widget.dir)] : null;
      if (ids is List) return ids.whereType<String>().toSet();
    } on FormatException {}
    return {};
  }

  void update(_Filter next, {bool clear = false}) {
    setState(() {
      filter = next;
      if (clear) query.clear();
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget tile(Data row, bool pinned, [_PanelRequest? request]) {
    final cs = colors(context);
    final id = row['id'] as String;
    final current = id == widget.currentId;
    final alerts = waiting[id];
    final showError = request == null && failed(id);
    final kind = request?.kind ?? alerts?.firstOrNull?.kind ?? running[id];
    final detail = [
      if (current) '当前',
      if (row['parentID'] != null) '子代理',
      if (showError) '运行异常',
      if (request == null && alerts != null && filter != _Filter.waiting)
        alerts.length == 1
            ? alerts.first.kind.label
            : alerts.length.toString() + ' 项待处理',
      if (request == null && running.containsKey(id)) running[id]!.label,
      if (request?.detail.isNotEmpty == true) request!.detail,
      if (request == null && draft(id)) '草稿',
      if (request == null && row['agent'] is String) displaySafe(row['agent']),
    ];
    final accent = showError
        ? cs.error
        : kind?.waiting == true
        ? cs.tertiary
        : cs.primary;
    final t = tokensOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: current ? t.panel : cs.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(15),
          side: BorderSide(
            color: current ? t.primary.withValues(alpha: 0.4) : t.hairline,
            width: current ? 1.1 : 0.8,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: current
                ? Border(left: BorderSide(color: t.primary, width: 3.5))
                : null,
          ),
          child: ListTile(
          key: ValueKey(
            request == null
                ? 'pick-' + id
                : 'task-' + request.kind.name + '-' + request.id,
          ),
          selected: current,
          minLeadingWidth: 20,
          horizontalTitleGap: 10,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: Icon(
            showError
                ? Icons.error_outline_rounded
                : kind?.icon ??
                      (pinned
                          ? Icons.push_pin_rounded
                          : draft(id)
                          ? Icons.edit_note_rounded
                          : Icons.chat_bubble_outline_rounded),
            color: accent,
            size: 20,
          ),
          title: Text(
            title(row),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          subtitle: detail.isEmpty
              ? null
              : Text(
                  detail.join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: !showError && kind == null
                        ? cs.onSurfaceVariant
                        : accent,
                  ),
                ),
          trailing: Icon(
            current ? Icons.check_circle_rounded : Icons.chevron_right_rounded,
            size: 18,
            color: current ? cs.primary : cs.onSurfaceVariant,
          ),
          onTap: () => widget.onSelect(
            request == null
                ? row
                : {
                    ...row,
                    'requestID': request.id,
                    'requestType': request.kind == _Attention.approval
                        ? 'permission'
                        : 'question',
                  },
          ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    final pinned = pins();
    final q = query.text.trim().toLowerCase();
    final allTasks = waiting.values.expand((list) => list).toList();
    final errors = rows.keys.where(failed).toList();
    final count = allTasks.length + errors.length;
    final groups = <String, List<Widget Function()>>{};
    void add(String label, Widget Function() build) {
      groups.putIfAbsent(label, () => []).add(build);
    }

    bool matches(Data s) =>
        q.isEmpty ||
        title(s).toLowerCase().contains(q) ||
        (s['agent'] is String &&
            (s['agent'] as String).toLowerCase().contains(q));
    if (filter == _Filter.waiting) {
      for (final task in allTasks) {
        final row = rows[task.session]!;
        if (matches(row))
          add(
            task.kind.label,
            () => tile(row, pinned.contains(task.session), task),
          );
      }
      for (final id in errors) {
        final row = rows[id]!;
        if (matches(row)) add('运行异常', () => tile(row, pinned.contains(id)));
      }
    } else {
      if (draft(null) && filter != _Filter.working && '新会话'.contains(q)) {
        add(
          '草稿',
          () => Surface(
            child: ListTile(
              leading: Icon(Icons.edit_note_rounded, color: cs.primary),
              title: const Text('新会话草稿'),
              onTap: () => widget.onSelect(null),
            ),
          ),
        );
      }
      for (final entry in rows.entries) {
        final id = entry.key, row = entry.value;
        if (!matches(row) ||
            (filter == _Filter.working && !running.containsKey(id)) ||
            (filter == _Filter.draft && !draft(id)))
          continue;
        final group = id == widget.currentId
            ? '当前会话'
            : waiting.containsKey(id)
            ? '待处理会话'
            : failed(id)
            ? '运行异常'
            : pinned.contains(id)
            ? '置顶'
            : running.containsKey(id)
            ? '进行中'
            : draft(id)
            ? '草稿'
            : '最近会话';
        add(group, () => tile(row, pinned.contains(id)));
      }
    }
    final entries = <Widget Function()>[];
    for (final label in const [
      '待审批',
      '待回答',
      '当前会话',
      '待处理会话',
      '运行异常',
      '置顶',
      '进行中',
      '草稿',
      '最近会话',
    ]) {
      final list = groups[label];
      if (list == null) continue;
      entries.add(
        () => Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
          child: Text(
            label == '当前会话' ? label : label + '  ' + list.length.toString(),
            style: Theme.of(
              c,
            ).textTheme.labelLarge?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      );
      entries.addAll(list);
    }

    return ColoredBox(
      color: Theme.of(c).scaffoldBackgroundColor,
      child: SafeArea(
        top: !widget.tasks,
        child: RefreshIndicator(
          onRefresh: load,
          child: ListView.builder(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 20),
            itemCount: entries.length + 1,
            itemBuilder: (context, i) {
              if (i != 0) return entries[i - 1]();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!widget.tasks)
                              Text(
                                '项目会话',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(c).textTheme.titleMedium
                                    ?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 18,
                                    ),
                              ),
                            Text(
                              leaf(widget.dir),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(c).textTheme.titleMedium
                                  ?.copyWith(
                                    color: cs.primary,
                                    fontSize: widget.tasks ? 17 : 13,
                                  ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新会话',
                        onPressed: loading ? null : load,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                      FilledButton.icon(
                        onPressed: () => widget.onSelect(null),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        icon: const Icon(Icons.add, size: 19),
                        label: const Text('新会话'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: query,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: '搜索会话标题',
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: q.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜索',
                              onPressed: () => update(filter, clear: true),
                              icon: const Icon(Icons.clear_rounded),
                            ),
                    ),
                    onChanged: (_) => update(filter),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 5,
                    children: [
                      for (final e in {
                        _Filter.all: '全部',
                        _Filter.waiting: '待处理 ' + count.toString(),
                        _Filter.working: '进行中',
                        _Filter.draft: '草稿',
                      }.entries)
                        ChoiceChip(
                          label: Text(e.value),
                          padding: EdgeInsets.zero,
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 7,
                          ),
                          labelStyle: const TextStyle(fontSize: 13),
                          selected: filter == e.key,
                          showCheckmark: false,
                          onSelected: (_) => update(e.key),
                        ),
                    ],
                  ),
                  if (loading) const LinearProgressIndicator(minHeight: 2),
                  if (warning != null)
                    Text(warning!, style: TextStyle(color: cs.error)),
                  if (entries.isEmpty && !loading)
                    Padding(
                      padding: const EdgeInsets.only(top: 42),
                      child: Column(
                        children: [
                          Icon(
                            warning != null
                                ? Icons.sync_problem_rounded
                                : q.isNotEmpty
                                ? Icons.search_off_rounded
                                : filter == _Filter.waiting
                                ? Icons.task_alt_rounded
                                : Icons.forum_outlined,
                            color: cs.primary,
                            size: 32,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            warning != null
                                ? '暂时无法核对全部会话'
                                : q.isNotEmpty
                                ? '没有符合条件的会话'
                                : filter == _Filter.waiting
                                ? '暂无待处理任务'
                                : '暂无会话',
                          ),
                          TextButton(
                            onPressed: warning != null
                                ? load
                                : () => update(_Filter.all, clear: true),
                            child: Text(warning != null ? '重试' : '显示全部'),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
