enum ModelOrder { family, name, context, source }

typedef _Model = Map<String, dynamic>;

String _text(Object? value) => value is String ? value.trim() : '';

String _seriesID(_Model model) {
  final id = _text(model['modelID']).split('/').last;
  return id.isEmpty ? _text(model['name']) : id;
}

/// Use the actual model ID before any display label or provider namespace.
String modelFamily(_Model model) {
  final id = _seriesID(model).toLowerCase();
  final stem = RegExp(r'^[^\d\s.:/_-]+').stringMatch(id) ?? '';
  return switch (stem) {
    'phai' || 'phanthy' => 'Phanthy',
    'phano' => 'Phano',
    'phana' => 'Phana',
    'glm' => 'GLM',
    'gpt' => 'GPT',
    'deepseek' => 'DeepSeek',
    'minimax' => 'MiniMax',
    '' => '其他',
    _ => stem[0].toUpperCase() + stem.substring(1),
  };
}

final _chunks = RegExp(r'\d+|\D+');
final _digits = RegExp(r'\d+');

// Compare complete runs of digits, including versions such as 6.10 and 6.2.
int _compare(String a, String b, {bool numbersOnly = false}) {
  final pattern = numbersOnly ? _digits : _chunks;
  final left = pattern.allMatches(a.toLowerCase()).iterator;
  final right = pattern.allMatches(b.toLowerCase()).iterator;
  while (left.moveNext()) {
    if (!right.moveNext()) return 1;
    final x = left.current[0]!;
    final y = right.current[0]!;
    if (x == y) continue;
    final n = BigInt.tryParse(x);
    final m = BigInt.tryParse(y);
    final result = n != null && m != null ? n.compareTo(m) : x.compareTo(y);
    if (result != 0) return result;
  }
  return right.moveNext() ? -1 : 0;
}

num _context(_Model model) {
  final size = model['context'];
  return size is num && size.isFinite && size > 0 ? size : 0;
}

int _familyRank(String family) => switch (family) {
  'Phanthy' => 0,
  '其他' => 2,
  _ => 1,
};

/// Only the presentation uses this name. Preserve an actual upstream label.
/// No assumptions about the underlying model for the Phana/Phano families.
String modelLabel(_Model model) {
  final name = _text(model['name']);
  final id = _text(model['modelID']);
  final local = id.split('/').last;
  if (name.isNotEmpty &&
      name.toLowerCase() != id.toLowerCase() &&
      name.toLowerCase() != local.toLowerCase())
    return name;
  if (local.isEmpty) return name;
  const words = {
    'deepseek': 'DeepSeek',
    'kimi': 'Kimi',
    'glm': 'GLM',
    'phai': 'Phai',
    'phana': 'Phana',
    'phano': 'Phano',
    'phanthy': 'Phanthy',
    'gpt': 'GPT',
    'qwen': 'Qwen',
    'minimax': 'MiniMax',
    'fast': 'Fast',
    'pro': 'Pro',
    'ultra': 'Ultra',
    'flash': 'Flash',
    'code': 'Code',
    'mini': 'Mini',
    'max': 'Max',
    'plus': 'Plus',
    'lite': 'Lite',
    'chat': 'Chat',
    'instruct': 'Instruct',
    'thinking': 'Thinking',
    'turbo': 'Turbo',
    'codex': 'Codex',
  };
  final parts = local
      .split(RegExp(r'[-_ ]+'))
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty) return local;
  String word(String v) {
    final known = words[v.toLowerCase()];
    if (known != null) return known;
    if (RegExp(r'^[avk]\d', caseSensitive: false).hasMatch(v))
      return v[0].toUpperCase() + v.substring(1);
    if (RegExp(r'^[a-z]+$').hasMatch(v))
      return v[0].toUpperCase() + v.substring(1);
    return v;
  }

  if (parts.length > 2 && RegExp(r'^\d{4}(\d{4})?$').hasMatch(parts.last)) {
    final revision = parts.removeLast();
    return parts.map(word).join(' ') + ' · ' + revision;
  }
  return parts.map(word).join(' ');
}

/// Return a new list and retain every original row, including provider variants.
List<_Model> orderModels(List<_Model> models, ModelOrder order) {
  if (order == ModelOrder.source) return models.toList();
  final rows = models.indexed.toList();
  rows.sort((left, right) {
    final a = left.$2;
    final b = right.$2;
    if (order == ModelOrder.family) {
      final first = modelFamily(a);
      final second = modelFamily(b);
      final rank = _familyRank(first).compareTo(_familyRank(second));
      if (rank != 0) return rank;
      final family = _compare(first, second);
      if (family != 0) return family;
      final version = _compare(_seriesID(b), _seriesID(a), numbersOnly: true);
      if (version != 0) return version;
    } else if (order == ModelOrder.context) {
      final size = _context(b).compareTo(_context(a));
      if (size != 0) return size;
    }
    final x = modelLabel(a);
    final y = modelLabel(b);
    if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
    final label = _compare(x, y);
    if (label != 0) return label;
    final id = _compare(_text(a['modelID']), _text(b['modelID']));
    if (id != 0) return id;
    final provider = _compare(_text(a['providerID']), _text(b['providerID']));
    return provider != 0 ? provider : left.$1.compareTo(right.$1);
  });
  return [for (final row in rows) row.$2];
}
