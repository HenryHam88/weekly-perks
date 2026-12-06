// v0.1.1 → v0.1.2 的 AI 设置迁移：旧「服务商 + 三个用途（联网 / 整理 / 识图）」→ Proma 式「渠道 + 模型 + 搜索服务链」。
import 'dart:convert';

import 'channels.dart';
import 'search/search.dart';

/// 功能选用的模型（Proma 的 {channelId, modelId}）。
class ModelRef {
  final String channelId;
  final String modelId;
  const ModelRef(this.channelId, this.modelId);
  Map<String, dynamic> toJson() => {'channelId': channelId, 'modelId': modelId};
  static ModelRef? fromJson(Object? j) {
    if (j is! Map) return null;
    final c = '${j['channelId'] ?? ''}', m = '${j['modelId'] ?? ''}';
    return c.isEmpty || m.isEmpty ? null : ModelRef(c, m);
  }
}

class MigrationResult {
  final List<Channel> channels;
  final Map<String, String> channelKeys;
  final List<SearchServiceStored> services;
  final Map<String, String> searchKeys;
  final Map<String, ModelRef> features;
  final Map<String, String> thinking;
  final bool recWeb;
  final String? notice;
  const MigrationResult({
    required this.channels,
    required this.channelKeys,
    required this.services,
    required this.searchKeys,
    required this.features,
    required this.thinking,
    required this.recWeb,
    this.notice,
  });
}

Map<String, dynamic> _obj(String? s) {
  if (s == null) return {};
  try {
    final v = jsonDecode(s);
    return v is Map ? v.cast<String, dynamic>() : {};
  } catch (_) {
    return {};
  }
}

String _host(String url) => (Uri.tryParse(url.trim())?.host ?? '').toLowerCase();

/// 旧服务商 → 渠道的供应商类型与地址。
(String, String) mapLegacyProvider(String kind, String baseUrl) {
  final host = _host(baseUrl);
  switch (kind) {
    case 'deepseek':
      if (host.isEmpty || host == 'api.deepseek.com') return ('deepseek', providerDefaultUrls['deepseek']!);
      return ('custom', migrateCompatibleChannelBaseUrl(baseUrl, 'custom'));
    case 'kimi':
      if (host == 'api.moonshot.cn') return ('kimi-api', 'https://api.moonshot.cn/anthropic');
      if (host == 'api.moonshot.ai') return ('kimi-api', 'https://api.moonshot.ai/anthropic');
      return ('custom', migrateCompatibleChannelBaseUrl(baseUrl, 'custom'));
    case 'qwen':
      return ('qwen', baseUrl.trim().isEmpty ? providerDefaultUrls['qwen']! : baseUrl.trim());
    case 'zhipu':
      return ('zhipu', baseUrl.trim().isEmpty ? providerDefaultUrls['zhipu']! : baseUrl.trim());
    case 'doubao':
      return ('doubao-api', baseUrl.trim().isEmpty ? providerDefaultUrls['doubao-api']! : baseUrl.trim());
    default: // xai / siliconflow / openrouter / ollama / custom：OpenAI Chat Completions（自定义地址）
      return ('custom', migrateCompatibleChannelBaseUrl(baseUrl, 'custom'));
  }
}

String _level(String? old) {
  switch (old) {
    case 'none':
    case 'off':
      return 'off';
    case 'minimal':
    case 'low':
    case 'medium':
    case 'high':
    case 'xhigh':
    case 'max':
      return old!;
  }
  return '';
}

/// [oldKeys]：旧服务商 id → API Key。[services]：迁移前的搜索服务链（通常是默认的 DeepSeek / 博查 / Tavily）。
MigrationResult migrateV011({
  required String? providersJson,
  required Map<String, String> oldKeys,
  String? useGeneral,
  String? useVision,
  String? useWeb,
  String? webCfg,
  String? reasoningJson,
  required List<SearchServiceStored> services,
}) {
  final channels = <Channel>[];
  final keys = <String, String>{};
  final oldById = <String, Map<String, dynamic>>{};
  List raw = const [];
  try {
    final v = jsonDecode(providersJson ?? '[]');
    if (v is List) raw = v;
  } catch (_) {}
  for (final x in raw.whereType<Map>()) {
    final p = x.cast<String, dynamic>();
    final id = '${p['id'] ?? ''}';
    if (id.isEmpty) continue;
    oldById[id] = p;
    final kind = '${p['kind'] ?? 'custom'}';
    final base = '${p['baseUrl'] ?? ''}';
    final (provider, url) = mapLegacyProvider(kind, base);
    final names = p['modelNames'] is Map ? (p['modelNames'] as Map).cast<String, dynamic>() : const <String, dynamic>{};
    final vision = {for (final m in (p['visionModels'] as List?) ?? const []) '$m'};
    final models = <ChannelModel>[];
    for (final m in (p['models'] as List?) ?? const []) {
      final mid = '$m'.trim();
      if (mid.isEmpty || models.any((e) => e.id == mid)) continue;
      final n = '${names[mid] ?? ''}'.trim();
      models.add(ChannelModel(id: mid, name: n.isEmpty ? mid : n, enabled: true, source: 'manual', vision: vision.contains(mid) || guessVision(mid)));
    }
    channels.add(
      Channel(
        id: id,
        name: '${p['name'] ?? ''}'.trim().isEmpty ? providerLabel(provider) : '${p['name']}'.trim(),
        provider: provider,
        baseUrl: url,
        models: models,
      ),
    );
    final k = oldKeys[id] ?? '';
    if (k.isNotEmpty) keys[id] = k;
  }

  final features = <String, ModelRef>{};
  final thinking = <String, String>{};
  final reasoning = _obj(reasoningJson);
  for (final (use, json) in [('general', useGeneral), ('vision', useVision)]) {
    final c = _obj(json);
    final pid = '${c['providerId'] ?? ''}', mid = '${c['modelId'] ?? ''}';
    if (pid.isEmpty || mid.isEmpty || !channels.any((ch) => ch.id == pid)) continue;
    features[use] = ModelRef(pid, mid);
    final ch = channels.firstWhere((ch) => ch.id == pid);
    if (ch.model(mid) == null) ch.models.add(ChannelModel(id: mid, name: mid, source: 'manual', vision: guessVision(mid)));
    final lv = _level(reasoning['$use|$pid|$mid'] as String?);
    if (lv.isNotEmpty) thinking[use] = lv;
  }

  final outServices = [for (final s in services) s.copy()];
  final searchKeys = <String, String>{};
  String? notice;
  var recWeb = false;
  final w = _obj(useWeb);
  final wPid = '${w['providerId'] ?? ''}', wMid = '${w['modelId'] ?? ''}';
  if (wPid.isNotEmpty && wMid.isNotEmpty) {
    recWeb = true;
    final p = oldById[wPid];
    final method = '${_obj(webCfg)['method'] ?? 'auto'}';
    final kind = '${p?['kind'] ?? ''}';
    final base = '${p?['baseUrl'] ?? ''}';
    final name = '${p?['name'] ?? ''}'.trim();
    final deepseekish =
        p != null &&
        (method == 'deepseek' ||
            kind == 'deepseek' ||
            _host(base).contains('deepseek') ||
            wMid.toLowerCase().contains('deepseek') ||
            name.toLowerCase().contains('deepseek'));
    if (deepseekish) {
      final official = _host(base).isEmpty || _host(base).endsWith('deepseek.com');
      String? dsBase;
      if (!official) {
        try {
          dsBase = normalizeDeepSeekBase(base);
        } catch (_) {
          dsBase = null;
        }
      }
      if (official || dsBase != null) {
        final id = 'deepseek-migrated';
        outServices.insert(
          0,
          SearchServiceStored(id: id, kind: 'deepseek', name: name.isEmpty || name == 'DeepSeek' ? null : name, enabled: true, baseUrl: dsBase),
        );
        // 中转站必须用它自己的 Key；官方地址留空，自动复用官方 DeepSeek 渠道的 Key
        if (!official && (oldKeys[wPid] ?? '').isNotEmpty) searchKeys[id] = oldKeys[wPid]!;
      } else {
        notice = '旧版的「联网搜索」（${name.isEmpty ? wPid : name} · $wMid）地址无效，没有转换。请到「AI 模型 → 联网搜索」添加搜索服务。';
      }
    } else {
      notice =
          '旧版的「联网搜索」（${name.isEmpty ? wPid : name} · $wMid）是一个模型槽位，新版改成和 Proma 一样：模型自己调用 WebSearch / WebFetch，'
          '搜索由「联网搜索」里的搜索服务完成。这个槽位没法直接转换，已移除；请到「AI 模型 → 联网搜索」添加搜索服务（如 DeepSeek 搜索、博查），或把整理模型换成官方 DeepSeek（自带联网）。';
    }
  }
  return MigrationResult(
    channels: channels,
    channelKeys: keys,
    services: outServices,
    searchKeys: searchKeys,
    features: features,
    thinking: thinking,
    recWeb: recWeb,
    notice: notice,
  );
}
