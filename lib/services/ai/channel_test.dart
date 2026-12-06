// 连接测试与拉取模型：照搬 Proma channel-manager.ts（testChannelDirect / fetchModels）与 channel-test-error.ts。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'channels.dart';
import 'chat.dart' show appUserAgent;

const channelTestTimeout = Duration(seconds: 15);
const _maxDetail = 500;

const channelErrorLabels = {
  'auth': '认证失败，请检查 API Key',
  'permission': '权限不足，当前 Key 无访问权限',
  'not_found': '资源不存在，请检查 Base URL 或模型',
  'rate_limit': '请求频率受限，请稍后重试',
  'quota': '额度不足，请检查账户余额',
  'bad_request': '请求无效，请检查渠道配置',
  'server': '供应商服务异常，请稍后重试',
  'network': '网络连接失败，请检查网络或代理',
  'timeout': '连接超时，请检查网络或代理',
  'unknown': '连接测试失败',
};

final _authText = RegExp(
  r'invalid[_\s-]?(?:api[_\s-]?)?key|api[_\s-]?key[_\s-]?(?:not[_\s-]?valid|invalid)|incorrect api key|unauthorized|authentication|invalid token|密钥无效|凭证无效|未认证',
  caseSensitive: false,
);
final _quotaText = RegExp(
  r'insufficient[_\s-]?quota|exceeded your current quota|out of credit|billing|payment[_\s-]?required|余额不足|额度不足|欠费|充值',
  caseSensitive: false,
);
final _timeoutText = RegExp(r'timeout|timed out|etimedout|超时', caseSensitive: false);
final _invalidUrlText = RegExp(
  r'invalid url|failed to parse url|unsupported protocol|only absolute urls|invalid protocol|无效的 url|no host specified|unsupported scheme',
  caseSensitive: false,
);

String classifyHttpStatus(int status, [String body = '']) {
  if (status >= 500) return 'server';
  switch (status) {
    case 401:
      return 'auth';
    case 402:
      return 'quota';
    case 403:
      return _authText.hasMatch(body) ? 'auth' : 'permission';
    case 404:
      return 'not_found';
    case 408:
      return 'timeout';
    case 429:
      return _quotaText.hasMatch(body) ? 'quota' : 'rate_limit';
    case 400:
      return _authText.hasMatch(body) ? 'auth' : 'bad_request';
    case 405:
    case 409:
    case 413:
    case 415:
    case 422:
      return 'bad_request';
  }
  return 'unknown';
}

String extractErrorMessage(String bodyText) {
  final t = bodyText.trim();
  if (t.isEmpty) return '';
  try {
    final p = jsonDecode(t);
    if (p is! Map) return t;
    final target = p['error'] is Map ? p['error'] as Map : p;
    String rs(String k) => target[k] is String || target[k] is num ? '${target[k]}' : '';
    final m = rs('message');
    if (m.isNotEmpty) return m;
    final code = [rs('code'), rs('type'), rs('status')].firstWhere((x) => x.isNotEmpty, orElse: () => '');
    return code.isNotEmpty ? code : t;
  } catch (_) {
    return t;
  }
}

/// 脱敏（Bearer / sk- / key=…）、压缩空白、截断到 500 字。
String? summarizeDetail(String text) {
  var s = text
      .replaceAll(RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false), 'Bearer [REDACTED]')
      .replaceAll(RegExp(r'\bsk-[A-Za-z0-9_-]{8,}\b', caseSensitive: false), '[REDACTED]')
      .replaceAllMapped(
        RegExp(r'''(["']?(?:api[_-]?key|x-api-key|access[_-]?token|token|authorization|key)["']?\s*[:=]\s*["']?)[^"',&\s}]+''', caseSensitive: false),
        (m) => '${m.group(1)}[REDACTED]',
      );
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return null;
  return s.length > _maxDetail ? '${s.substring(0, _maxDetail)}…' : s;
}

class ChannelTestResult {
  final bool success;
  final String message;
  final String? errorType;
  final int? statusCode;
  final String? detail;
  const ChannelTestResult(this.success, this.message, {this.errorType, this.statusCode, this.detail});
}

ChannelTestResult buildFailure(String type, String detail, [int? status]) {
  final summary = summarizeDetail(detail);
  return ChannelTestResult(
    false,
    '${channelErrorLabels[type]}${status == null ? '' : ' ($status)'}${summary != null ? '：$summary' : ''}',
    errorType: type,
    statusCode: status,
    detail: summary,
  );
}

ChannelTestResult normalizeHttpResponse(int status, String body, [String reason = '']) {
  if (status >= 200 && status < 300) return const ChannelTestResult(true, '连接成功');
  final b = body.length > 16384 ? body.substring(0, 16384) : body;
  final type = classifyHttpStatus(status, b);
  final detail = extractErrorMessage(b);
  return buildFailure(type, detail.isNotEmpty ? detail : reason, status);
}

ChannelTestResult normalizeRequestError(Object error) {
  final detail = error is http.ClientException ? error.message : '$error';
  if (error is TimeoutException || _timeoutText.hasMatch(detail)) return buildFailure('timeout', detail);
  if (error is FormatException || error is ArgumentError || _invalidUrlText.hasMatch(detail)) return buildFailure('bad_request', detail);
  if (error is SocketException) return buildFailure('network', detail);
  return buildFailure('network', detail);
}

String inferProviderFromBaseUrl(String provider, String baseUrl) {
  final h = Uri.tryParse(baseUrl.trim())?.host ?? '';
  if (h == 'token-plan.cn-beijing.maas.aliyuncs.com') return 'qwen-token-plan';
  if (h.startsWith('token-plan-') && h.endsWith('.xiaomimimo.com')) return 'xiaomi-token-plan';
  if (h == 'api.xiaomimimo.com') return 'xiaomi';
  if (h == 'api.moonshot.cn' || h == 'api.moonshot.ai') return 'kimi-api';
  return provider;
}

Map<String, String> _anthropicListHeaders(String provider, String apiKey) {
  final h = {'anthropic-version': '2023-06-01'};
  if (provider == 'kimi-coding' || provider == 'zhipu-coding' || provider == 'zhipu-coding-team') {
    return {...h, 'Authorization': 'Bearer $apiKey', 'User-Agent': appUserAgent};
  }
  if (provider == 'xiaomi-token-plan') return {...h, 'Authorization': 'Bearer $apiKey', 'User-Agent': appUserAgent};
  if (provider == 'minimax' || provider == 'qwen-anthropic') return {...h, 'Authorization': 'Bearer $apiKey'};
  return {...h, 'x-api-key': apiKey, 'Authorization': 'Bearer $apiKey'};
}

Future<http.Response> _get(http.Client c, String url, Map<String, String> headers) => c.get(Uri.parse(url), headers: headers).timeout(channelTestTimeout);

Future<http.Response> _post(http.Client c, String url, Map<String, String> headers, Object body) =>
    c.post(Uri.parse(url), headers: headers, body: jsonEncode(body)).timeout(channelTestTimeout);

String _text(http.Response r) => utf8.decode(r.bodyBytes, allowMalformed: true);

Future<ChannelTestResult> _messagesPing(http.Client c, String url, Map<String, String> headers, String model) async {
  final r = await _post(
    c,
    url,
    {'anthropic-version': '2023-06-01', 'content-type': 'application/json', ...headers},
    {
      'model': model,
      'max_tokens': 8,
      'messages': [
        {'role': 'user', 'content': 'ping'},
      ],
    },
  );
  return normalizeHttpResponse(r.statusCode, _text(r), r.reasonPhrase ?? '');
}

/// 测试连接（表单当前值，无需先保存）。OpenAI 类：GET /models（0 Token）；DeepSeek / Kimi / 小米 / Token Plan：messages 发 8 Token 的 ping。
Future<ChannelTestResult> testChannelDirect(
  http.Client c, {
  required String provider,
  required String baseUrl,
  required String apiKey,
  String? modelId,
  void Function()? onRequest,
}) async {
  final p = inferProviderFromBaseUrl(provider, baseUrl);
  try {
    onRequest?.call();
    String pick(List<String> presets) => (modelId ?? '').trim().isNotEmpty ? modelId!.trim() : presets.first;
    switch (p) {
      case 'deepseek':
        return await _messagesPing(c, resolveAnthropicMessagesUrl(baseUrl, 'deepseek'), {
          'x-api-key': apiKey,
          'Authorization': 'Bearer $apiKey',
        }, pick(providerTestModelPresets['deepseek']!));
      case 'kimi-api':
        return await _messagesPing(c, resolveAnthropicMessagesUrl(baseUrl, 'kimi-api'), {
          'x-api-key': apiKey,
          'Authorization': 'Bearer $apiKey',
        }, pick(providerTestModelPresets['kimi-api']!));
      case 'xiaomi':
        return await _messagesPing(c, resolveAnthropicMessagesUrl(baseUrl, 'xiaomi'), {'api-key': apiKey}, pick(providerTestModelPresets['xiaomi']!));
      case 'xiaomi-token-plan':
        return await _messagesPing(c, resolveAnthropicMessagesUrl(baseUrl, 'xiaomi-token-plan'), {
          'Authorization': 'Bearer $apiKey',
          'User-Agent': appUserAgent,
        }, pick(providerTestModelPresets['xiaomi-token-plan']!));
      case 'qwen-token-plan':
        return await _messagesPing(c, resolveAnthropicMessagesUrl(baseUrl, 'qwen-token-plan'), {
          'Authorization': 'Bearer $apiKey',
          'User-Agent': appUserAgent,
        }, pick(providerTestModelPresets['qwen-token-plan']!));
      case 'anthropic':
      case 'anthropic-compatible':
      case 'kimi-coding':
      case 'zhipu-coding':
      case 'zhipu-coding-team':
      case 'minimax':
      case 'qwen-anthropic':
        final r = await _get(c, resolveAnthropicModelsUrl(baseUrl, p), _anthropicListHeaders(p, apiKey));
        return normalizeHttpResponse(r.statusCode, _text(r), r.reasonPhrase ?? '');
      case 'openai':
      case 'openai-responses':
      case 'zhipu':
      case 'doubao-api':
      case 'qwen':
      case 'custom':
        final r = await _get(c, resolveOpenAIModelsUrl(baseUrl), {'Authorization': 'Bearer $apiKey'});
        return normalizeHttpResponse(r.statusCode, _text(r), r.reasonPhrase ?? '');
    }
    return ChannelTestResult(false, '不支持的提供商: $p');
  } catch (e) {
    return normalizeRequestError(e);
  }
}

class FetchModelsResult {
  final bool success;
  final String message;
  final List<ChannelModel> models;
  const FetchModelsResult(this.success, this.message, this.models);
}

FetchModelsResult _preset(String name, List<ChannelModel> models) => FetchModelsResult(true, '$name 未开放模型列表端点，已加载 ${models.length} 个预设模型', models);

List<ChannelModel> _parseIds(String body, {bool displayName = false, bool sort = true}) {
  final d = jsonDecode(body);
  final items = d is Map && d['data'] is List ? d['data'] as List : const [];
  final out = [
    for (final it in items.whereType<Map>())
      if ('${it['id'] ?? ''}'.isNotEmpty)
        ChannelModel(
          id: '${it['id']}',
          name: displayName && '${it['display_name'] ?? ''}'.isNotEmpty ? '${it['display_name']}' : '${it['id']}',
          enabled: true,
          source: 'fetched',
          vision: guessVision('${it['id']}'),
        ),
  ];
  if (sort) out.sort((a, b) => a.id.compareTo(b.id));
  return out;
}

/// 从供应商拉取模型列表。
Future<FetchModelsResult> fetchModels(
  http.Client c, {
  required String provider,
  required String baseUrl,
  required String apiKey,
  void Function()? onRequest,
}) async {
  final p = inferProviderFromBaseUrl(provider, baseUrl);
  try {
    if (p == 'xiaomi') return _preset('小米 API', xiaomiPresetModels());
    if (p == 'xiaomi-token-plan') return _preset('小米 Token Plan', xiaomiPresetModels());
    if (p == 'qwen-token-plan') return _preset('通义千问 Token Plan', qwenTokenPlanPresetModels());
    onRequest?.call();
    http.Response r;
    var display = false, sort = true;
    if (p == 'deepseek') {
      r = await _get(c, resolveDeepSeekModelsUrl(baseUrl), {'Accept': 'application/json', 'Authorization': 'Bearer $apiKey'});
    } else if (p == 'kimi-api') {
      r = await _get(c, resolveKimiModelsUrl(baseUrl), {'Accept': 'application/json', 'Authorization': 'Bearer $apiKey'});
    } else if (isAnthropicProtocol(p)) {
      r = await _get(c, resolveAnthropicModelsUrl(baseUrl, p), _anthropicListHeaders(p, apiKey));
      display = true;
      sort = false;
    } else {
      r = await _get(c, resolveOpenAIModelsUrl(baseUrl), {'Authorization': 'Bearer $apiKey'});
    }
    final body = _text(r);
    if (r.statusCode < 200 || r.statusCode >= 300) {
      return FetchModelsResult(false, normalizeHttpResponse(r.statusCode, body, r.reasonPhrase ?? '').message, const []);
    }
    final models = _parseIds(body, displayName: display, sort: sort);
    return FetchModelsResult(true, '成功获取 ${models.length} 个模型', models);
  } catch (e) {
    return FetchModelsResult(false, normalizeRequestError(e).message, const []);
  }
}
