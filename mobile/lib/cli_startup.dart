part of 'main.dart';

/// One scrollable document for the welcome page and /output. Never shorten
/// the text to fit a card. The toolbar stays visible inside a long response.
class _StartupLog extends StatefulWidget {
  const _StartupLog({
    required this.info,
    required this.p,
    required this.ready,
    this.summary,
    this.open,
  });
  final _CliProfile info;
  final Prefs p;
  final bool ready;
  final Widget? summary;
  final VoidCallback? open;
  @override
  State<_StartupLog> createState() => _StartupLogState();
}

class _StartupLogState extends State<_StartupLog> {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _scrollable = false, _atEnd = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_update);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions)
      return;
    final metrics = _scroll.position;
    final scrollable = metrics.maxScrollExtent > 1;
    final atEnd = scrollable && metrics.extentAfter < 2;
    if (_scrollable == scrollable && _atEnd == atEnd) return;
    setState(() {
      _scrollable = scrollable;
      _atEnd = atEnd;
    });
  }

  void _jump() {
    if (!_scroll.hasClients) return;
    final target = _atEnd ? 0.0 : _scroll.position.maxScrollExtent;
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    final entries = widget.info.startupGroups;
    final total = entries.fold<int>(
      0,
      (lines, e) => lines + '\n'.allMatches(e.$2).length + 1,
    );
    final inline = widget.open != null;
    final compact =
        MediaQuery.sizeOf(c).width < 350 ||
        MediaQuery.textScalerOf(c).scale(14) > 17;
    final textStyle = TextStyle(
      color: cs.onSurface,
      fontFamily: widget.p.mono,
      fontSize: widget.p.codeSize,
      height: 1.48,
    );
    final bar = Material(
      color: Theme.of(c).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 10, 0),
        child: Row(
          children: [
            if (!compact) ...[
              Icon(Icons.terminal_rounded, color: cs.primary, size: 20),
              const SizedBox(width: 7),
            ],
            Expanded(
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (inline)
                    const Text(
                      '启动输出',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (total > 0 && (!compact || !inline))
                    Text(
                      '$total 行',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  if (!inline && total == 0) const Text('尚无输出'),
                ],
              ),
            ),
            if (_scrollable && !compact)
              Tooltip(
                message: _atEnd ? '回到顶部' : '跳到末尾',
                child: TextButton.icon(
                  key: const ValueKey('startup-jump'),
                  icon: Icon(
                    _atEnd
                        ? Icons.arrow_upward_rounded
                        : Icons.arrow_downward_rounded,
                    size: 16,
                  ),
                  label: Text(_atEnd ? '顶部' : '末尾'),
                  onPressed: _jump,
                ),
              )
            else if (_scrollable)
              IconButton(
                key: const ValueKey('startup-jump'),
                tooltip: _atEnd ? '回到顶部' : '跳到末尾',
                icon: Icon(
                  _atEnd
                      ? Icons.vertical_align_top_rounded
                      : Icons.vertical_align_bottom_rounded,
                  size: 21,
                ),
                onPressed: _jump,
              ),
            if (inline)
              TextButton(onPressed: widget.open, child: const Text('查看全部')),
          ],
        ),
      ),
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0)
          WidgetsBinding.instance.addPostFrameCallback((_) => _update());
        return false;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          Scrollbar(
            controller: _scroll,
            thumbVisibility: true,
            child: CustomScrollView(
              key: const ValueKey('startup-scroll'),
              controller: _scroll,
              primary: false,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                if (widget.summary != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
                      child: widget.summary!,
                    ),
                  ),
                PinnedHeaderSliver(child: bar),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (entries.isEmpty)
                          _PanelHint(
                            widget.ready ? '程序没有返回额外的启动文字。' : '正在等待官方程序返回…',
                          ),
                        if (widget.info.removedStartup > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              '已省略较早的 ' +
                                  widget.info.removedStartup.toString() +
                                  ' 条更新。',
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        for (final (i, entry) in entries.indexed)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: HairlineCard(
                              color: tokensOf(c).codeBg,
                              borderColor: tokensOf(c).codeBorder,
                              radius: 16,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ColoredBox(
                                    color: tokensOf(c).codeHeaderBg,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        left: 14,
                                        right: 3,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              entry.$1,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontFamily: widget.p.mono,
                                                color: cs.primary,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            visualDensity:
                                                VisualDensity.compact,
                                            tooltip: '复制原文',
                                            icon: const Icon(
                                              Icons.copy_rounded,
                                              size: 17,
                                            ),
                                            onPressed: () =>
                                                _copyValue(c, entry.$2),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Divider(
                                    height: 1,
                                    color: tokensOf(c).codeBorder,
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: SelectableText(
                                      entry.$2,
                                      key: ValueKey('startup-entry-$i'),
                                      style: textStyle,
                                      textScaler: PocketTextScaler.code(c),
                                      scrollPhysics:
                                          const NeverScrollableScrollPhysics(),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (entries.isNotEmpty && widget.ready)
                          Padding(
                            key: const ValueKey('startup-end'),
                            padding: const EdgeInsets.only(top: 4, bottom: 4),
                            child: Text(
                              '已显示当前收到的启动输出',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_scrollable && !_atEnd)
            Positioned(
              bottom: 0,
              left: 0,
              right: 6,
              height: 18,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Theme.of(
                          c,
                        ).scaffoldBackgroundColor.withValues(alpha: 0),
                        Theme.of(c).scaffoldBackgroundColor,
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
