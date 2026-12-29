part of 'main.dart';

/// The only request that can submit a prompt is submit(), reached from the
/// composer. Reconnects and delayed UI events only refresh local state.
class Chat extends StatefulWidget {
  const Chat({
    required this.p,
    required this.dir,
    required this.title,
    this.id,
    this.sub = false,
    this.request,
    this.onSwitch,
    this.initialOptions,
    this.initialDraft = "",
    super.key,
  });
  final Prefs p;
  final String? id;
  final String title, dir, initialDraft;
  final bool sub;
  final Data? request;
  final _NewChat? initialOptions;
  final void Function(Data?, String?, _NewChat?)? onSwitch;
  @override
  State<Chat> createState() => _Chat();
}

class _Chat extends State<Chat> with WidgetsBindingObserver {
  void redraw(VoidCallback fn) => setState(fn);
  Engine get api => widget.p.engine!;
  String get dir => widget.dir;
  late String? id = widget.id;
  late String title = widget.title;
  final shell = GlobalKey<ScaffoldState>();
  late Data? focusedRequest = widget.request;
  final text = TextEditingController();
  final inputFocus = FocusNode();
  bool choseOptions = false;
  bool restoringChoice = false,
      choiceLoaded = false,
      waitingForOwnMessage = false;
  int choiceEpoch = 0, loadEpoch = 0, pendingReads = 0;
  bool choiceUnavailable = false;
  String? beforeMessage;
  bool reconcileAfterWeb = false, syncing = false;
  final localEfforts = <String, String?>{};
  void detachReads() {
    loadEpoch++;
    syncing = reading = paging = dirty = false;
    tick?.cancel();
    reconnect?.cancel();
    poll?.cancel();
    events?.cancel();
    events = null;
    if (restoringChoice) {
      choiceEpoch++;
      restoringChoice = false;
      choiceLoaded = false;
    }
  }

  List<Data> commandRows = [];
  Future<List<Data>>? readingCommands;
  int commandEpoch = 0;
  bool commandsLoaded = false,
      commandError = false,
      routingSlash = false,
      commandRunning = false,
      commandAborted = false;
  String? currentStep() {
    for (final row in rows.reversed) {
      final info = row['info'];
      if (info is! Data || info['role'] == 'user') break;
      final parts = row['parts'];
      if (parts is! List) continue;
      for (final part in parts.reversed.whereType<Data>()) {
        final state = part['state'];
        if (part['type'] != 'tool' ||
            state is! Data ||
            state['status'] != 'running')
          continue;
        return switch (part['tool']) {
          'read' => '正在读取文件',
          'bash' || 'shell' => '正在运行命令',
          'task' => '子代理执行中',
          'edit' || 'write' || 'apply_patch' => '正在修改文件',
          'grep' || 'list' || 'glob' => '正在搜索项目',
          'webfetch' || 'websearch' => '正在查询网页',
          _ => '正在调用工具',
        };
      }
    }
    return null;
  }

  String? retryLabel;
  void rememberDraft() {
    if (widget.sub) return;
    final key = (dir, id);
    if (text.text.trim().isEmpty) {
      widget.p.drafts.remove(key);
    } else {
      widget.p.drafts[key] = text.value.copyWith(composing: TextRange.empty);
    }
  }

  Future<void> initialPreferences() async {
    if (id != null || choseOptions) return;
    if (widget.p.selections.read(selectionKey) != null) {
      await recallChoice();
      return;
    }
    if (_savedDefaults(widget.p, dir).isEmpty) {
      if (model != null || agent != null || effort != null) {
        setState(() {
          model = null;
          agent = null;
          effort = null;
        });
      }
      return;
    }
    selecting = true;
    try {
      await applyChatDefaults(widget.p, dir, (next, persona, depth) {
        if (!mounted || id != null || choseOptions) return;
        setState(() {
          model = next;
          agent = persona;
          effort = depth;
        });
      });
    } finally {
      if (mounted) setState(() => selecting = false);
    }
  }

  final scroll = ScrollController();
  StreamSubscription<Data>? events;
  Timer? tick, reconnect, poll, steerFeedback;
  List<Data> rows = [], permissions = [], questions = [];
  Data? model;
  String? effort;

  Future<void> pickEffort() async {
    if (busy || sending || selecting || restoringChoice || webOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (model == null) {
      await select(false);
      if (!mounted || model == null) return;
    }
    final available = (model?['variants'] as List? ?? const [])
        .whereType<String>()
        .where(Engine.effortLabels.containsKey)
        .toList();
    if (available.isEmpty) {
      note(context, '当前模型没有提供可选的思考深度，将使用官方默认设置。');
      return;
    }
    setState(() => selecting = true);
    try {
      final choice = await chooseOne(context, '思考深度', {
        '': '跟随模型默认',
        for (final level in available) level: Engine.effortLabels[level]!,
      }, effort ?? '');
      if (choice != null && mounted)
        setState(() {
          choseOptions = true;
          effort = choice.isEmpty ? null : choice;
        });
      if (choice != null && mounted) retainChoice();
    } finally {
      if (mounted) setState(() => selecting = false);
    }
  }

  Widget effortButton(BuildContext c) {
    final label = Engine.effortLabels[effort];
    final compact = MediaQuery.sizeOf(c).width < 365;
    final t = tokensOf(c);
    return Tooltip(
      message: '思考深度',
      child: TextButton.icon(
        key: const ValueKey('effort'),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          minimumSize: const Size(38, 34),
          backgroundColor: label != null ? t.primarySoft : t.surfaceElevated,
          foregroundColor: label != null ? t.onPrimarySoft : t.ink,
          shape: const StadiumBorder(),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: busy || sending || selecting ? null : pickEffort,
        icon: Icon(
          Icons.psychology_outlined,
          size: 16,
          color: label != null ? t.primary : t.inkMuted,
        ),
        label: Text(
          label == null
              ? '思考'
              : compact
              ? label
              : '思考 · ' + label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }

  final approvals = _ApprovalMode();
  bool configuring = false,
      autoReplying = false,
      webOpen = false,
      stopping = false;
  void changeApproval(bool enabled, [Iterable<Data> pending = const []]) {
    setState(() {
      if (enabled) {
        approvals.enable(pending);
      } else {
        approvals.disable();
      }
    });
  }

  Future<void> web() => away(() async {
    if (widget.sub) {
      await openWeb(context, dir, id);
      return;
    }
    Data? returned;
    final initial = selectionValue..remove('anchor');
    await openWeb(
      context,
      dir,
      id,
      !choiceUnavailable &&
              (id == null || choseOptions || model != null || agent != null)
          ? initial
          : null,
      (value) => returned = value,
    );
    if (!mounted) return;
    final selected = returned;
    if (selected == null) {
      reconcileAfterWeb = true;
      return;
    }
    if (selected['modelID'] == initial['modelID'] &&
        selected['providerID'] == initial['providerID'] &&
        selected['variant'] == initial['variant'] &&
        (selected['agent'] == initial['agent'] ||
            selected['agent'] == null ||
            initial['agent'] == null && selected['agent'] == 'build'))
      return;
    await recallChoice(fromWeb: selected);
  });

  String? agent, warning, notice, cursor;
  bool expandedHistory = false, paging = false;
  Future<void> earlier() async {
    if (id == null || cursor == null || paging || reading) return;
    setState(() => paging = true);
    final from = cursor;
    final epoch = loadEpoch;
    try {
      String? next;
      final older = await api.messages(
        dir,
        id!,
        before: from,
        onCursor: (v) => next = v,
      );
      if (!mounted || epoch != loadEpoch || from != cursor) return;
      final seen = rows.map((r) => r['info']['id']).toSet();
      setState(() {
        rows = [
          ...older.where((r) => !seen.contains(r['info']['id'])),
          ...rows,
        ];
        expandedHistory = true;
        cursor = next == from ? null : next;
      });
    } catch (e) {
      if (mounted && epoch == loadEpoch) note(context, fault(e));
    } finally {
      if (mounted && epoch == loadEpoch) {
        setState(() => paging = false);
        if (dirty) {
          dirty = false;
          schedule();
        }
      }
    }
  }

  bool busy = false,
      sending = false,
      responding = false,
      reading = false,
      dirty = false,
      paused = false,
      loaded = false,
      selecting = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final options = widget.initialOptions;
    if (options != null) {
      model = options.model;
      agent = options.agent;
      effort = options.effort;
      choseOptions = choiceLoaded = true;
    }
    if (!widget.sub) {
      text.value =
          widget.p.drafts[(dir, id)] ??
          TextEditingValue(
            text: widget.initialDraft,
            selection: TextSelection.collapsed(
              offset: widget.initialDraft.length,
            ),
          );
      text.addListener(rememberDraft);
      rememberDraft();
    }
    if (id != null) {
      widget.p.recentErrors.remove((dir, id!));
      listen();
      load();
    } else {
      loaded = true;
      unawaited(initialPreferences());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    approvals.disable();
    events?.cancel();
    tick?.cancel();
    reconnect?.cancel();
    poll?.cancel();
    steerFeedback?.cancel();
    inputFocus.dispose();
    text.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        (approvals.enabled || configuring))
      changeApproval(false);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      paused = true;
      detachReads();
    } else if (state == AppLifecycleState.resumed && paused) {
      paused = false;
      if (id != null && !webOpen) {
        pendingReads = 2;
        setState(() => syncing = true);
        listen();
        unawaited(load());
      } else if (id == null && !webOpen && !choseOptions && !selecting) {
        unawaited(initialPreferences());
      }
    }
  }

  void schedule() {
    if (!mounted || paused || webOpen || tick?.isActive == true) return;
    tick = Timer(const Duration(milliseconds: 450), load);
  }

  void listen() {
    if (!mounted || paused || webOpen) return;
    events?.cancel();
    reconnect?.cancel();
    void retry() {
      if (!mounted || paused || webOpen) return;
      reconnect?.cancel();
      reconnect = Timer(const Duration(seconds: 4), () {
        listen();
        load();
      });
    }

    events = api
        .events(dir)
        .listen(
          (e) {
            final t = e['type'] as String;
            if (!mounted || t.startsWith('server.')) return;
            final p = e['properties'] as Data;
            final sid =
                p['sessionID'] ??
                p['part']?['sessionID'] ??
                p['info']?['sessionID'] ??
                (t.startsWith('session.') ? (p['info']?['id']) : null);
            if (sid != null && sid != id) {
              widget.p.alerts.issue(dir, e);
              return;
            }
            if (t == 'session.updated' && p['info']?['title'] is String)
              setState(() => title = p['info']['title']);
            if (t == 'session.error' && sid == id) {
              if (p['cancelled'] == true) {
                // Codeo emits session.error on a normal stop. Its persisted
                // message already carries the neutral stopped indicator.
                changeApproval(false);
              } else {
                setState(() => notice = '官方程序报告错误，请检查会话内容或在原版界面查看。');
              }
            }
            if (t.startsWith('message.') ||
                t.startsWith('session.') ||
                t.startsWith('question.') ||
                t.startsWith('permission.'))
              schedule();
          },
          onError: (Object _) => retry(),
          onDone: retry,
          cancelOnError: true,
        );
  }

  bool get following =>
      !scroll.hasClients ||
      (scroll.offset <= 24 && !scroll.position.isScrollingNotifier.value);
  void bottom({bool force = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients && (force || following))
        scroll.jumpTo(scroll.position.minScrollExtent);
    });
  }

  Future<void> load() async {
    final key = id;
    if (!mounted || paused || webOpen || key == null) return;
    if (reading || paging) {
      dirty = true;
      return;
    }
    final epoch = loadEpoch;
    reading = true;
    poll?.cancel();
    String? next;
    List<Data>? snapshot;
    void replaceMessages(List<Data> data) {
      final first = data.firstOrNull?['info']?['id'];
      final overlap = expandedHistory && first != null
          ? rows.indexWhere((r) => r['info']['id'] == first)
          : -1;
      if (overlap < 0 || next == null) {
        rows = data;
        cursor = next;
        expandedHistory = false;
      } else {
        rows = [...rows.take(overlap), ...data];
      }
    }

    try {
      final (data, status, allow, ask) = await (
        api.messages(dir, key, onCursor: (v) => next = v).then((rows) {
          snapshot = rows;
          return rows;
        }),
        api.statuses(dir),
        api.permissions(dir),
        api.questions(dir),
      ).wait.timeout(const Duration(seconds: 10));
      if (!mounted || epoch != loadEpoch || webOpen || paused || key != id)
        return;
      bool here(Data row) => row['sessionID'] == key && row['id'] is String;
      final follow = following;
      setState(() {
        replaceMessages(data);
        syncing = false;
        busy =
            commandRunning ||
            status[key] != null && status[key]['type'] != 'idle';
        widget.p.alerts.remember(dir, key, busy);
        final state = status[key];
        final n = state?['attempt'];
        retryLabel = state?['type'] == 'retry'
            ? (n is int && n > 0 ? '等待第 ' + n.toString() + ' 次重试' : '等待重试')
            : null;
        if (!busy) steerFeedback?.cancel();
        permissions = allow.where(here).toList();
        questions = ask.where(here).toList();
        final wanted = focusedRequest?['requestID'];
        if (wanted is String) {
          final list = focusedRequest?['requestType'] == 'question'
              ? questions
              : permissions;
          final i = list.indexWhere((req) => req['id'] == wanted);
          if (i > 0) list.insert(0, list.removeAt(i));
          if (i < 0) {
            focusedRequest = null;
            notice = '所选请求已处理或已失效。';
          }
        }
        warning = null;
        loaded = true;
      });
      if (!widget.sub && !restoringChoice && !selecting && !sending) {
        final external = reconcileAfterWeb;
        reconcileAfterWeb = false;
        unawaited(recallChoice(external: external));
      }
      if (follow) bottom(force: false);
      if (approvals.enabled) unawaited(handleRequests());
    } catch (e) {
      if (mounted && epoch == loadEpoch && key == id && !paused && !webOpen) {
        // Delivery of a message is independent of status / approval lookups.
        // Show the available reply, then keep the composer and approvals
        // suspended until all controls refer to the same current snapshot.
        final available = snapshot;
        final follow = following;
        setState(() {
          syncing = false;
          approvals.disable();
          permissions = [];
          questions = [];
          if (available != null) replaceMessages(available);
          warning = available != null
              ? '消息已更新，正在重试读取任务状态和待处理请求。'
              : e is ParallelWaitError
              ? '读取会话失败，请刷新或打开官方网页界面。'
              : fault(e);
          loaded = true;
        });
        if (available != null && follow) bottom(force: false);
      }
    } finally {
      if (epoch == loadEpoch) reading = false;
      if (mounted && epoch == loadEpoch && !paused && !webOpen) {
        if (dirty) {
          dirty = false;
          schedule();
        }
        if (warning != null || busy || pendingReads > 0) {
          final quick = pendingReads > 0;
          if (quick) pendingReads--;
          poll = Timer(
            Duration(
              seconds: warning != null
                  ? 6
                  : quick
                  ? 2
                  : 4,
            ),
            load,
          );
        }
      }
    }
  }

  // Codeo's V1 prompt_async accepts a follow-up in a running session.
  // Never abort the current turn or queue a second send on session.idle.
  bool get canSubmit =>
      !widget.sub &&
      loaded &&
      !syncing &&
      (!busy || id != null) &&
      warning == null &&
      !sending &&
      !selecting &&
      !restoringChoice &&
      !webOpen &&
      !stopping &&
      !responding &&
      permissions.isEmpty &&
      questions.isEmpty;

  Future<void> submit() async {
    final raw = text.text;
    if (raw.trim().isEmpty || !canSubmit || configuring || paused) return;
    final parsed = _parseSlash(raw);
    if (choiceUnavailable &&
        (parsed == null ||
            ![
              'model',
              'models',
              'settings',
              'help',
              'status',
            ].contains(parsed.token))) {
      note(context, '请先重新选择模型或明确选择自动。消息已保留。');
      return;
    }
    if (parsed != null) {
      await handleSlash(raw, parsed);
      return;
    }
    await sendText(raw);
  }

  Future<void> sendText(String raw) async {
    final prefs = widget.p;
    final steering = busy;
    pocketHaptic(prefs.haptics);
    setState(() {
      steerFeedback?.cancel();
      sending = true;
      notice = null;
    });
    try {
      if (id == null) {
        id = await api.create(dir);
        if (!mounted) return;
        widget.p.drafts.remove((dir, null));
        if (choseOptions || model != null || agent != null)
          retainChoice(promoted: true);
        rememberDraft();
        listen();
      }
      await api.send(
        dir,
        id!,
        raw,
        modelID: model?['modelID'],
        providerID: model?['providerID'],
        agent: agent,
        variant: effort,
      );
      if (!mounted) {
        if (prefs.drafts[(dir, id)]?.text == raw)
          prefs.drafts.remove((dir, id));
        return;
      }
      pendingReads = 3;
      if (choseOptions || model != null || agent != null) trackOwnMessage();
      if (text.text == raw) text.clear();
      prefs.alerts.remember(dir, id!, true);
      setState(() {
        busy = true;
        if (steering) {
          steerFeedback = Timer(const Duration(seconds: 3), () {
            if (mounted) setState(() => steerFeedback = null);
          });
        }
      });
      bottom();
      schedule();
    } catch (e) {
      if (mounted) setState(() => notice = fault(e) + ' 请先刷新确认是否已发送。');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> abort() async {
    if (!busy || sending || stopping || webOpen || id == null) return;
    pocketHaptic(widget.p.haptics, light: false);
    final cancelCommand = commandRunning;
    setState(() {
      stopping = true;
      if (cancelCommand) commandAborted = true;
      approvals.disable();
    });
    try {
      await api.abort(dir, id!);
      // An acknowledged abort can precede the original /command response by
      // minutes. Ignore any late completion rather than blocking the next task.
      if (mounted && cancelCommand) {
        commandEpoch++;
        commandRunning = false;
        commandAborted = false;
        routingSlash = false;
      }
      if (mounted) widget.p.alerts.remember(dir, id!, false);
      if (mounted) await load();
    } catch (e) {
      if (mounted) {
        commandAborted = false;
        note(context, fault(e));
      }
    } finally {
      if (mounted) {
        setState(() => stopping = false);
        schedule();
      }
    }
  }

  Future<void> select(bool persona) async {
    if (selecting || restoringChoice || stopping || webOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => selecting = true);
    try {
      if (persona) {
        final agents = await api.agents(dir);
        if (!mounted) return;
        final names = {
          for (final a in agents)
            if (a['mode'] != 'subagent')
              a['name'].toString(): a['name'].toString(),
        };
        final choice = await chooseOne(context, '选择智能体', {
          '': '默认智能体',
          ...names,
        }, agent ?? '');
        if (choice != null && mounted)
          setState(() {
            choseOptions = true;
            agent = choice.isEmpty ? null : choice;
          });
        if (choice != null && mounted) retainChoice();
      } else {
        final models = await api.models(dir);
        if (!mounted) return;
        if (models.isEmpty) {
          note(context, '未找到当前 PCL 可用模型。可返回工作台检查模型目录。');
          return;
        }
        final selected = await chooseModel(context, widget.p, models, model);
        if (selected != null && mounted) {
          final next = selected.isEmpty
              ? null
              : models.firstWhere((m) => _modelKey(m) == selected);
          setState(() {
            rememberCurrentDepth();
            effort = priorLevel(next);
            choseOptions = true;
            model = next;
            if (choiceUnavailable) {
              choiceUnavailable = false;
              notice = null;
            }
          });
          retainChoice();
        }
      }
    } catch (e) {
      if (mounted) note(context, fault(e));
    } finally {
      if (mounted) setState(() => selecting = false);
    }
  }

  Future<void> resolve(Data row, bool permission) async {
    if (responding || webOpen || stopping || autoReplying) return;
    setState(() => responding = true);
    try {
      if (permission) {
        final patterns = (row['patterns'] as List? ?? [])
            .whereType<String>()
            .join('\n');
        final kind = row['permission'] ?? '工具调用';
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) {
            final t = tokensOf(ctx);
            return AlertDialog(
              title: Row(
                children: [
                  Icon(Icons.shield_outlined, color: t.primary, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('权限请求')),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      displaySafe(kind.toString()),
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: t.ink,
                      ),
                    ),
                    if (patterns.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: t.codeBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: t.codeBorder),
                        ),
                        child: SelectableText(
                          displaySafe(patterns),
                          style: TextStyle(
                            fontFamily: widget.p.mono,
                            fontSize: widget.p.codeSize,
                            color: t.ink,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'reject'),
                  child: const Text('拒绝'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'always'),
                  child: const Text('持续允许…'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, 'once'),
                  child: const Text('仅此一次'),
                ),
              ],
            );
          },
        );
        if (choice == null || !mounted) return;
        if (choice == 'always') {
          final matching = (row['always'] as List? ?? [])
              .whereType<String>()
              .join('\n');
          if (!await confirm(
            context,
            '允许后续匹配的操作？',
            '程序可继续执行以下范围的操作，无需每次确认。\n\n' +
                (matching.isEmpty ? patterns : matching),
            '持续允许',
          ))
            return;
        }
        if (mounted) await api.reply(dir, row['id'], choice);
      } else {
        final prompts = (row['questions'] as List? ?? [])
            .whereType<Data>()
            .toList();
        if (prompts.isEmpty) {
          note(context, '无法读取问题，请打开官方网页界面。');
          return;
        }
        final result = await push<List<List<String>>>(
          context,
          Questions(prompts),
        );
        if (result == null || !mounted) return;
        await api.answer(dir, row['id'], result.isEmpty ? null : result);
      }
      if (focusedRequest?['requestID'] == row['id']) focusedRequest = null;
      await load();
    } catch (e) {
      if (mounted) note(context, fault(e));
    } finally {
      if (mounted) {
        setState(() => responding = false);
        if (approvals.enabled) schedule();
      }
    }
  }

  Widget runningActions(BuildContext c) {
    final t = tokensOf(c);
    final sent = steerFeedback?.isActive == true && notice == null;
    final status = stopping
        ? '正在停止…'
        : sending
        ? '正在提交…'
        : permissions.isNotEmpty
        ? '请先审批'
        : questions.isNotEmpty
        ? '请先回答'
        : sent
        ? '插话已提交'
        : retryLabel ?? currentStep() ?? '正在回复';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          const SizedBox(width: 6),
          StatusDot(
            color: sent
                ? t.statusOk
                : (permissions.isNotEmpty || questions.isNotEmpty)
                ? t.statusWarn
                : t.statusBusy,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              status,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(c).textTheme.labelLarge?.copyWith(
                color: sent ? t.primary : t.inkMuted,
                fontSize: 13,
              ),
            ),
          ),
          if (busy && !stopping) ...[
            const SizedBox(width: 6),
            LiveElapsedText(
              style: TextStyle(color: t.inkMuted, fontSize: 12),
            ),
          ],
          const Spacer(),
          IconButton.outlined(
            style: IconButton.styleFrom(
              minimumSize: const Size(38, 38),
              side: BorderSide(color: t.hairline),
            ),
            onPressed: stopping || sending ? null : abort,
            tooltip: stopping ? '正在停止' : '停止生成',
            icon: const Icon(Icons.stop_rounded, size: 19),
          ),
          const SizedBox(width: 8),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: text,
            builder: (context, draft, _) => FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 38),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: const StadiumBorder(),
              ),
              onPressed: canSubmit && draft.text.trim().isNotEmpty
                  ? submit
                  : null,
              icon: const Icon(Icons.subdirectory_arrow_right_rounded, size: 17),
              label: const Text('插话', style: TextStyle(fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  Widget chip(String label, IconData icon, bool persona) {
    final t = tokensOf(context);
    return TextButton.icon(
      onPressed: busy || sending || selecting || restoringChoice
          ? null
          : () => select(persona),
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        minimumSize: const Size(38, 34),
        backgroundColor: t.surfaceElevated,
        foregroundColor: t.ink,
        shape: const StadiumBorder(),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: 15, color: t.primary),
      label: Text(
        label,
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
      ),
    );
  }
  @override
  Widget build(BuildContext c) {
    final p = widget.p, t = tokensOf(c);
    final font = Theme.of(c);
    final dark = font.brightness == Brightness.dark;
    final alert = warning ?? notice;
    final need = permissions.isNotEmpty || questions.isNotEmpty;
    final permission =
        permissions.isNotEmpty &&
        !(focusedRequest?['requestType'] == 'question' && questions.isNotEmpty);
    final wide = switchable && MediaQuery.sizeOf(c).width >= 760;
    final tight =
        MediaQuery.sizeOf(c).height - MediaQuery.viewInsetsOf(c).bottom < 390;
    final toolsReady =
        !webOpen &&
        !stopping &&
        !sending &&
        !selecting &&
        !restoringChoice &&
        !responding;
    final statusColor = need
        ? t.statusWarn
        : syncing
        ? t.statusBusy
        : busy
        ? t.statusBusy
        : t.statusOk;
    String attentionPreview() {
      if (permission) {
        final rawPatterns = permissions.first['patterns'];
        if (rawPatterns is List) {
          final first = rawPatterns.whereType<String>().firstOrNull ?? '';
          if (first.isNotEmpty) return displaySafe(first);
        }
        return displaySafe(
          permissions.first['permission']?.toString() ?? '工具请求',
        );
      }
      final qs = questions.first['questions'];
      if (qs is List && qs.firstOrNull is Data) {
        final q = (qs.first as Data)['question'];
        if (q is String && q.trim().isNotEmpty) return displaySafe(q.trim());
      }
      return '有 ' + questions.length.toString() + ' 组问题，点按查看';
    }

    Widget constrain(Widget child) => wide
        ? Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: child,
            ),
          )
        : child;

    final pendingBubble =
        busy &&
            !stopping &&
            retryLabel == null &&
            rows.isNotEmpty &&
            rows.last['info']?['role'] == 'user'
        ? 1
        : 0;
    final chatColumn = Column(
      children: [
        if (!loaded ||
            syncing ||
            restoringChoice ||
            sending ||
            busy ||
            stopping ||
            (selecting && ModalRoute.of(c)?.isCurrent == true))
          LinearProgressIndicator(
            minHeight: 2,
            backgroundColor: Colors.transparent,
            color: t.primary,
          ),
        if (alert != null)
          constrain(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
              child: HairlineCard(
                color: t.statusErr.withValues(alpha: 0.08),
                borderColor: t.statusErr.withValues(alpha: 0.35),
                radius: 14,
                child: ListTile(
                  dense: true,
                  leading: Icon(
                    Icons.error_outline_rounded,
                    color: t.statusErr,
                    size: 20,
                  ),
                  title: Text(
                    alert,
                    style: TextStyle(color: t.statusErr, fontSize: 13),
                  ),
                  trailing: IconButton(
                    icon: Icon(Icons.refresh_rounded, color: t.statusErr),
                    onPressed: () {
                      setState(() => notice = null);
                      if (id == null) {
                        unawaited(initialPreferences());
                      } else {
                        unawaited(load());
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: _SlashOverlay(
            text: text,
            focus: inputFocus,
            enabled: !widget.sub && !busy && canSubmit,
            commands: codeoEntries,
            onPick: pickCodeo,
            loading: readingCommands != null,
            child: rows.isEmpty
                ? loaded && !busy && !widget.sub && warning == null
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(18, 10, 18, 22),
                            child: _StartMessage(
                              dir: dir,
                              controller: text,
                              insert: (value) => putDraft(value, false),
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, box) => Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(22),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset('brand.png', width: 46),
                                  const SizedBox(height: 18),
                                  Text(
                                    loaded
                                        ? (busy ? '正在处理…' : '暂无消息')
                                        : '正在打开会话…',
                                    style: font.textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    dir,
                                    style: TextStyle(
                                      fontFamily: p.mono,
                                      color: t.inkMuted,
                                      fontSize: 13,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                : Theme(
                    data: font.copyWith(
                      textTheme: font.textTheme.copyWith(
                        bodyLarge: font.textTheme.bodyLarge?.copyWith(
                          fontSize: 16,
                        ),
                        bodyMedium: font.textTheme.bodyMedium?.copyWith(
                          fontSize: 15,
                        ),
                      ),
                    ),
                    child: FollowLatest(
                      inputFocus: inputFocus,
                      controller: scroll,
                      revision: rows.last['info']?['id'],
                      onLatest: () => bottom(),
                      child: ListView.builder(
                        controller: scroll,
                        findChildIndexCallback: (key) {
                          if (key is! ValueKey) return null;
                          if (key.value == '__pending_thinking__') {
                            return pendingBubble == 1 ? 0 : null;
                          }
                          final index = rows.lastIndexWhere(
                            (r) => r['info']?['id'] == key.value,
                          );
                          return index < 0
                              ? null
                              : pendingBubble + rows.length - 1 - index;
                        },
                        reverse: true,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.manual,
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 24 : 14,
                          vertical: 10,
                        ),
                        itemCount:
                            rows.length +
                            pendingBubble +
                            (cursor == null ? 0 : 1),
                        itemBuilder: (c, i) {
                          if (pendingBubble == 1 && i == 0) {
                            return constrain(
                              Padding(
                                key: const ValueKey('__pending_thinking__'),
                                padding: const EdgeInsets.only(
                                  top: 6,
                                  bottom: 4,
                                ),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: HairlineCard(
                                    color: t.thinkingBg,
                                    radius: 14,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          StatusDot(
                                            color: t.statusBusy,
                                            size: 7,
                                          ),
                                          const SizedBox(width: 7),
                                          Text(
                                            '正在思考…',
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: t.inkMuted,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                          const SizedBox(width: 7),
                                          LiveElapsedText(
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: t.inkMuted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }
                          final msgIndex = i - pendingBubble;
                          if (msgIndex == rows.length)
                            return Center(
                              child: TextButton.icon(
                                onPressed: paging ? null : earlier,
                                icon: const Icon(Icons.history),
                                label: Text(paging ? '读取中…' : '查看更早消息'),
                              ),
                            );
                          final row = rows[rows.length - msgIndex - 1];
                          return constrain(
                            MessageTile(
                              key: ValueKey(row['info']?['id'] ?? i),
                              message: row,
                              onOpenChild: openChild,
                              onDraft: widget.sub ? null : putDraft,
                              onFile: (path) => away(
                                () => _filePreview(context, p, dir, path),
                              ),
                              onFork:
                                  widget.sub ||
                                      row['info']?['role'] != 'user' ||
                                      row['info']?['id'] is! String
                                  ? null
                                  : () => _branch(row),
                              mono: p.mono,
                              codeSize: p.codeSize,
                              showReasoning: p.yes('showReasoning'),
                              wrap: p.yes('codeWrap', true),
                              compact: p.yes('compact'),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
          ),
        ),
        if (need)
          constrain(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: HairlineCard(
                color: t.primarySoft,
                borderColor: t.primary.withValues(alpha: 0.55),
                borderWidth: 1.4,
                radius: 18,
                child: InkWell(
                  onTap:
                      responding ||
                          stopping ||
                          (permission &&
                              approvals.mayApprove(permissions.first, id))
                      ? null
                      : () {
                          pocketHaptic(p.haptics);
                          resolve(
                            permission ? permissions.first : questions.first,
                            permission,
                          );
                        },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 11, 10, 11),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: t.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            permission
                                ? Icons.shield_outlined
                                : Icons.question_answer_outlined,
                            color: t.primary,
                            size: 19,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      permission ? '需要确认权限' : '有问题等你回答',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: t.onPrimarySoft,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  PillBadge(
                                    label:
                                        (permission
                                                ? permissions.length
                                                : questions.length)
                                            .toString() +
                                        ' 项',
                                    color: t.primary,
                                    background: t.surface,
                                    borderColor: t.primary.withValues(
                                      alpha: 0.3,
                                    ),
                                  ),
                                ],
                              ),
                              if (!tight) ...[
                                const SizedBox(height: 3),
                                Text(
                                  attentionPreview(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: permission ? p.mono : null,
                                    fontSize: 12,
                                    color: t.onPrimarySoft.withValues(
                                      alpha: 0.85,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: t.primary),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.sub)
          constrain(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: HairlineCard(
                radius: 16,
                child: ListTile(
                  leading: Icon(Icons.account_tree_outlined, color: t.primary),
                  title: Text(busy ? '子代理正在运行' : '子代理会话'),
                  subtitle: const Text('查看执行过程 · 返回上级继续对话'),
                  onTap: () => Navigator.maybePop(c),
                  trailing: const Icon(Icons.subdirectory_arrow_left),
                ),
              ),
            ),
          )
        else
          constrain(
            Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 20 : 12,
                4,
                wide ? 20 : 12,
                10,
              ),
              child: ListenableBuilder(
                listenable: inputFocus,
                builder: (context, child) {
                  final focused = inputFocus.hasFocus;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: dark
                          ? null
                          : [
                              BoxShadow(
                                color: focused
                                    ? t.primary.withValues(alpha: 0.10)
                                    : const Color(0x0E0F1D2C),
                                blurRadius: focused ? 14 : 10,
                                offset: const Offset(0, 2),
                              ),
                            ],
                    ),
                    child: Material(
                      color: t.composerBg,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                        side: BorderSide(
                          color: focused ? t.primary : t.composerBorder,
                          width: focused ? 1.5 : 1.0,
                        ),
                      ),
                      child: child,
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 7),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: text,
                        focusNode: inputFocus,
                        minLines: 1,
                        maxLines:
                            MediaQuery.sizeOf(c).height -
                                    MediaQuery.viewInsetsOf(c).bottom <
                                450
                            ? 2
                            : 6,
                        textInputAction: p.yes('enter')
                            ? TextInputAction.send
                            : TextInputAction.newline,
                        keyboardType: TextInputType.multiline,
                        onChanged: detectCommand,
                        onSubmitted: (_) {
                          if (p.yes('enter')) submit();
                        },
                        style: const TextStyle(fontSize: 16),
                        decoration: InputDecoration(
                          filled: false,
                          prefixIcon: busy
                              ? null
                              : IconButton(
                                  tooltip: '斜杠命令',
                                  onPressed: canSubmit ? commandsMenu : null,
                                  icon: Text(
                                    '/',
                                    style: TextStyle(
                                      fontFamily: p.mono,
                                      color: t.primary,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 18,
                                    ),
                                  ),
                                ),
                          suffixIcon: _expandDraft(
                            toolsReady
                                ? () => away(() async {
                                    await push<void>(
                                      context,
                                      _DraftEditor(text, dir),
                                    );
                                  })
                                : null,
                          ),
                          hintText: need
                              ? '可先写下补充内容'
                              : busy
                              ? '补充要求，下一步处理'
                              : '输入消息',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 11,
                          ),
                        ),
                      ),
                      if (busy || stopping)
                        runningActions(c)
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Row(
                            children: [
                              Expanded(
                                child: Builder(
                                  builder: (ctx) {
                                    final buttons = [
                                      chip(
                                        restoringChoice
                                            ? '恢复模型…'
                                            : model == null
                                            ? (choiceUnavailable
                                                  ? '请重选模型'
                                                  : '自动选择')
                                            : modelLabel(model!),
                                        Icons.auto_awesome_outlined,
                                        false,
                                      ),
                                      effortButton(c),
                                      chip(
                                        agent ?? '智能体',
                                        Icons.person_outline,
                                        true,
                                      ),
                                    ];
                                    return tight
                                        ? SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(
                                              spacing: 6,
                                              children: buttons,
                                            ),
                                          )
                                        : Wrap(
                                            spacing: 6,
                                            runSpacing: 5,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: buttons,
                                          );
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              ValueListenableBuilder<TextEditingValue>(
                                valueListenable: text,
                                builder: (_, v, _) {
                                  final hasText = v.text.trim().isNotEmpty;
                                  return IconButton.filled(
                                    style: IconButton.styleFrom(
                                      minimumSize: const Size(38, 38),
                                      backgroundColor: hasText
                                          ? t.primary
                                          : t.surfaceElevated,
                                      foregroundColor: hasText
                                          ? t.onPrimary
                                          : t.inkMuted,
                                    ),
                                    onPressed: canSubmit
                                        ? () {
                                            if (text.text.trim().isEmpty) {
                                              inputFocus.requestFocus();
                                              return;
                                            }
                                            submit();
                                          }
                                        : null,
                                    tooltip: '发送',
                                    icon: const Icon(
                                      Icons.arrow_upward_rounded,
                                      size: 20,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    return Scaffold(
      key: shell,
      drawer: wide ? null : drawerFor(c),
      drawerEnableOpenDragGesture: !wide && canSwitch,
      onDrawerChanged: panelChanged,
      appBar: AppBar(
        leading: Navigator.canPop(c) ? const BackButton() : null,
        automaticallyImplyLeading: false,
        leadingWidth: 44,
        titleSpacing: 4,
        toolbarHeight: (MediaQuery.textScalerOf(c).scale(37) + 12).clamp(
          54.0,
          104.0,
        ),
        title: Tooltip(
          message: switchable ? '切换会话' : '更多操作',
          child: InkWell(
            onTap: toolsReady ? (switchable ? showSessions : more) : null,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Row(
                children: [
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            StatusDot(color: statusColor, size: 6.5),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                syncing
                                    ? '正在同步进度…'
                                    : busy
                                    ? '处理中'
                                    : (widget.sub ? '子代理 · ' : '') + leaf(dir),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.inkMuted,
                                  fontWeight: FontWeight.normal,
                                ),
                              ),
                            ),
                            if (busy && !syncing) ...[
                              const SizedBox(width: 5),
                              LiveElapsedText(
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: t.inkMuted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (switchable)
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 19,
                      color: t.inkMuted,
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (tight && !widget.sub)
            approvalButton(c)
          else
            IconButton(
              tooltip: '对话设置',
              icon: const Icon(Icons.settings_outlined, size: 21),
              onPressed: toolsReady ? settingsPage : null,
            ),
          if (!tight)
            IconButton(
              onPressed: toolsReady ? web : null,
              tooltip: '官方网页界面',
              icon: const Icon(Icons.open_in_browser, size: 21),
            ),
          IconButton(
            tooltip: '会话工具',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: toolsReady ? more : null,
          ),
        ],
        bottom: tight
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(41),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    sessionHeader(c),
                    Divider(height: 1, color: t.hairline),
                  ],
                ),
              ),
      ),
      body: SafeArea(
        top: false,
        child: wide
            ? Row(
                children: [
                  SizedBox(
                    width: 296,
                    child: SessionPanel(
                      p: p,
                      dir: dir,
                      currentId: id,
                      onSelect: selectSession,
                    ),
                  ),
                  VerticalDivider(width: 1, color: t.hairline),
                  Expanded(child: chatColumn),
                ],
              )
            : chatColumn,
      ),
    );
  }
}

class Questions extends StatefulWidget {
  const Questions(this.prompts, {super.key});
  final List<Data> prompts;
  @override
  State<Questions> createState() => _Questions();
}

class _Questions extends State<Questions> {
  late final picked = List.generate(widget.prompts.length, (_) => <String>{});
  late final combined = List.filled(widget.prompts.length, false);
  late final custom = List.generate(
    widget.prompts.length,
    (_) => TextEditingController(),
  );
  bool confirming = false;

  @override
  void dispose() {
    for (final t in custom) {
      t.dispose();
    }
    super.dispose();
  }

  List<String> values(int i) {
    final text = custom[i].text.trim();
    return [
      ...picked[i],
      if (widget.prompts[i]['custom'] != false &&
          text.isNotEmpty &&
          !picked[i].contains(text))
        text,
    ];
  }

  List<String> answer(int i) {
    final items = values(i);
    // Only a server-declared multi-select can send multiple labels.
    if (widget.prompts[i]['multiple'] == true || items.isEmpty) return items;
    return [items.join('、')];
  }

  void combine(int i, bool enabled) {
    setState(() {
      if (!enabled && values(i).length > 1) {
        // Keep the preview intact as an editable single answer.
        custom[i].text = answer(i).single;
        picked[i].clear();
      } else if (!enabled && picked[i].isNotEmpty) {
        custom[i].clear();
      }
      combined[i] = enabled;
    });
  }

  Future<void> finish({bool reject = false}) async {
    if (confirming) return;
    final answers = List.generate(picked.length, answer);
    if (!reject && (answers.isEmpty || answers.any((a) => a.isEmpty))) return;
    confirming = true;
    FocusScope.of(context).unfocus();
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(reject ? '拒绝回答？' : '核对回答'),
        content: reject
            ? const Text('将拒绝本次提问，已填写的内容不会发送。')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (int i = 0; i < answers.length; i++) ...[
                    if (i > 0) const Divider(height: 28),
                    Text(
                      '${i + 1}. ${widget.prompts[i]['question'] ?? ''}',
                      style: Theme.of(ctx).textTheme.titleSmall,
                    ),
                    if (combined[i])
                      Text(
                        '将以一条自定义回答提交',
                        style: TextStyle(color: colors(ctx).primary),
                      ),
                    for (final item in answers[i])
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('• $item'),
                      ),
                  ],
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('返回修改'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(reject ? '确认拒绝' : '确认提交'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (yes == true) {
      Navigator.pop(context, reject ? <List<String>>[] : answers);
    } else {
      confirming = false;
    }
  }

  Widget question(int i) {
    final p = widget.prompts[i], multi = p['multiple'] == true;
    final allowCustom = p['custom'] != false;
    final checkboxes = multi || combined[i];
    final options = <String, String>{
      for (final o in (p['options'] as List? ?? []).whereType<Data>())
        if (o['label'] is String && (o['label'] as String).trim().isNotEmpty)
          o['label'] as String: o['description']?.toString() ?? '',
    };
    final cs = colors(context);
    final count = values(i).length;
    final tint = cs.primary.withValues(alpha: 0.09);
    final choices = group([
      for (final o in options.entries)
        if (checkboxes)
          CheckboxListTile(
            controlAffinity: ListTileControlAffinity.leading,
            value: picked[i].contains(o.key),
            selected: picked[i].contains(o.key),
            selectedTileColor: tint,
            title: Text(o.key),
            subtitle: o.value.isEmpty ? null : Text(o.value),
            onChanged: (checked) => setState(() {
              if (checked == true) {
                picked[i].add(o.key);
              } else {
                picked[i].remove(o.key);
              }
            }),
          )
        else
          RadioListTile<String>(
            value: o.key,
            selected: picked[i].contains(o.key),
            selectedTileColor: tint,
            title: Text(o.key),
            subtitle: o.value.isEmpty ? null : Text(o.value),
          ),
      if (allowCustom)
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: custom[i],
            maxLines: 4,
            minLines: 1,
            onChanged: (value) => setState(() {
              if (!checkboxes && value.trim().isNotEmpty) picked[i].clear();
            }),
            decoration: InputDecoration(
              filled: true,
              fillColor: cs.surfaceContainerLow,
              hintText: checkboxes ? '可补充其他回答' : '输入其他回答',
            ),
          ),
        ),
    ]);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${i + 1}. ${p['header'] ?? '问题'}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (count > 0) ...[
                Text(checkboxes ? '已选 $count 项' : '已回答'),
                const SizedBox(width: 8),
              ],
              DecoratedBox(
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  child: Text(
                    multi ? '多选' : '单选',
                    style: TextStyle(
                      color: cs.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            p['question'] ?? '',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!multi && allowCustom && options.length > 1)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: combined[i],
              title: const Text('组合回答'),
              subtitle: Text(combined[i] ? '将以一条自定义回答提交' : '开启后可将多个选项合成一条回答'),
              onChanged: (on) => combine(i, on),
            ),
          const SizedBox(height: 10),
          if (checkboxes)
            choices
          else
            RadioGroup<String>(
              groupValue: picked[i].firstOrNull,
              onChanged: (label) {
                if (label == null) return;
                setState(() {
                  picked[i]
                    ..clear()
                    ..add(label);
                  custom[i].clear();
                });
              },
              child: choices,
            ),
          if (combined[i] && count > 0) ...[
            const SizedBox(height: 12),
            Text('组合预览', style: TextStyle(color: cs.primary)),
            Text(answer(i).single),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = picked.length;
    final done = List.generate(total, answer).where((a) => a.isNotEmpty).length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('回答问题'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Text('已答 $done/$total'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [for (int i = 0; i < total; i++) question(i)],
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () => finish(reject: true),
                    child: const Text('拒绝回答'),
                  ),
                  FilledButton(
                    onPressed: done == total && total > 0
                        ? () => finish()
                        : null,
                    child: const Text('核对回答'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
