// 模型的思考深度声明（ChannelModel.thinking）：照搬 Proma ModelThinkingEditor.tsx。
// 自动识别 / 手动声明（不支持 / 总是思考 / 仅开关 / 档位 / Token 预算）+ 请求方言 + 新会话默认档位。手动声明优先于自动识别。
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/ai/thinking.dart';
import '../theme.dart';

const _modeOptions = [('auto', '自动识别'), ('none', '不支持'), ('always', '总是思考'), ('toggle', '仅开关'), ('levels', '档位'), ('budget', 'Token 预算')];

bool _adjustableKind(String k) => k == 'levels' || k == 'toggle' || k == 'budget';

/// 模型行上的思考摘要：「自动 · 档位」「手动 · 开关 · 默认高」等。
String summarizeModelThinking(String provider, String modelId, ModelThinkingConfig? config) {
  final c = resolveThinkingControl(provider: provider, modelId: modelId, config: config);
  final manual = config != null && (config.mode != 'auto' || manualThinkingEncoding(config) != null);
  final kind = switch (c.kind) {
    'levels' => '档位',
    'budget' => '预算',
    'toggle' => '开关',
    'always' => '总是思考',
    _ => '不支持',
  };
  final d = config?.defaultLevel;
  final suffix = d != null ? ' · 默认${d == 'off' ? '不思考' : thinkingLevelLabels[d]}' : '';
  return '${manual ? '手动' : '自动'} · $kind$suffix';
}

class ModelThinkingEditor extends StatelessWidget {
  final String provider;
  final String modelId;
  final ModelThinkingConfig? config;

  /// null = 清除声明，回到自动识别。
  final ValueChanged<ModelThinkingConfig?> onChange;
  const ModelThinkingEditor({super.key, required this.provider, required this.modelId, required this.config, required this.onChange});

  ModelThinkingConfig get _draft => config ?? const ModelThinkingConfig();

  void _update(ModelThinkingConfig next) {
    // 完全是默认（auto 且无默认档、无方言）时清除声明
    if (next.mode == 'auto' && next.defaultLevel == null && next.encoding == null) {
      onChange(null);
    } else {
      onChange(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final auto = resolveThinkingControl(provider: provider, modelId: modelId);
    final effective = resolveThinkingControl(provider: provider, modelId: modelId, config: draft);
    final showEncoding = draft.mode == 'toggle' || draft.mode == 'levels' || draft.mode == 'budget' || (draft.mode == 'auto' && _adjustableKind(auto.kind));

    void setMode(String mode) {
      if (mode == 'levels') {
        final levels = (draft.levels?.isNotEmpty ?? false) ? draft.levels! : (auto.kind == 'levels' ? [...auto.levels] : ['off', 'low', 'medium', 'high']);
        _update(draft.copyWith(mode: mode, levels: levels));
      } else if (mode == 'budget') {
        _update(draft.copyWith(mode: mode, budgetMax: draft.budgetMax ?? auto.budget?.max ?? 32768));
      } else {
        final keepEncoding = mode == 'toggle' || (mode == 'auto' && _adjustableKind(auto.kind));
        _update(keepEncoding ? draft.copyWith(mode: mode) : draft.copyWith(mode: mode, encoding: null));
      }
    }

    void toggleLevel(String level) {
      final cur = {...?draft.levels};
      if (!cur.remove(level)) cur.add(level);
      final levels = thinkingLevelOrder.where(cur.contains).toList();
      if (levels.where((l) => l != 'off').isEmpty) return; // 至少保留一个思考档位
      _update(draft.copyWith(levels: levels));
    }

    final defaultChoices = effective.kind == 'levels'
        ? [...effective.levels]
        : (effective.kind == 'toggle' || effective.kind == 'budget')
        ? (effective.canDisable ? ['off', 'high'] : ['high'])
        : <String>[];
    const label = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: C.text);
    const sub = TextStyle(fontSize: 12, color: C.sub, height: 1.4);

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: C.bg.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              style: sub,
              children: [
                const TextSpan(
                  text: '自动识别：',
                  style: TextStyle(color: C.text),
                ),
                TextSpan(text: describeThinkingControl(auto)),
                if (draft.mode != 'auto') ...[
                  const TextSpan(
                    text: '\n当前生效：',
                    style: TextStyle(color: C.text),
                  ),
                  TextSpan(text: '${describeThinkingControl(effective)}（手动声明优先）'),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text('控制方式', style: label),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [for (final (v, l) in _modeOptions) _chip(l, draft.mode == v, () => setMode(v))]),
          if (draft.mode == 'levels') ...[
            const SizedBox(height: 10),
            const Text('可用档位', style: label),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final l in thinkingLevelOrder)
                  _chip(l == 'off' ? '不思考' : thinkingLevelLabels[l]!, draft.levels?.contains(l) ?? false, () => toggleLevel(l)),
              ],
            ),
          ],
          if (draft.mode == 'budget') ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _numField(
                    '预算上限（tokens）',
                    draft.budgetMax,
                    null,
                    (v) => _update(
                      ModelThinkingConfig(
                        mode: draft.mode,
                        levels: draft.levels,
                        budgetMax: v,
                        defaultLevel: draft.defaultLevel,
                        defaultBudget: draft.defaultBudget,
                        encoding: draft.encoding,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _numField(
                    '默认预算',
                    draft.defaultBudget,
                    '16384',
                    (v) => _update(
                      ModelThinkingConfig(
                        mode: draft.mode,
                        levels: draft.levels,
                        budgetMax: draft.budgetMax,
                        defaultLevel: draft.defaultLevel,
                        defaultBudget: v,
                        encoding: draft.encoding,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (showEncoding) ...[
            const SizedBox(height: 10),
            const Text('请求方言', style: label),
            const SizedBox(height: 4),
            DropdownButton<String>(
              isExpanded: true,
              value: manualThinkingEncoding(draft) ?? '',
              items: [
                const DropdownMenuItem(
                  value: '',
                  child: Text('按渠道协议 / 模型自动', style: TextStyle(fontSize: 13)),
                ),
                for (final e in manualThinkingEncodings)
                  DropdownMenuItem(
                    value: e,
                    child: Text(thinkingEncodingLabels[e] ?? e, style: const TextStyle(fontSize: 13)),
                  ),
              ],
              onChanged: (v) => _update(draft.copyWith(encoding: (v != null && manualThinkingEncodings.contains(v)) ? v : null)),
            ),
            Text(
              draft.mode == 'auto'
                  ? '自动识别为「${describeThinkingControl(auto)}」，写法：${thinkingEncodingLabels[auto.encoding] ?? '按渠道协议'}。网关实际用别的写法时在这里改。'
                  : '中转 / 自建网关后面接的模型和渠道协议不同时，在这里指定思考参数的写法。',
              style: const TextStyle(fontSize: 11, color: C.sub, height: 1.4),
            ),
          ],
          if (defaultChoices.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('新会话默认档位', style: label),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _chip('跟随全局', draft.defaultLevel == null, () => _update(draft.copyWith(defaultLevel: null))),
                for (final l in defaultChoices)
                  _chip(
                    l == 'off' ? '不思考' : (effective.kind == 'levels' ? thinkingLevelLabels[l]! : '思考'),
                    draft.defaultLevel == l,
                    () => _update(draft.copyWith(defaultLevel: l)),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(String text, bool selected, VoidCallback onTap) => InkWell(
    borderRadius: BorderRadius.circular(8),
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: selected ? C.sage.withValues(alpha: 0.18) : C.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: selected ? C.sageDark : C.line),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: selected ? C.text : C.sub, fontWeight: selected ? FontWeight.w600 : FontWeight.normal),
      ),
    ),
  );

  Widget _numField(String label, int? value, String? hint, ValueChanged<int?> onChanged) => TextFormField(
    key: ValueKey('$modelId-$label'),
    initialValue: value?.toString() ?? '',
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    style: const TextStyle(fontSize: 13),
    decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
    onChanged: (t) => onChanged(t.isEmpty ? null : int.tryParse(t)),
  );
}
