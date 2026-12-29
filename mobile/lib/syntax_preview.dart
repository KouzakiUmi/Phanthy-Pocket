import 'package:flutter/material.dart';
import 'package:val_highlight/languages/all.dart' show allLanguages;
import 'package:val_highlight/themes/dark.dart' show darkTheme;
import 'package:val_highlight/themes/light.dart' show lightTheme;
import 'package:val_highlight_flutter/val_highlight_flutter.dart'
    show CodeStyles, Highlighter, LanguageRegistry, exactSpans;
import 'appearance.dart';
import 'theme_palettes.dart';
import 'ui_kit.dart';

/// Safe, bounded syntax highlighting for read-only file previews.
class SyntaxPreview extends StatefulWidget {
  const SyntaxPreview({
    super.key,
    required this.content,
    required this.path,
    required this.mono,
    required this.fontSize,
    this.patch = false,
  });

  final String content;
  final String path;
  final String mono;
  final double fontSize;
  final bool patch;

  static String? languageForPath(String path) {
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    if (dot < 0 || dot == lower.length - 1) return null;
    return switch (lower.substring(dot + 1)) {
      'dart' => 'dart',
      'js' || 'mjs' || 'cjs' || 'jsx' => 'javascript',
      'ts' || 'mts' || 'cts' || 'tsx' => 'typescript',
      'py' => 'python',
      'java' => 'java',
      'kt' || 'kts' => 'kotlin',
      'c' || 'h' => 'c',
      'cc' || 'cpp' || 'hpp' || 'cxx' => 'cpp',
      'rs' => 'rust',
      'go' => 'go',
      'sh' || 'bash' || 'zsh' => 'bash',
      'json' => 'json',
      'yaml' || 'yml' => 'yaml',
      'xml' || 'html' || 'htm' || 'svg' => 'xml',
      'css' => 'css',
      'md' || 'markdown' => 'markdown',
      'sql' => 'sql',
      'toml' => 'ini',
      'diff' || 'patch' => 'diff',
      _ => null,
    };
  }

  @override
  State<SyntaxPreview> createState() => _SyntaxPreviewState();
}

class _SyntaxPreviewState extends State<SyntaxPreview> {
  static final _registry = LanguageRegistry(allLanguages);
  static final _highlighter = Highlighter(registry: _registry);
  final _scroll = ScrollController();
  final _searchController = TextEditingController();
  final _searchFocus = FocusNode();
  bool _wrap = true;
  bool _searchOpen = false;
  String _query = '';
  int _matchIndex = 0;
  String? _matchSource;
  String? _matchQuery;
  List<int> _matches = const [];
  (String, String, Brightness)? _cacheKey;
  List<List<InlineSpan>>? _highlightedLines;

  @override
  void dispose() {
    _scroll.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _syncMatches(String source, List<String> lines) {
    final q = _query.trim().toLowerCase();
    if (identical(_matchSource, source) && _matchQuery == q) return;
    _matchSource = source;
    _matchQuery = q;
    if (q.isEmpty) {
      _matches = const [];
      _matchIndex = 0;
      return;
    }
    final found = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].toLowerCase().contains(q)) found.add(i);
    }
    _matches = found;
    if (_matchIndex >= _matches.length) _matchIndex = 0;
  }

  void _jumpToActiveMatch(int lineCount) {
    if (_matches.isEmpty || !_scroll.hasClients || lineCount <= 1) return;
    final line = _matches[_matchIndex];
    final ratio = line / (lineCount - 1);
    final target = (_scroll.position.maxScrollExtent * ratio).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.jumpTo(target);
  }

  void _toggleSearch() {
    setState(() {
      _searchOpen = !_searchOpen;
      if (!_searchOpen) {
        _query = '';
        _searchController.clear();
        _matches = const [];
        _matchIndex = 0;
        _matchQuery = null;
      }
    });
    if (_searchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocus.requestFocus();
      });
    }
  }

  void _stepMatch(int delta, int lineCount) {
    if (_matches.isEmpty) return;
    setState(() {
      _matchIndex = (_matchIndex + delta + _matches.length) % _matches.length;
    });
    _jumpToActiveMatch(lineCount);
  }

  static List<List<InlineSpan>> _splitLines(List<InlineSpan> spans) {
    final result = <List<InlineSpan>>[[]];
    void visit(InlineSpan span, TextStyle? inherited) {
      if (span is TextSpan) {
        final effective = inherited == null
            ? span.style
            : inherited.merge(span.style);
        final text = span.text;
        if (text != null && text.isNotEmpty) {
          final parts = text.split('\n');
          for (var i = 0; i < parts.length; i++) {
            if (parts[i].isNotEmpty) {
              result.last.add(TextSpan(text: parts[i], style: effective));
            }
            if (i + 1 < parts.length) {
              result.add([]);
            }
          }
        }
        final children = span.children;
        if (children != null) {
          for (final child in children) {
            visit(child, effective);
          }
        }
      } else {
        result.last.add(span);
      }
    }

    for (final span in spans) {
      visit(span, null);
    }
    return result;
  }

  List<List<InlineSpan>>? _buildHighlightLines(
    String source,
    Brightness brightness,
  ) {
    if (widget.patch || source.length > 40000) return null;
    final tag = SyntaxPreview.languageForPath(widget.path);
    if (tag == null) return null;
    final key = (source, tag, brightness);
    if (key == _cacheKey) return _highlightedLines;
    _cacheKey = key;
    _highlightedLines = null;
    final grammar = _registry.lookup(tag);
    if (grammar == null) return null;
    try {
      final tokens = _highlighter.highlight(source, language: grammar);
      final styles = CodeStyles(
        brightness == Brightness.dark ? darkTheme : lightTheme,
      );
      final spans = exactSpans(tokens, styles);
      if (spans.length <= 6000) {
        _highlightedLines = _splitLines(spans);
      }
    } catch (_) {
      return null;
    }
    return _highlightedLines;
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final cs = Theme.of(context).colorScheme;
    final value = widget.content;
    if (value.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.description_outlined, size: 34, color: t.primary),
            const SizedBox(height: 12),
            Text('没有可显示的文本。', style: TextStyle(color: t.inkMuted)),
          ],
        ),
      );
    }
    final clipped = value.length > 240000;
    final excerpt = clipped ? value.substring(0, 240000) : value;
    final lines = excerpt.split('\n');
    _syncMatches(excerpt, lines);
    final activeMatchLine = _matches.isEmpty ? -1 : _matches[_matchIndex];
    final matchSet = _matches.isEmpty ? const <int>{} : _matches.toSet();
    final rawHighlightLines = _buildHighlightLines(
      excerpt,
      Theme.of(context).brightness,
    );
    final highlightedLines =
        rawHighlightLines != null && rawHighlightLines.length == lines.length
        ? rawHighlightLines
        : null;
    final scaler = PocketTextScaler.code(context);
    final baseStyle = TextStyle(
      fontFamily: widget.mono,
      fontSize: widget.fontSize,
      color: t.ink,
      height: 1.54,
    );
    final lang = widget.patch
        ? 'Diff'
        : SyntaxPreview.languageForPath(widget.path) ?? 'Text';

    final body = SelectionArea(
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 36),
        itemCount: lines.length + (clipped ? 1 : 0),
        itemBuilder: (ctx, i) {
          if (i == lines.length) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Text('文本较长，仅预览前 24 万字符。顶部可复制全文。'),
            );
          }
          final line = lines[i];
          final add = widget.patch && line.startsWith('+');
          final remove = widget.patch && line.startsWith('-');
          final isActiveMatch = i == activeMatchLine;
          final isMatch = !isActiveMatch && matchSet.contains(i);
          final fg = add
              ? t.statusOk
              : remove
              ? t.statusErr
              : widget.patch && line.startsWith('@@')
              ? cs.tertiary
              : t.ink;
          final rowBg = isActiveMatch
              ? t.primarySoft
              : isMatch
              ? t.primarySoft.withValues(alpha: 0.45)
              : add || remove
              ? fg.withValues(alpha: .10)
              : t.codeBg;
          final style = baseStyle.copyWith(color: fg);
          final richLine = highlightedLines?[i];
          final content = richLine != null
              ? Text.rich(
                  TextSpan(
                    children: richLine.isEmpty
                        ? const [TextSpan(text: ' ')]
                        : richLine,
                  ),
                  softWrap: _wrap,
                  overflow: _wrap ? null : TextOverflow.visible,
                  style: style,
                  textScaler: scaler,
                )
              : Text(
                  line.isEmpty ? ' ' : line,
                  softWrap: _wrap,
                  overflow: _wrap ? null : TextOverflow.visible,
                  style: style,
                  textScaler: scaler,
                );
          return DecoratedBox(
            decoration: BoxDecoration(
              color: rowBg,
              border: isActiveMatch
                  ? Border(left: BorderSide(color: t.primary, width: 3))
                  : null,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(isActiveMatch ? 4 : 7, 0, 7, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!widget.patch)
                    SelectionContainer.disabled(
                      child: SizedBox(
                        width: 44,
                        child: Text(
                          (i + 1).toString(),
                          style: style.copyWith(
                            color: isActiveMatch ? t.primary : t.inkMuted,
                            fontSize: widget.fontSize * .82,
                            fontWeight: isActiveMatch ? FontWeight.w700 : null,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          textScaler: scaler,
                        ),
                      ),
                    ),
                  Expanded(
                    child: _wrap
                        ? content
                        : SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: content,
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ColoredBox(
          color: t.codeHeaderBg,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 6, 2),
            child: Row(
              children: [
                PillBadge(
                  label: lang.toUpperCase(),
                  color: t.primary,
                  background: t.surface,
                  borderColor: t.codeBorder,
                  mono: true,
                ),
                const SizedBox(width: 8),
                Text(
                  '${lines.length} 行',
                  style: TextStyle(
                    fontSize: 12,
                    color: t.inkMuted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (highlightedLines != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '已高亮',
                    style: TextStyle(fontSize: 11, color: t.inkMuted),
                  ),
                ],
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: '文件内搜索',
                  color: _searchOpen ? t.primary : t.inkMuted,
                  icon: const Icon(Icons.search_rounded, size: 19),
                  onPressed: _toggleSearch,
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: _wrap ? '取消自动换行' : '自动换行',
                  color: _wrap ? t.primary : t.inkMuted,
                  icon: const Icon(Icons.wrap_text_rounded, size: 19),
                  onPressed: () => setState(() => _wrap = !_wrap),
                ),
              ],
            ),
          ),
        ),
        if (_searchOpen) ...[
          Divider(height: 1, color: t.codeBorder),
          ColoredBox(
            color: t.surface,
            child: Padding(
              key: const ValueKey('preview-search'),
              padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      focusNode: _searchFocus,
                      style: const TextStyle(fontSize: 13.5),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: '在文件中查找…',
                        isDense: true,
                        filled: true,
                        fillColor: t.codeBg,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: t.codeBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: t.codeBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: t.primary, width: 1.2),
                        ),
                      ),
                      onChanged: (value) {
                        setState(() {
                          _query = value;
                          _matchIndex = 0;
                          _syncMatches(excerpt, lines);
                        });
                        _jumpToActiveMatch(lines.length);
                      },
                      onSubmitted: (_) => _stepMatch(1, lines.length),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (_query.trim().isNotEmpty)
                    Text(
                      _matches.isEmpty
                          ? '无匹配'
                          : '${_matchIndex + 1}/${_matches.length}',
                      style: TextStyle(
                        fontSize: 12,
                        color: _matches.isEmpty ? t.statusErr : t.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '上一处',
                    onPressed: _matches.isEmpty
                        ? null
                        : () => _stepMatch(-1, lines.length),
                    icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 20),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '下一处',
                    onPressed: _matches.isEmpty
                        ? null
                        : () => _stepMatch(1, lines.length),
                    icon: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 20,
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: '关闭查找',
                    onPressed: _toggleSearch,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
            ),
          ),
        ],
        Divider(height: 1, color: t.codeBorder),
        Expanded(child: ColoredBox(color: t.codeBg, child: body)),
      ],
    );
  }
}
