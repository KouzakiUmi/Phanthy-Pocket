part of 'main.dart';

const _orderNames = <ModelOrder, String>{
  ModelOrder.family: '按系列',
  ModelOrder.name: '名称 A–Z',
  ModelOrder.context: '上下文从大到小',
  ModelOrder.source: '原始顺序',
};
String _modelKey(Data m) => m['providerID'] + '/' + m['modelID'];

Future<String?> chooseModel(
  BuildContext context,
  Prefs prefs,
  List<Data> models,
  Data? current, {
  String autoLabel = '自动选择',
  String autoHint = '由 Codeo 选择模型',
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  clipBehavior: Clip.antiAlias,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
  ),
  builder: (ctx) => _ModelPicker(
    prefs,
    models,
    current == null ? '' : _modelKey(current),
    autoLabel,
    autoHint,
  ),
);

class _ModelPicker extends StatefulWidget {
  const _ModelPicker(
    this.p,
    this.models,
    this.current,
    this.autoLabel,
    this.autoHint,
  );
  final Prefs p;
  final List<Data> models;
  final String current, autoLabel, autoHint;
  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  late ModelOrder order = ModelOrder.values.firstWhere(
    (o) => widget.p.data['modelOrder'] == o.name,
    orElse: () => ModelOrder.family,
  );
  final query = TextEditingController();
  final scroll = ScrollController();
  bool searching = false;
  String? selectedFamily;
  late final Set<String> repeatedIds = () {
    final seen = <String>{};
    return {
      for (final row in widget.models)
        if (!seen.add(row['modelID'])) row['modelID'] as String,
    };
  }();

  @override
  void dispose() {
    scroll.dispose();
    query.dispose();
    super.dispose();
  }

  void redraw(VoidCallback change) {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(change);
  }

  void search() {
    redraw(() {
      searching = !searching;
      query.clear();
      if (searching) selectedFamily = null;
    });
  }

  Future<void> sort(ModelOrder choice) async {
    if (order == choice) return;
    redraw(() {
      order = choice;
      if (order != ModelOrder.family) selectedFamily = null;
    });
    try {
      await widget.p.change('modelOrder', choice.name);
    } catch (_) {
      if (mounted) note(context, '本次排序已生效，未能保存为偏好。');
    }
  }

  Widget header(BuildContext c, bool narrow) {
    final cs = colors(c);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 6, 2),
      child: Row(
        children: [
          Expanded(
            child: searching
                ? TextField(
                    autofocus: true,
                    controller: query,
                    key: const ValueKey('model-search'),
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => redraw(() {}),
                    decoration: const InputDecoration(
                      hintText: '搜索名称或 ID',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 12,
                      ),
                    ),
                  )
                : Text(
                    '选择模型',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(c).textTheme.titleLarge?.copyWith(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
          IconButton(
            onPressed: search,
            tooltip: searching ? '退出搜索' : '搜索模型',
            icon: Icon(searching ? Icons.close_rounded : Icons.search_rounded),
          ),
          PopupMenuButton<ModelOrder>(
            key: const ValueKey('model-sort'),
            tooltip: '模型排序',
            position: PopupMenuPosition.under,
            onSelected: sort,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            itemBuilder: (_) => [
              for (final m in ModelOrder.values)
                CheckedPopupMenuItem<ModelOrder>(
                  value: m,
                  checked: order == m,
                  child: Text(_orderNames[m]!),
                ),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.sort_rounded, color: cs.primary, size: 22),
                  if (!searching && !narrow) ...[
                    const SizedBox(width: 5),
                    Text(
                      order == ModelOrder.context
                          ? '按上下文'
                          : _orderNames[order]!,
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _capacity(int n) {
    if (n < 1000) return n.toString();
    // Keep decimal catalog sizes (128000) distinct from binary sizes (131072).
    if (n % 1000 == 0) return (n ~/ 1000).toString() + 'K';
    if (n % 1024 == 0) return (n ~/ 1024).toString() + 'K';
    return n.toString();
  }

  Widget option(BuildContext c, Data? row, {bool compact = false}) {
    final cs = colors(c), auto = row == null;
    final key = auto ? '' : _modelKey(row);
    final selected = key == widget.current;
    final String label = auto ? widget.autoLabel : modelLabel(row);
    final String id = auto ? '' : row['modelID'];
    final int? capacity = row?['context'];
    final extra = auto
        ? widget.autoHint
        : [
            if (repeatedIds.contains(id))
              (row['providerID'] as String).replaceFirst(
                'phanthy_launcher_',
                '',
              ),
            if (row['providerID'] != 'phanthy_launcher' &&
                row['name'] is String &&
                (row['name'] as String).isNotEmpty &&
                row['name'] != label)
              '网页 · ' + displaySafe(row['name']),
          ].join(' · ');
    final ink = selected ? cs.onPrimaryContainer : cs.onSurface;
    final r = BorderRadius.circular(15);
    final iconColor = selected ? cs.primary : cs.outlineVariant;
    return Semantics(
      key: ValueKey('choice-' + key),
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? cs.primaryContainer
            : auto
            ? cs.surfaceContainerLow
            : cs.surface,
        borderRadius: r,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.pop(c, key),
          borderRadius: r,
          onLongPress: auto
              ? null
              : () => showDialog<void>(
                  context: c,
                  builder: (ctx) => AlertDialog(
                    title: Text(label),
                    content: SelectableText(
                      '模型 ID\n' + id,
                      style: TextStyle(fontFamily: widget.p.mono),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
          child: Container(
            constraints: BoxConstraints(minHeight: compact ? 48 : 55),
            padding: EdgeInsets.fromLTRB(
              13,
              compact ? 6 : 10,
              13,
              compact ? 6 : 10,
            ),
            child: Row(
              children: [
                if (auto) ...[
                  Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 21),
                  const SizedBox(width: 11),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: ink,
                          fontWeight: auto || selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      if (extra.isNotEmpty && !compact) ...[
                        const SizedBox(height: 2),
                        Text(
                          extra,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: selected ? ink : cs.onSurfaceVariant,
                            fontFamily: auto ? null : widget.p.mono,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (capacity != null && capacity > 0) ...[
                  const SizedBox(width: 6),
                  if ((row?['variants'] as List?)?.isNotEmpty == true) ...[
                    Tooltip(
                      message: '支持思考深度调节',
                      child: Icon(
                        Icons.psychology_outlined,
                        size: 15,
                        color: selected ? ink : cs.primary,
                      ),
                    ),
                    const SizedBox(width: 5),
                  ],
                  Tooltip(
                    message: '上下文 $capacity tokens',
                    child: PillBadge(
                      label: _capacity(capacity),
                      color: selected ? ink : cs.onSurfaceVariant,
                      background: selected
                          ? cs.surface.withValues(alpha: 0.7)
                          : tokensOf(c).surfaceElevated,
                      borderColor: tokensOf(c).hairline,
                      mono: true,
                    ),
                  ),
                ],
                const SizedBox(width: 10),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: iconColor,
                  size: 21,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final cs = colors(c), media = MediaQuery.of(c);
    final ordered = orderModels(widget.models, order);
    final families = <String>{
      for (final m in ordered) modelFamily(m),
    }.toList();
    final filter = query.text.trim().toLowerCase();
    final activeFamily =
        order == ModelOrder.family &&
            !searching &&
            families.contains(selectedFamily)
        ? selectedFamily
        : null;
    final models = ordered
        .where(
          (m) =>
              (activeFamily == null || modelFamily(m) == activeFamily) &&
              (filter.isEmpty ||
                  [
                    modelLabel(m),
                    m['name'],
                    m['modelID'],
                    modelFamily(m),
                  ].any((v) => v.toString().toLowerCase().contains(filter))),
        )
        .toList();
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (ctx, space) {
            final h = space.maxHeight.clamp(0.0, media.size.height * .82);
            final compact = h < 335 || media.textScaler.scale(15) > 22;
            final tiny = h < 225;
            return SizedBox(
              height: h,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Keep the heading and automatic choice outside the scrolling
                  // Material. An ink feature in a list row must never paint over them.
                  ColoredBox(
                    key: const ValueKey('model-fixed'),
                    color: cs.surface,
                    child: Column(
                      children: [
                        if (!compact)
                          Container(
                            width: 38,
                            height: 4,
                            margin: const EdgeInsets.only(top: 11, bottom: 5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(4),
                              color: cs.outlineVariant,
                            ),
                          ),
                        header(
                          c,
                          space.maxWidth < 355 ||
                              media.textScaler.scale(15) > 18,
                        ),
                        if (!tiny)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(13, 2, 13, 10),
                            child: option(c, null, compact: compact),
                          ),
                        if (order == ModelOrder.family &&
                            !searching &&
                            !compact &&
                            !tiny &&
                            families.length > 2)
                          SizedBox(
                            height: 40,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.fromLTRB(13, 0, 13, 8),
                              children: [
                                for (final f in [null, ...families])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      key: ValueKey('family-${f ?? "all"}'),
                                      selected: selectedFamily == f,
                                      showCheckmark: false,
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        f ?? '全部',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                      onSelected: (_) =>
                                          redraw(() => selectedFamily = f),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        const Divider(height: 1),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ClipRect(
                      child: Material(
                        color: cs.surface,
                        child: ListView.builder(
                          key: const ValueKey('model-scroll'),
                          clipBehavior: Clip.hardEdge,
                          controller: scroll,
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          itemCount:
                              (models.isEmpty ? 1 : models.length) +
                              (tiny ? 1 : 0),
                          itemBuilder: (ctx, i) {
                            if (tiny && i == 0)
                              return option(c, null, compact: true);
                            final n = tiny ? i - 1 : i;
                            if (models.isEmpty)
                              return Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 30,
                                ),
                                child: Center(
                                  child: Text(
                                    '没有匹配的模型',
                                    style: TextStyle(
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              );
                            final row = models[n], family = modelFamily(row);
                            final group =
                                order == ModelOrder.family &&
                                (n == 0 ||
                                    modelFamily(models[n - 1]) != family);
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (group)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      12,
                                      12,
                                      4,
                                    ),
                                    child: Row(
                                      children: [
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxWidth: space.maxWidth * .6,
                                          ),
                                          child: Text(
                                            family,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: cs.primary,
                                              fontWeight: FontWeight.w700,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        const Expanded(child: Divider()),
                                      ],
                                    ),
                                  ),
                                option(c, row),
                              ],
                            );
                          },
                        ),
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
