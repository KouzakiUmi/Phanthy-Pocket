part of 'message_tile.dart';

const _frontEnd = MethodChannel('pocket/frontend');

void _feedback(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 1)),
    );
}

Future<void> _copyText(BuildContext context, String text, String label) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    _feedback(context, '${label}已复制');
  } catch (_) {
    _feedback(context, '无法写入剪贴板');
  }
}

// GFM autolinking misses localhost, ports and Chinese punctuation adjacent
// to a URL. Match those outside code and Markdown link destinations. Keep
// the link a span, so it wraps and remains selectable with the paragraph.
final _webText = RegExp(r'https?://', caseSensitive: false);
final _bareLinks = [
  InlinePattern(
    pattern: RegExp(
      r'''(?=[Hh])(?<![a-zA-Z0-9+./@<\\-])(?<!\]\(\s*)(?<!\]:\s*)[Hh][Tt][Tt][Pp][Ss]?://[^\s<>\]`"'，。！？；：、（）【】《》“”‘’]+''',
    ),
    builder: (context, match, style) {
      final raw = match[0]!;
      var end = raw.length;
      var surplus = ')'.allMatches(raw).length - '('.allMatches(raw).length;
      while (end > 0) {
        final last = raw[end - 1];
        if (last == ')' && surplus > 0) {
          surplus--;
        } else if (!'.!?,;:*~'.contains(last)) {
          break;
        }
        end--;
      }
      final url = raw.substring(0, end);
      if (!_webTarget(url)) return TextSpan(text: raw, style: style);
      final color = Theme.of(context).colorScheme.primary;
      final link = TappableTextSpan(
        text: url,
        style: style.copyWith(
          color: color,
          decorationColor: color,
          decoration: TextDecoration.underline,
        ),
        onTap: () => _showDestination(context, url),
      );
      if (end == raw.length) return link;
      return TextSpan(
        style: style,
        children: [
          link,
          TextSpan(text: raw.substring(end)),
        ],
      );
    },
  ),
];

final _untrusted = RegExp(r'[\x00-\x1f\x7f\\\u202a-\u202e\u2066-\u2069]|••••');
bool _webTarget(String target) {
  if (_webText.matchAsPrefix(target) == null ||
      _untrusted.hasMatch(target) ||
      target.contains(RegExp(r'\s')))
    return false;
  final uri = Uri.tryParse(target);
  return uri != null &&
      uri.hasAuthority &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.authority.contains('@') &&
      uri.port > 0 &&
      uri.port <= 65535;
}

bool _fileTarget(String target) {
  if (target.isEmpty ||
      target.startsWith('#') ||
      target.startsWith('//') ||
      _untrusted.hasMatch(target))
    return false;
  final uri = Uri.tryParse(target);
  if (uri == null || uri.hasScheme || uri.hasAuthority || uri.path.isEmpty)
    return false;
  try {
    // Uri normalises embedded dot segments. Check each original segment
    // before passing a decoded filename to the workspace.
    for (final segment in target.split('/')) {
      final decoded = Uri.decodeComponent(segment);
      if (decoded == '..' ||
          decoded.contains('/') ||
          _untrusted.hasMatch(decoded))
        return false;
    }
    return true;
  } on FormatException {
    return false;
  } on ArgumentError {
    return false;
  }
}

// Inline code is usually a symbol or a command. Offer a local preview only
// for path-shaped tokens. The Engine still checks the workspace boundary.
final _inlinePath = RegExp(
  r'^/?(?:[\w.\-\u0080-\uffff]+/)+[\w.\-\u0080-\uffff]+\.[a-zA-Z0-9]{1,12}(?:#L\d+(?:-L?\d+)?|:\d+(?::\d+)?)?$',
);
bool _pathInCode(String value) =>
    value.length <= 1024 &&
    value.contains('/') &&
    _inlinePath.hasMatch(value) &&
    _fileTarget(value);

enum _DestinationAction { copy, open }

Future<void> _showDestination(
  BuildContext context,
  String target, {
  ValueChanged<String>? onFile,
}) async {
  if (!context.mounted) return;
  final web = _webTarget(target);
  final file = !web && _fileTarget(target);
  final shown = file ? Uri.decodeComponent(target) : target;
  final canOpen = web || (file && onFile != null);
  final chosen = await showModalBottomSheet<_DestinationAction>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .72,
        ),
        child: ListView(
          padding: EdgeInsets.zero,
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                web
                    ? '打开网页'
                    : file
                    ? '项目文件'
                    : '链接地址',
                style: Theme.of(sheet).textTheme.titleMedium,
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheet).height * .32,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SelectableText(shown, textDirection: TextDirection.ltr),
              ),
            ),
            const Divider(height: 22),
            if (canOpen)
              ListTile(
                leading: Icon(
                  web
                      ? Icons.open_in_browser_rounded
                      : Icons.description_outlined,
                ),
                title: Text(web ? '在浏览器中打开' : '查看项目文件'),
                onTap: () => Navigator.pop(sheet, _DestinationAction.open),
              ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: Text(file ? '复制路径' : '复制链接'),
              onTap: () => Navigator.pop(sheet, _DestinationAction.copy),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheet),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) return;
  if (chosen == _DestinationAction.copy) {
    await _copyText(context, shown, file ? '路径' : '链接');
  } else if (chosen == _DestinationAction.open && canOpen) {
    if (file) {
      onFile!(shown);
      return;
    }
    try {
      await _frontEnd.invokeMethod<void>('openLink', {'url': target});
    } catch (_) {
      _feedback(context, '无法打开此链接，请复制后在浏览器中查看。');
    }
  }
}

class _MessageSelection extends StatefulWidget {
  const _MessageSelection({required this.child, this.onDraft});
  final Widget child;
  final void Function(String text, bool quote)? onDraft;

  @override
  State<_MessageSelection> createState() => _MessageSelectionState();
}

class _MessageSelectionState extends State<_MessageSelection> {
  String selected = '';

  @override
  Widget build(BuildContext context) => SelectionArea(
    onSelectionChanged: (value) => selected = value?.plainText ?? '',
    contextMenuBuilder: (context, region) =>
        AdaptiveTextSelectionToolbar.buttonItems(
          anchors: region.contextMenuAnchors,
          buttonItems: [
            ...region.contextMenuButtonItems.where(
              (item) => item.type == ContextMenuButtonType.copy,
            ),
            if (widget.onDraft != null && selected.trim().isNotEmpty)
              ContextMenuButtonItem(
                label: '引用',
                onPressed: () {
                  final text = selected;
                  region.clearSelection();
                  widget.onDraft?.call(text, true);
                },
              ),
            if (widget.onDraft != null && selected.trim().isNotEmpty)
              ContextMenuButtonItem(
                label: '填入输入框',
                onPressed: () {
                  final text = selected;
                  region.clearSelection();
                  widget.onDraft?.call(text, false);
                },
              ),
            ...region.contextMenuButtonItems.where(
              (item) => item.type != ContextMenuButtonType.copy,
            ),
          ],
        ),
    child: widget.child,
  );
}

// Keep gpt_markdown's rich table renderer. Its custom TableBuilder receives
// flattened strings, losing nested file links and inline code styling. Read
// the same parsed syntax tree separately for table-only copy operations.
final _separatorRow = RegExp(r'-:?[ \t]*\|');
bool _hasTable(String text) =>
    text.contains('|') && _separatorRow.hasMatch(text);

Iterable<md.MdTable> _tables(List<md.MdNode> nodes) sync* {
  for (final node in nodes) {
    switch (node) {
      case md.MdTable():
        yield node;
      case md.MdBlockQuote(:final children):
        yield* _tables(children);
      case md.MdOrderedList(:final items) || md.MdUnorderedList(:final items):
        for (final item in items) {
          yield* _tables(item.children);
        }
      default:
        break;
    }
  }
}

String _cellText(List<md.MdNode> nodes) => nodes
    .map(
      (node) => switch (node) {
        md.MdText(:final text) || md.MdInlineCode(:final text) => text,
        md.MdImage(:final alt) => alt,
        md.MdInlineLatex(:final tex) => tex,
        md.MdLink(:final children) ||
        md.MdBold(:final children) ||
        md.MdItalic(:final children) ||
        md.MdStrike(:final children) ||
        md.MdUnderline(:final children) ||
        md.MdHighlight(:final children) ||
        md.MdSuperscript(:final children) ||
        md.MdSubscript(:final children) => _cellText(children),
        md.MdSourceTag(:final id) => id.toString(),
        md.MdFootnoteReference(:final number) => number.toString(),
        md.MdLineBreak() => ' ',
        _ => '',
      },
    )
    .join();

String _tabSeparated(md.MdTable table) {
  final columns = table.header.cells.length;
  return [table.header, ...table.rows]
      .map(
        (row) => List.generate(
          columns,
          (i) => i >= row.cells.length
              ? ''
              : _cellText(
                  row.cells[i].content,
                ).replaceAll(RegExp(r'[\t\r\n]+'), ' '),
        ).join('\t'),
      )
      .join('\n');
}

typedef _TableSection = (String, List<md.MdTable>);

List<_TableSection> _sections(String source) {
  // Use the renderer's own blank-line rules so fenced examples stay intact.
  // Reference/footnote definitions have document scope. Keep them together.
  final segments = source.contains(']:')
      ? [source]
      : md.splitStreamSegments(source, html: md.MarkdownHtml.none);
  final result = <_TableSection>[];
  final pending = <String>[];
  for (final segment in segments) {
    pending.add(segment);
    if (!_hasTable(segment)) continue;
    final tables = _tables(
      md.Plusparse.parse(segment, html: md.MarkdownHtml.none).children,
    ).toList();
    if (tables.isEmpty) continue;
    result.add((pending.join('\n\n'), tables));
    pending.clear();
  }
  if (pending.isNotEmpty) result.add((pending.join('\n\n'), const []));
  return result;
}

class _TableBody extends StatefulWidget {
  const _TableBody({
    required this.source,
    required this.render,
    required this.compact,
  });
  final String source;
  final Widget Function(String) render;
  final bool compact;
  @override
  State<_TableBody> createState() => _TableBodyState();
}

class _TableBodyState extends State<_TableBody> {
  List<_TableSection>? parsed;
  @override
  void didUpdateWidget(_TableBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) parsed = null;
  }

  @override
  Widget build(BuildContext context) {
    final sections = parsed ??= _sections(widget.source);
    final total = sections.fold<int>(0, (sum, item) => sum + item.$2.length);
    if (total == 0) return widget.render(widget.source);
    var index = 0;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (source, tables) in sections) ...[
          widget.render(source),
          for (final table in tables)
            SelectionContainer.disabled(
              child: Row(
                children: [
                  Icon(
                    Icons.swap_horiz_rounded,
                    size: 18,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${table.header.cells.length} 列 · ${table.rows.length} 行数据',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.content_copy_rounded, size: 16),
                    label: Text(total == 1 ? '复制表格' : '复制表格 ${++index}'),
                    onPressed: () =>
                        _copyText(context, _tabSeparated(table), '表格'),
                  ),
                ],
              ),
            ),
          if (tables.isNotEmpty && sections.length > 1)
            SizedBox(height: widget.compact ? 4 : 8),
        ],
      ],
    );
  }
}

enum _MessageAction { select, quote, draft, fork }

class _MessageActions extends StatelessWidget {
  const _MessageActions({
    required this.parts,
    required this.user,
    required this.onDraft,
    required this.onFork,
  });
  final List<String> parts;
  final bool user;
  final void Function(String text, bool quote)? onDraft;
  final VoidCallback? onFork;
  String get text => parts.join('\n\n');

  Future<void> _select(BuildContext context) async {
    final content = text;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SizedBox(
          height: MediaQuery.sizeOf(sheet).height * .68,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '选择文本',
                        style: Theme.of(sheet).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: '复制全部',
                      icon: const Icon(Icons.copy_all_rounded),
                      onPressed: () {
                        Navigator.pop(sheet);
                        _copyText(context, content, '消息');
                      },
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                  child: SelectableText(
                    content,
                    style: Theme.of(sheet).textTheme.bodyLarge,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    const size = 17.0;
    final style = IconButton.styleFrom(
      minimumSize: const Size.square(44),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: '复制消息',
          style: style,
          color: color,
          iconSize: size,
          icon: const Icon(Icons.copy_rounded),
          onPressed: () => _copyText(context, text, '消息'),
        ),
        if (onDraft != null)
          IconButton(
            tooltip: '引用',
            style: style,
            color: color,
            iconSize: size + 2,
            icon: const Icon(Icons.format_quote_rounded),
            onPressed: () => onDraft!(text, true),
          ),
        PopupMenuButton<_MessageAction>(
          tooltip: '消息操作',
          style: style,
          padding: EdgeInsets.zero,
          icon: Icon(Icons.more_horiz_rounded, color: color, size: 20),
          onSelected: (action) {
            switch (action) {
              case _MessageAction.select:
                _select(context);
              case _MessageAction.quote:
                onDraft?.call(text, true);
              case _MessageAction.draft:
                onDraft?.call(text, false);
              case _MessageAction.fork:
                onFork?.call();
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: _MessageAction.select,
              child: Text('选择文本'),
            ),
            if (onDraft != null) ...[
              const PopupMenuItem(
                value: _MessageAction.quote,
                child: Text('引用'),
              ),
              const PopupMenuItem(
                value: _MessageAction.draft,
                child: Text('填入输入框'),
              ),
            ],
            if (user && onFork != null)
              const PopupMenuItem(
                value: _MessageAction.fork,
                child: Text('从这里分支'),
              ),
          ],
        ),
      ],
    );
  }
}
