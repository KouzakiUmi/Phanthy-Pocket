part of 'main.dart';

extension _AgentSession on _AgentChatState {
  String get _projectKey => p.selections.key(widget.agent, widget.dir);
  String _levelKey(String model) =>
      p.selections.key(widget.agent + '-depth', widget.dir, model);
  String? _threadKey() {
    final id = info.threadKey;
    return id == null ? null : p.selections.key(widget.agent, widget.dir, id);
  }

  void rememberConfirmed({bool saveProject = true}) {
    final id = info.id;
    if (id == null || info.model == null) return;
    final choice = <String, dynamic>{
      'modelID': id,
      'auto': info.automatic,
      'variant': info.effort,
      'next': info.next,
    };
    final key = _threadKey();
    final saves = <Future<bool>>[
      if (saveProject && !historySession)
        p.selections.save(_projectKey, choice),
      if (key != null) p.selections.save(key, choice),
      if (saveProject && !historySession)
        p.selections.save(
          _levelKey(id),
          info.effort == null ? null : {'variant': info.effort},
        ),
    ];
    unawaited(
      Future.wait(saves).then((ok) {
        if (mounted && ok.contains(false)) hint('当前选择已生效，但没有保存到手机。');
      }),
    );
  }

  String? rememberedEffort(String chosen) {
    if (chosen.isEmpty) return null;
    final model = info.models.where((e) => e['modelID'] == chosen).firstOrNull;
    final value = info.localEfforts.containsKey(chosen)
        ? info.localEfforts[chosen]
        : historySession
        ? null
        : p.selections.read(_levelKey(chosen))?['variant'];
    return _levels(model).contains(value) ? value : null;
  }

  // A recovered thread's native model and effort take priority over project
  // preferences. Only a pending, unsent selection may override that thread.
  void restoreCliSelection({bool finalCatalog = false}) {
    if (!mounted ||
        ended ||
        !ready ||
        !restorePending ||
        busy ||
        switching ||
        resuming)
      return;
    final key = historySession ? _threadKey() : _projectKey;
    final saved = key == null ? null : p.selections.read(key);
    if (saved == null || historySession && saved['next'] != true) {
      restoreDeadline?.cancel();
      restoreDeadline = null;
      restorePending = false;
      return;
    }
    final automatic = saved['auto'] == true;
    final id = automatic ? info.defaultId : saved['modelID'];
    final found = info.models.where((m) => m['modelID'] == id).firstOrNull;
    final level = saved['variant'];
    final supported =
        level != null &&
        _levels(found).contains(level) &&
        saved['modelID'] == id;
    if (widget.agent == 'codex' &&
        !finalCatalog &&
        (found == null || level != null && !supported)) {
      restoreDeadline ??= Timer(const Duration(seconds: 4), () {
        if (mounted && restorePending)
          redraw(() => restoreCliSelection(finalCatalog: true));
      });
      return;
    }
    restoreDeadline?.cancel();
    restoreDeadline = null;
    restorePending = false;
    if (found == null) {
      hint('上次的模型已不在 PCL 目录中，沿用本次启动模型。');
      return;
    }
    final String? effort = supported ? level : null;
    if (level != null && !supported) hint('上次的思考深度暂不可用，请核对当前模型的档位。');
    if (info.automatic == automatic && info.id == id && info.effort == effort)
      return;
    // This only issues a native model control, never a user turn.
    unawaited(
      applyModel(automatic ? '' : id as String, effort, restoring: true),
    );
  }

  void cancelSync() {
    if (syncSeq > 0) syncSeq++;
    syncTimeout?.cancel();
  }

  void refreshProgress({bool manual = false}) {
    if (!mounted || !ready || leaving || ended || background) return;
    final seq = ++syncSeq;
    syncTimeout?.cancel();
    syncTimeout = Timer(const Duration(seconds: 6), () {
      if (!mounted || background || ended || leaving || seq != syncSeq) return;
      redraw(() {
        syncStalled = true;
        warning = '本机程序没有回应进度检查。可点刷新再次核对，不会重发任务。';
      });
    });
    unawaited(write({'type': 'sync', 'seq': seq}));
    if (manual) hint('正在核对本机进度…');
  }

  void acceptProgress(Data e) {
    if (e['seq'] != syncSeq) return;
    syncTimeout?.cancel();
    if (syncStalled) warning = null;
    syncStalled = false;
    if (feedback == '正在核对本机进度…')
      hint(e['phase'] == 'idle' ? '本轮已结束' : '本机进程仍在运行，等待新的输出。');
    final phase = e['phase'];
    if (phase == 'idle') {
      if (busy) finish();
      if (e['changing'] != true && switching) {
        switching = false;
        restoringCli = false;
      }
      if (e['resuming'] != true) resuming = false;
    } else if (phase == 'busy' || phase == 'stopping') {
      busy = true;
      stopping = phase == 'stopping';
      if (e['pending'] is List)
        pending.removeWhere((key, _) => !(e['pending'] as List).contains(key));
      steerKey = e['steerKey'] is String ? e['steerKey'] : null;
    }
  }
}
