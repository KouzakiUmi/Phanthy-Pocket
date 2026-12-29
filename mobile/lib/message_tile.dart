import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:gpt_markdown/plusparse/plusparse.dart' as md;
import 'package:val_highlight/languages/all.dart' show allLanguages;
import 'package:val_highlight/themes/dark.dart' show darkTheme;
import 'package:val_highlight/themes/light.dart' show lightTheme;
import 'package:val_highlight_flutter/val_highlight_flutter.dart'
    show CodeStyles, Highlighter, LanguageRegistry, exactSpans;
import 'appearance.dart';
import 'theme_palettes.dart';
import 'ui_kit.dart';

part 'message_actions.dart';

typedef _Fields = Map<String, dynamic>;

bool _toolInterrupted(_Fields part, _Fields state, bool replyStopped) {
  final meta = state['metadata'];
  final outer = part['metadata'];
  final marked =
      (meta is _Fields ? meta['interrupted'] : null) ??
      (outer is _Fields ? outer['interrupted'] : null);
  switch (state['status']) {
    case 'running':
    case 'pending':
      return replyStopped || marked == true;
    case 'error':
      // A stopped turn can also contain earlier, genuine tool failures.
      // Do not infer cancellation from the parent or arbitrary error substrings.
      final error = state['error'];
      if (error is _Fields && error['name'] == 'MessageAbortedError')
        return true;
      if (error == null || (error is String && error.trim().isEmpty)) {
        return marked == true;
      }
      return error is String &&
          const {
            'Tool execution aborted',
            'Tool execution interrupted',
            'Tool execution interrupted. It may have partially completed; verify its effects before retrying.',
          }.contains(error.trim());
    case 'cancelled':
    case 'canceled':
    case 'aborted':
    case 'interrupted':
      return true;
    default:
      return false;
  }
}

// Redact before parsing, selection and copy. Do not stringify objects from
// the server: they may contain headers, environment variables or raw errors.
final _escapes = RegExp(
  r'\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07\r\n]*(?:\x07|$))',
);
final _privateKey = RegExp(
  r'-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z0-9 ]*PRIVATE KEY-----|$)',
);
final _header = RegExp(
  r'''(\b(?:authorization|proxy-authorization|set-cookie|cookie)["']?[ \t]*[:=][ \t]*)[^\n\r]*''',
  caseSensitive: false,
);
final _assignment = RegExp(
  r'''(\b(?:[\w.-]*[_-])?(?:api[ _-]?key|access[_-]?token|refresh[_-]?token|id[_-]?token|auth[_-]?token|token|password|passwd|client[_-]?secret|secret|private[_-]?key|signature)["']?[ \t]*[:=][ \t]*)(?:"[^"\r\n]*"?|'[^'\r\n]*'?|[^\s&,;}\])]+)''',
  caseSensitive: false,
);
final _credential = RegExp(
  r'''\b(?:(?:PCL1|PCLO)-\d{5}-[a-f0-9]{24}|(?:bearer|basic)[ \t]+[a-z0-9.+/_=-]{6,}|(?:sk-|ghp_|gho_|github_pat_|npm_|xox[baprs]-)[a-z0-9_-]{8,}|eyJ[a-z0-9_-]+\.[a-z0-9_-]+\.[a-z0-9_-]+)''',
  caseSensitive: false,
);
final _userInfo = RegExp(
  r'([a-z][a-z0-9+.-]*://)[^/\s@]+@',
  caseSensitive: false,
);

String _visible(Object? raw) {
  if (raw is! String) return '';
  return raw
      .replaceAll(_escapes, '')
      .replaceAll(_privateKey, '••••')
      .replaceAllMapped(_header, (m) => '${m[1]}••••')
      .replaceAllMapped(_assignment, (m) => '${m[1]}••••')
      .replaceAllMapped(_userInfo, (m) => '${m[1]}••••@')
      .replaceAll(_credential, '••••');
}

String displaySafe(String raw) => _visible(raw);

String visibleMessageText(Map<String, dynamic> row) {
  final parts = row['parts'];
  if (parts is! List) return '';
  return parts
      .whereType<_Fields>()
      .where(
        (part) =>
            part['type'] == 'text' &&
            part['ignored'] != true &&
            part['synthetic'] != true,
      )
      .map((part) => _visible(part['text']))
      .where((text) => text.trim().isNotEmpty)
      .join('\n\n');
}

enum _Phase {
  done('已完成'),
  running('运行中'),
  waiting('等待中'),
  failed('失败'),
  stopped('已停止');

  const _Phase(this.label);
  final String label;

  Color color(ColorScheme cs) => switch (this) {
    done => cs.primary,
    running => cs.tertiary,
    failed => cs.error,
    stopped || waiting => cs.onSurfaceVariant,
  };
}

/// Keep raw tool results out of the collapsed summary. No output parsing or
/// sanitization is needed until the user opens an individual tool.
class _Call {
  _Call(this.part, this.index, bool replyStopped) {
    phase = _toolInterrupted(part, state, replyStopped)
        ? _Phase.stopped
        : switch (state['status']) {
            'error' => _Phase.failed,
            'completed' => _Phase.done,
            'running' => _Phase.running,
            _ => _Phase.waiting,
          };
  }
  final _Fields part;
  final int index;
  late final _Fields state = part['state'] is _Fields
      ? part['state']
      : const <String, dynamic>{};
  late final _Phase phase;
  String get id => 'tool-${part['id'] ?? part['callID'] ?? index}';
  bool get settled => phase == _Phase.done || phase == _Phase.stopped;
  String get category => switch (part['tool']) {
    'read' => '读取',
    'bash' || 'shell' => '命令',
    'glob' || 'grep' || 'list' => '搜索',
    'write' || 'edit' || 'multiedit' || 'apply_patch' => '编辑',
    'webfetch' || 'websearch' => '网页',
    'todowrite' => '清单',
    _ => '其他',
  };
}

class MessageTile extends StatelessWidget {
  const MessageTile({
    super.key,
    required this.message,
    required this.mono,
    required this.codeSize,
    required this.showReasoning,
    required this.wrap,
    required this.compact,
    this.onOpenChild,
    this.onDraft,
    this.onFork,
    this.onFile,
  });

  final Map<String, dynamic> message;
  final String mono;
  final double codeSize;
  final bool showReasoning, wrap, compact;
  final void Function(String? sessionID)? onOpenChild;
  final void Function(String text, bool quote)? onDraft;
  final VoidCallback? onFork;
  final ValueChanged<String>? onFile;

  Widget _markdown(
    BuildContext context,
    String text, {
    bool secondary = false,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final style =
        (secondary ? theme.textTheme.bodyMedium : theme.textTheme.bodyLarge)!
            .copyWith(
              height: compact ? 1.42 : 1.62,
              color: secondary ? colors.onSurfaceVariant : colors.onSurface,
            );
    Widget markdown(String source) => GptMarkdown(
      source,
      style: style,
      html: false,
      autolink: true,
      inlinePatterns: _webText.hasMatch(source) ? _bareLinks : null,
      onLinkTap: (url, _) => _showDestination(context, url, onFile: onFile),
      inlineCodeBuilder: (ctx, code, style, chip) {
        final path = onFile != null && _pathInCode(code);
        final span = CodeTextSpan(
          text: code,
          codeStyle: chip,
          style: path
              ? style.copyWith(
                  decoration: TextDecoration.underline,
                  decorationColor: colors.primary,
                )
              : style,
        );
        return path
            ? TappableTextSpan.wrapping(
                children: [span],
                onTap: () => _showDestination(context, code, onFile: onFile),
              )
            : span;
      },
      // The surrounding destination is authoritative for [`file.ext`](url).
      inlineLinkBuilder: (link) {
        final inner = TextSpan(children: link.labelSpans);
        if (collectInlineTapRuns(inner).isEmpty) return link.defaultSpan();
        return link.defaultSpan(
          children: [TextSpan(text: link.label, style: link.style)],
        );
      },
      isStreaming: false,
      // Keep all remote/embedded images inert, including nested SVGs.
      imageBuilder: (_, _, _, _) => Icon(
        Icons.image_not_supported_outlined,
        color: colors.onSurfaceVariant,
        size: 20,
        semanticLabel: '图片未加载',
      ),
      codeBuilder: (_, language, code, closed) => _Code(
        closed: closed,
        language: language,
        code: code,
        mono: mono,
        size: codeSize,
        wrap: wrap,
        compact: compact,
      ),
      styleSheet: GptMarkdownStyleSheet(
        table: TableStyle(
          overflow: TableOverflow.scroll,
          borderColor: colors.outlineVariant,
          borderRadius: const Radius.circular(10),
          headerBackground: colors.primary.withValues(alpha: .1),
          headerTextStyle: const TextStyle(fontWeight: FontWeight.w700),
          rowStripeColor: colors.surfaceContainerHighest.withValues(alpha: .25),
          cellPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        link: LinkStyle(
          color: colors.primary,
          decoration: TextDecoration.underline,
        ),
        blockSpacing: compact ? 7 : 12,
        heading: HeadingStyle(
          showDivider: false,
          textStyle: style.copyWith(height: 1.35, fontWeight: FontWeight.w700),
          padding: const EdgeInsets.only(top: 5),
        ),
        inlineCode: InlineCodeStyle(
          fontFamily: mono,
          fontSizeFactor:
              PocketTextScaler.inlineSize(context, codeSize) /
              (style.fontSize ?? 16),
          color: colors.primary,
          backgroundColor: colors.primary.withValues(alpha: .08),
          borderColor: Colors.transparent,
        ),
      ),
    );
    return _MessageSelection(
      onDraft: onDraft,
      child: _hasTable(text)
          ? _TableBody(source: text, render: markdown, compact: compact)
          : markdown(text),
    );
  }

  Widget _tool(
    BuildContext context,
    _Call call, {
    bool grouped = false,
    ValueChanged<bool>? onExpand,
  }) {
    final part = call.part;
    final colors = Theme.of(context).colorScheme;
    final name = _visible(part['tool']);
    final state = call.state;
    final (icon, label) = switch (name) {
      'read' => (Icons.description_outlined, '读取文件'),
      'write' => (Icons.note_add_outlined, '写入文件'),
      'edit' ||
      'multiedit' ||
      'apply_patch' => (Icons.edit_note_rounded, '修改文件'),
      'bash' || 'shell' => (Icons.terminal_rounded, '运行命令'),
      'glob' || 'grep' || 'list' => (Icons.search_rounded, '搜索项目'),
      'webfetch' || 'websearch' => (Icons.language_rounded, '查询网页'),
      'task' => (Icons.hub_outlined, '子任务'),
      'todowrite' => (Icons.checklist_rounded, '更新清单'),
      _ => (Icons.build_outlined, name.isEmpty ? '工具调用' : name),
    };
    final stopped = call.phase == _Phase.stopped;
    final title = _visible(state['title']).trim();
    final metadata = state['metadata'];
    final sessionID = metadata is _Fields
        ? metadata['sessionId'] ?? metadata['sessionID']
        : null;
    final input = state['input'];
    final task = name == 'task' && onOpenChild != null;
    final description = task && input is _Fields
        ? _visible(input['description']).trim()
        : '';
    return _Disclosure(
      key: ValueKey(call.id),
      grouped: grouped,
      onExpand: onExpand,
      icon: icon,
      title: label,
      detail: title == name || title.isEmpty ? description : title,
      action: task
          ? () => onOpenChild!(
              sessionID is String && sessionID.trim().isNotEmpty
                  ? sessionID
                  : null,
            )
          : null,
      status: call.phase.label,
      tone: call.phase.color(colors),
      compact: compact,
      content: (context) {
        final output = _visible(state['output']);
        final file =
            input is _Fields &&
                const {'read', 'write', 'edit', 'multiedit'}.contains(name)
            ? _visible(input['filePath'])
            : '';
        final command = file.isNotEmpty
            ? file
            : input is _Fields
            ? _visible(input['command'] ?? input['filePath'])
            : '';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (command.isNotEmpty)
              _plain(
                context,
                command,
                strong: true,
                path: file.isNotEmpty && _fileTarget(file),
              ),
            if (stopped) ...[
              if (output.trim().isNotEmpty) _plain(context, output),
              Text(
                '工具调用已中断，重试前请核对已执行的操作。',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ] else if (state['status'] == 'error')
              const _Failure(error: null, tool: true)
            else if (output.trim().isNotEmpty)
              _plain(context, output)
            else if (command.isEmpty || command == title)
              Text(
                state['status'] == 'completed' ? '工具没有返回文本。' : '正在等待工具返回结果。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        );
      },
    );
  }

  Widget _plain(
    BuildContext context,
    String text, {
    bool strong = false,
    bool path = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    const max = 8000;
    final display = text.length > max
        ? '${text.substring(0, max)}\n…（已折叠其余内容）'
        : text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  path
                      ? '文件'
                      : strong
                      ? '输入'
                      : '输出',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              if (path && onFile != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '查看项目文件',
                  onPressed: () => onFile!(text),
                  icon: const Icon(Icons.description_outlined, size: 18),
                ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: strong ? '复制工具输入' : '复制工具输出',
                onPressed: () => _copyText(context, text, strong ? '输入' : '输出'),
                icon: const Icon(Icons.copy_rounded, size: 17),
              ),
            ],
          ),
          _MessageSelection(
            onDraft: onDraft,
            child: _Lines(
              text: display,
              mono: mono,
              size: codeSize,
              wrap: wrap,
              color: strong ? colors.primary : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = message['info'] is _Fields
        ? message['info'] as _Fields
        : const <String, dynamic>{};
    final user = info['role'] == 'user';
    final error = info['error'];
    final replyStopped =
        error is _Fields && error['name'] == 'MessageAbortedError';
    final raw = message['parts'];
    final blocks = <Widget>[];
    final parts = <String>[];
    // Group only uninterrupted runs in one assistant message. A task owns
    // its navigation button and must never be hidden inside a tool summary.
    var calls = <_Call>[];
    void flushCalls() {
      if (calls.isEmpty) return;
      blocks.add(
        _ToolRun(
          key: ValueKey('run-${calls.first.id}'),
          calls: calls,
          tile: this,
        ),
      );
      calls = [];
    }

    if (raw is List) {
      for (final (index, part) in raw.indexed) {
        if (part is! _Fields ||
            part['ignored'] == true ||
            part['synthetic'] == true) {
          flushCalls();
          continue;
        }
        if (info['role'] == 'assistant' &&
            part['type'] == 'tool' &&
            part['tool'] != 'task') {
          calls.add(_Call(part, index, replyStopped));
          continue;
        }
        flushCalls();
        switch (part['type']) {
          case 'text':
            final text = _visible(part['text']);
            if (text.trim().isEmpty) continue;
            parts.add(text);
            blocks.add(
              user &&
                      !_webText.hasMatch(text) &&
                      !text.contains('](') &&
                      !text.contains('`') &&
                      !_hasTable(text)
                  ? _MessageSelection(
                      onDraft: onDraft,
                      child: Text(
                        text,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: colors.onSurface,
                          height: compact ? 1.4 : 1.55,
                        ),
                      ),
                    )
                  : _markdown(context, text),
            );
          case 'reasoning':
            if (!showReasoning || user) continue;
            final text = _visible(part['text']);
            if (text.trim().isEmpty) continue;
            blocks.add(
              _Disclosure(
                key: ValueKey('reasoning-${part['id'] ?? blocks.length}'),
                icon: Icons.lightbulb_outline_rounded,
                title: '思考过程',
                compact: compact,
                reasoning: true,
                content: (context) => _markdown(context, text, secondary: true),
              ),
            );
          case 'tool':
            blocks.add(_tool(context, _Call(part, index, replyStopped)));
          case 'file':
            final name = _visible(part['filename']);
            blocks.add(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.attach_file_rounded,
                    size: 17,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      name.isEmpty ? '附件' : name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            );
        }
      }
      flushCalls();
    }
    if (error != null) blocks.add(_Failure(error: error));
    if (blocks.isEmpty) return const SizedBox.shrink();
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: user
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      spacing: compact ? 4 : 7,
      children: blocks,
    );
    final t = tokensOf(context);
    final content = user
        ? LayoutBuilder(
            builder: (context, bounds) => Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: bounds.maxWidth * .88),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.userBubble,
                    border: Border.all(color: t.userBubbleBorder, width: 0.9),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(20),
                      topRight: Radius.circular(20),
                      bottomRight: Radius.circular(6),
                      bottomLeft: Radius.circular(20),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: compact ? 13 : 15,
                      vertical: compact ? 8 : 10,
                    ),
                    child: body,
                  ),
                ),
              ),
            ),
          )
        : body;
    return Padding(
      padding: EdgeInsets.only(
        top: compact ? 3 : 5,
        bottom: parts.isEmpty ? 3 : 0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          content,
          if (parts.isNotEmpty)
            Align(
              alignment: user ? Alignment.centerRight : Alignment.centerLeft,
              child: _MessageActions(
                parts: parts,
                user: user,
                onDraft: onDraft,
                onFork: onFork,
              ),
            ),
        ],
      ),
    );
  }
}

class _ToolRun extends StatefulWidget {
  const _ToolRun({super.key, required this.calls, required this.tile});
  final List<_Call> calls;
  final MessageTile tile;

  @override
  State<_ToolRun> createState() => _ToolRunState();
}

class _ToolRunState extends State<_ToolRun> {
  static const _pageSize = 12;
  int limit = 0;
  final opened = <String>{};

  // This app's chat list grows upwards. Expanding many tool rows would
  // otherwise push the control, and often the whole first page, off screen.
  void changeLimit(int next) {
    final scroller = Scrollable.maybeOf(context, axis: Axis.vertical);
    final before = (context.findRenderObject() as RenderBox?)
        ?.localToGlobal(Offset.zero)
        .dy;
    setState(() {
      if (next == 0) opened.clear();
      limit = next;
    });
    if (before == null ||
        scroller == null ||
        scroller.axisDirection != AxisDirection.up)
      return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroller.mounted) return;
      final position = scroller.position;
      if (!position.hasPixels || position.isScrollingNotifier.value) return;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final delta = before - box.localToGlobal(Offset.zero).dy;
      if (delta.abs() > .5) {
        position.jumpTo(
          (position.pixels + delta).clamp(
            position.minScrollExtent,
            position.maxScrollExtent,
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final calls = widget.calls;
    final compact = widget.tile.compact;
    final settled = calls.where((c) => c.settled).length;
    final grouped = calls.length >= 3 && settled >= 2;
    final expanded = limit > 0;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final rows = <Widget>[];
    if (grouped) {
      final counts = <String, int>{};
      for (final call in calls) {
        counts[call.category] = (counts[call.category] ?? 0) + 1;
      }
      final summary = counts.entries
          .map((e) => '${e.key} ${e.value}')
          .join(' · ');
      final stopped = calls.where((c) => c.phase == _Phase.stopped).length;
      final done = settled - stopped;
      final progress = [
        if (done > 0) '已完成 $done',
        if (stopped > 0) '已停止 $stopped',
      ].join(' · ');
      rows.add(
        Semantics(
          button: true,
          expanded: expanded,
          child: InkWell(
            onTap: () => changeLimit(expanded ? 0 : _pageSize),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 10,
                vertical: compact ? 7 : 9,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.layers_outlined,
                    color: cs.onSurfaceVariant,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              '${calls.length} 次工具调用',
                              style: theme.textTheme.labelLarge,
                            ),
                            Text(
                              progress,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: stopped > 0
                                    ? cs.onSurfaceVariant
                                    : cs.primary,
                              ),
                            ),
                          ],
                        ),
                        Text(
                          summary,
                          maxLines: expanded ? null : 2,
                          overflow: expanded ? null : TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: expanded ? .5 : 0,
                    duration: const Duration(milliseconds: 150),
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 20,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    // Failures and pending/running work are always shown. If a running tool
    // finishes while its output is being read, keep that detail visible.
    int hidden = 0;
    int finished = 0;
    for (final call in calls) {
      if (grouped &&
          call.settled &&
          ++finished > limit &&
          !opened.contains(call.id)) {
        hidden++;
        continue;
      }
      rows.add(
        widget.tile._tool(
          context,
          call,
          grouped: grouped,
          onExpand: (value) {
            if (value) {
              opened.add(call.id);
            } else {
              opened.remove(call.id);
            }
          },
        ),
      );
    }
    if (expanded && hidden > 0) {
      rows.add(
        TextButton.icon(
          onPressed: () => changeLimit(limit + _pageSize),
          icon: const Icon(Icons.expand_more_rounded, size: 18),
          label: Text('继续展开 · 还有 $hidden 项'),
        ),
      );
    }
    return Material(
      color: grouped ? cs.surfaceContainerLow : Colors.transparent,
      clipBehavior: grouped ? Clip.antiAlias : Clip.none,
      shape: grouped
          ? RoundedRectangleBorder(
              side: BorderSide(color: cs.outlineVariant.withValues(alpha: .65)),
              borderRadius: BorderRadius.circular(14),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: grouped
            ? 0
            : compact
            ? 4
            : 6,
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (grouped && i != 0)
              Divider(
                height: 1,
                indent: 10,
                endIndent: 10,
                color: cs.outlineVariant.withValues(alpha: .65),
              ),
            row,
          ],
        ],
      ),
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({required this.error, this.tool = false});
  final Object? error;
  final bool tool;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = error;
    final name = value is _Fields ? value['name'] : null;
    final data = value is _Fields ? value['data'] : null;
    final status = data is _Fields ? data['statusCode'] : null;
    final text = tool
        ? '工具执行失败，请检查参数和工作区权限。'
        : switch (name) {
            'MessageAbortedError' => '本次回复已停止。',
            'ProviderAuthError' => '模型服务未接受当前登录，请检查登录状态。',
            'ContextOverflowError' => '对话上下文过长，请精简内容或新建会话。',
            'MessageOutputLengthError' => '回复达到了输出长度上限。',
            _ => switch (status) {
              401 || 403 => '当前账号无法使用此模型，请检查登录状态和模型权限。',
              429 => '请求过于频繁或额度不足，请稍后再试。',
              int n when n >= 400 && n < 600 => '模型服务请求失败（HTTP $n）。',
              _ => '本次回复未能完成，请检查连接和模型设置。',
            },
          };
    final stopped = name == 'MessageAbortedError';
    final color = stopped ? colors.onSurfaceVariant : colors.error;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          stopped ? Icons.stop_circle_outlined : Icons.error_outline_rounded,
          color: color,
          size: 18,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

class _Disclosure extends StatefulWidget {
  const _Disclosure({
    super.key,
    required this.icon,
    required this.title,
    required this.compact,
    required this.content,
    this.status,
    this.action,
    this.onExpand,
    this.grouped = false,
    this.reasoning = false,
    this.tone,
    this.detail = '',
  });
  final IconData icon;
  final String title, detail;
  final bool compact;
  final String? status;
  final VoidCallback? action;
  final ValueChanged<bool>? onExpand;
  final bool grouped;
  final bool reasoning;
  final Color? tone;
  final WidgetBuilder content;

  @override
  State<_Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<_Disclosure> {
  bool open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final t = tokensOf(context);
    final muted = colors.onSurfaceVariant;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final bg = widget.grouped
        ? Colors.transparent
        : widget.reasoning
        ? t.thinkingBg
        : t.codeBg;
    final inner = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: () {
              setState(() => open = !open);
              widget.onExpand?.call(open);
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: widget.compact ? 40 : 44,
              ),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: widget.compact ? 5 : 7,
                ),
                child: Row(
                  children: [
                    Icon(
                      widget.icon,
                      color: widget.reasoning ? t.thinkingAccent : muted,
                      size: 17,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.title,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontSize: 13,
                              color: widget.reasoning
                                  ? t.thinkingAccent
                                  : colors.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (widget.detail.isNotEmpty)
                            Text(
                              widget.detail,
                              maxLines: open ? 4 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (widget.status != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.tone != null) ...[
                              StatusDot(color: widget.tone!, size: 6),
                              const SizedBox(width: 3),
                            ],
                            Text(
                              widget.status!,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: widget.tone,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    AnimatedRotation(
                      turns: open ? .5 : 0,
                      duration: Duration(milliseconds: reduced ? 0 : 150),
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: muted,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.action != null) ...[
          Divider(color: t.hairline, height: 1),
          TextButton(
            onPressed: widget.action,
            child: const Row(
              children: [
                Expanded(child: Text('查看子代理')),
                Icon(Icons.chevron_right_rounded, size: 20),
              ],
            ),
          ),
        ],
        AnimatedSize(
          duration: Duration(milliseconds: reduced ? 0 : 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: open
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(11, 2, 11, 11),
                  child: widget.content(context),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
    return Material(
      color: bg,
      clipBehavior: widget.grouped ? Clip.none : Clip.antiAlias,
      shape: widget.grouped
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
              side: BorderSide(color: widget.reasoning ? t.hairline : t.codeBorder),
            ),
      child: widget.reasoning
          ? DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: t.thinkingAccent, width: 3),
                ),
              ),
              child: inner,
            )
          : inner,
    );
  }
}

class _Code extends StatefulWidget {
  const _Code({
    required this.closed,
    required this.language,
    required this.code,
    required this.mono,
    required this.size,
    required this.wrap,
    required this.compact,
  });
  final String language, code, mono;
  final double size;
  final bool wrap, compact, closed;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  bool expanded = false;
  bool? localWrap;
  bool copied = false;
  Timer? _copiedTimer;
  static final _grammars = LanguageRegistry(allLanguages);
  static final _parser = Highlighter(registry: _grammars);
  (String, String, Brightness)? _cacheKey;
  TextSpan? _colors;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  // Parse only closed fences and the visible slice. Cache at most one
  // highlighted preview per mounted block, never all intermediate deltas.
  TextSpan? _highlight(String source, String language, Brightness brightness) {
    if (!widget.closed || language.isEmpty || source.length > 12000)
      return null;
    final key = (source, language, brightness);
    if (key == _cacheKey) return _colors;
    _cacheKey = key;
    _colors = null;
    final tag = switch (language.toLowerCase()) {
      'python3' => 'python',
      'shellscript' => 'bash',
      _ => language,
    };
    final grammar = _grammars.lookup(tag);
    if (grammar == null) return null;
    try {
      final tokens = _parser.highlight(source, language: grammar);
      final styles = CodeStyles(
        brightness == Brightness.dark ? darkTheme : lightTheme,
      );
      final runs = exactSpans(tokens, styles);
      if (runs.length <= 1800) _colors = TextSpan(children: runs);
    } catch (_) {
      // A malformed block must still be selectable and copyable.
      return null;
    }
    return _colors;
  }

  static const languages = {
    'dart': 'Dart',
    'kt': 'Kotlin',
    'kotlin': 'Kotlin',
    'java': 'Java',
    'js': 'JavaScript',
    'javascript': 'JavaScript',
    'tsx': 'TSX',
    'jsx': 'JSX',
    'ts': 'TypeScript',
    'typescript': 'TypeScript',
    'py': 'Python',
    'python': 'Python',
    'go': 'Go',
    'rs': 'Rust',
    'rust': 'Rust',
    'c': 'C',
    'cpp': 'C++',
    'cs': 'C#',
    'sh': 'Shell',
    'shell': 'Shell',
    'bash': 'Bash',
    'zsh': 'Zsh',
    'powershell': 'PowerShell',
    'ps1': 'PowerShell',
    'json': 'JSON',
    'yaml': 'YAML',
    'yml': 'YAML',
    'toml': 'TOML',
    'md': 'Markdown',
    'markdown': 'Markdown',
    'sql': 'SQL',
    'diff': 'Diff',
    'css': 'CSS',
    'xml': 'XML',
    'html': 'HTML',
    'txt': '纯文本',
    'text': '纯文本',
    '': '代码',
  };

  @override
  void didUpdateWidget(_Code oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.language != widget.language ||
        !widget.code.startsWith(oldWidget.code)) {
      expanded = false;
      localWrap = null;
    }
    if (oldWidget.wrap != widget.wrap) localWrap = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final code = widget.code;
    final wrap = localWrap ?? widget.wrap;
    final language = widget.language.trim().split(RegExp(r'\s+')).first;
    final name = languages[language.toLowerCase()] ?? language;
    final lines = '\n'.allMatches(code).length + (code.endsWith('\n') ? 0 : 1);
    final long = lines > 14 || code.length > 650;
    String shown = code;
    if (long && !expanded) {
      int end = code.length.clamp(0, 480);
      int from = 0;
      for (int line = 1; line <= 10; line++) {
        final next = code.indexOf('\n', from);
        if (next < 0 || next >= end) break;
        if (line == 10) end = next;
        from = next + 1;
      }
      if (end > 0 && (code.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
      shown = code.substring(0, end);
    }
    final t = tokensOf(context);
    return Material(
      clipBehavior: Clip.antiAlias,
      color: t.codeBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: t.codeBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: t.codeHeaderBg,
            child: Padding(
              padding: const EdgeInsets.only(left: 11, right: 4, top: 1, bottom: 1),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: PillBadge(
                            label: name,
                            icon: Icons.code_rounded,
                            color: t.inkMuted,
                            background: t.surface,
                            borderColor: t.codeBorder,
                            mono: true,
                          ),
                        ),
                        if (lines > 1) ...[
                          const SizedBox(width: 6),
                          Text(
                            '$lines 行',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: t.inkMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: wrap ? '取消自动换行' : '自动换行',
                    visualDensity: VisualDensity.compact,
                    color: wrap ? colors.primary : colors.onSurfaceVariant,
                    icon: const Icon(Icons.wrap_text_rounded, size: 18),
                    onPressed: () => setState(() => localWrap = !wrap),
                  ),
                  IconButton(
                    tooltip: '复制代码',
                    color: copied ? t.statusOk : colors.onSurfaceVariant,
                    icon: Icon(
                      copied ? Icons.check_rounded : Icons.copy_rounded,
                      size: 17,
                    ),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      _copyText(context, code, '代码');
                      _copiedTimer?.cancel();
                      setState(() => copied = true);
                      _copiedTimer = Timer(
                        const Duration(milliseconds: 1400),
                        () {
                          if (mounted) setState(() => copied = false);
                        },
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: t.codeBorder),
          Padding(
            padding: EdgeInsets.all(widget.compact ? 10 : 14),
            child: _Lines(
              text: shown,
              highlighted: _highlight(shown, language, theme.brightness),
              mono: widget.mono,
              size: widget.size,
              color: colors.onSurface,
              wrap: wrap,
            ),
          ),
          if (long) ...[
            Divider(height: 1, color: t.codeBorder),
            TextButton.icon(
              onPressed: () => setState(() => expanded = !expanded),
              icon: Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
              ),
              label: Text(expanded ? '收起代码' : '展开完整代码'),
            ),
          ],
        ],
      ),
    );
  }
}

class _Lines extends StatelessWidget {
  const _Lines({
    required this.text,
    this.highlighted,
    required this.mono,
    required this.size,
    required this.color,
    required this.wrap,
  });
  final String text, mono;
  final TextSpan? highlighted;
  final double size;
  final Color color;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: color,
      fontFamily: mono,
      fontSize: size,
      height: 1.5,
    );
    final scaler = PocketTextScaler.code(context);
    final lines = highlighted == null
        ? Text(text, textScaler: scaler, softWrap: wrap, style: style)
        : Text.rich(
            highlighted!,
            textScaler: scaler,
            softWrap: wrap,
            style: style,
          );
    return wrap
        ? lines
        : SingleChildScrollView(scrollDirection: Axis.horizontal, child: lines);
  }
}
