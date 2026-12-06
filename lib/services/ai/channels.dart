// 渠道（供应商连接）与模型：照搬 Proma `packages/shared/src/types/channel.ts`、
// `apps/electron/src/main/lib/channel-manager.ts` 与 `packages/core/src/providers/url-utils.ts`。
import 'thinking.dart';

/// 本 App 支持的供应商类型（Proma 的 PROVIDER_OPTIONS 去掉了 OAuth 订阅类、OpenAI Responses 与 Google 原生协议，见 docs/proma对照清单.md）。
const providerOptions = [
  'anthropic',
  'anthropic-compatible',
  'openai',
  'deepseek',
  'kimi-api',
  'kimi-coding',
  'zhipu',
  'zhipu-coding',
  'doubao-api',
  'minimax',
  'qwen',
  'qwen-token-plan',
  'xiaomi',
  'xiaomi-token-plan',
  'custom',
];

const providerLabels = {
  'anthropic': 'Anthropic',
  'anthropic-compatible': 'Anthropic 兼容格式',
  'openai': 'OpenAI',
  'openai-responses': 'OpenAI Responses 格式',
  'deepseek': 'DeepSeek',
  'google': 'Google',
  'kimi-api': 'Kimi API',
  'kimi-coding': 'Kimi Coding Plan',
  'zhipu': '智谱 AI',
  'zhipu-coding': '智谱 Coding Plan',
  'zhipu-coding-team': '智谱 Coding Plan 团队版',
  'minimax': 'MiniMax (API&编程包)',
  'doubao-api': '火山引擎 API',
  'qwen': '通义千问',
  'qwen-anthropic': '通义千问 (Anthropic)',
  'qwen-token-plan': '通义千问 Token Plan',
  'xiaomi': '小米 MiMo (API)',
  'xiaomi-token-plan': '小米 MiMo Token Plan',
  'custom': 'OpenAI Chat Completions（自定义地址）',
};

const providerDefaultUrls = {
  'anthropic': 'https://api.anthropic.com',
  'anthropic-compatible': '',
  'openai': 'https://api.openai.com/v1',
  'openai-responses': 'https://api.openai.com/v1',
  'deepseek': 'https://api.deepseek.com/anthropic',
  'google': 'https://generativelanguage.googleapis.com',
  'kimi-api': 'https://api.moonshot.cn/anthropic',
  'kimi-coding': 'https://api.kimi.com/coding/v1',
  'zhipu': 'https://open.bigmodel.cn/api/paas/v4',
  'zhipu-coding': 'https://open.bigmodel.cn/api/anthropic',
  'zhipu-coding-team': 'https://open.bigmodel.cn/api/anthropic',
  'minimax': 'https://api.minimaxi.com/anthropic',
  'doubao-api': 'https://ark.cn-beijing.volces.com/api/v3',
  'qwen': 'https://dashscope.aliyuncs.com/compatible-mode/v1',
  'qwen-anthropic': 'https://dashscope.aliyuncs.com/apps/anthropic',
  'qwen-token-plan': 'https://token-plan.cn-beijing.maas.aliyuncs.com/apps/anthropic/v1/messages',
  'xiaomi': 'https://api.xiaomimimo.com/anthropic',
  'xiaomi-token-plan': 'https://token-plan-cn.xiaomimimo.com/anthropic',
  'custom': '',
};

String providerLabel(String p) => providerLabels[p] ?? p;

/// 走 Anthropic Messages 协议（其余走 OpenAI Chat Completions）。
bool isAnthropicProtocol(String provider) => anthropicProtocolProviders.contains(provider);

class ChannelModel {
  String id;
  String name;
  bool enabled;

  /// manual = 手动添加；fetched = 从供应商拉取（null 视为非手动）
  String? source;
  ModelThinkingConfig? thinking;

  /// 本 App 扩展：识图功能只能选标了「能看图」的模型（Proma 没有这个字段）。
  bool vision;
  ChannelModel({required this.id, required this.name, this.enabled = true, this.source, this.thinking, this.vision = false});

  ChannelModel copy() => ChannelModel(id: id, name: name, enabled: enabled, source: source, thinking: thinking, vision: vision);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'enabled': enabled,
    if (source != null) 'source': source,
    if (thinking != null) 'thinking': thinking!.toJson(),
    if (vision) 'vision': true,
  };

  factory ChannelModel.fromJson(Map j) => ChannelModel(
    id: '${j['id'] ?? ''}',
    name: '${j['name'] ?? j['id'] ?? ''}',
    enabled: j['enabled'] != false,
    source: j['source'] == 'manual' || j['source'] == 'fetched' ? j['source'] as String : null,
    thinking: ModelThinkingConfig.fromJson(j['thinking']),
    vision: j['vision'] == true,
  );
}

class Channel {
  String id;
  String name;
  String provider;
  String baseUrl;
  List<ChannelModel> models;
  bool enabled;
  int createdAt;
  int updatedAt;
  Channel({
    required this.id,
    required this.name,
    required this.provider,
    required this.baseUrl,
    List<ChannelModel>? models,
    this.enabled = true,
    int? createdAt,
    int? updatedAt,
  }) : models = models ?? [],
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  Channel copy() => Channel(
    id: id,
    name: name,
    provider: provider,
    baseUrl: baseUrl,
    models: [for (final m in models) m.copy()],
    enabled: enabled,
    createdAt: createdAt,
    updatedAt: updatedAt,
  );

  ChannelModel? model(String? id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'provider': provider,
    'baseUrl': baseUrl,
    'models': [for (final m in models) m.toJson()],
    'enabled': enabled,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory Channel.fromJson(Map j) => Channel(
    id: '${j['id']}',
    name: '${j['name'] ?? ''}',
    provider: '${j['provider'] ?? 'custom'}',
    baseUrl: '${j['baseUrl'] ?? ''}',
    models: [
      for (final m in (j['models'] as List?) ?? const [])
        if (m is Map) ChannelModel.fromJson(m),
    ],
    enabled: j['enabled'] != false,
    createdAt: (j['createdAt'] as num?)?.toInt(),
    updatedAt: (j['updatedAt'] as num?)?.toInt(),
  );
}

// ===== 预设模型 =====

List<ChannelModel> _m(List<(String, String, bool)> l) => [for (final x in l) ChannelModel(id: x.$1, name: x.$2, enabled: x.$3)];

List<ChannelModel> deepseekPresetModels() => _m([
  ('deepseek-v4-pro', 'DeepSeek V4 Pro', true),
  ('deepseek-v4-flash', 'DeepSeek V4 Flash', true),
  ('deepseek-flash', 'DeepSeek Flash', true),
  ('deepseek-v4-flash-vision-exp', 'DeepSeek V4 Flash Vision Exp', true),
]);
List<ChannelModel> kimiPresetModels() => _m([('kimi-k3', 'Kimi K3', true), ('kimi-k2.6', 'Kimi K2.6', true)]);
List<ChannelModel> xiaomiPresetModels() => _m([
  ('mimo-v2.6-pro', 'MiMo V2.6 Pro', true),
  ('mimo-v2.6-flash', 'MiMo V2.6 Flash', true),
  ('mimo-v2.6-pro-ultraspeed', 'MiMo V2.6 Pro UltraSpeed', false),
]);
List<ChannelModel> qwenTokenPlanPresetModels() => _m([
  ('qwen3.8-max-preview', 'Qwen3.8 Max Preview', true),
  ('qwen3.7-max', 'Qwen3.7 Max', true),
  ('qwen3.7-flash', 'Qwen3.7 Flash', true),
  ('qwen3.6-flash', 'Qwen3.6 Flash', true),
]);

/// 表单里切换供应商、且还没有模型时自动填入的预设（ChannelForm handleProviderChange）。
List<ChannelModel> providerChangePresetModels(String p) {
  final l = switch (p) {
    'deepseek' => deepseekPresetModels(),
    'kimi-api' => kimiPresetModels(),
    'kimi-coding' => _m([('k3', 'Kimi K3', true), ('kimi-for-coding', 'Kimi for Coding', true)]),
    'zhipu' || 'zhipu-coding' || 'zhipu-coding-team' => _m([
      ('glm-5.3', 'GLM-5.3', true),
      ('glm-5.3-flash', 'GLM-5.3-Flash', true),
      ('glm-5.3-flashx', 'GLM-5.3-FlashX', true),
      ('glm-5.1', 'GLM-5.1', false),
    ]),
    'minimax' => _m([('MiniMax-M3', 'MiniMax-M3', true), ('MiniMax-M2.7', 'MiniMax-M2.7', true)]),
    'xiaomi' || 'xiaomi-token-plan' => xiaomiPresetModels(),
    'qwen-anthropic' => _m([('qwen3.7-max', 'Qwen3.7 Max', true), ('qwen3.7-plus', 'Qwen3.7 Plus', true)]),
    'qwen-token-plan' => qwenTokenPlanPresetModels(),
    _ => <ChannelModel>[],
  };
  for (final m in l) {
    m.vision = guessVision(m.id);
  }
  return l;
}

/// 用 messages 端点测试连接的供应商及其预设模型（PROVIDER_TEST_MODEL_PRESETS）。
const providerTestModelPresets = {
  'deepseek': ['deepseek-v4-pro', 'deepseek-v4-flash', 'deepseek-flash', 'deepseek-v4-flash-vision-exp'],
  'kimi-api': ['kimi-k3', 'kimi-k2.6'],
  'xiaomi': ['mimo-v2.6-pro', 'mimo-v2.6-flash', 'mimo-v2.6-pro-ultraspeed'],
  'xiaomi-token-plan': ['mimo-v2.6-pro', 'mimo-v2.6-flash', 'mimo-v2.6-pro-ultraspeed'],
  'qwen-token-plan': ['qwen3.8-max-preview', 'qwen3.7-max', 'qwen3.7-flash', 'qwen3.6-flash'],
};

String? resolveDirectTestModelId(String provider, List<ChannelModel> models) {
  final presets = providerTestModelPresets[provider];
  if (presets == null) return null;
  for (final m in models) {
    if (m.enabled) return m.id;
  }
  if (models.isNotEmpty) return models.first.id;
  return presets.first;
}

/// 一次性模型候选更新（PRESET_MODEL_CANDIDATE_UPDATES，去掉了本 App 不支持的 Codex 条目）。
final presetModelCandidateUpdates = <(String, Map<String, List<(String, String, bool)>>)>[
  (
    'deepseek-flash-v1',
    {
      'deepseek': [('deepseek-flash', 'DeepSeek Flash', false)],
    },
  ),
  (
    'model-candidates-v3',
    {
      'deepseek': [('deepseek-v4-flash-vision-exp', 'DeepSeek V4 Flash Vision Exp', false)],
      'zhipu': [('glm-5.3', 'GLM-5.3', false), ('glm-5.3-flash', 'GLM-5.3-Flash', false)],
      'zhipu-coding': [('glm-5.3', 'GLM-5.3', false), ('glm-5.3-flash', 'GLM-5.3-Flash', false)],
    },
  ),
  (
    'model-candidates-v4',
    {
      'zhipu': [('glm-5.3-flashx', 'GLM-5.3-FlashX', false)],
      'zhipu-coding': [('glm-5.3-flashx', 'GLM-5.3-FlashX', false)],
    },
  ),
  (
    'xiaomi-mimo-v2-6-v1',
    {
      'xiaomi': [
        ('mimo-v2.6-pro', 'MiMo V2.6 Pro', true),
        ('mimo-v2.6-flash', 'MiMo V2.6 Flash', true),
        ('mimo-v2.6-pro-ultraspeed', 'MiMo V2.6 Pro UltraSpeed', false),
      ],
      'xiaomi-token-plan': [
        ('mimo-v2.6-pro', 'MiMo V2.6 Pro', true),
        ('mimo-v2.6-flash', 'MiMo V2.6 Flash', true),
        ('mimo-v2.6-pro-ultraspeed', 'MiMo V2.6 Pro UltraSpeed', false),
      ],
    },
  ),
];

/// 应用尚未执行的候选更新；返回是否有改动。
bool applyPresetModelCandidateUpdates(List<Channel> channels, Set<String> applied) {
  var changed = false;
  for (final u in presetModelCandidateUpdates) {
    if (applied.contains(u.$1)) continue;
    for (final ch in channels) {
      final cands = u.$2[ch.provider] ?? const [];
      if (cands.isEmpty) continue;
      final existing = {for (final m in ch.models) m.id.trim().toLowerCase()};
      for (final c in cands) {
        if (existing.contains(c.$1.toLowerCase())) continue;
        ch.models.add(ChannelModel(id: c.$1, name: c.$2, enabled: c.$3));
        changed = true;
      }
    }
    applied.add(u.$1);
    changed = true;
  }
  return changed;
}

/// 拉取结果合并（ChannelForm.fetchAvailableModels）：
/// - source==manual 的模型一律保留（即便不在新结果里）
/// - 在新结果里也存在的旧模型保留 enabled 状态（以及本 App 的「能看图」标记与思考声明）
/// - 新出现的模型默认未启用
/// - 既不在新结果里、也不是手动添加的旧模型一律丢弃
List<ChannelModel> mergeFetchedModels(List<ChannelModel> prev, List<ChannelModel> fetched) {
  final fetchedIds = {for (final m in fetched) m.id};
  final manualKept = [
    for (final m in prev)
      if (m.source == 'manual' && !fetchedIds.contains(m.id)) m,
  ];
  final merged = <ChannelModel>[];
  for (final m in fetched) {
    ChannelModel? old;
    for (final p in prev) {
      if (p.id == m.id) {
        old = p;
        break;
      }
    }
    merged.add(
      old != null
          ? ChannelModel(id: m.id, name: m.name, enabled: old.enabled, source: m.source, thinking: old.thinking, vision: old.vision)
          : (m.copy()..enabled = false),
    );
  }
  return [...manualKept, ...merged];
}

/// 手动添加：{id, name: name||id, enabled: true, source: 'manual'}；重复 id 返回 null。
ChannelModel? manualModel(List<ChannelModel> models, String id, String name) {
  final i = id.trim();
  if (i.isEmpty || models.any((m) => m.id == i)) return null;
  final n = name.trim();
  return ChannelModel(id: i, name: n.isEmpty ? i : n, enabled: true, source: 'manual', vision: guessVision(i));
}

/// 按名字猜能不能看图（本 App 扩展，用作「能看图」开关的默认值）。
bool guessVision(String model) {
  final id = model.trim().toLowerCase();
  if (id.isEmpty) return false;
  if (RegExp(r'deepseek-flash($|[-.])|deepseek-v4-flash|deepseek-vl|flash-vision').hasMatch(id)) return true;
  if (RegExp(r'(^|[-./_])(vl|vision|omni)($|[-./_])').hasMatch(id)) return true;
  if (id.contains('gpt-4o') || id.contains('gpt-4.1') || (id.startsWith('gpt-5') && !id.contains('gpt-5-chat'))) return true;
  if (RegExp(r'claude-(3|4|sonnet|haiku|opus)').hasMatch(id)) return true;
  if (RegExp(r'grok-(4|imagine)').hasMatch(id) || id.contains('grok-vision')) return true;
  if (id.startsWith('gemini')) return true;
  if (RegExp(r'qwen[\d.]*-?vl|qvq|kimi-k2\.[5-9]|kimi-k3|kimi-latest|moonshot-v1-[0-9]+k-vision|glm-[\d.]+v|doubao-seed|doubao-1[.-]5-vision|mimo-v2')
      .hasMatch(id)) {
    return true;
  }
  return false;
}

// ===== URL 工具 =====

String _trimTrailingPathSlash(String raw) {
  final t = raw.trim();
  final i = t.indexOf(RegExp(r'[?#]'));
  if (i == -1) return t.replaceAll(RegExp(r'/+$'), '');
  return '${t.substring(0, i).replaceAll(RegExp(r'/+$'), '')}${t.substring(i)}';
}

bool _hasPathSuffix(String raw, String suffix) {
  final u = Uri.tryParse(raw.trim());
  if (u != null && u.hasScheme) return u.path.replaceAll(RegExp(r'/+$'), '').endsWith(suffix);
  final w = raw.trim().split(RegExp(r'[?#]')).first;
  return w.replaceAll(RegExp(r'/+$'), '').endsWith(suffix);
}

String _replacePathSuffix(String raw, String suffix, String replacement) {
  final t = raw.trim();
  final i = t.indexOf(RegExp(r'[?#]'));
  final path = (i == -1 ? t : t.substring(0, i)).replaceAll(RegExp(r'/+$'), '');
  final tail = i == -1 ? '' : t.substring(i);
  if (!path.endsWith(suffix)) return _trimTrailingPathSlash(t);
  return '${path.substring(0, path.length - suffix.length)}$replacement$tail';
}

String normalizeBaseUrl(String b) => b.trim().replaceAll(RegExp(r'/+$'), '');

String normalizeAnthropicBaseUrl(String baseUrl) {
  var url = baseUrl.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/messages$'), '');
  if (!RegExp(r'/v\d+$').hasMatch(url)) {
    final u = Uri.tryParse(url);
    if (u == null || !u.hasScheme) {
      url = '$url/v1';
    } else if (u.path == '/' || u.path.isEmpty) {
      url = '$url/v1';
    }
  }
  return url;
}

String normalizeVersionedAnthropicBaseUrl(String baseUrl) {
  var url = baseUrl.trim().replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/messages$'), '');
  if (!RegExp(r'/v\d+$').hasMatch(url)) url = '$url/v1';
  return url;
}

const _versionedAnthropicProviders = {
  'minimax',
  'xiaomi',
  'xiaomi-token-plan',
  'qwen-anthropic',
  'qwen-token-plan',
  'zhipu-coding',
  'zhipu-coding-team',
  'deepseek',
  'kimi-api',
  'kimi-coding',
};

String normalizeAnthropicProviderUrl(String baseUrl, String provider) =>
    _versionedAnthropicProviders.contains(provider) ? normalizeVersionedAnthropicBaseUrl(baseUrl) : normalizeAnthropicBaseUrl(baseUrl);

String _origin(String url) {
  final u = Uri.parse(url.trim());
  return '${u.scheme}://${u.host}${u.hasPort && u.port != (u.scheme == 'https' ? 443 : 80) ? ':${u.port}' : ''}';
}

String resolveAnthropicMessagesUrl(String baseUrl, String provider) {
  if (provider == 'anthropic-compatible') return _trimTrailingPathSlash(baseUrl);
  if (provider == 'xiaomi' || provider == 'xiaomi-token-plan') return '${_origin(baseUrl)}/anthropic/v1/messages';
  if (_hasPathSuffix(baseUrl, '/messages')) return _trimTrailingPathSlash(baseUrl);
  return '${normalizeAnthropicProviderUrl(baseUrl, provider)}/messages';
}

String resolveAnthropicModelsUrl(String baseUrl, String provider) {
  if (_hasPathSuffix(baseUrl, '/messages')) return _replacePathSuffix(baseUrl, '/messages', '/models');
  return '${normalizeAnthropicProviderUrl(baseUrl, provider)}/models';
}

String resolveOpenAIChatCompletionsUrl(String baseUrl) {
  if (_hasPathSuffix(baseUrl, '/chat/completions')) return _trimTrailingPathSlash(baseUrl);
  return '${normalizeBaseUrl(baseUrl)}/chat/completions';
}

String resolveOpenAIModelsUrl(String baseUrl) {
  if (_hasPathSuffix(baseUrl, '/chat/completions')) return _replacePathSuffix(baseUrl, '/chat/completions', '/models');
  if (_hasPathSuffix(baseUrl, '/responses')) return _replacePathSuffix(baseUrl, '/responses', '/models');
  return '${normalizeBaseUrl(baseUrl)}/models';
}

String resolveDeepSeekModelsUrl(String baseUrl) => '${_origin(baseUrl)}/models';
String resolveKimiModelsUrl(String baseUrl) => '${_origin(baseUrl)}/v1/models';

/// 「预览：…」里显示的请求地址。
String buildPreviewUrl(String baseUrl, String provider) =>
    isAnthropicProtocol(provider) ? resolveAnthropicMessagesUrl(baseUrl, provider) : resolveOpenAIChatCompletionsUrl(baseUrl);

/// 旧版通用兼容渠道的 Base URL 迁移成完整请求地址（migrateCompatibleChannelBaseUrl）。
String migrateCompatibleChannelBaseUrl(String baseUrl, String provider) {
  final t = baseUrl.trim();
  if (t.isEmpty) return baseUrl;
  if (provider == 'custom') {
    if (_hasPathSuffix(t, '/chat/completions')) return _trimTrailingPathSlash(t);
    return '${normalizeBaseUrl(t)}/chat/completions';
  }
  if (provider == 'anthropic-compatible') {
    if (_hasPathSuffix(t, '/messages')) return _trimTrailingPathSlash(t);
    return '${normalizeVersionedAnthropicBaseUrl(t)}/messages';
  }
  return baseUrl;
}

/// 填的地址不是该供应商的官方默认地址 → 第三方中转站。
bool isThirdPartyBaseUrl(String provider, String baseUrl) {
  final n = normalizeBaseUrl(baseUrl);
  return n.isNotEmpty && n != normalizeBaseUrl(providerDefaultUrls[provider] ?? '');
}

String urlInputLabel(String provider) => provider == 'custom' || provider == 'anthropic-compatible' ? '请求地址' : 'Base URL';

String urlInputPlaceholder(String provider) {
  if (provider == 'custom') return 'https://api.example.com/v2（Chat 按原样请求）';
  if (provider == 'anthropic-compatible') return 'https://api.example.com/v1/messages';
  return 'https://api.example.com';
}

/// 官方 DeepSeek 地址（空地址也算）。
bool isOfficialDeepSeekUrl(String? baseUrl) {
  if (baseUrl == null || baseUrl.isEmpty) return true;
  final u = Uri.tryParse(baseUrl);
  if (u == null || u.host.isEmpty) return false;
  return u.host.endsWith('deepseek.com');
}
