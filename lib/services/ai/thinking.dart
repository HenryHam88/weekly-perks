// 思考深度控制：逐条移植自 Proma `packages/shared/src/utils/thinking-control.ts`
// 与 `packages/shared/src/types/reasoning-profile.ts`、`utils/gemini-model-capabilities.ts`。
// 优先级：模型编辑页的自定义声明 > 已验证的 reasoning profile > 内置规则表 > 不支持。

const thinkingLevelOrder = ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'];

const thinkingLevelLabels = {'off': '关闭', 'minimal': '最小', 'low': '低', 'medium': '中', 'high': '高', 'xhigh': '极高', 'max': '最大'};

const thinkingLevelDescriptions = {
  'off': '不思考，直接回答，最快',
  'minimal': '几乎不思考，适合一句话能答的问题',
  'low': '简单、要快的任务',
  'medium': '兼顾速度和深度',
  'high': '多步骤、较难的问题',
  'xhigh': '复杂推理和难题，耗时更长',
  'max': '最大思考深度，最慢、最耗额度',
};

bool isThinkingLevel(Object? v) => v is String && thinkingLevelOrder.contains(v);

/// 选中档位写入请求体的方式。
const manualThinkingEncodings = [
  'openai-reasoning-effort',
  'openai-responses-effort',
  'anthropic-adaptive',
  'anthropic-budget',
  'deepseek-effort',
  'gemini-level',
  'gemini-budget',
  'qwen-thinking',
  'doubao-thinking',
  'zai-thinking',
  'generic-thinking',
];

const thinkingEncodingLabels = {
  'openai-reasoning-effort': 'OpenAI · reasoning_effort',
  'openai-responses-effort': 'OpenAI Responses · reasoning.effort',
  'anthropic-adaptive': 'Anthropic · adaptive + effort',
  'anthropic-budget': 'Anthropic · budget_tokens',
  'deepseek-effort': 'DeepSeek · thinking + effort',
  'gemini-level': 'Gemini · thinkingLevel',
  'gemini-budget': 'Gemini · thinkingBudget',
  'qwen-thinking': 'Qwen · enable_thinking / thinking_budget',
  'doubao-thinking': '豆包 · thinking.type',
  'zai-thinking': '智谱 / Kimi · thinking.type',
  'generic-thinking': '通用 · enable_thinking',
};

/// 模型编辑页的自定义思考声明（存在 ChannelModel.thinking）。
class ModelThinkingConfig {
  /// auto = 自动识别（默认）；其余为用户手动声明：none / always / toggle / levels / budget
  final String mode;
  final List<String>? levels;
  final int? budgetMax;
  final String? defaultLevel;
  final int? defaultBudget;
  final String? encoding;
  const ModelThinkingConfig({this.mode = 'auto', this.levels, this.budgetMax, this.defaultLevel, this.defaultBudget, this.encoding});

  Map<String, dynamic> toJson() => {
    'mode': mode,
    if (levels != null) 'levels': levels,
    if (budgetMax != null) 'budgetMax': budgetMax,
    if (defaultLevel != null) 'defaultLevel': defaultLevel,
    if (defaultBudget != null) 'defaultBudget': defaultBudget,
    if (encoding != null) 'encoding': encoding,
  };

  static ModelThinkingConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final mode = '${j['mode'] ?? 'auto'}';
    return ModelThinkingConfig(
      mode: const ['auto', 'none', 'always', 'toggle', 'levels', 'budget'].contains(mode) ? mode : 'auto',
      levels: j['levels'] is List
          ? [
              for (final l in j['levels'] as List)
                if (isThinkingLevel(l)) '$l',
            ]
          : null,
      budgetMax: (j['budgetMax'] as num?)?.toInt(),
      defaultLevel: isThinkingLevel(j['defaultLevel']) ? j['defaultLevel'] as String : null,
      defaultBudget: (j['defaultBudget'] as num?)?.toInt(),
      encoding: j['encoding'] is String ? j['encoding'] as String : null,
    );
  }

  ModelThinkingConfig copyWith({
    String? mode,
    List<String>? levels,
    int? budgetMax,
    Object? defaultLevel = _keep,
    int? defaultBudget,
    Object? encoding = _keep,
  }) => ModelThinkingConfig(
    mode: mode ?? this.mode,
    levels: levels ?? this.levels,
    budgetMax: budgetMax ?? this.budgetMax,
    defaultLevel: identical(defaultLevel, _keep) ? this.defaultLevel : defaultLevel as String?,
    defaultBudget: defaultBudget ?? this.defaultBudget,
    encoding: identical(encoding, _keep) ? this.encoding : encoding as String?,
  );
}

const _keep = Object();

String? manualThinkingEncoding(ModelThinkingConfig? c) {
  final v = c?.encoding;
  return v != null && manualThinkingEncodings.contains(v) ? v : null;
}

class ThinkingBudgetRange {
  final int min, max, step, defaultTokens;
  const ThinkingBudgetRange(this.min, this.max, this.step, this.defaultTokens);
}

class ThinkingControl {
  /// none / always / toggle / levels / budget
  final String kind;
  final List<String> levels;
  final String defaultLevel;
  final bool canDisable;
  final String encoding;

  /// 档位 → 协议 effort 值（缺省为档位名本身；值为 null 表示该档不可用）
  final Map<String, String?>? effortMap;
  final Map<String, int>? budgetMap;
  final ThinkingBudgetRange? budget;
  final String source;
  const ThinkingControl({
    required this.kind,
    required this.levels,
    required this.defaultLevel,
    required this.canDisable,
    required this.encoding,
    this.effortMap,
    this.budgetMap,
    this.budget,
    this.source = 'builtin',
  });

  ThinkingControl copyWith({String? defaultLevel, String? encoding, String? source}) => ThinkingControl(
    kind: kind,
    levels: levels,
    defaultLevel: defaultLevel ?? this.defaultLevel,
    canDisable: canDisable,
    encoding: encoding ?? this.encoding,
    effortMap: effortMap,
    budgetMap: budgetMap,
    budget: budget,
    source: source ?? this.source,
  );
}

class ThinkingSelection {
  final String level;
  final int? budgetTokens;
  const ThinkingSelection(this.level, [this.budgetTokens]);
}

const noThinkingControl = ThinkingControl(kind: 'none', levels: [], defaultLevel: 'off', canDisable: true, encoding: 'none');

// ===== 预算表 =====

const _defaultBudgetMap = {'minimal': 1024, 'low': 4096, 'medium': 8192, 'high': 16384, 'xhigh': 24576, 'max': 32000};

const thinkingBudgetMin = 1024;
const thinkingBudgetStep = 1024;
const thinkingBudgetDefaultMax = 32768;

Map<String, int> _clampBudgetMap(int max, List<String> levels) {
  final m = <String, int>{};
  for (final l in levels) {
    if (l == 'off') continue;
    final v = _defaultBudgetMap[l] ?? 16384;
    m[l] = v < max ? v : max;
  }
  if (levels.contains('max')) m['max'] = max;
  return m;
}

int _rank(String l) => thinkingLevelOrder.indexOf(l);

List<String> _sortLevels(Iterable<String> levels) {
  final l = {...levels}.where(isThinkingLevel).toList();
  l.sort((a, b) => _rank(a) - _rank(b));
  return l;
}

bool isThinkingAdjustable(ThinkingControl c) => c.kind == 'toggle' || c.kind == 'levels' || c.kind == 'budget';

bool isThinkingActive(ThinkingControl c, String? level) {
  if (c.kind == 'none') return false;
  if (c.kind == 'always') return true;
  return level != 'off';
}

String? stepDownThinkingLevel(List<String> levels, String requested) {
  if (levels.isEmpty) return null;
  if (levels.contains(requested)) return requested;
  final sorted = _sortLevels(levels);
  final r = _rank(requested);
  String? best;
  for (final l in sorted) {
    if (_rank(l) <= r) best = l;
  }
  return best ?? sorted.first;
}

String? normalizeThinkingLevel(ThinkingControl c, String? requested, {bool explicit = false}) {
  if (!isThinkingAdjustable(c)) return null;
  final level = requested ?? c.defaultLevel;
  if (c.levels.contains(level)) return level;
  if (c.kind == 'toggle' || c.kind == 'budget') {
    if (level == 'off') return c.canDisable ? 'off' : 'high';
    return 'high';
  }
  if (level == 'off' && !c.canDisable && !explicit) return c.defaultLevel;
  return stepDownThinkingLevel(c.levels, level);
}

int? normalizeThinkingBudget(ThinkingControl c, int? tokens) {
  final b = c.budget;
  if (c.kind != 'budget' || b == null) return null;
  final v = tokens ?? b.defaultTokens;
  final clamped = v.clamp(b.min, b.max);
  final r = (clamped / b.step).round() * b.step;
  return r == 0 ? b.min : r;
}

String formatTokens(int tokens) {
  if (tokens >= 1000) {
    final k = tokens / 1024;
    return '${k == k.roundToDouble() ? k.round() : k.toStringAsFixed(1)}K';
  }
  return '$tokens';
}

/// 档位按钮旁的短标签：「高」「8K」「总是思考」，none 返回 null。
String? formatThinkingShortLabel(ThinkingControl c, ThinkingSelection? s) {
  if (c.kind == 'none') return null;
  if (c.kind == 'always') return '总是思考';
  final level = normalizeThinkingLevel(c, s?.level);
  if (level == null) return null;
  if (level == 'off') return '不思考';
  if (c.kind == 'toggle') return '思考';
  if (c.kind == 'budget') {
    final t = normalizeThinkingBudget(c, s?.budgetTokens);
    return t != null ? formatTokens(t) : '思考';
  }
  return thinkingLevelLabels[level];
}

/// 控件的一句话摘要（ModelThinkingEditor 的 describeThinkingControl）。
String describeThinkingControl(ThinkingControl c) {
  if (c.kind == 'levels') {
    return '档位：${c.levels.map((l) => l == 'off' ? '不思考' : thinkingLevelLabels[l]).join(' / ')}';
  }
  if (c.kind == 'budget' && c.budget != null) {
    return 'Token 预算 ${formatTokens(c.budget!.min)}–${formatTokens(c.budget!.max)}${c.canDisable ? '，可关闭' : ''}';
  }
  if (c.kind == 'toggle') return c.canDisable ? '仅开关' : '总是思考';
  return const {'none': '不支持思考', 'always': '总是思考'}[c.kind] ?? c.kind;
}

// ===== reasoning profile =====

/// anthropic-messages / openai-completions / openai-responses / other
String inferReasoningTransport(String? provider) {
  switch (provider) {
    case 'openai':
    case 'zhipu':
    case 'doubao-api':
    case 'qwen':
    case 'custom':
      return 'openai-completions';
    case 'openai-codex':
    case 'openai-responses':
    case 'xai':
      return 'openai-responses';
    case 'google':
      return 'other';
    default:
      return 'anthropic-messages';
  }
}

class _Enc {
  final String kind;
  final Map<String, String?> effortMap;
  const _Enc(this.kind, this.effortMap);
}

class _Profile {
  final String id;
  final List<String> levels;
  final String defaultLevel;
  final Map<String, _Enc> encodings;
  const _Profile(this.id, this.levels, this.defaultLevel, this.encodings);
}

const _dsV4Levels = ['off', 'low', 'high', 'xhigh', 'max'];
const _dsV4FlashEffort = <String, String?>{'minimal': null, 'low': 'low', 'medium': null, 'high': 'high', 'xhigh': 'high', 'max': 'max'};
const _dsV4ProEffort = <String, String?>{'minimal': null, 'low': 'high', 'medium': null, 'high': 'high', 'xhigh': 'max', 'max': 'max'};
const _k3Effort = <String, String?>{'minimal': 'low', 'low': 'low', 'medium': 'high', 'high': 'high', 'xhigh': 'max', 'max': 'max'};
const _glm52OpenAiEffort = <String, String?>{'minimal': null, 'low': 'high', 'medium': 'high', 'high': 'high', 'xhigh': 'max', 'max': 'max'};
const _glm52AnthropicEffort = <String, String?>{'minimal': 'high', 'low': 'high', 'medium': 'high', 'high': 'high', 'xhigh': 'max', 'max': 'max'};
const _glm53Effort = <String, String?>{'low': 'low', 'high': 'high', 'max': 'max'};
const _openAiStdEffort = <String, String?>{'off': 'none', 'minimal': 'low', 'xhigh': 'xhigh'};
const _openAiMaxEffort = <String, String?>{'off': 'none', 'minimal': 'low', 'xhigh': 'xhigh', 'max': 'max'};

const _pDsV4Flash = _Profile('deepseek-v4-flash', _dsV4Levels, 'high', {'anthropic-messages': _Enc('deepseek-output-effort', _dsV4FlashEffort)});
const _pDsFlash = _Profile('deepseek-flash', _dsV4Levels, 'high', {'anthropic-messages': _Enc('deepseek-output-effort', _dsV4FlashEffort)});
const _pDsV4Pro = _Profile('deepseek-v4-pro', _dsV4Levels, 'high', {'anthropic-messages': _Enc('deepseek-output-effort', _dsV4ProEffort)});
const _pK3 = _Profile(
  'kimi-k3',
  ['off', 'low', 'high', 'max'],
  'high',
  {'anthropic-messages': _Enc('adaptive-effort', _k3Effort), 'openai-completions': _Enc('openai-reasoning-effort', _k3Effort)},
);
const _pGlm53 = _Profile(
  'glm-5.3',
  ['low', 'high', 'max'],
  'max',
  {'anthropic-messages': _Enc('adaptive-effort', _glm53Effort), 'openai-completions': _Enc('zai-thinking-effort', _glm53Effort)},
);
const _pGlm52 = _Profile(
  'glm-5.2',
  ['off', 'high', 'max'],
  'high',
  {'anthropic-messages': _Enc('adaptive-effort', _glm52AnthropicEffort), 'openai-completions': _Enc('zai-thinking-effort', _glm52OpenAiEffort)},
);
const _pOpenAiStd = _Profile(
  'openai-reasoning-standard',
  ['off', 'low', 'medium', 'high', 'xhigh'],
  'high',
  {'openai-completions': _Enc('openai-reasoning-effort', _openAiStdEffort), 'openai-responses': _Enc('openai-reasoning-effort', _openAiStdEffort)},
);
const _pOpenAiMax = _Profile(
  'openai-reasoning-max',
  ['off', 'low', 'medium', 'high', 'xhigh', 'max'],
  'high',
  {'openai-completions': _Enc('openai-reasoning-effort', _openAiMaxEffort), 'openai-responses': _Enc('openai-reasoning-effort', _openAiMaxEffort)},
);
const _astraEffort = <String, String?>{'off': 'low', 'minimal': 'low', 'xhigh': 'xhigh', 'max': 'max'};
const _pAstra = _Profile(
  'openai-reasoning-astra',
  ['low', 'medium', 'high', 'xhigh', 'max'],
  'low',
  {'openai-completions': _Enc('openai-reasoning-effort', _astraEffort), 'openai-responses': _Enc('openai-reasoning-effort', _astraEffort)},
);
const _solEffort = <String, String?>{'off': 'none', 'minimal': 'low', 'xhigh': 'xhigh', 'max': 'max'};
const _pSolLuna = _Profile(
  'openai-reasoning-sol-luna',
  ['off', 'low', 'medium', 'high', 'xhigh', 'max'],
  'medium',
  {'openai-completions': _Enc('openai-reasoning-effort', _solEffort), 'openai-responses': _Enc('openai-reasoning-effort', _solEffort)},
);

String _normModel(String? id) => (id ?? '').trim().toLowerCase().replaceAll(RegExp(r'\[1m\]$', caseSensitive: false), '');

_Profile? _resolveProfile(String? modelId, String transport) {
  final m = modelId?.toLowerCase();
  if (m == null || m.isEmpty) return null;
  final openAiTransport = transport == 'openai-completions' || transport == 'openai-responses';
  final openAiReasoning = !m.endsWith('-chat-latest') && (m.startsWith('gpt-5') || RegExp(r'^(o1|o3|o4)(?:-|$)').hasMatch(m));
  final n = _normModel(m);
  if (RegExp(r'^gpt-6-astra(?:-[a-z0-9]+(?:-[a-z0-9]+)*)?$').hasMatch(n)) {
    return _pAstra.encodings[transport] != null ? _pAstra : null;
  }
  if (n == 'gpt-6-sol' || n == 'gpt-6-luna') {
    return _pSolLuna.encodings[transport] != null ? _pSolLuna : null;
  }
  _Profile? p;
  if (RegExp(r'^deepseek-flash(?:-|$)').hasMatch(m)) {
    p = _pDsFlash;
  } else if (RegExp(r'^deepseek-v4-flash(?:-|$)').hasMatch(m)) {
    p = _pDsV4Flash;
  } else if (RegExp(r'^deepseek-v4-pro(?:-|$)').hasMatch(m)) {
    p = _pDsV4Pro;
  } else if (RegExp(r'^(?:k3(?:-256k)?|kimi-k3)$').hasMatch(m)) {
    p = _pK3;
  } else if (m == 'glm-5.3' || m == 'glm-5.3-flash' || m == 'glm-5.3-flashx') {
    p = _pGlm53;
  } else if (m == 'glm-5.2') {
    p = _pGlm52;
  } else if (openAiTransport && openAiReasoning) {
    p = RegExp(r'^gpt-5\.6(?:-|$)').hasMatch(m) ? _pOpenAiMax : _pOpenAiStd;
  }
  return p != null && p.encodings[transport] != null ? p : null;
}

// ===== Gemini 能力表 =====

const _geminiAll = ['minimal', 'low', 'medium', 'high'];
const _geminiNoMinimal = ['low', 'medium', 'high'];
const _gemini = <String, (List<String>, String)>{
  'gemini-3-flash-preview': (_geminiAll, 'high'),
  'gemini-3.1-pro': (_geminiNoMinimal, 'high'),
  'gemini-3.1-pro-preview': (_geminiNoMinimal, 'high'),
  'gemini-3.1-pro-preview-customtools': (_geminiNoMinimal, 'high'),
  'gemini-3.1-flash-lite': (_geminiAll, 'minimal'),
  'gemini-3.1-flash-lite-preview': (_geminiAll, 'minimal'),
  'gemini-3.5-flash': (_geminiAll, 'medium'),
  'gemini-3.5-flash-lite': (_geminiAll, 'minimal'),
  'gemini-3.6-flash': (_geminiAll, 'medium'),
  'gemini-3.7-flash': (_geminiNoMinimal, 'medium'),
  'gemini-3.8-flash': (_geminiNoMinimal, 'medium'),
};

(List<String>, String)? _geminiCap(String id) => _gemini[id.trim().toLowerCase().replaceAll(RegExp(r'^models/'), '')];

// ===== 能力识别 =====

ThinkingControl _levelsControl(
  List<String> levels,
  String defaultLevel,
  String encoding,
  String source, {
  Map<String, String?>? effortMap,
  Map<String, int>? budgetMap,
}) {
  final sorted = _sortLevels(levels);
  final canDisable = sorted.contains('off');
  final on = sorted.where((l) => l != 'off').toList();
  if (on.isEmpty) return noThinkingControl.copyWith(source: source);
  final fallback = on.contains('high') ? 'high' : on.last;
  return ThinkingControl(
    kind: 'levels',
    levels: sorted,
    defaultLevel: sorted.contains(defaultLevel) ? defaultLevel : fallback,
    canDisable: canDisable,
    encoding: encoding,
    source: source,
    effortMap: effortMap,
    budgetMap: budgetMap,
  );
}

ThinkingControl _toggleControl(String encoding, String source, {Map<String, int>? budgetMap, Map<String, String?>? effortMap, String? defaultLevel}) =>
    ThinkingControl(
      kind: 'toggle',
      levels: const ['off', 'high'],
      defaultLevel: defaultLevel ?? 'high',
      canDisable: true,
      encoding: encoding,
      source: source,
      budgetMap: budgetMap,
      effortMap: effortMap,
    );

ThinkingControl _alwaysControl(String source) =>
    ThinkingControl(kind: 'always', levels: const [], defaultLevel: 'high', canDisable: false, encoding: 'none', source: source);

String _lower(String? id) => (id ?? '').trim().toLowerCase().replaceAll(RegExp(r'^models/'), '');

String _baseModelId(String id) {
  final i = id.lastIndexOf('/');
  return i >= 0 ? id.substring(i + 1) : id;
}

const anthropicProtocolProviders = {
  'anthropic',
  'anthropic-compatible',
  'deepseek',
  'kimi-api',
  'kimi-coding',
  'zhipu-coding',
  'zhipu-coding-team',
  'minimax',
  'qwen-anthropic',
  'qwen-token-plan',
  'xiaomi',
  'xiaomi-token-plan',
};

const _anthropicThinkingOmit = {'kimi-api', 'kimi-coding', 'zhipu-coding', 'zhipu-coding-team', 'minimax', 'qwen-token-plan', 'xiaomi-token-plan'};

bool _re(String p, String s) => RegExp(p).hasMatch(s);

bool _isAlwaysThinkingModel(String id) {
  final b = _baseModelId(id);
  return _re(r'(^|[-_.])(thinking|reasoner|reasoning)([-_.]|$)', b) ||
      _re(r'^deepseek-r1', b) ||
      _re(r'^qwq', b) ||
      _re(r'^qvq', b) ||
      _re(r'^glm-z1', b) ||
      _re(r'^kimi-k2-thinking', b) ||
      (_re(r'^grok-4', b) && !_re(r'non-reasoning', b)) ||
      _re(r'^magistral', b);
}

ThinkingControl? _claudeControl(String id) {
  final b = _baseModelId(id);
  if (!b.startsWith('claude-')) return null;
  const em = <String, String?>{'low': 'low', 'medium': 'medium', 'high': 'high', 'max': 'max'};
  if (_re(r'^claude-mythos-preview', b)) {
    return _levelsControl(['low', 'medium', 'high', 'max'], 'high', 'anthropic-adaptive', 'builtin', effortMap: em);
  }
  if (_re(r'^claude-(opus-4-[6-9]|opus-[5-9]|sonnet-[5-9]|haiku-[5-9]|fable-5)', b)) {
    return _levelsControl(['off', 'low', 'medium', 'high', 'max'], 'high', 'anthropic-adaptive', 'builtin', effortMap: em);
  }
  if (_re(r'^claude-(3-7|3\.7)|^claude-(opus|sonnet|haiku)-4', b) || _re(r'^claude-[a-z]+-4', b)) {
    final opus4 = _re(r'^claude-opus-4(-1)?(?:-\d{8}|$|-latest)', b);
    final levels = opus4 ? ['off', 'low', 'medium', 'high'] : ['off', 'low', 'medium', 'high', 'max'];
    return _levelsControl(levels, 'high', 'anthropic-budget', 'builtin', budgetMap: _clampBudgetMap(opus4 ? 16384 : 32000, levels));
  }
  return null;
}

ThinkingControl? _geminiControl(String id) {
  final b = _baseModelId(id);
  if (!b.startsWith('gemini-')) return null;
  final cap = _geminiCap(b);
  if (cap != null) return _levelsControl(cap.$1, cap.$2, 'gemini-level', 'builtin');
  if (_re(r'^gemini-2\.5-pro', b)) {
    const l = ['low', 'medium', 'high', 'max'];
    return _levelsControl(l, 'high', 'gemini-budget', 'builtin', budgetMap: _clampBudgetMap(32768, l));
  }
  if (_re(r'^gemini-2\.5-flash', b)) {
    const l = ['off', 'low', 'medium', 'high', 'max'];
    return _levelsControl(l, 'high', 'gemini-budget', 'builtin', budgetMap: _clampBudgetMap(24576, l));
  }
  if (_re(r'^gemini-(3|[4-9])', b)) return _toggleControl('gemini-budget', 'builtin', budgetMap: {'high': 16384});
  return null;
}

bool _isQwenHybrid(String b) {
  if (!_re(r'^(qwen|qwq|qvq)', b)) return false;
  if (_re(r'instruct|thinking', b)) return false;
  return _re(r'^qwen3(?!-coder)(?!.*-vl-)', b) || _re(r'^qwen-(plus|turbo|flash)(?!-character)', b) || _re(r'^qwen3\.\d', b);
}

ThinkingControl? _qwenControl(String id, String provider) {
  final b = _baseModelId(id);
  if (!_isQwenHybrid(b)) return null;
  const l = ['off', 'low', 'medium', 'high', 'max'];
  if (provider == 'qwen') return _levelsControl(l, 'high', 'qwen-thinking', 'builtin', budgetMap: _clampBudgetMap(38912, l));
  if (provider == 'qwen-anthropic') return _levelsControl(l, 'high', 'anthropic-budget', 'builtin', budgetMap: _clampBudgetMap(32768, l));
  return null;
}

ThinkingControl? _doubaoControl(String id) {
  final b = _baseModelId(id);
  if (_re(r'^doubao-seed-(1[-.][68]|2|code)|^doubao-seed-1-6', b) && !_re(r'thinking|flash-?vision', b)) {
    return _levelsControl(['off', 'minimal', 'low', 'medium', 'high'], 'medium', 'doubao-thinking', 'builtin');
  }
  if (_re(r'^deepseek-v3[-.]1|^deepseek-v3[-.]2|^kimi-k2', b) && !_re(r'thinking', b)) {
    return _toggleControl('doubao-thinking', 'builtin');
  }
  return null;
}

ThinkingControl? _zhipuControl(String id) {
  final b = _baseModelId(id);
  if (_re(r'^glm-(4\.5|4\.6|4\.7|5(\.[01])?)(?![\d.])', b)) return _toggleControl('zai-thinking', 'builtin');
  return null;
}

ThinkingControl? _profileControl(String? provider, String id, String transport) {
  final p = _resolveProfile(id, transport) ?? _resolveProfile(_baseModelId(id), transport);
  final e = p?.encodings[transport];
  if (p == null || e == null) return null;
  String wire;
  switch (e.kind) {
    case 'deepseek-output-effort':
      wire = 'deepseek-effort';
    case 'adaptive-effort':
      wire = 'anthropic-adaptive';
    case 'openai-reasoning-effort':
      wire = transport == 'openai-responses' ? 'openai-responses-effort' : 'openai-reasoning-effort';
    default:
      wire = 'zai-thinking';
  }
  if (provider == 'doubao-api' && wire == 'zai-thinking') wire = 'doubao-thinking';
  return _levelsControl(p.levels, p.defaultLevel, wire, 'profile', effortMap: e.effortMap);
}

const _relayEffortMap = <String, String?>{'minimal': 'low', 'low': 'low', 'medium': 'medium', 'high': 'high', 'xhigh': 'high', 'max': 'high'};

ThinkingControl _asAnthropicBudget(ThinkingControl c, int maxBudget) {
  if (c.kind == 'toggle') {
    return _toggleControl('anthropic-budget', c.source, budgetMap: {'high': 16384 < maxBudget ? 16384 : maxBudget});
  }
  return _levelsControl(c.levels, c.defaultLevel, 'anthropic-budget', c.source, budgetMap: _clampBudgetMap(maxBudget, c.levels));
}

/// 按模型家族识别（不依赖渠道类型）：用于 custom / OpenAI 兼容 / Anthropic 兼容 / 中转 / 自建网关。
ThinkingControl? detectFamilyThinkingControl(String? modelId, String transport) {
  final id = _lower(modelId);
  if (id.isEmpty) return null;
  final b = _baseModelId(id);
  final anthropic = transport == 'anthropic-messages';
  final responses = transport == 'openai-responses';
  final effortEnc = responses ? 'openai-responses-effort' : 'openai-reasoning-effort';

  if (b.startsWith('claude-')) {
    final native = _claudeControl(id);
    if (native == null || anthropic) return native;
    final levels = native.levels.where((l) => l == 'off' || l == 'low' || l == 'medium' || l == 'high').toList();
    return _levelsControl(levels, 'high', effortEnc, 'builtin', effortMap: responses ? {'off': 'none'} : null);
  }
  if (b.startsWith('gemini-')) {
    final cap = _geminiCap(b);
    ThinkingControl? c;
    if (cap != null) {
      c = _levelsControl(cap.$1, cap.$2, effortEnc, 'builtin');
    } else if (_re(r'^gemini-2\.5-pro', b)) {
      c = _levelsControl(['low', 'medium', 'high'], 'high', effortEnc, 'builtin');
    } else if (_re(r'^gemini-2\.5-flash', b)) {
      c = _levelsControl(['off', 'low', 'medium', 'high'], 'medium', effortEnc, 'builtin', effortMap: {'off': 'none'});
    }
    if (c == null) return null;
    return anthropic ? _asAnthropicBudget(c, 24576) : c;
  }
  if (_re(r'^deepseek-(v4-)?(pro|flash)(-|$)', b) && !anthropic) {
    final p = _resolveProfile(b, 'anthropic-messages');
    final e = p?.encodings['anthropic-messages'];
    if (p != null && e != null && !responses) {
      return _levelsControl(p.levels, p.defaultLevel, 'zai-thinking', 'builtin', effortMap: e.effortMap);
    }
    if (p != null && responses) return _levelsControl(p.levels, p.defaultLevel, effortEnc, 'builtin', effortMap: _relayEffortMap);
  }
  if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
  if (_re(r'^minimax-m\d', b) || (_re(r'^abab', b) && _re(r'reason', b))) return _alwaysControl('builtin');
  if (_isQwenHybrid(b)) {
    const l = ['off', 'low', 'medium', 'high', 'max'];
    if (anthropic) return _levelsControl(l, 'high', 'anthropic-budget', 'builtin', budgetMap: _clampBudgetMap(32768, l));
    if (responses) return null;
    return _levelsControl(l, 'high', 'qwen-thinking', 'builtin', budgetMap: _clampBudgetMap(38912, l));
  }
  if ((_re(r'^glm-(4\.5|4\.6|4\.7|5(\.\d)?)(?![\d.])', b) && !_re(r'^glm-4\.\dv', b)) || _re(r'^kimi-k2\.[5-9]', b) || _re(r'^deepseek-v3[-.][12](?!\d)', b)) {
    if (anthropic) return _toggleControl('anthropic-budget', 'builtin', budgetMap: {'high': 16384});
    if (responses) return null;
    return _toggleControl('zai-thinking', 'builtin');
  }
  if (_re(r'^doubao-seed', b)) {
    final c = _doubaoControl(id);
    if (c == null) return null;
    if (anthropic) return _asAnthropicBudget(c, 32768);
    return responses ? null : c;
  }
  if (_re(r'^grok-3-mini', b)) {
    return anthropic ? null : _levelsControl(['low', 'high'], 'high', effortEnc, 'builtin');
  }
  if (_re(r'^gpt-oss', b)) {
    return anthropic ? null : _levelsControl(['low', 'medium', 'high'], 'medium', effortEnc, 'builtin', effortMap: _relayEffortMap);
  }
  if ((_re(r'^gpt-5', b) && !_re(r'chat-latest', b)) || _re(r'^(o1|o3|o4)(-|$)', b)) {
    if (anthropic) return null;
    final canDisable = _re(r'^gpt-5\.[1-9]', b);
    final levels = canDisable
        ? ['off', 'low', 'medium', 'high']
        : _re(r'^gpt-5', b)
        ? ['minimal', 'low', 'medium', 'high']
        : ['low', 'medium', 'high'];
    return _levelsControl(levels, 'medium', effortEnc, 'builtin', effortMap: {'off': 'none'});
  }
  return null;
}

const _noFamilyFallback = {'openai-codex', 'github-copilot', 'google'};

ThinkingControl detectBuiltinThinkingControl(String? provider, String? modelId) {
  final c = _detectProviderThinkingControl(provider, modelId);
  if (c.kind != 'none' || provider == null || modelId == null) return c;
  if (_noFamilyFallback.contains(provider) || _anthropicThinkingOmit.contains(provider)) return c;
  return detectFamilyThinkingControl(modelId, inferReasoningTransport(provider)) ?? c;
}

ThinkingControl _detectProviderThinkingControl(String? provider, String? modelId) {
  final id = _lower(modelId);
  if (id.isEmpty || provider == null) return noThinkingControl;
  final transport = inferReasoningTransport(provider);
  final fromProfile = _profileControl(provider, id, transport);
  if (fromProfile != null) return fromProfile;
  if (provider == 'google') return _geminiControl(id) ?? noThinkingControl;
  if (anthropicProtocolProviders.contains(provider)) {
    if (_anthropicThinkingOmit.contains(provider)) {
      return _isAlwaysThinkingModel(id) ? _alwaysControl('builtin') : noThinkingControl;
    }
    final claude = _claudeControl(id);
    if (claude != null) return claude;
    if (provider == 'deepseek') {
      if (_re(r'reasoner|r1', id)) return _alwaysControl('builtin');
      return _toggleControl('anthropic-budget', 'builtin', budgetMap: {'high': 16384});
    }
    final q = _qwenControl(id, provider);
    if (q != null) return q;
    if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
    if (provider == 'xiaomi' && _re(r'^mimo', _baseModelId(id))) {
      return _toggleControl('anthropic-budget', 'builtin', budgetMap: {'high': 16384});
    }
    return noThinkingControl;
  }
  if (provider == 'qwen') {
    if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
    return _qwenControl(id, provider) ?? noThinkingControl;
  }
  if (provider == 'doubao-api') {
    if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
    return _doubaoControl(id) ?? noThinkingControl;
  }
  if (provider == 'zhipu') {
    if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
    return _zhipuControl(id) ?? noThinkingControl;
  }
  if (provider == 'xai') {
    final b = _baseModelId(id);
    if (_re(r'^grok-3-mini', b)) return _levelsControl(['low', 'high'], 'high', 'openai-responses-effort', 'builtin');
    if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
    return noThinkingControl;
  }
  if (_isAlwaysThinkingModel(id)) return _alwaysControl('builtin');
  return noThinkingControl;
}

/// 用户自定义声明 → 控件（编码方式由渠道协议决定）。
ThinkingControl? customThinkingControl(String? provider, String? modelId, ModelThinkingConfig config) {
  if (config.mode == 'auto') return null;
  if (config.mode == 'none') return noThinkingControl.copyWith(source: 'custom');
  if (config.mode == 'always') return _alwaysControl('custom');
  final transport = inferReasoningTransport(provider);
  final id = _lower(modelId);
  final budgetMax = (config.budgetMax ?? thinkingBudgetDefaultMax).clamp(thinkingBudgetMin, 200000);
  String levelsEnc, budgetEnc;
  if (provider == 'google') {
    levelsEnc = _geminiCap(id) != null ? 'gemini-level' : 'gemini-budget';
    budgetEnc = 'gemini-budget';
  } else if (transport == 'anthropic-messages') {
    levelsEnc = budgetEnc = 'anthropic-budget';
  } else if (transport == 'openai-responses') {
    levelsEnc = budgetEnc = 'openai-responses-effort';
  } else if (provider == 'qwen') {
    levelsEnc = budgetEnc = 'qwen-thinking';
  } else if (provider == 'doubao-api') {
    levelsEnc = budgetEnc = 'doubao-thinking';
  } else if (provider == 'zhipu') {
    levelsEnc = budgetEnc = 'zai-thinking';
  } else {
    final f = detectFamilyThinkingControl(id, transport);
    final fe = f != null && f.encoding != 'none' ? f.encoding : null;
    levelsEnc = fe ?? 'openai-reasoning-effort';
    budgetEnc = fe == 'qwen-thinking' ? 'qwen-thinking' : 'generic-thinking';
  }
  final manual = manualThinkingEncoding(config);
  if (manual != null) levelsEnc = budgetEnc = manual;

  if (config.mode == 'toggle') {
    final te = manual == null && levelsEnc == 'openai-reasoning-effort' ? 'generic-thinking' : levelsEnc;
    return _toggleControl(
      te,
      'custom',
      budgetMap: {'high': 16384 < budgetMax ? 16384 : budgetMax},
      effortMap: {'high': 'medium', 'off': 'none'},
      defaultLevel: config.defaultLevel == null ? null : (config.defaultLevel == 'off' ? 'off' : 'high'),
    );
  }
  if (config.mode == 'budget') {
    final def = (config.defaultBudget ?? (16384 < budgetMax ? 16384 : budgetMax)).clamp(thinkingBudgetMin, budgetMax);
    return ThinkingControl(
      kind: 'budget',
      levels: const ['off', 'high'],
      defaultLevel: config.defaultLevel == 'off' ? 'off' : 'high',
      canDisable: true,
      encoding: budgetEnc,
      budget: ThinkingBudgetRange(thinkingBudgetMin, budgetMax, thinkingBudgetStep, def),
      budgetMap: {'high': def},
      source: 'custom',
    );
  }
  final declared = _sortLevels((config.levels?.isNotEmpty ?? false) ? config.levels! : const ['off', 'low', 'medium', 'high']);
  if (levelsEnc == 'gemini-level') {
    final allowed = declared.where((l) => const ['minimal', 'low', 'medium', 'high'].contains(l)).toList();
    return _levelsControl(allowed.isNotEmpty ? allowed : ['low', 'high'], config.defaultLevel ?? 'high', levelsEnc, 'custom');
  }
  return _levelsControl(
    declared,
    config.defaultLevel ?? 'high',
    levelsEnc,
    'custom',
    budgetMap: _clampBudgetMap(budgetMax, declared),
    effortMap: levelsEnc == 'openai-reasoning-effort' || levelsEnc == 'openai-responses-effort' ? {'off': 'none'} : null,
  );
}

/// 解析最终控件：自定义声明优先，否则内置规则；可再单换请求方言、设模型默认档位。
ThinkingControl resolveThinkingControl({String? provider, String? modelId, ModelThinkingConfig? config}) {
  final custom = config != null ? customThinkingControl(provider, modelId, config) : null;
  final base = custom ?? detectBuiltinThinkingControl(provider, modelId);
  var result = base;
  final manual = manualThinkingEncoding(config);
  if (manual != null && custom == null && isThinkingAdjustable(base) && base.encoding != manual) {
    result = base.copyWith(encoding: manual, source: 'custom');
    if (manual == 'gemini-level') {
      final allowed = base.levels.where((l) => const ['minimal', 'low', 'medium', 'high'].contains(l)).toList();
      result = _levelsControl(allowed.isNotEmpty ? allowed : ['low', 'high'], base.defaultLevel, manual, 'custom');
    }
  }
  final preferred = config?.defaultLevel;
  if (preferred != null && isThinkingAdjustable(result) && custom == null) {
    final n = normalizeThinkingLevel(result, preferred);
    if (n != null) return result.copyWith(defaultLevel: n);
  }
  return result;
}

/// 一次请求实际使用的选择：显式 > 模型默认 > 全局默认 > 模型内置默认。
ThinkingSelection? resolveEffectiveThinking(ThinkingControl c, {ThinkingSelection? explicit, String? modelDefault, String? globalDefault}) {
  if (!isThinkingAdjustable(c)) return null;
  final el = explicit?.level;
  final level = el != null ? normalizeThinkingLevel(c, el, explicit: true) : normalizeThinkingLevel(c, modelDefault ?? globalDefault ?? c.defaultLevel);
  if (level == null) return null;
  final bt = c.kind == 'budget' && level != 'off' ? normalizeThinkingBudget(c, explicit?.budgetTokens) : null;
  return ThinkingSelection(level, bt);
}

String? _effortFor(ThinkingControl c, String level) {
  final m = c.effortMap;
  if (m != null && m.containsKey(level)) return m[level];
  return level;
}

int _budgetFor(ThinkingControl c, ThinkingSelection s) {
  if (c.kind == 'budget') return normalizeThinkingBudget(c, s.budgetTokens) ?? 16384;
  return c.budgetMap?[s.level] ?? _defaultBudgetMap[s.level] ?? 16384;
}

void _ensureMaxTokens(Map<String, Object?> b, int minimum, int? maxOutputTokens) {
  final cur = b['max_tokens'] is num ? (b['max_tokens'] as num).toInt() : 0;
  var t = cur > minimum ? cur : minimum;
  if (maxOutputTokens != null && t > maxOutputTokens) t = maxOutputTokens;
  b['max_tokens'] = t;
}

/// 把选择写进请求体（返回新对象）。
Map<String, Object?> applyThinkingToBody(
  Map<String, Object?> body,
  ThinkingControl c,
  ThinkingSelection? selection, {
  int? answerReserveTokens,
  int? maxOutputTokens,
}) {
  if (c.encoding == 'none' || c.encoding == 'pi' || !isThinkingAdjustable(c)) return body;
  final eff = resolveEffectiveThinking(c, explicit: selection);
  if (eff == null) return body;
  final level = eff.level;
  final off = level == 'off';
  final next = {...body};
  switch (c.encoding) {
    case 'openai-reasoning-effort':
      final e = _effortFor(c, level);
      if (e == null || e == 'off') return body;
      next['reasoning_effort'] = e;
      return next;
    case 'openai-responses-effort':
      var e = _effortFor(c, level);
      if (c.kind == 'budget') {
        final t = _budgetFor(c, eff);
        e = off
            ? 'none'
            : t <= 4096
            ? 'low'
            : t <= 12288
            ? 'medium'
            : 'high';
      }
      if (e == null) return body;
      final existing = body['reasoning'] is Map ? (body['reasoning'] as Map).cast<String, Object?>() : <String, Object?>{};
      next['reasoning'] = {...existing, 'effort': e, if (e != 'none') 'summary': existing['summary'] ?? 'auto'};
      return next;
    case 'anthropic-adaptive':
      next.remove('output_config');
      if (off) {
        next['thinking'] = {'type': 'disabled'};
        return next;
      }
      next['thinking'] = {'type': 'adaptive', 'display': 'summarized'};
      final e = _effortFor(c, level);
      if (e != null) next['output_config'] = {'effort': e};
      _ensureMaxTokens(next, 32000, maxOutputTokens);
      return next;
    case 'anthropic-budget':
      if (off) {
        next.remove('thinking');
        return next;
      }
      final budget = _budgetFor(c, eff);
      next['thinking'] = {'type': 'enabled', 'budget_tokens': budget};
      _ensureMaxTokens(next, budget + (answerReserveTokens ?? 16384), maxOutputTokens);
      next.remove('temperature');
      next.remove('top_k');
      return next;
    case 'deepseek-effort':
      next.remove('output_config');
      if (off) {
        next['thinking'] = {'type': 'disabled'};
        return next;
      }
      final e = _effortFor(c, level);
      next['thinking'] = {'type': 'enabled'};
      if (e != null) next['output_config'] = {'effort': e};
      _ensureMaxTokens(next, 32000, maxOutputTokens);
      return next;
    case 'gemini-level':
    case 'gemini-budget':
      final key = body['config'] is Map && !body.containsKey('generationConfig') ? 'config' : 'generationConfig';
      final container = {...((body[key] as Map?)?.cast<String, Object?>() ?? <String, Object?>{})};
      if (off) {
        if (c.encoding == 'gemini-budget' && c.canDisable) {
          container['thinkingConfig'] = {'thinkingBudget': 0};
        } else {
          container.remove('thinkingConfig');
        }
      } else if (c.encoding == 'gemini-level') {
        container['thinkingConfig'] = {'includeThoughts': true, 'thinkingLevel': level.toUpperCase()};
      } else {
        container['thinkingConfig'] = {'includeThoughts': true, 'thinkingBudget': _budgetFor(c, eff)};
      }
      next[key] = container;
      return next;
    case 'qwen-thinking':
      next['enable_thinking'] = !off;
      if (off) {
        next.remove('thinking_budget');
      } else {
        next['thinking_budget'] = _budgetFor(c, eff);
      }
      return next;
    case 'doubao-thinking':
    case 'zai-thinking':
      if (off) {
        next['thinking'] = {'type': 'disabled'};
        next.remove('reasoning_effort');
        return next;
      }
      next['thinking'] = {'type': 'enabled'};
      if (c.kind == 'levels') {
        final e = _effortFor(c, level);
        if (e != null) next['reasoning_effort'] = e;
      }
      return next;
    case 'generic-thinking':
      next['enable_thinking'] = !off;
      if (off) {
        next.remove('thinking_budget');
      } else if (c.kind == 'budget') {
        next['thinking_budget'] = _budgetFor(c, eff);
      }
      return next;
  }
  return body;
}
