part of 'main.dart';

extension _ProjectSlash on _Chat {
  List<_SlashEntry> get codeoEntries {
    final builtins = [
      ..._localCommands,
      const _SlashEntry('agent', '选择智能体'),
      const _SlashEntry('effort', '选择思考深度'),
      const _SlashEntry('skills', '浏览技能'),
      const _SlashEntry('mcp', '查看 MCP 服务'),
      const _SlashEntry('plugins', '查看插件'),
      if (switchable) const _SlashEntry('sessions', '切换会话'),
      const _SlashEntry('files', '浏览项目文件'),
      const _SlashEntry('terminal', '打开本机终端'),
      const _SlashEntry('web', '打开官方网页界面'),
      if (id != null) ...[
        const _SlashEntry('usage', '最近一步与已加载用量'),
        const _SlashEntry('search', '搜索对话'),
        const _SlashEntry('children', '子代理'),
        const _SlashEntry('todo', '待办清单'),
        const _SlashEntry('diff', '查看文件变更'),
      ],
    ];
    final entries = {for (final e in builtins) e.name: e};
    for (final item in commandRows) {
      final name = item['name'];
      if (name is! String ||
          name.isEmpty ||
          name.length > 120 ||
          RegExp(r'[\s/\\\x00-\x1f]').hasMatch(name))
        continue;
      entries.putIfAbsent(
        name,
        () => _SlashEntry(
          name,
          displaySafe(item['description'] is String ? item['description'] : ''),
          source: 'Codeo',
        ),
      );
    }
    return entries.values.toList();
  }

  Future<void> readCommands({bool refresh = false}) async {
    if (readingCommands != null) {
      try {
        await readingCommands;
      } catch (_) {}
      return;
    }
    if (commandsLoaded && !refresh) return;
    final request = Future<List<Data>>.sync(() => api.commands(dir));
    readingCommands = request;
    try {
      final items = await request;
      if (mounted)
        redraw(() {
          commandRows = items;
          commandsLoaded = true;
          commandError = false;
        });
    } catch (_) {
      if (mounted)
        redraw(() {
          commandRows = [];
          commandError = true;
          commandsLoaded = false;
        });
    } finally {
      readingCommands = null;
    }
  }

  void detectCommand(String input) {
    ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    if (_parseSlash(input) != null &&
        !busy &&
        !commandsLoaded &&
        readingCommands == null) {
      unawaited(readCommands());
    }
  }

  Future<void> commandsMenu() async {
    if (!canSubmit || busy || widget.sub || commandRunning) return;
    inputFocus.unfocus();
    if (!commandsLoaded) {
      await readCommands();
      if (!mounted ||
          !canSubmit ||
          ModalRoute.of(context)?.isCurrent != true ||
          paused)
        return;
    }
    final choice = await _showCommands(
      context,
      codeoEntries,
      title: commandError ? '应用命令' : '可用命令',
    );
    if (mounted && choice != null) await pickCodeo(choice);
  }

  Future<void> pickCodeo(_SlashEntry entry) async {
    if (!canSubmit || !mounted || busy || commandRunning) return;
    final input = _parseSlash(text.text);
    if (!entry.local || (input != null && input.args.trim().isNotEmpty)) {
      _insertSlash(text, inputFocus, entry);
      return;
    }
    if (input != null) text.clear();
    inputFocus.unfocus();
    final p = widget.p;
    switch (entry.name) {
      case 'model':
        await select(false);
      case 'agent':
        await select(true);
      case 'effort':
        await pickEffort();
      case 'settings':
        await settingsPage();
      case 'status':
        await more();
      case 'help':
        await commandsMenu();
      case 'sessions':
        showSessions();
      case 'terminal':
        await away(() => _openTerminal(context, p, dir));
      case 'files':
        await away(() => _browseProject(context, p, dir));
      case 'web':
        await web();
      case 'search':
        await searchChat();
      case 'children':
        await openChild(null);
      case 'todo':
        await showTodos();
      case 'diff':
        await away(() => _changes(context, p, dir, rows));
      case 'usage':
        await away(
          () => push<void>(
            context,
            _UsagePage(
              steps: _loadedUsage(rows),
              selected: model,
              engine: api,
              dir: dir,
            ),
          ),
        );
      case 'skills' || 'mcp' || 'plugins':
        final catalog = _Catalog.values.firstWhere((v) => v.name == entry.name);
        await away(() => push<void>(context, _CatalogPage(p, catalog)));
    }
  }

  Future<void> handleSlash(String raw, _TypedSlash parsed) async {
    if (routingSlash || commandRunning) return;
    if (busy) {
      note(context, '请等待本轮完成后再执行命令。文字补充可以用插话。');
      return;
    }
    final epoch = commandEpoch;
    routingSlash = true;
    try {
      final token = _resolveSlash(parsed.token, codeoEntries);
      final args = parsed.args.trim();
      if (token.isEmpty) {
        if (args.isEmpty) text.clear();
        await commandsMenu();
        return;
      }
      final local = codeoEntries
          .where((e) => e.local && e.name == token)
          .firstOrNull;
      if (local != null) {
        if (args.isNotEmpty) {
          note(context, '该入口不接收参数，请从页面中选择。');
          return;
        }
        await pickCodeo(local);
        return;
      }
      if (token.contains('/') || token.contains('.')) {
        if (!codeoEntries.any((e) => e.name == token)) {
          if (await _explicitPath(context, token) &&
              mounted &&
              text.text == raw &&
              canSubmit)
            await sendText(raw);
          return;
        }
      }
      await readCommands(refresh: true);
      if (!mounted ||
          text.text != raw ||
          !canSubmit ||
          busy ||
          paused ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      if (!codeoEntries.any((e) => e.name == parsed.token && !e.local)) {
        note(
          context,
          commandError ? '未读取到本机命令目录，草稿已保留。' : '没有匹配的 Codeo 命令，未发送。',
        );
        return;
      }
      if (approvals.enabled) changeApproval(false);
      await runProjectCommand(raw, parsed.token, args);
    } finally {
      if (epoch == commandEpoch) routingSlash = false;
    }
  }

  Future<void> runProjectCommand(String raw, String token, String args) async {
    final epoch = commandEpoch;
    var started = false;
    final p = widget.p;
    redraw(() {
      sending = true;
      notice = null;
    });
    try {
      if (id == null) {
        id = await api.create(dir);
        if (!mounted) return;
        p.drafts.remove((dir, null));
        if (choseOptions || model != null || agent != null)
          retainChoice(promoted: true);
        rememberDraft();
        listen();
      }
      if (!mounted ||
          paused ||
          text.text != raw ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      // The dedicated endpoint may remain open through an approval. Leave
      // the composer, permission controls and stop button responsive.
      redraw(() {
        sending = false;
        started = true;
        busy = true;
        commandRunning = true;
        commandAborted = false;
      });
      text.clear();
      if (choseOptions || model != null || agent != null) trackOwnMessage();
      p.alerts.remember(dir, id!, true);
      await api.runCommand(
        dir,
        id!,
        token,
        args,
        providerID: model?['providerID'],
        modelID: model?['modelID'],
        agent: agent,
        variant: effort,
      );
    } catch (e) {
      if (epoch != commandEpoch || commandAborted) return;
      if (!mounted) {
        p.drafts.putIfAbsent((dir, id), () => TextEditingValue(text: raw));
        return;
      }
      if (text.text.isEmpty) text.text = raw;
      redraw(() => notice = fault(e) + ' 请先刷新核对命令结果。');
    } finally {
      if (mounted && epoch == commandEpoch) {
        redraw(() {
          if (!started) sending = false;
          commandRunning = false;
        });
        if (id != null) schedule();
      }
    }
  }
}
