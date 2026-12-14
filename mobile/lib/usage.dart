part of 'main.dart';

// Codeo reports usage per assistant step. Keep only the counters: a message
// can also contain model settings, command output and account-specific data.
typedef _UsageStep = ({
  String? model,
  String? provider,
  Map<String, int> counts,
});

String _usageNumber(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => match[1]! + ',',
);

List<_UsageStep> _loadedUsage(List<Data> rows) {
  final steps = <_UsageStep>[];
  final seen = <String>{};
  for (final row in rows.reversed) {
    final info = row['info'];
    if (info is! Data || info['role'] != 'assistant') continue;
    final tokens = info['tokens'];
    if (tokens is! Data) continue;
    final cache = tokens['cache'];
    final counts = <String, int>{};
    void add(String label, Object? value) {
      if (value is int && value >= 0) counts[label] = value;
    }

    add('输入', tokens['input']);
    add('输出', tokens['output']);
    add('推理', tokens['reasoning']);
    if (cache is Data) {
      add('缓存读取', cache['read']);
      add('缓存写入', cache['write']);
    }
    // Never infer a total by adding potentially overlapping categories.
    add('官方总计', tokens['total']);
    final id = info['id'];
    if (counts.isEmpty || (id is String && id.isNotEmpty && !seen.add(id)))
      continue;
    final mid = info['modelID'], pid = info['providerID'];
    steps.add((
      model: mid is String && mid.isNotEmpty ? mid : null,
      provider: pid is String && pid.isNotEmpty ? pid : null,
      counts: counts,
    ));
  }
  return steps;
}

String _usagePreview(List<_UsageStep> steps) {
  if (steps.isEmpty) return '尚无用量记录';
  final last = steps.first.counts;
  final fields = [
    for (final label in ['输入', '输出'])
      if (last.containsKey(label)) label + ' ' + _usageNumber(last[label]!),
  ];
  return fields.isEmpty
      ? '已加载 ' + steps.length.toString() + ' 步'
      : '最近一步' + fields.join(' · ');
}

String _stepModel(_UsageStep step) =>
    step.model == null ? '未返回模型名称' : modelLabel({'modelID': step.model});

class _UsagePage extends StatefulWidget {
  const _UsagePage({
    required this.steps,
    required this.selected,
    required this.engine,
    required this.dir,
  });
  final List<_UsageStep> steps;
  final Data? selected;
  final Engine engine;
  final String dir;
  @override
  State<_UsagePage> createState() => _UsagePageState();
}

class _UsagePageState extends State<_UsagePage> {
  late final Future<int?> limit = _readLimit();

  Future<int?> _readLimit() async {
    final last = widget.steps.first;
    if (last.model == null) return null;
    bool same(Data m) =>
        m['modelID'] == last.model &&
        (last.provider == null || last.provider == m['providerID']);
    int? contextLimit(Data? m) {
      final n = m?['context'];
      return n is int && n > 0 ? n : null;
    }

    final selected = widget.selected;
    if (selected != null &&
        last.provider != null &&
        same(selected) &&
        contextLimit(selected) != null) {
      return contextLimit(selected);
    }
    try {
      // One optional lookup on the local Codeo server, only after opening
      // this page. Do not attribute a different provider's window to a step.
      final matches = (await widget.engine.models(widget.dir)).where(same);
      return matches.length == 1 ? contextLimit(matches.single) : null;
    } catch (_) {
      return null;
    }
  }

  Widget counters(BuildContext c, List<_UsageStep> steps) {
    final theme = Theme.of(c);
    final totals = <String, int>{}, available = <String, int>{};
    for (final step in steps) {
      for (final entry in step.counts.entries) {
        totals.update(
          entry.key,
          (v) => v + entry.value,
          ifAbsent: () => entry.value,
        );
        available.update(entry.key, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return Column(
      children: [
        for (final label in ['输入', '输出', '推理', '缓存读取', '缓存写入', '官方总计'])
          if (totals.containsKey(label))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(color: colors(c).onSurfaceVariant),
                        ),
                        if (available[label] != steps.length)
                          Text(
                            '仅 ' + available[label].toString() + ' 步',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors(c).onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _usageNumber(totals[label]!),
                      textAlign: TextAlign.end,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext c) {
    final steps = widget.steps;
    final cs = colors(c);
    final style = Theme.of(c).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Token 用量')),
      body: SafeArea(
        top: false,
        child: steps.isEmpty
            ? const _PanelHint(
                '已加载的消息中没有 Codeo 返回的用量记录。',
                icon: Icons.data_usage_rounded,
              )
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: steps.length,
                itemBuilder: (context, index) {
                  final step = steps[index];
                  if (index > 0)
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Surface(
                        child: ExpansionTile(
                          title: Text(_stepModel(step)),
                          subtitle: Text(
                            '第 ' + (steps.length - index).toString() + ' 步',
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            12,
                          ),
                          children: [
                            counters(c, [step]),
                          ],
                        ),
                      ),
                    );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: cs.panel,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '最近有记录的一步',
                              style: style.labelLarge?.copyWith(
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _stepModel(step),
                              style: style.titleLarge?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            FutureBuilder<int?>(
                              future: limit,
                              builder: (_, snap) {
                                final value = snap.data;
                                return Text(
                                  snap.connectionState != ConnectionState.done
                                      ? '正在读取上下文上限…'
                                      : value == null
                                      ? '官方未提供可核对的上下文上限'
                                      : '官方上下文上限  ' +
                                            _usageNumber(value) +
                                            ' tokens',
                                  style: style.bodySmall?.copyWith(
                                    color: cs.panelDetail,
                                  ),
                                );
                              },
                            ),
                            const SizedBox(height: 10),
                            counters(c, [step]),
                          ],
                        ),
                      ),
                      section(
                        c,
                        '已加载的 ' + steps.length.toString() + ' 步 · 分项累计',
                      ),
                      Surface(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 12,
                          ),
                          child: counters(c, steps),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 12, 6, 0),
                        child: Text(
                          '只统计已加载且有用量记录的步骤。各项按 Codeo 返回值分别累加，缺失项不补零。累计值不代表上下文占用或实际扣费。',
                          style: style.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      ),
                      if (steps.length > 1) section(c, '更早的步骤'),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
