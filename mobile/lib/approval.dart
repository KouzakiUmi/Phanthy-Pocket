part of 'main.dart';

/// Ephemeral, per-chat permission policy. Only future requests from this
/// exact session can receive a one-time reply. Never update project rules.
class _ApprovalMode {
  bool enabled = false;
  int generation = 0;
  final manual = <String>{};
  final handled = <String>{};

  void disable() {
    generation++;
    enabled = false;
    manual.clear();
  }

  void enable(Iterable<Data> pending) {
    disable();
    manual.addAll(pending.map((r) => r['id']).whereType<String>());
    enabled = true;
  }

  bool mayApprove(Data request, String? session) {
    final key = request['id'];
    return enabled &&
        session != null &&
        request['sessionID'] == session &&
        key is String &&
        key.isNotEmpty &&
        !manual.contains(key) &&
        !handled.contains(key) &&
        request['permission'] is String &&
        (request['permission'] as String).isNotEmpty;
  }
}

extension _ApprovalControls on _Chat {
  Future<void> configureApproval() async {
    if (configuring || webOpen || stopping) return;
    pocketHaptic(widget.p.haptics);
    if (approvals.enabled) {
      changeApproval(false);
      note(context, '已切换为手动审批');
      return;
    }
    final epoch = approvals.generation;
    configuring = true;
    try {
      final ok = await confirm(
        context,
        '开启自动审批？',
        '仅在当前对话中，对新出现的权限请求逐次允许一次，包括执行命令、读写文件等。已有请求仍需手动审批，选择题由你回答。\n\n离开对话、切到后台、打开网页版或停止生成后恢复手动。只在信任的项目中开启。',
        '开启自动审批',
      );
      if (!ok || !mounted || paused || webOpen || epoch != approvals.generation)
        return;
      final session = id;
      final pending = session == null ? <Data>[] : await api.permissions(dir);
      if (!mounted ||
          paused ||
          webOpen ||
          epoch != approvals.generation ||
          session != id)
        return;
      changeApproval(true, pending.where((r) => r['sessionID'] == session));
    } catch (e) {
      if (mounted) note(context, '自动审批未开启。' + fault(e));
    } finally {
      configuring = false;
    }
  }

  Future<void> handleRequests() async {
    if (!approvals.enabled ||
        autoReplying ||
        responding ||
        stopping ||
        webOpen ||
        paused ||
        !mounted ||
        ModalRoute.of(context)?.isCurrent != true)
      return;
    final epoch = approvals.generation;
    autoReplying = true;
    try {
      for (final row in permissions) {
        if (!mounted ||
            paused ||
            webOpen ||
            stopping ||
            epoch != approvals.generation ||
            ModalRoute.of(context)?.isCurrent != true)
          return;
        if (!approvals.mayApprove(row, id)) continue;
        final key = row['id'] as String;
        // Never replay an ambiguous response, even after a reconnect.
        approvals.handled.add(key);
        await api.reply(dir, key, 'once');
        if (!mounted) return;
        schedule();
      }
    } catch (e) {
      if (mounted && epoch == approvals.generation) {
        changeApproval(false);
        note(context, '自动审批未确认，已恢复手动。请刷新核对请求。');
      }
    } finally {
      autoReplying = false;
    }
  }

  Widget approvalButton(BuildContext c) {
    final active = approvals.enabled, t = tokensOf(c);
    final compact =
        MediaQuery.sizeOf(c).width < 350 ||
        MediaQuery.textScalerOf(c).scale(13) > 16;
    return Tooltip(
      message: '审批模式',
      child: TextButton.icon(
        key: const ValueKey('approval-mode'),
        style: TextButton.styleFrom(
          backgroundColor: active ? t.primarySoft : t.surfaceElevated,
          foregroundColor: active ? t.onPrimarySoft : t.primary,
          side: BorderSide(
            color: active ? t.primary.withValues(alpha: 0.45) : t.hairline,
            width: 0.9,
          ),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(44, 30),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: stopping || webOpen ? null : configureApproval,
        icon: Icon(
          active ? Icons.bolt_rounded : Icons.shield_outlined,
          size: 15,
        ),
        label: Text(
          compact ? (active ? '自动' : '手动') : (active ? '自动审批' : '手动审批'),
          maxLines: 1,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
