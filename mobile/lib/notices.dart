part of 'main.dart';

/// A paused workspace reads its own local event stream only after opt-in.
/// Android gets an ephemeral numeric tag and one of four fixed event kinds.
/// No text, folder names, command arguments, credentials or request IDs.
class _TaskAlerts {
  _TaskAlerts(this.p);
  final Prefs p;
  final _known = <String>{}, _running = <String>{}, _notified = <String>{};
  final _labels = <String, int>{};
  final _checking = <String, Future<bool>>{};
  String? _dir;
  StreamSubscription<Data>? _events;
  Timer? _retry;
  int _epoch = 0;
  final _seenStatus = <String>{};
  bool _asleep = false;
  bool get enabled => p.yes('taskNotices');

  void scope(String dir) {
    if (_dir == dir) return;
    _dir = dir;
    _known.clear();
    _running.clear();
    _notified.clear();
    _labels.clear();
  }

  void remember(String dir, String id, bool busy) {
    if (p.directory != dir || !enabled) return;
    scope(dir);
    _known.add(id);
    if (busy) {
      _running.add(id);
    } else {
      _running.remove(id);
    }
  }

  void issue(String dir, Data event) {
    final props = event['properties'];
    if (event['type'] != 'session.error' ||
        props is! Data ||
        props['cancelled'] == true)
      return;
    final sid = props['sessionID'];
    if (sid is! String || sid.isEmpty) return;
    if (p.recentErrors.length >= 128)
      p.recentErrors.remove(p.recentErrors.first);
    p.recentErrors.add((dir, sid));
  }

  void stop() {
    _epoch++;
    _asleep = false;
    _retry?.cancel();
    _events?.cancel();
    _events = null;
    _checking.clear();
    _notified.clear();
  }

  void background() {
    if (!enabled || _asleep) return;
    _asleep = true;
    final dir = p.directory;
    scope(dir);
    if (p.engine != null && p.start == '/') _watch(dir, ++_epoch);
  }

  bool active(int stamp, String dir) =>
      _asleep && enabled && stamp == _epoch && p.directory == dir;
  void _watch(String dir, int stamp) {
    if (!active(stamp, dir)) return;
    void dropped() {
      if (!active(stamp, dir)) return;
      _retry?.cancel();
      _retry = Timer(const Duration(seconds: 12), () => _watch(dir, stamp));
    }

    _seenStatus.clear();
    _events = p.engine!
        .events(dir)
        .listen(
          (e) {
            final type = e['type'];
            if (type == 'session.status' ||
                type == 'session.idle' ||
                type == 'session.error' ||
                type == 'permission.asked' ||
                type == 'question.asked') {
              unawaited(_receive(dir, stamp, e));
            }
          },
          onDone: dropped,
          onError: (Object _) => dropped(),
          cancelOnError: true,
        );
    unawaited(_syncBusy(dir, stamp));
  }

  Future<void> _syncBusy(String dir, int stamp) async {
    try {
      final status = await p.engine!.statuses(dir);
      if (!active(stamp, dir)) return;
      for (final entry in status.entries) {
        final value = entry.value;
        if (!_seenStatus.contains(entry.key) &&
            value is Data &&
            ['busy', 'retry'].contains(value['type']))
          _running.add(entry.key);
      }
    } catch (_) {
      /* A lost status read cannot imply success. */
    }
  }

  Future<bool> _check(String dir, String id, int stamp) async {
    if (_known.contains(id)) return true;
    try {
      final row = await p.engine!.session(dir, id);
      if (!active(stamp, dir) || row?['directory'] != dir || row?['id'] != id)
        return false;
      _known.add(id);
      return true;
    } catch (_) {
      return false;
    } finally {
      if (active(stamp, dir)) _checking.remove(id);
    }
  }

  Future<void> _receive(String dir, int stamp, Data event) async {
    final info = event['properties'];
    if (info is! Data || !active(stamp, dir)) return;
    final sid = info['sessionID'];
    if (sid is! String || sid.isEmpty) return;
    // A project stream can also include work in a neighbouring directory.
    if (!_known.contains(sid) &&
        !await _checking.putIfAbsent(sid, () => _check(dir, sid, stamp)))
      return;
    if (!active(stamp, dir)) return;
    final type = event['type'];
    if (type == 'permission.asked' || type == 'question.asked') {
      final request = info['id'] ?? info['requestID'];
      if (request is! String || request.isEmpty) return;
      if (!_notified.add('$sid/$type/$request')) return;
      send(sid, type == 'permission.asked' ? 'approval' : 'question');
      return;
    }
    // A delayed status snapshot must never undo an idle or cancel event.
    _seenStatus.add(sid);
    if (type == 'session.error') {
      _running.remove(sid);
      if (info['cancelled'] != true) {
        issue(dir, event);
        send(sid, 'error');
      }
      return;
    }
    final status = info['status'];
    final state = status is Data ? status['type'] : null;
    if (state == 'busy' || state == 'retry') {
      _running.add(sid);
    } else if ((type == 'session.idle' || state == 'idle') &&
        _running.remove(sid)) {
      send(sid, 'done');
    }
  }

  void send(String key, String kind) {
    if (!_asleep || !enabled) return;
    final tag = _labels.putIfAbsent(key, () => _labels.length + 1);
    unawaited(_post(kind, tag));
  }

  Future<void> _post(String kind, int tag) async {
    try {
      await bridge.invokeMethod<bool>('taskNotice', {
        'key': 't$tag',
        'kind': kind,
      });
    } on PlatformException catch (_) {
      // A disabled channel or a stopped activity must not affect the task.
    } on MissingPluginException catch (_) {}
  }
}

class _NoticeLifecycle extends StatefulWidget {
  const _NoticeLifecycle(this.p, this.child);
  final Prefs p;
  final Widget child;
  @override
  State<_NoticeLifecycle> createState() => _NoticeLifecycleState();
}

class _NoticeLifecycleState extends State<_NoticeLifecycle>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      widget.p.alerts.background();
    } else if (state == AppLifecycleState.resumed ||
        state == AppLifecycleState.detached) {
      widget.p.alerts.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.p.alerts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => widget.child;
}

class _NoticeOptions extends StatefulWidget {
  const _NoticeOptions(this.p);
  final Prefs p;
  @override
  State<_NoticeOptions> createState() => _NoticeOptionsState();
}

class _NoticeOptionsState extends State<_NoticeOptions>
    with WidgetsBindingObserver {
  bool? allowed;
  bool saving = false;
  Prefs get p => widget.p;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (p.alerts.enabled) unawaited(read());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && p.alerts.enabled)
      unawaited(read());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> read() async {
    bool result = false;
    try {
      result = await bridge.invokeMethod<bool>('noticeStatus') == true;
    } catch (_) {}
    if (mounted && p.alerts.enabled) setState(() => allowed = result);
  }

  Future<void> change(bool value) async {
    if (saving) return;
    final prefs = p;
    setState(() => saving = true);
    try {
      await prefs.change('taskNotices', value);
      if (value) {
        if (mounted) await read();
      } else {
        prefs.alerts.stop();
        allowed = null;
        try {
          await bridge.invokeMethod<void>('clearTaskNotices');
        } catch (_) {}
      }
    } catch (_) {
      prefs.restoreNoticePreference(!value);
      if (mounted) note(context, '未能保存任务提醒设置。');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> settings() async {
    try {
      await bridge.invokeMethod<void>('noticeSettings');
    } catch (_) {
      if (mounted) note(context, '请在系统应用设置里打开任务提醒。');
    }
  }

  @override
  Widget build(BuildContext context) => group([
    SwitchListTile(
      title: const Text('后台任务提醒'),
      subtitle: const Text('工作区在后台运行时，提醒审批、提问、完成和异常。通知隐藏项目名和正文。'),
      value: p.alerts.enabled,
      onChanged: saving ? null : change,
    ),
    if (p.alerts.enabled)
      item(
        context,
        Icons.notifications_none_rounded,
        '系统通知设置',
        settings,
        detail: allowed == null
            ? '检查中…'
            : allowed!
            ? '任务提醒已允许'
            : '系统通知未开启，点按前往设置',
      ),
  ]);
}
