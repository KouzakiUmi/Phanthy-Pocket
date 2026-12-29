part of 'main.dart';

/// Commands are discovered from the active program, or explicitly mapped to
/// a local action. A suggestion never invokes an inference or a tool.
class _SlashEntry {
  const _SlashEntry(
    this.name,
    this.detail, {
    this.source = '应用',
    this.hint = '',
  });
  final String name, detail, source, hint;
  bool get local => source == '应用';
  String get token => '/' + name;
  String get caption =>
      detail.isEmpty ? (hint.isEmpty ? source : hint) : detail;
  IconData get icon => switch (name) {
    'model' || 'models' => Icons.auto_awesome_outlined,
    'help' || 'commands' => Icons.help_outline_rounded,
    'settings' => Icons.settings_outlined,
    'effort' => Icons.psychology_outlined,
    'status' || 'usage' || 'cost' || 'context' => Icons.query_stats,
    'output' || 'terminal' => Icons.terminal_rounded,
    'resume' => Icons.history_rounded,
    'compact' => Icons.compress_rounded,
    'new' || 'clear' => Icons.add_comment_outlined,
    'review' || 'diff' || 'changes' => Icons.difference_outlined,
    'mcp' || 'plugins' => Icons.extension_outlined,
    'skills' => Icons.bolt_rounded,
    'exit' => Icons.exit_to_app_rounded,
    _ => local ? Icons.shortcut_rounded : Icons.data_object_rounded,
  };
}

typedef _TypedSlash = ({String token, String args});
_TypedSlash? _parseSlash(String value) {
  final input = value.trimLeft();
  if (input.isEmpty || !(input.startsWith('/') || input.startsWith('／')))
    return null;
  final index = input.indexOf(RegExp(r'\s'));
  return (
    token: input.substring(1, index < 0 ? null : index),
    args: index < 0 ? '' : input.substring(index),
  );
}

List<_SlashEntry> _filterCommands(List<_SlashEntry> commands, String query) {
  final q = query.trim().replaceFirst(RegExp(r'^[/／]'), '').toLowerCase();
  if (q.isEmpty) return commands;
  final first = <_SlashEntry>[],
      prefix = <_SlashEntry>[],
      rest = <_SlashEntry>[];
  for (final command in commands) {
    final name = command.name.toLowerCase();
    if (name == q) {
      first.add(command);
    } else if (name.startsWith(q)) {
      prefix.add(command);
    } else if ([
      name,
      command.detail,
      command.source,
      command.hint,
    ].any((s) => s.toLowerCase().contains(q))) {
      rest.add(command);
    }
  }
  return [...first, ...prefix, ...rest];
}

/// Keep text to the right, including an unsent draft when inserting a command
/// via the toolbar. The user still needs to press send.
void _insertSlash(
  TextEditingController text,
  FocusNode focus,
  _SlashEntry item,
) {
  final value = text.text, typed = _parseSlash(value);
  final suffix = typed == null ? value : typed.args.trimLeft();
  final prefix = item.token + ' ';
  text.value = TextEditingValue(
    text: prefix + suffix,
    selection: TextSelection.collapsed(offset: prefix.length + suffix.length),
  );
  focus.requestFocus();
}

class _SlashList extends StatelessWidget {
  const _SlashList(
    this.entries,
    this.onPick, {
    this.dense = false,
    this.reset = '',
  });
  final List<_SlashEntry> entries;
  final void Function(_SlashEntry) onPick;
  final bool dense;
  final String reset;
  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    final t = tokensOf(c);
    if (entries.isEmpty)
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Text(
            '当前会话没有匹配的命令',
            style: TextStyle(color: t.inkMuted),
          ),
        ),
      );
    return ListView.separated(
      key: ValueKey('slash-options-' + reset),
      primary: false,
      shrinkWrap: dense,
      padding: EdgeInsets.symmetric(vertical: dense ? 4 : 8),
      itemCount: entries.length,
      separatorBuilder: (_, _) => Divider(indent: 54, height: 1, color: t.hairline),
      itemBuilder: (ctx, i) {
        final e = entries[i];
        return InkWell(
          key: ValueKey('slash-' + e.name),
          onTap: () {
            HapticFeedback.selectionClick();
            onPick(e);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                13,
                dense ? 6 : 11,
                12,
                dense ? 6 : 11,
              ),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: t.primarySoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(e.icon, size: 17, color: cs.primary),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          e.token,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Maple',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          e.caption +
                              (dense || e.detail.isEmpty || e.hint.isEmpty
                                  ? ''
                                  : '  ' + e.hint),
                          maxLines: dense ? 1 : 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: t.inkMuted,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (e.local)
                    Icon(
                      Icons.chevron_right_rounded,
                      color: t.inkMuted,
                      size: 19,
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: dense ? 74 : 96),
                      child: PillBadge(
                        label: e.source,
                        color: t.onPrimarySoft,
                        background: t.primarySoft,
                        borderColor: t.primary.withValues(alpha: 0.25),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Inside the available message area, so the Android keyboard never pushes
/// the input or the stop control off screen.
class _SlashOverlay extends StatelessWidget {
  const _SlashOverlay({
    required this.text,
    required this.focus,
    required this.commands,
    required this.onPick,
    required this.child,
    this.enabled = true,
    this.loading = false,
  });
  final TextEditingController text;
  final FocusNode focus;
  final List<_SlashEntry> commands;
  final void Function(_SlashEntry) onPick;
  final bool enabled, loading;
  final Widget child;
  @override
  Widget build(BuildContext c) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (enabled)
        ListenableBuilder(
          listenable: Listenable.merge([text, focus]),
          builder: (context, _) {
            final parsed = _parseSlash(text.text);
            if (!focus.hasFocus ||
                parsed == null ||
                parsed.args.isNotEmpty ||
                parsed.token.contains('/'))
              return const SizedBox.shrink();
            final entries = _filterCommands(commands, parsed.token);
            final t = tokensOf(c);
            return Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 2),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 296),
                  child: Material(
                    key: const ValueKey('slash-palette'),
                    color: t.surface,
                    elevation: 4,
                    shadowColor: Colors.black26,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                      side: BorderSide(color: t.hairline),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (loading)
                          const LinearProgressIndicator(minHeight: 2),
                        ColoredBox(
                          color: t.codeHeaderBg,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(13, 6, 12, 6),
                            child: Row(
                              children: [
                                Text(
                                  '命令',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: t.inkMuted,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                PillBadge(
                                  label: entries.length.toString(),
                                  color: t.primary,
                                  background: t.surface,
                                  borderColor: t.hairline,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Divider(height: 1, color: t.hairline),
                        Flexible(
                          child: _SlashList(
                            entries,
                            onPick,
                            dense: true,
                            reset: parsed.token,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
    ],
  );
}

Future<_SlashEntry?> _showCommands(
  BuildContext context,
  List<_SlashEntry> entries, {
  String title = '命令',
  String query = '',
}) => showModalBottomSheet<_SlashEntry>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  clipBehavior: Clip.antiAlias,
  builder: (_) => _CommandPicker(entries, title, query),
);

class _CommandPicker extends StatefulWidget {
  const _CommandPicker(this.entries, this.title, this.query);
  final List<_SlashEntry> entries;
  final String title, query;
  @override
  State<_CommandPicker> createState() => _CommandPickerState();
}

class _CommandPickerState extends State<_CommandPicker> {
  late final query = TextEditingController(text: widget.query);
  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final media = MediaQuery.of(c), cs = colors(c);
    final matches = _filterCommands(widget.entries, query.text);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, space) {
            final height = space.maxHeight.clamp(0.0, media.size.height * .81);
            return SizedBox(
              height: height,
              child: Column(
                children: [
                  if (height > 205)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 10, 6, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              widget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(c).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.pop(c),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ),
                  if (height > 100)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                      child: TextField(
                        controller: query,
                        key: const ValueKey('slash-search'),
                        textInputAction: TextInputAction.search,
                        autocorrect: false,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          fillColor: cs.surfaceContainerLow,
                          isDense: true,
                          hintText: '搜索命令或说明',
                          suffixIcon: query.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear_rounded),
                                  onPressed: () => setState(query.clear),
                                ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  const Divider(),
                  Expanded(
                    child: _SlashList(
                      matches,
                      (entry) => Navigator.pop(c, entry),
                      reset: query.text,
                    ),
                  ),
                  if (height > 285)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                      child: Text(
                        '带箭头的项目直接打开。任务命令先填草稿，终端专用命令会先询问是否切换。',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

const _localCommands = [
  _SlashEntry('model', '选择模型'),
  _SlashEntry('help', '查看可用命令'),
  _SlashEntry('status', '查看会话状态'),
  _SlashEntry('settings', '打开设置'),
];
const _aliases = {
  '?': 'help',
  'commands': 'help',
  'models': 'model',
  'quit': 'exit',
};
String _resolveSlash(String token, List<_SlashEntry> entries) {
  if (entries.any((e) => e.name == token)) return token;
  final lower = token.toLowerCase();
  return _aliases[lower] ?? lower;
}

Future<bool> _explicitPath(
  BuildContext context,
  String token, {
  void Function(String)? showHint,
}) async {
  if (token.startsWith('/') || token.contains('/') || token.contains('.')) {
    return confirm(
      context,
      '作为普通消息发送？',
      '开头看起来像文件路径或代码。这会将整段文字交给当前模型。',
      '发送原文',
    );
  }
  const msg = '未找到该命令，草稿已保留。输入 / 查看当前可用命令。';
  if (showHint != null) {
    showHint(msg);
  } else {
    note(context, msg);
  }
  return false;
}
