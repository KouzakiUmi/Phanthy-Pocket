part of 'main.dart';

// A switch replaces one chat inside the same route. There is no stack of
// suspended chats with live event subscriptions or automatic approvals.
class _ChatHost extends StatefulWidget {
  const _ChatHost({
    required this.p,
    required this.dir,
    this.row,
    this.draft = '',
  });
  final Prefs p;
  final String dir, draft;
  final Data? row;
  @override
  State<_ChatHost> createState() => _ChatHostState();
}

class _ChatHostState extends State<_ChatHost> {
  late Data? row = widget.row;
  int generation = 0;
  void change(Data? next, String? oldId, _NewChat? selected) {
    setState(() {
      row = next;
      generation++;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.p,
    builder: (_, _) => Chat(
      key: ValueKey(generation),
      p: widget.p,
      dir: widget.dir,
      title: row?['title'] ?? (row == null ? '新会话' : '未命名会话'),
      id: row?['id'],
      sub: row?['parentID'] != null,
      initialDraft: generation == 0 ? widget.draft : '',
      request: row,
      onSwitch: change,
    ),
  );
}

class _TaskCenter extends StatefulWidget {
  const _TaskCenter(this.p, this.dir);
  final Prefs p;
  final String dir;
  @override
  State<_TaskCenter> createState() => _TaskCenterState();
}

class _TaskCenterState extends State<_TaskCenter> {
  bool visiting = false;
  Future<void> select(Data? row) async {
    if (visiting || !mounted) return;
    visiting = true;
    FocusScope.of(context).unfocus();
    // The panel suspends its own subscription while covered. Keeping it
    // mounted preserves the selected filter, query and scroll position.
    try {
      await push<void>(
        context,
        _ChatHost(p: widget.p, dir: widget.dir, row: row),
      );
    } finally {
      visiting = false;
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('任务中心')),
    body: SessionPanel(
      p: widget.p,
      dir: widget.dir,
      tasks: true,
      onSelect: select,
    ),
  );
}

extension _SidePanel on _Chat {
  bool get switchable => widget.onSwitch != null && !widget.sub;
  bool get canSwitch =>
      switchable &&
      !configuring &&
      !autoReplying &&
      !responding &&
      !webOpen &&
      !stopping &&
      !selecting &&
      !sending;
  void showSessions() {
    if (!canSwitch) return;
    inputFocus.unfocus();
    if (approvals.enabled) changeApproval(false);
    shell.currentState?.openDrawer();
  }

  void panelChanged(bool open) {
    if (!open) return;
    FocusManager.instance.primaryFocus?.unfocus();
    if (approvals.enabled || configuring) changeApproval(false);
  }

  void selectSession(Data? next) {
    if (!mounted || !canSwitch) return;
    final same = next?['id'] == id;
    final sub = next?['parentID'] != null;
    FocusManager.instance.primaryFocus?.unfocus();
    approvals.disable();
    shell.currentState?.closeDrawer();
    if (same) {
      if (next?['requestID'] is String) {
        redraw(() => focusedRequest = next);
        unawaited(load());
      }
      return;
    }
    rememberDraft();
    if (sub) {
      unawaited(
        away(() async {
          await push<void>(
            context,
            _ChatHost(p: widget.p, dir: dir, row: next),
          );
        }),
      );
      return;
    }
    widget.onSwitch!(
      next,
      id,
      choseOptions ? (model: model, agent: agent, effort: effort) : null,
    );
  }

  Widget? drawerFor(BuildContext context) {
    if (!switchable) return null;
    return Drawer(
      width: (MediaQuery.sizeOf(context).width - 28).clamp(276, 396).toDouble(),
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      child: SessionPanel(
        p: widget.p,
        dir: dir,
        currentId: id,
        onSelect: selectSession,
      ),
    );
  }
}
