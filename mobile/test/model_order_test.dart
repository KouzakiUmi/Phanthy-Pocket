import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_cli/model_order.dart';

typedef _Model = Map<String, dynamic>;

_Model _model(
  String id, {
  String? name,
  String provider = 'p',
  Object? context,
}) => {
  'modelID': id,
  'providerID': provider,
  'name': name ?? id,
  if (context != null) 'context': context,
};

void main() {
  test('Phanthy 自有系列置顶，Phana 与 Phano 分组，版本按数字降序', () {
    final models = [
      _model('Phano-6.2'),
      _model('glm-5.3'),
      _model('phana-5'),
      _model('Phanthy-fast'),
      _model('GLM-5.4'),
      _model('phano-6.10'),
      _model('Phai-A1'),
      _model('claude-opus-4-6'),
    ];
    final result = orderModels(models, ModelOrder.family);
    expect(result.map(modelFamily), [
      'Phanthy',
      'Phanthy',
      'Claude',
      'GLM',
      'GLM',
      'Phana',
      'Phano',
      'Phano',
    ]);
    expect(result.map((m) => m['modelID']), [
      'Phai-A1',
      'Phanthy-fast',
      'claude-opus-4-6',
      'GLM-5.4',
      'glm-5.3',
      'phana-5',
      'phano-6.10',
      'Phano-6.2',
    ]);
  });

  test('以 ID 为准，兼容命名空间和未知系列，缺少 ID 时使用名称', () {
    expect(modelFamily(_model('z-ai/glm-5.3', name: 'Phanthy-fast')), 'GLM');
    expect(modelFamily(_model('deepseek-v4', provider: 'phanthy')), 'DeepSeek');
    expect(modelFamily(_model('qwen3.5-plus')), 'Qwen');
    expect(modelFamily(_model('nova-2')), 'Nova');
    expect(modelFamily({'name': 'Phai A1'}), 'Phanthy');
    expect(modelFamily({}), '其他');
    expect(modelFamily({'modelID': 13, 'name': null}), '其他');
  });

  test('名称排序忽略大小写并按自然数字升序，空名称回退到 ID', () {
    final a = _model('m1', name: 'Zoom 2');
    final b = _model('m2', name: 'alpha 10');
    final c = _model('m3', name: 'Alpha 2');
    final d = _model('Beta', name: ' ');
    expect(orderModels([a, b, c, d, {}], ModelOrder.name), [c, b, d, a, {}]);
  });

  test('上下文从大到小，缺失、非数值及无效值排最后', () {
    final a = _model('A');
    final b = _model('B', context: 0);
    final c = _model('C', context: double.nan);
    final d = _model('D', context: '未知');
    final e = _model('E', context: 8192);
    final f = _model('F', context: 128000);
    expect(orderModels([a, b, c, d, e, f], ModelOrder.context), [
      f,
      e,
      a,
      b,
      c,
      d,
    ]);
  });

  test('同名和同 ID 的不同提供商均保留，完全相同的排序键维持输入顺序', () {
    final b = _model('phano-6', name: '展示名称', provider: 'b');
    final a = _model('phano-6', name: '展示名称', provider: 'a');
    final another = {...a, 'isDefault': true};
    final source = List<_Model>.unmodifiable([b, a, another]);
    for (final order in ModelOrder.values) {
      final result = orderModels(source, order);
      expect(result, isNot(same(source)));
      final expected = order == ModelOrder.source
          ? [b, a, another]
          : [a, another, b];
      expect(result, hasLength(3));
      for (var i = 0; i < result.length; i++) {
        expect(result[i], same(expected[i]));
      }
      expect(orderModels([], order), isEmpty);
    }
    expect(a, _model('phano-6', name: '展示名称', provider: 'a'));
  });
}
