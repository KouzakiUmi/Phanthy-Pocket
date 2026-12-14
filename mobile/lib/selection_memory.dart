part of 'main.dart';

// A program, environment, project and session identify a choice. Never persist
// a provider object, credentials, responses, prompts or a draft here.
class _SelectionMemory {
  _SelectionMemory(this.p);
  final Prefs p;
  static const field = 'modelSelections';
  String key(String program, String dir, [String? session]) => jsonEncode([
    p.shared,
    program,
    dir == '/' ? '/' : dir.replaceFirst(RegExp(r'/+$'), ''),
    session,
  ]);
  Data _entries() {
    try {
      final value = jsonDecode(p.data[field] ?? '{}');
      if (value is Data) return value;
    } catch (_) {}
    return {};
  }

  Data? read(String key) {
    final entry = _entries()[key];
    return entry is Data ? _strip(entry) : null;
  }

  static Data _strip(Data entry) => {
    for (final k in ['providerID', 'modelID', 'agent', 'variant', 'anchor'])
      if (_id(entry[k])) k: entry[k],
    if (entry['auto'] == true) 'auto': true,
    if (entry['next'] == true) 'next': true,
  };
  static bool _id(dynamic s) =>
      s is String &&
      s.isNotEmpty &&
      s.length <= 256 &&
      !RegExp(r'[\x00-\x1f\x7f]').hasMatch(s);
  Future<bool> save(String key, Data? entry, {String? remove}) async {
    final all = _entries();
    if (remove != null) all.remove(remove);
    all.remove(key);
    if (entry != null) all[key] = _strip(entry);
    while (all.isNotEmpty &&
        (all.length > 120 || jsonEncode(all).length > 59000)) {
      all.remove(all.keys.first);
    }
    final next = jsonEncode(all);
    if (p.data[field] == next) return true;
    p.data[field] = next;
    try {
      // MethodChannel sends in FIFO order. Selection changes do not need to
      // rebuild the navigator, or to drop the active route's state.
      await bridge.invokeMethod('save', {'key': field, 'value': next});
      return true;
    } catch (_) {
      return false;
    }
  }
}

String? _lastUserId(List<Data> rows, String id) {
  for (final row in rows.reversed) {
    final item = row['info'];
    if (item is! Data ||
        item['role'] != 'user' ||
        (item['sessionID'] != null && item['sessionID'] != id))
      continue;
    return _SelectionMemory._id(item['id']) ? item['id'] : null;
  }
  return null;
}

Data? _lastSelection(List<Data> rows, String id) {
  // Match Codeo's session.restore(userMessage). The assistant can be a
  // different model (subagent, summary, auto-routing), so never prefer it.
  for (final row in rows.reversed) {
    final v = row['info'];
    if (v is! Data || (v['sessionID'] != null && v['sessionID'] != id))
      continue;
    if (v['role'] != 'user') continue;
    final m = v['model'];
    if (m is! Data || m['providerID'] is! String || m['modelID'] is! String)
      break;
    return _SelectionMemory._strip({
      ...m,
      'agent': v['agent'],
      'variant': m['variant'] ?? v['variant'],
      'anchor': v['id'],
    });
  }
  return null;
}

extension _ChatSelections on _Chat {
  String get selectionKey => widget.p.selections.key('codeo', dir, id);
  Data get selectionValue => {
    if (model != null) ...{
      'providerID': model!['providerID'],
      'modelID': model!['modelID'],
    } else
      'auto': true,
    if (agent != null) 'agent': agent,
    if (effort != null) 'variant': effort,
    if (id != null) 'anchor': _lastUserId(rows, id!),
  };
  String depthKey(Data selected) =>
      widget.p.selections.key('codeo-depth', dir, _modelKey(selected));
  // Remember the thread's own level (including an intentional reset) even
  // when it came from the latest user message and was never tapped here.
  void rememberCurrentDepth() {
    if (model != null) localEfforts[_modelKey(model!)] = effort;
  }

  String? priorLevel(Data? next) {
    if (next == null) return null;
    final k = _modelKey(next);
    final value = localEfforts.containsKey(k)
        ? localEfforts[k]
        : widget.p.selections.read(depthKey(next))?['variant'];
    return _levels(next).contains(value) ? value : null;
  }

  void retainChoice({bool promoted = false}) {
    if (widget.sub || choiceUnavailable) return;
    choiceEpoch++;
    choiceLoaded = true;
    final store = widget.p.selections;
    final remove = promoted ? store.key('codeo', dir) : null;
    final epoch = choiceEpoch;
    if (model != null) {
      final k = depthKey(model!);
      if (store.read(k)?['variant'] != effort)
        unawaited(store.save(k, effort == null ? null : {'variant': effort}));
    }
    unawaited(
      store.save(selectionKey, selectionValue, remove: remove).then((ok) {
        if (!ok && mounted && epoch == choiceEpoch)
          redraw(() => notice = '本次选择已生效，但未能保存到手机。');
      }),
    );
  }

  Future<void> recallChoice({Data? fromWeb, bool external = false}) async {
    if (widget.sub || !mounted) return;
    final saved = widget.p.selections.read(selectionKey);
    final key = id;
    final anchor = key == null ? null : _lastUserId(rows, key);
    final history = key == null ? null : _lastSelection(rows, key);
    final advanced =
        anchor != null &&
        saved?['anchor'] != null &&
        saved?['anchor'] != anchor;
    final picked =
        fromWeb ??
        ((advanced && saved?['auto'] != true) ? history : null) ??
        saved ??
        history;
    if (choiceLoaded && fromWeb == null && !external) {
      if (waitingForOwnMessage && anchor != null && anchor != beforeMessage) {
        waitingForOwnMessage = false;
        retainChoice();
      }
      return;
    }
    if (picked == null) {
      choiceLoaded = true;
      return;
    }
    final epoch = ++choiceEpoch;
    final manual = picked['modelID'] is String;
    final persona = picked['agent'] is String;
    if (manual || persona) redraw(() => restoringChoice = true);
    try {
      final (models, agents) = await (
        manual ? _readChoices(() => api.models(dir)) : Future.value(<Data>[]),
        persona ? _readChoices(() => api.agents(dir)) : Future.value(<Data>[]),
      ).wait.timeout(const Duration(seconds: 8));
      if (!mounted || choiceEpoch != epoch || id != key) return;
      if (models == null || agents == null && !manual)
        throw const EngineException('暂时无法读取模型或智能体目录。');
      final restored = _resolveDefaults(picked, models, agents ?? []);
      if (fromWeb != null && manual && restored.model == null) {
        redraw(() => notice = '网页所选模型不在此项目的 PCL 目录中，已保留原选择。');
        return;
      }
      redraw(() {
        choiceLoaded = true;
        choseOptions = fromWeb != null || saved != null || history != null;
        rememberCurrentDepth();
        model = restored.model;
        agent = restored.agent;
        effort = restored.effort;
        choiceUnavailable = manual && model == null;
        if (choiceUnavailable)
          notice = '之前的模型不在当前官方目录，请重新选择模型或选择自动。';
        else if (picked['variant'] != null && effort == null)
          notice = '当前模型已不提供原思考深度，将跟随模型默认值。';
      });
      if ((fromWeb != null || advanced) && (!manual || model != null)) {
        if (restoringChoice) redraw(() => restoringChoice = false);
        retainChoice();
      }
    } catch (_) {
      if (mounted && epoch == choiceEpoch) {
        redraw(() {
          choiceLoaded = false;
          choiceUnavailable = manual && model == null;
          notice = '暂时无法恢复模型选择。可点刷新或重新选择，未发送消息。';
        });
      }
    } finally {
      if (mounted && restoringChoice && choiceEpoch == epoch)
        redraw(() => restoringChoice = false);
    }
  }

  void trackOwnMessage() {
    waitingForOwnMessage = true;
    pendingReads = 3;
    beforeMessage = id == null ? null : _lastUserId(rows, id!);
    retainChoice();
  }
}
