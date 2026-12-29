part of 'main.dart';

/// Long-form editing never submits a message, including on IME actions.
class _DraftEditor extends StatefulWidget {
  const _DraftEditor(this.controller, this.project);
  final TextEditingController controller;
  final String project;
  @override
  State<_DraftEditor> createState() => _DraftEditorState();
}

class _DraftEditorState extends State<_DraftEditor> {
  late final edit = TextEditingController.fromValue(
    widget.controller.value.copyWith(composing: TextRange.empty),
  );
  void update() {
    widget.controller.value = edit.value.copyWith(composing: TextRange.empty);
  }

  @override
  void initState() {
    super.initState();
    edit.addListener(update);
  }

  @override
  void dispose() {
    edit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final cs = colors(c);
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 48,
        titleSpacing: 4,
        title: const Text('编辑草稿'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('完成'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_open_rounded,
                      color: cs.primary,
                      size: 18,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        leaf(widget.project),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                    Text(
                      '回车换行',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: TextField(
                  autofocus: true,
                  controller: edit,
                  minLines: null,
                  maxLines: null,
                  expands: true,
                  keyboardType: TextInputType.multiline,
                  textInputAction: TextInputAction.newline,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(height: 1.6, fontSize: 16),
                  decoration: const InputDecoration(
                    hintText: '输入内容，完成后回到对话',
                    contentPadding: EdgeInsets.all(16),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(5, 9, 5, 0),
                child: Row(
                  children: [
                    Icon(Icons.edit_note_rounded, size: 19, color: cs.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '保留在输入框中',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: edit,
                      builder: (_, v, _) => Text(
                        v.text.characters.length.toString() + ' 字',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _expandDraft(VoidCallback? action) => IconButton(
  icon: const Icon(Icons.open_in_full_rounded, size: 17),
  tooltip: '展开输入框',
  onPressed: action,
);

class _StartMessage extends StatelessWidget {
  const _StartMessage({
    required this.dir,
    required this.controller,
    required this.insert,
  });
  final String dir;
  final TextEditingController controller;
  final ValueChanged<String> insert;
  @override
  Widget build(BuildContext c) {
    final t = tokensOf(c);
    final compact =
        MediaQuery.sizeOf(c).height - MediaQuery.viewInsetsOf(c).bottom < 500;
    Widget suggestion(IconData icon, String label, String value) => ActionChip(
      avatar: Icon(icon, size: 17, color: t.primary),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w500)),
      side: BorderSide(color: t.hairline),
      backgroundColor: t.surface,
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      onPressed: () => insert(value),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ...[
          Container(
            width: 62,
            height: 62,
            decoration: BoxDecoration(
              color: t.panel,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: t.hairline),
            ),
            child: Center(child: Image.asset('brand.png', width: 38)),
          ),
          const SizedBox(height: 16),
        ],
        Text(
          '开始新对话',
          style: Theme.of(
            c,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 8),
        PillBadge(
          label: dir,
          icon: Icons.folder_open_rounded,
          color: t.inkMuted,
          background: t.surface,
          borderColor: t.hairline,
          mono: true,
        ),
        if (!compact)
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, draft, _) => draft.text.isNotEmpty
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 22),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        suggestion(
                          Icons.account_tree_outlined,
                          '梳理项目',
                          '梳理当前项目的目录结构、启动入口和主要依赖。',
                        ),
                        suggestion(
                          Icons.difference_outlined,
                          '检查改动',
                          '检查当前项目未提交的改动，按优先级列出风险和对应的文件位置。',
                        ),
                        suggestion(
                          Icons.fact_check_outlined,
                          '查找测试',
                          '找出项目现有的测试和运行方式，说明哪些关键路径还没覆盖。',
                        ),
                      ],
                    ),
                  ),
          ),
      ],
    );
  }
}
