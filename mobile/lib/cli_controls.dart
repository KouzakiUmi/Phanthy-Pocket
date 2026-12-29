part of 'main.dart';

extension _MobileAgentCommands on _AgentChatState {
  Future<void> inspect(String field) async {
    if (!mounted || ended || !ready) return;
    if (!await write({'type': 'inspect', 'category': field}) && mounted) {
      info.accept({'type': 'unavailable', 'category': field});
    }
  }

  void discover() {
    info.readingSkills = true;
    unawaited(inspect('skills'));
    unawaited(inspect('models'));
  }

  Future<void> resumePicker() async {
    if (!canSubmit) return;
    if (widget.agent == 'claude') {
      await endConversation(transition: 'resume');
      return;
    }
    focus.unfocus();
    info.sessions = null;
    info.unavailable.remove('sessions');
    unawaited(inspect('sessions'));
    final choice = await push<Data>(
      context,
      _HistoryPicker(info, widget.dir, () => inspect('sessions')),
    );
    if (!mounted || choice == null || !canSubmit) return;
    final ok = await confirm(
      context,
      '恢复这条会话？',
      '将在当前项目切换到「' +
          displaySafe(choice['title']) +
          '」。只显示最近的文字消息' +
          (text.text.isNotEmpty ? '，未发送的草稿会被清空。' : '。'),
      '恢复会话',
    );
    if (!mounted || !ok || !canSubmit) return;
    cancelSync();
    redraw(() {
      resuming = true;
      warning = null;
    });
    if (!await write({'type': 'resume', 'key': choice['key']}) && mounted)
      redraw(() => resuming = false);
  }

  void restoreMessages(Data event) {
    if (!resuming) return;
    resuming = false;
    info.sessions = null;
    info.diff = '';
    info.usage = {};
    info.effort = null;
    info.localEfforts.clear();
    info.startup.removeWhere(
      (e) => e.$1 == 'thread/start' || e.$1 == 'thread/resume',
    );
    rows.clear();
    indices.clear();
    pending.clear();
    text.clear();
    warning = null;
    keptDraft = failedTurn = false;
    round = 0;
    final items = event['history'];
    if (items is List) {
      for (final row in items.whereType<Data>()) {
        if (!['assistant', 'user'].contains(row['role']) ||
            row['text'] is! String)
          continue;
        final key = 'history-' + rows.length.toString();
        indices[key] = rows.length;
        rows.add({
          'info': {'role': row['role'], 'id': key},
          'parts': [
            {'type': 'text', 'text': displaySafe(row['text'])},
          ],
        });
      }
    }
    follow(force: true);
    hint('已恢复会话 · 最近 ' + rows.length.toString() + ' 条文字消息');
  }

  Future<void> facts(String field) async {
    if (!mounted) return;
    focus.unfocus();
    if (field == 'context' ||
        field == 'mcp' ||
        field == 'plugins' && widget.agent == 'codex')
      unawaited(inspect(field));
    await push<void>(
      context,
      ScaffoldMessenger(
        child: _CliFacts(
          info: info,
          p: p,
          dir: widget.dir,
          name: name,
          kind: field,
          reload: () => unawaited(inspect(field)),
        ),
      ),
    );
  }

  Future<void> pickModel([String argument = '']) async {
    if (!canSubmit) return;
    focus.unfocus();
    if (info.models.isEmpty) {
      hint('没有可选的 PCL 模型。请从工作台刷新模型目录并重新打开对话。');
      return;
    }
    String? chosen;
    if (argument.isNotEmpty) {
      if (argument == 'default' || argument == '默认') {
        chosen = '';
      } else {
        final match = info.models
            .where(
              (e) =>
                  e['modelID'] == argument ||
                  modelLabel(e).toLowerCase() == argument.toLowerCase(),
            )
            .toList();
        if (match.length != 1) {
          hint('目录中没有唯一匹配的模型。使用 /model 选择。');
          return;
        }
        chosen = match.single['modelID'];
      }
    } else {
      final fallback = info.models
          .where((m) => m['modelID'] == info.defaultId)
          .firstOrNull;
      final result = await chooseModel(
        context,
        p,
        info.models,
        info.automatic ? null : info.model,
        autoLabel: 'PCL 默认',
        autoHint: fallback == null ? '使用本次启动的默认模型' : modelLabel(fallback),
      );
      if (result == null || !mounted || !canSubmit) return;
      chosen = result.isEmpty
          ? ''
          : info.models
                .where((m) => _modelKey(m) == result)
                .firstOrNull?['modelID'];
    }
    if (chosen == null || !mounted) return;
    if (argument.isNotEmpty) text.clear();
    await applyModel(chosen, rememberedEffort(chosen));
  }

  Future<void> applyModel(
    String value,
    String? effort, {
    bool restoring = false,
  }) async {
    if (!(restoring ? canChangeModel : canSubmit)) return;
    cancelSync();
    restorePending = false;
    restoreDeadline?.cancel();
    restoringCli = restoring;
    redraw(() {
      switching = true;
      warning = null;
    });
    final ok = await write({
      'type': 'setModel',
      'model': value,
      if (effort != null) 'effort': effort,
    });
    if (!mounted) return;
    if (!ok)
      redraw(() {
        switching = false;
        restoringCli = false;
      });
  }

  Future<void> depth([String value = '']) async {
    if (!canSubmit || info.levels.isEmpty) return;
    focus.unfocus();
    final codex = widget.agent == 'codex';
    final nativeDefault = info.model?['defaultEffort'];
    final known = info.levels.contains(nativeDefault);
    if (codex && value == 'default' && !known) {
      hint('Codex 未提供可确认的默认档位，请从 /effort 选择。');
      return;
    }
    final choice = value.isNotEmpty
        ? (value == 'default' ? '' : value)
        : await chooseOne(context, '思考深度', {
            if (!codex) '': '跟随模型默认',
            if (codex && known)
              '': '恢复默认档 · ' + Engine.effortLabels[nativeDefault]!,
            for (final k in info.levels) k: Engine.effortLabels[k]!,
          }, info.effort ?? '');
    if (choice == null || !mounted) return;
    final next = choice.isEmpty && codex ? nativeDefault : choice;
    if (next is! String || next.isNotEmpty && !info.levels.contains(next)) {
      hint('此模型没有提供该思考档位。');
      return;
    }
    if (value.isNotEmpty) text.clear();
    await applyModel(
      info.automatic ? '' : info.id ?? '',
      next.isEmpty ? null : next,
    );
  }

  Future<void> menu({bool skills = false, bool nativeOnly = false}) async {
    focus.unfocus();
    final available = info.commands;
    final byName = {for (final e in available) e.name: e};
    // A native name with a local action must use the same handler as /.
    final options = nativeOnly
        ? [for (final e in info.native) byName[e.name] ?? e]
        : skills
        ? available
              .where(
                (v) =>
                    !v.local && (v.source == '技能' || v.source == 'Claude Code'),
              )
              .toList()
        : available;
    if (skills && options.isEmpty) {
      if (widget.agent == 'codex') unawaited(inspect('skills'));
      hint(info.readingSkills ? '正在读取技能，稍后可再次打开。' : '当前项目尚未返回可用的技能。');
      return;
    }
    final result = await _showCommands(
      context,
      options,
      title: nativeOnly
          ? (widget.agent == 'claude' ? '原生命令' : '已加载技能')
          : skills
          ? '技能与原生命令'
          : '可用命令',
    );
    if (result != null && mounted) await pickCommand(result);
  }

  Future<void> pickCommand(_SlashEntry entry) async {
    if (!mounted || !canSubmit) return;
    final input = _parseSlash(text.text);
    if (entry.source == '仅终端') {
      await endConversation(
        transition: 'terminal',
        terminalCommand: entry.name,
      );
      return;
    }
    if (entry.local && (input == null || input.args.trim().isEmpty)) {
      if (input != null) text.clear();
      await local(entry.name, '');
    } else {
      _insertSlash(text, focus, entry);
    }
  }

  Future<void> local(String command, String arg) async {
    switch (command) {
      case 'help':
        await menu();
      case 'skills':
        await menu(skills: true);
      case 'model':
        await pickModel(arg);
      case 'effort':
        await depth(arg);
      case 'settings':
        focus.unfocus();
        await push(context, Settings(p, nested: true));
      case 'resume':
        await resumePicker();
      case 'exit':
        await endConversation();
      case 'terminal':
        await endConversation(transition: 'terminal');
      case 'new' || 'clear':
        await endConversation(transition: 'new');
      default:
        await facts(command);
    }
  }

  Future<void> routeInput(String raw, _TypedSlash typed) async {
    if (commandDialog) return;
    commandDialog = true;
    try {
      final token = _resolveSlash(typed.token, info.commands);
      final arg = typed.args.trim();
      if (token.isEmpty) {
        if (arg.isEmpty) text.clear();
        await menu();
        return;
      }
      final cmd = info.commands.where((e) => e.name == token).firstOrNull;
      if (cmd == null) {
        if (await _explicitPath(context, typed.token, showHint: hint) &&
            mounted &&
            canSubmit &&
            raw == text.text) {
          await transmit(raw, {'type': 'send', 'text': raw, 'literal': true});
        }
        return;
      }
      if (cmd.source == '仅终端') {
        await endConversation(
          transition: 'terminal',
          terminalCommand: cmd.name,
        );
        return;
      }
      if (cmd.local) {
        if (arg.isNotEmpty && !['model', 'effort'].contains(token)) {
          hint('该操作不接收参数，输入内容已保留。');
          return;
        }
        if (arg.isEmpty && text.text == raw) text.clear();
        await local(token, arg);
        return;
      }
      if (widget.agent == 'codex' && token == 'compact' && arg.isNotEmpty) {
        hint('Codex 的 /compact 不接收参数。');
        return;
      }
      if (token == 'review' || token == 'compact') {
        focus.unfocus();
        final ok = await confirm(
          context,
          '运行 /' + token + '？',
          (token == 'review' ? '官方程序会开始审查。' : '官方程序会压缩当前会话的历史。') +
              '这可能会消耗模型额度。',
          '继续',
        );
        if (!ok || !mounted || !canSubmit || raw != text.text) return;
      }
      await transmit(raw, {'type': 'slash', 'name': token, 'args': arg});
    } finally {
      commandDialog = false;
    }
  }

  Widget controlBar(BuildContext c) {
    final t = tokensOf(c);
    final veryNarrow =
        MediaQuery.sizeOf(c).width < 350 ||
        MediaQuery.textScalerOf(c).scale(14) > 17;
    final style = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      minimumSize: const Size(38, 34),
      backgroundColor: t.surfaceElevated,
      foregroundColor: t.ink,
      shape: const StadiumBorder(),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    final selected = info.next ? '下轮 · ' + info.label : info.label;
    final depthName = Engine.effortLabels[info.effort];
    return Row(
      children: [
        Tooltip(
          message: '斜杠命令',
          child: TextButton(
            onPressed: canSubmit ? () => menu() : null,
            style: style,
            child: Text(
              veryNarrow ? '/' : '/  命令',
              style: TextStyle(
                fontSize: veryNarrow ? 17 : 12.5,
                fontWeight: FontWeight.w700,
                color: t.primary,
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Tooltip(
              message: '选择模型',
              child: TextButton(
                onPressed: canSubmit ? () => pickModel() : null,
                style: style,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (switching)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 15,
                        color: t.primary,
                      ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        restorePending
                            ? '正在恢复…'
                            : switching
                            ? '等待确认…'
                            : selected,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Icon(Icons.arrow_drop_down, size: 17, color: t.inkMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (info.levels.isNotEmpty) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: '思考深度',
            child: TextButton(
              onPressed: canSubmit ? () => depth() : null,
              style: style.copyWith(
                backgroundColor: WidgetStatePropertyAll(
                  depthName != null ? t.primarySoft : t.surfaceElevated,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.psychology_outlined,
                    size: 16,
                    color: depthName != null ? t.primary : t.inkMuted,
                  ),
                  if (!veryNarrow || depthName != null) ...[
                    const SizedBox(width: 4),
                    Text(
                      depthName ?? '思考',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: '会话状态',
          onPressed: () => facts('status'),
          icon: Icon(Icons.tune_rounded, size: 19, color: t.primary),
        ),
      ],
    );
  }

  Widget welcome(BuildContext c) {
    final cs = colors(c), theme = Theme.of(c);
    final version = info.field('version');
    final status = ended
        ? '已结束'
        : ready
        ? '已就绪'
        : '正在通过 PCL 启动';
    final agents = info.names('agents');
    final options = <String>[
      if (info.field('permissions').isNotEmpty) '审批 ' + info.permissionLabel,
      if (info.field('sandbox').isNotEmpty) info.sandboxLabel,
    ];
    Widget shortcut(String title, IconData icon, VoidCallback? action) =>
        TextButton.icon(
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            minimumSize: const Size(44, 40),
            backgroundColor: cs.surface.withValues(alpha: .58),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          onPressed: action,
          icon: Icon(icon, size: 16),
          label: Text(title, style: const TextStyle(fontSize: 13)),
        );
    return _StartupLog(
      p: p,
      info: info,
      ready: ready || ended,
      open: () => facts('output'),
      summary: HairlineCard(
        color: tokensOf(c).panel,
        radius: 20,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_open_rounded, color: cs.primary, size: 21),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      leaf(widget.dir),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (ready || ended) ...[
                    const SizedBox(width: 8),
                    Icon(
                      ended
                          ? Icons.stop_circle_outlined
                          : Icons.check_circle_outline_rounded,
                      color: cs.primary,
                      size: 16,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      status,
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              SelectableText(
                displaySafe(widget.dir),
                style: TextStyle(
                  fontFamily: p.mono,
                  color: cs.panelDetail,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                [
                  if (!ready && !ended) status,
                  name + (version.isEmpty ? '' : ' ' + version),
                  ...options,
                ].join(' · '),
                style: TextStyle(color: cs.panelDetail, fontSize: 13),
              ),
              if (agents.isNotEmpty)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => facts('agents'),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 40),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '子代理  ' + agents.join(' · '),
                            style: TextStyle(
                              color: cs.panelDetail,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: cs.primary,
                        ),
                      ],
                    ),
                  ),
                ),
              if (ready && !ended) ...[
                if (agents.isEmpty) const SizedBox(height: 7),
                Wrap(
                  spacing: 6,
                  runSpacing: 3,
                  children: [
                    if (info.models.isNotEmpty)
                      shortcut(
                        (info.next ? '下轮 · ' : '') + info.label,
                        Icons.auto_awesome_outlined,
                        canSubmit ? () => pickModel() : null,
                      ),
                    shortcut(
                      info.native.isNotEmpty
                          ? (widget.agent == 'claude' ? '原生命令 ' : '技能 ') +
                                info.native.length.toString()
                          : '命令 ' + info.commands.length.toString(),
                      Icons.terminal_rounded,
                      canSubmit
                          ? () => menu(nativeOnly: info.native.isNotEmpty)
                          : null,
                    ),
                    shortcut('状态', Icons.tune_rounded, () => facts('status')),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
