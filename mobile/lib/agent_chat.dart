part of 'main.dart';

/// Flutter view of a single PCL-owned Claude Code / Codex process. Receives
/// typed events over the private host pipe, never terminal escape sequences.
class AgentChat extends StatefulWidget {
  const AgentChat({
    super.key,
    required this.p,
    required this.agent,
    required this.dir,
  });
  final Prefs p;
  final String agent, dir;
  @override
  State<AgentChat> createState() => _AgentChatState();
}

class _AgentChatState extends State<AgentChat> with WidgetsBindingObserver {
  bool historySession = false, restorePending = true, restoringCli = false;
  bool background = false, syncStalled = false;
  int syncSeq = 0;
  Timer? syncTimeout, restoreDeadline;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      background = true;
      syncTimeout?.cancel();
    } else if (state == AppLifecycleState.resumed && background) {
      background = false;
      refreshProgress();
    }
  }

  static const pipe = MethodChannel('pocket/pty');
  final text = TextEditingController();
  final scroll = ScrollController();
  final focus = FocusNode();
  final rows = <Data>[];
  final pending = <String, Data>{};
  final indices = <String, int>{};
  late final info = _CliProfile(widget.agent);
  void redraw(VoidCallback change) => setState(change);
  bool switching = false, commandDialog = false, resuming = false;
  String? feedback, steerKey, steerDraft;
  int steerRevision = 0;
  bool get canSteer =>
      widget.agent == 'codex' &&
      busy &&
      ready &&
      steerKey != null &&
      !stopping &&
      !writing &&
      !leaving &&
      !ended &&
      !collapsed &&
      pending.isEmpty &&
      !responding;
  Timer? feedbackTimer;
  void hint(String message) {
    if (!mounted) return;
    feedbackTimer?.cancel();
    setState(() => feedback = message);
    feedbackTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => feedback = null);
    });
  }

  bool failedTurn = false;
  bool ready = false,
      busy = false,
      collapsed = false,
      keptDraft = false,
      writing = false,
      leaving = false,
      ended = false,
      responding = false,
      stopping = false;
  String? warning;
  int round = 0;
  Timer? watchdog;
  Future<bool>? closeFuture;
  String get name => widget.agent == 'claude' ? 'Claude Code' : 'Codex';
  Prefs get p => widget.p;
  bool get canSubmit => !collapsed && canChangeModel;
  bool get canChangeModel =>
      ready &&
      !busy &&
      !writing &&
      !switching &&
      !restorePending &&
      !resuming &&
      !ended &&
      !leaving &&
      pending.isEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    pipe.setMethodCallHandler(incoming);
    unawaited(open());
  }

  Future<void> open() async {
    watchdog = Timer(const Duration(seconds: 75), () {
      if (mounted && !ready && !ended)
        setState(() => warning = '官方程序尚未就绪。可返回检查 PCL 登录状态或使用备用终端。');
    });
    try {
      final started = await pipe.invokeMethod<bool>('start', {
        'agent': widget.agent,
        'directory': widget.dir,
        'conversation': true,
        'cols': 80,
        'rows': 24,
      });
      if (started != true) throw const FormatException();
    } catch (e) {
      if (mounted && closeFuture == null)
        setState(() {
          ended = true;
          warning = e is PlatformException && e.code == 'login'
              ? '请先回到工作台登录 PCL。'
              : '启动失败，请检查目录与登录状态，或返回使用备用终端。';
        });
    }
  }

  void follow({bool force = false}) {
    bool reading() =>
        scroll.hasClients &&
        (scroll.position.isScrollingNotifier.value || scroll.offset > 24);
    if (collapsed || (!force && reading())) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !collapsed && scroll.hasClients && (force || !reading()))
        scroll.jumpTo(scroll.position.minScrollExtent);
    });
  }

  void finish() {
    watchdog?.cancel();
    busy = false;
    steerKey = steerDraft = null;
    stopping = false;
    keptDraft = false;
    pending.clear();
  }

  Future<Object?> incoming(MethodCall call) async {
    if (!mounted || ended || closeFuture != null) return null;
    if (call.method == 'exit') {
      if (busy && !leaving && !stopping && call.arguments != 0 && !failedTurn)
        p.alerts.send(widget.agent, 'error');
      setState(() {
        finish();
        ended = true;
        warning = call.arguments == 0
            ? '本次对话已结束。'
            : '官方程序已退出，可返回检查 PCL 登录状态或打开备用终端。';
      });
      return null;
    }
    if (call.method != 'data' || call.arguments is! String) return null;
    Data event;
    try {
      event = jsonDecode(call.arguments as String) as Data;
    } catch (_) {
      return null;
    }
    if (event.containsKey('snapshot') && event['snapshot'] != syncSeq)
      return null;
    final type = event['type'], key = event['id'];
    setState(() {
      switch (type) {
        case 'sync':
          acceptProgress(event);
        case 'selectionNotice':
          hint(displaySafe(event['message']));
        case 'steerReady':
          if (widget.agent == 'codex' &&
              busy &&
              !stopping &&
              event['key'] is String)
            steerKey = event['key'];
        case 'steerResult':
          if (steerDraft == null || event['key'] != steerKey) return;
          final sent = steerDraft!;
          steerDraft = null;
          if (event['ok'] == true) {
            final key = 'steer-' + (++steerRevision).toString();
            indices[key] = rows.length;
            rows.add({
              'info': {'role': 'user', 'id': key},
              'parts': [
                {'type': 'text', 'text': sent},
              ],
            });
            if (text.text == sent) text.clear();
            keptDraft = false;
            follow(force: true);
            if (ModalRoute.of(context)?.isCurrent == true) hint('Codex 已接收插话');
          } else if (event['uncertain'] == true) {
            steerKey = null;
            warning = '未确认插话是否送达。请先核对本轮回复，应用不会重发。';
          } else {
            warning = '本轮未接受插话。可在本轮结束后手动发送。';
          }
        case 'resumed':
          if (resuming) {
            historySession = true;
            restorePending = true;
            restoreDeadline?.cancel();
            restoreDeadline = Timer(const Duration(seconds: 4), () {
              if (mounted && restorePending)
                redraw(() {
                  restorePending = false;
                  refreshProgress();
                });
            });
          }
          restoreMessages(event);
        case 'context':
        case 'sessions':
        case 'startup':
        case 'modelState':
        case 'models':
        case 'commands':
        case 'details':
        case 'usage':
        case 'diff':
        case 'unavailable':
          if (event['category'] == 'resume' && type == 'unavailable') {
            resuming = false;
            warning = '无法恢复该会话，仍停留在原对话。';
          }
          info.accept(event);
          if (type == 'modelState' &&
              info.id != null &&
              info.levels.isNotEmpty) {
            info.localEfforts[info.id!] = info.effort;
          }
          if (type == 'modelState' && ready) {
            if (event['rolledBack'] == true ||
                event['committed'] == true ||
                (event['nativeUpdate'] == true &&
                    !switching &&
                    !restorePending))
              rememberConfirmed();
            // A resume snapshot is not the result of model/list. It can
            // arrive while Codex is still reporting the available levels.
            if (restorePending && !event.containsKey('snapshot'))
              restoreCliSelection(finalCatalog: true);
          }
          if (type == 'unavailable' && event['category'] == 'models')
            restoreCliSelection(finalCatalog: true);
        case 'modelResult':
          switching = false;
          final restoring = restoringCli;
          restoringCli = false;
          if (event['ok'] != true) {
            if (event['partial'] == true) rememberConfirmed();
            warning = displaySafe(event['tip'] ?? '未能切换模型。');
          } else {
            warning = null;
            rememberConfirmed(saveProject: !restoring);
            if (!restoring && ModalRoute.of(context)?.isCurrent == true)
              hint(info.next ? '下一轮使用 ' + info.label : '已切换到 ' + info.label);
          }
        case 'rejected':
          if (busy &&
              rows.isNotEmpty &&
              rows.last['info']?['id'] == 'user-' + round.toString()) {
            final previous = rows.removeLast();
            indices.remove(previous['info']['id']);
            if (text.text.isEmpty) text.text = previous['parts'].first['text'];
          }
          finish();
          warning = displaySafe(event['message'] ?? '未发送。');
        case 'ready':
          watchdog?.cancel();
          ready = true;
          warning = null;
          if (event['discovery'] == true) discover();
          restoreCliSelection(finalCatalog: event['discovery'] != true);
        case 'text':
        case 'tool':
          if (key is! String || key.isEmpty) return;
          final id = round.toString() + '/' + type + '/' + key;
          final part = type == 'text'
              ? {
                  'type': 'text',
                  'text': event['text'] is String ? event['text'] : '',
                }
              : {
                  'type': 'tool',
                  'id': id,
                  'tool': event['title'] is String ? event['title'] : '工具调用',
                  'state': {
                    'status': event['status'],
                    'output': event['output'],
                  },
                };
          final row = {
            'info': {'id': id, 'role': 'assistant'},
            'parts': [part],
          };
          final i = indices[id];
          if (i == null) {
            indices[id] = rows.length;
            rows.add(row);
          } else {
            rows[i] = row;
          }
          follow();
        case 'approval':
        case 'question':
          if (key is String && key.isNotEmpty) {
            if (!pending.containsKey(key) && !stopping)
              p.alerts.send(
                widget.agent,
                type == 'question' ? 'question' : 'approval',
              );
            pending[key] = event;
          }
        case 'resolved':
          pending.remove(key);
        case 'idle':
          if (busy && !stopping && !failedTurn && !leaving)
            p.alerts.send(widget.agent, 'done');
          finish();
        case 'error':
          if (busy && !stopping && !failedTurn && !leaving)
            p.alerts.send(widget.agent, 'error');
          failedTurn = true;
          final reason = event['message'];
          warning = reason is String && reason.isNotEmpty
              ? displaySafe(reason)
              : '本轮处理失败，请查看程序状态。';
      }
    });
    return null;
  }

  Future<bool> write(Data event) async {
    if (ended || leaving || !ready) return false;
    try {
      final result = await pipe.invokeMethod<bool>('write', {
        'data': jsonEncode(event),
      });
      if (result == true) return true;
    } catch (_) {}
    if (mounted && !ended && !leaving)
      setState(() => warning = '未能确认操作是否送达，请先核对当前会话。');
    return false;
  }

  Future<void> submit() async {
    final raw = text.text;
    if (busy && raw.trim().isNotEmpty && !collapsed) {
      setState(() => keptDraft = true);
      return;
    }
    if (!canSubmit || raw.trim().isEmpty || background) return;
    final typed = _parseSlash(raw);
    if (typed != null) {
      await routeInput(raw, typed);
      return;
    }
    await transmit(raw, {'type': 'send', 'text': raw});
  }

  Future<void> transmit(String raw, Data frame) async {
    if (!canSubmit) return;
    cancelSync();
    restorePending = false;
    final userId = 'user-' + (++round).toString();
    final user = {
      'info': {'role': 'user', 'id': userId},
      'parts': [
        {'type': 'text', 'text': raw},
      ],
    };
    setState(() {
      warning = null;
      keptDraft = false;
      failedTurn = false;
      writing = busy = true;
      indices[userId] = rows.length;
      rows.add(user);
    });
    follow(force: true);
    final ok = await write(frame);
    if (!mounted) return;
    setState(() {
      writing = false;
      if (ok) {
        if (text.text == raw && indices.containsKey(userId)) text.clear();
      } else {
        if (rows.isNotEmpty && identical(rows.last, user)) {
          indices.remove(userId);
          rows.removeLast();
        }
        busy = false;
      }
    });
  }

  Future<void> sendSteer() async {
    final raw = text.text, key = steerKey;
    if (!canSteer ||
        steerDraft != null ||
        raw.trim().isEmpty ||
        _parseSlash(raw) != null)
      return;
    setState(() {
      steerDraft = raw;
      warning = null;
    });
    final ok = await write({'type': 'steer', 'key': key, 'text': raw});
    if (!ok && mounted && key == steerKey)
      setState(() {
        steerDraft = steerKey = null;
      });
  }

  Future<void> stopTurn() async {
    if (stopping || !busy || writing || ended) return;
    cancelSync();
    setState(() => stopping = true);
    final ok = await write({'type': 'stop'});
    if (mounted && !ok) setState(() => stopping = false);
  }

  Future<void> resolve() async {
    if (responding || pending.isEmpty || stopping) return;
    final event = pending.values.first;
    final id = event['id'];
    setState(() => responding = true);
    try {
      Data answer;
      if (event['type'] == 'question') {
        final questions = (event['questions'] as List? ?? const [])
            .whereType<Data>()
            .toList();
        if (questions.isEmpty) return;
        final result = await push<List<List<String>>>(
          context,
          Questions(questions),
        );
        if (result == null) return;
        answer = {'type': 'answer', 'id': id, 'answers': result};
      } else {
        final detail = displaySafe(
          event['detail'] is String ? event['detail'] : '',
        );
        final choice = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('允许这次操作？'),
            content: SingleChildScrollView(
              child: SelectableText(
                [
                  displaySafe(
                    event['title'] is String ? event['title'] : '工具调用',
                  ),
                  if (detail.isNotEmpty) detail,
                ].join('\n\n'),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('拒绝'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(event['scope'] == 'turn' ? '本轮允许' : '允许一次'),
              ),
            ],
          ),
        );
        if (choice == null) return;
        answer = {'type': 'approval', 'id': id, 'allow': choice};
      }
      if (!mounted || stopping || !identical(pending[id], event)) return;
      if (await write(answer) && mounted && identical(pending[id], event))
        setState(() => pending.remove(id));
    } finally {
      if (mounted) setState(() => responding = false);
    }
  }

  Future<bool> close() async {
    if (ended) return true;
    try {
      return await pipe.invokeMethod<bool>('stop') == true;
    } catch (_) {
      return false;
    }
  }

  void back() {
    if (leaving) return;
    if (ended || collapsed) {
      unawaited(endConversation());
      return;
    }
    focus.unfocus();
    setState(() => collapsed = true);
  }

  Future<void> endConversation({
    String? transition,
    String? terminalCommand,
  }) async {
    if (leaving) return;
    focus.unfocus();
    setState(() => leaving = true);
    if (!ended) {
      final leave = await confirm(
        context,
        transition == 'new'
            ? '开始新对话？'
            : transition == 'resume'
            ? '在原版终端恢复历史？'
            : transition == 'terminal'
            ? '切换到原版终端？'
            : '结束本次对话？',
        [
          if (busy) '官方程序还在工作，退出会中断任务。' else '退出会关闭本次程序。',
          if (text.text.trim().isNotEmpty) '输入框里的草稿会丢失。',
          if (transition == 'new')
            '将由官方 PCL 在当前目录重新启动一次，原对话不再附着。'
          else if (transition == 'resume')
            '将通过 pcl claude --resume 在原版终端打开历史选择器，由你选择是否继续。'
          else if (terminalCommand != null)
            '/' + terminalCommand + ' 只在原版终端可用。切换后请在终端内输入命令，不会自动执行。'
          else if (transition == 'terminal')
            '将退出当前移动对话，在同一目录单独启动官方终端。不会自动恢复或发送任何内容。'
          else
            '此页面不保存本地对话副本。',
        ].join('\n'),
        transition == 'new'
            ? '结束并新建'
            : transition == 'terminal' || transition == 'resume'
            ? '结束并切换'
            : '结束并返回',
      );
      if (!mounted) return;
      if (!leave) {
        setState(() => leaving = false);
        return;
      }
    }
    if (!await (closeFuture ??= close())) {
      if (mounted)
        setState(() {
          leaving = false;
          closeFuture = null;
          warning = '还未确认程序退出，请再次返回。';
        });
      return;
    }
    if (mounted) Navigator.pop(context, transition);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    syncTimeout?.cancel();
    restoreDeadline?.cancel();
    watchdog?.cancel();
    pipe.setMethodCallHandler(null);
    feedbackTimer?.cancel();
    info.dispose();
    if (!ended) unawaited(closeFuture ??= close());
    scroll.dispose();
    text.dispose();
    focus.dispose();
    super.dispose();
  }

  void draft(String value, bool quote) {
    final insert = quote
        ? value.split('\n').map((s) => '> ' + s).join('\n') + '\n\n'
        : value;
    final next = text.text.isEmpty ? insert : text.text + '\n\n' + insert;
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    focus.requestFocus();
  }

  String lastPreview() {
    for (final row in rows.reversed) {
      final value = visibleMessageText(row).trim();
      if (value.isNotEmpty) return value;
    }
    return busy ? '等待官方程序回复' : '还没有消息';
  }

  Widget overview(BuildContext context, String status) {
    final theme = Theme.of(context), cs = theme.colorScheme;
    final unsent = text.text.trim();
    final waiting = pending.isNotEmpty && !stopping;
    final label = waiting
        ? (pending.values.first['type'] == 'approval' ? '待审批' : '待回答')
        : status;
    void resume() {
      if (!leaving) setState(() => collapsed = false);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Container(
          decoration: BoxDecoration(
            color: cs.panel,
            borderRadius: BorderRadius.circular(22),
          ),
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_open_rounded, color: cs.primary, size: 23),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      leaf(widget.dir),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                displaySafe(widget.dir),
                style: TextStyle(
                  fontFamily: p.mono,
                  fontSize: 13,
                  color: cs.panelDetail,
                ),
              ),
            ],
          ),
        ),
        section(context, '当前对话'),
        Surface(
          child: InkWell(
            onTap: leaving ? null : resume,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.chat_bubble_outline_rounded,
                        size: 20,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        label,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: waiting ? cs.tertiary : cs.primary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    lastPreview(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                  if (unsent.isNotEmpty) ...[
                    const Divider(height: 28),
                    Text(
                      '未发送草稿',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      displaySafe(unsent),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (waiting) ...[
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Icon(
                          Icons.pending_actions_rounded,
                          color: cs.tertiary,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '有 ' + pending.length.toString() + ' 项等待你处理',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.tertiary,
                            ),
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: cs.tertiary),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (warning != null) ...[
          const SizedBox(height: 14),
          Text(
            warning!,
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.error),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: leaving ? null : resume,
          icon: const Icon(Icons.arrow_forward_rounded),
          label: Text(ended ? '查看对话' : '继续对话'),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: leaving ? null : endConversation,
          icon: Icon(
            ended ? Icons.folder_open_rounded : Icons.exit_to_app_rounded,
            size: 19,
          ),
          label: Text(ended ? '返回项目选择' : '结束对话'),
          style: TextButton.styleFrom(
            foregroundColor: ended ? cs.primary : cs.error,
          ),
        ),
        if (!ended)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Text(
              '收起后本次对话仍保持连接。结束对话会关闭程序，未发送的草稿不会保存。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
      ],
    );
  }

  Widget composer(BuildContext c) {
    final cs = colors(c);
    final low =
        MediaQuery.sizeOf(c).height - MediaQuery.viewInsetsOf(c).bottom < 420;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Surface(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: text,
                  builder: (context, value, _) =>
                      value.text.trim().isEmpty || writing
                      ? const SizedBox.shrink()
                      : Semantics(
                          liveRegion: true,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(9, 4, 5, 3),
                            child: Row(
                              children: [
                                Icon(
                                  keptDraft
                                      ? Icons.check_circle_outline_rounded
                                      : Icons.edit_note_rounded,
                                  size: 18,
                                  color: cs.primary,
                                ),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    steerDraft != null
                                        ? '等待 Codex 确认插话…'
                                        : canSteer &&
                                              _parseSlash(value.text) == null
                                        ? (keptDraft ? '未发送，草稿已保留' : '也可补充到本轮')
                                        : keptDraft
                                        ? '未发送，草稿已保留。本轮结束后手动发送'
                                        : '草稿保留，本轮结束后手动发送',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(color: cs.primary),
                                  ),
                                ),
                                if (canSteer &&
                                    steerDraft == null &&
                                    _parseSlash(value.text) == null)
                                  FilledButton.tonalIcon(
                                    onPressed: sendSteer,
                                    icon: const Icon(
                                      Icons.subdirectory_arrow_right_rounded,
                                      size: 17,
                                    ),
                                    label: const Text('插话'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: text,
                      focusNode: focus,
                      minLines: 1,
                      maxLines: low ? 2 : 6,
                      style: const TextStyle(fontSize: 16),
                      keyboardType: TextInputType.multiline,
                      textInputAction: p.yes('enter')
                          ? busy
                                ? TextInputAction.done
                                : TextInputAction.send
                          : TextInputAction.newline,
                      onChanged: (_) {
                        if (keptDraft || feedback != null)
                          setState(() {
                            keptDraft = false;
                            feedback = null;
                          });
                      },
                      onSubmitted: (_) {
                        if (p.yes('enter')) submit();
                      },
                      decoration: InputDecoration(
                        hintText: busy ? '可先写下一条' : '输入消息',
                        suffixIcon: _expandDraft(
                          writing || leaving
                              ? null
                              : () async {
                                  focus.unfocus();
                                  await push<void>(
                                    c,
                                    _DraftEditor(text, widget.dir),
                                  );
                                  if (mounted && keptDraft)
                                    setState(() => keptDraft = false);
                                },
                        ),
                      ),
                    ),
                  ),
                  if (busy)
                    IconButton.outlined(
                      tooltip: '停止生成',
                      onPressed: stopping || writing ? null : stopTurn,
                      icon: const Icon(Icons.stop_rounded),
                    )
                  else
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: text,
                      builder: (_, v, _) => IconButton.filled(
                        tooltip: '发送',
                        onPressed: canSubmit && v.text.trim().isNotEmpty
                            ? submit
                            : null,
                        icon: const Icon(Icons.arrow_upward_rounded),
                      ),
                    ),
                ],
              ),
              if (!busy) controlBar(c),
            ],
          ),
        ),
      ),
    );
  }

  Widget conversation(BuildContext c) {
    final cs = colors(c);
    return Column(
      children: [
        if (!ended && (!ready || busy || resuming))
          const LinearProgressIndicator(minHeight: 2),
        if (warning != null)
          Material(
            color: cs.errorContainer,
            child: ListTile(
              title: Text(
                warning!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: cs.onErrorContainer),
              ),
              trailing: IconButton(
                tooltip: '关闭提示',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => warning = null),
              ),
            ),
          ),
        Expanded(
          child: _SlashOverlay(
            text: text,
            focus: focus,
            commands: info.commands,
            loading: info.readingSkills,
            enabled: canSubmit,
            onPick: pickCommand,
            child: rows.isEmpty
                ? welcome(c)
                : FollowLatest(
                    inputFocus: focus,
                    controller: scroll,
                    revision: rows.lastOrNull?['info']?['id'],
                    onLatest: () => follow(force: true),
                    child: ListView.builder(
                      reverse: true,
                      controller: scroll,
                      padding: const EdgeInsets.all(14),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.manual,
                      itemCount: rows.length,
                      findChildIndexCallback: (key) {
                        final i = key is ValueKey<String>
                            ? indices[key.value]
                            : null;
                        return i == null ? null : rows.length - i - 1;
                      },
                      itemBuilder: (context, i) {
                        final row = rows[rows.length - i - 1];
                        return MessageTile(
                          key: ValueKey<String>(row['info']['id']),
                          message: row,
                          mono: p.mono,
                          codeSize: p.codeSize,
                          showReasoning: false,
                          wrap: p.yes('codeWrap', true),
                          compact: p.yes('compact'),
                          onDraft: draft,
                        );
                      },
                    ),
                  ),
          ),
        ),
        if (pending.isNotEmpty)
          Material(
            color: cs.primaryContainer,
            child: ListTile(
              leading: const Icon(Icons.shield_outlined),
              title: Text(
                pending.values.first['type'] == 'approval'
                    ? '需要确认权限'
                    : '有问题等你回答',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: responding || stopping ? null : resolve,
            ),
          ),
        if (ended)
          Padding(
            padding: const EdgeInsets.all(14),
            child: FilledButton(onPressed: back, child: const Text('返回项目选择')),
          )
        else
          composer(c),
      ],
    );
  }

  @override
  Widget build(BuildContext c) => ListenableBuilder(
    listenable: p,
    builder: (ctx, _) {
      final cs = colors(c);
      final status = ended
          ? '已结束'
          : !ready
          ? '正在连接'
          : resuming
          ? '恢复中'
          : stopping
          ? '正在停止'
          : pending.isNotEmpty
          ? '等待确认'
          : busy
          ? '处理中'
          : '就绪';
      return PopScope(
        canPop: ended,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) back();
        },
        child: Scaffold(
          appBar: AppBar(
            leading: BackButton(onPressed: back),
            leadingWidth: 46,
            titleSpacing: 6,
            toolbarHeight: (MediaQuery.textScalerOf(c).scale(37) + 12).clamp(
              56.0,
              100.0,
            ),
            title: collapsed
                ? const Text('会话概览')
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17),
                      ),
                      Text(
                        leaf(widget.dir) + ' · ' + status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurfaceVariant,
                          fontWeight: FontWeight.normal,
                        ),
                      ),
                    ],
                  ),
            actions: [
              if (!collapsed && ready && !ended && (busy || syncStalled))
                IconButton(
                  tooltip: '刷新进度',
                  onPressed: () => refreshProgress(manual: true),
                  icon: const Icon(Icons.refresh_rounded),
                )
              else if (!collapsed)
                IconButton(
                  tooltip: '启动输出',
                  icon: const Icon(Icons.terminal_rounded),
                  onPressed: () => facts('output'),
                ),
              if (!collapsed && !ended)
                IconButton(
                  tooltip: '结束对话',
                  icon: const Icon(Icons.exit_to_app_rounded),
                  onPressed: leaving ? null : endConversation,
                ),
              IconButton(
                tooltip: '对话设置',
                icon: const Icon(Icons.settings_outlined),
                onPressed: () => push(c, Settings(p, nested: true)),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Offstage(
                  offstage: collapsed,
                  child: TickerMode(
                    enabled: !collapsed,
                    child: ExcludeFocus(
                      excluding: collapsed,
                      child: conversation(c),
                    ),
                  ),
                ),
                if (collapsed) overview(c, status),
                if (!collapsed && feedback != null)
                  Positioned(
                    top: 4,
                    left: 16,
                    right: 16,
                    child: IgnorePointer(
                      child: Material(
                        color: cs.inverseSurface,
                        borderRadius: BorderRadius.circular(15),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 9,
                            horizontal: 15,
                          ),
                          child: Text(
                            feedback!,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: cs.onInverseSurface,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
