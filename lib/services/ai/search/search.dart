// 联网搜索 / 网页抓取：照搬 Proma `apps/electron/src/main/lib/web-tools/{search-core,search-services,config}.ts`。
// 纯逻辑：HTTP 客户端、Key 都由调用方传入。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'html_to_text.dart';

const searchTimeout = Duration(seconds: 20);
const fetchTimeout = Duration(seconds: 20);
const fetchMaxBytes = 3 * 1024 * 1024;
const fetchMaxChars = 20000;
const _searchContentChars = 900;
const _snippet = 200;
const defaultDeepSeekToolsBase = 'https://api.deepseek.com/v1';

class WebSearchResult {
  final String title;
  final String url;
  final String snippet;
  final String? content;
  final String? site;
  final String? date;
  const WebSearchResult({required this.title, required this.url, required this.snippet, this.content, this.site, this.date});

  WebSearchResult withTitle(String t) => WebSearchResult(title: t, url: url, snippet: snippet, content: content, site: site, date: date);

  Map<String, dynamic> toJson() => {
    'title': title,
    'url': url,
    'snippet': snippet,
    if (site != null) 'site': site,
    if (date != null) 'date': date,
    if (content != null) 'content': content,
  };
}

/// code：offline / auth / quota / bad_request / blocked / http / timeout / not_configured / empty / bad_mapping
class WebToolError implements Exception {
  final String message;
  final String code;
  const WebToolError(this.message, this.code);
  @override
  String toString() => message;
}

class SearchChainError extends WebToolError {
  final List<ChainAttempt> attempts;
  const SearchChainError(super.message, super.code, this.attempts);
}

class ChainAttempt {
  final String service, label, error;
  final String? code;
  const ChainAttempt(this.service, this.label, this.error, this.code);
}

// ===== DeepSeek 工具地址 =====

String normalizeDeepSeekBase([String? raw]) {
  final src = (raw ?? '').trim().isEmpty ? defaultDeepSeekToolsBase : raw!.trim();
  final u = Uri.tryParse(src);
  if (u == null || !u.hasScheme || u.host.isEmpty) {
    throw const WebToolError('接口地址不是有效的网址（需要以 http:// 或 https:// 开头）', 'bad_request');
  }
  if (u.scheme != 'http' && u.scheme != 'https') throw const WebToolError('接口地址只能是 http / https', 'bad_request');
  var path = u.path.replaceAll(RegExp(r'/+$'), '');
  if (!RegExp(r'/v\d+$', caseSensitive: false).hasMatch(path)) path += '/v1';
  return '${_originOf(u)}$path';
}

String _originOf(Uri u) => '${u.scheme}://${u.host}${u.hasPort && u.port != (u.scheme == 'https' ? 443 : 80) ? ':${u.port}' : ''}';

bool isOfficialDeepSeekToolsBase([String? baseUrl]) {
  if ((baseUrl ?? '').trim().isEmpty) return true;
  try {
    return Uri.parse(normalizeDeepSeekBase(baseUrl)).host.toLowerCase().endsWith('deepseek.com');
  } catch (_) {
    return false;
  }
}

/// 自定义中转地址不得复用官方 DeepSeek 渠道 Key，避免把官方 Key 发到第三方。
String resolveDeepSeekServiceKey(String ownKey, String? baseUrl, String officialChannelKey) {
  final own = ownKey.trim();
  if (own.isNotEmpty) return own;
  if (isOfficialDeepSeekToolsBase(baseUrl)) return officialChannelKey.trim();
  return '';
}

String deepseekToolsUrl(String? baseUrl, String kind) => '${normalizeDeepSeekBase(baseUrl)}/tools/$kind';

// ===== 错误 =====

WebToolError describeNetworkError(Object error, String target) {
  if (error is WebToolError) return error;
  if (error is TimeoutException) return WebToolError('连接 $target 超时，请检查网络后重试', 'timeout');
  if (error is SocketException) {
    return WebToolError('网络不可用，无法连接 $target（${error.osError?.message ?? error.message}）。请检查网络连接或代理设置', 'offline');
  }
  final msg = error is http.ClientException ? error.message : '$error';
  if (RegExp(
    r'Failed host lookup|Connection refused|Network is unreachable|No route to host|Connection reset|Connection closed',
    caseSensitive: false,
  ).hasMatch(msg)) {
    return WebToolError('网络不可用，无法连接 $target（$msg）。请检查网络连接或代理设置', 'offline');
  }
  return WebToolError('请求 $target 失败：$msg', 'http');
}

WebToolError statusError(String service, int status, String body) {
  final b = body.replaceAll(RegExp(r'\s+'), ' ');
  final brief = b.length > 200 ? b.substring(0, 200) : b;
  if (status == 401 || status == 403) {
    return WebToolError('$service 的 API Key 无效或没有权限（HTTP $status）。请到「AI 模型 → 联网搜索」检查 Key', 'auth');
  }
  if (status == 402) return WebToolError('$service 余额不足（HTTP 402）：$brief', 'quota');
  if (status == 429) return WebToolError('$service 请求过于频繁（HTTP 429）：$brief', 'quota');
  if (status == 400 || status == 422) return WebToolError('$service 拒绝了请求（HTTP $status）：$brief', 'bad_request');
  return WebToolError('$service 返回错误（HTTP $status）：$brief', 'http');
}

/// 一次 HTTP 请求（搜索 / 抓取都走这里），供调用次数统计。
typedef OnWebRequest = void Function();

class WebHttp {
  final http.Client client;
  final OnWebRequest? onRequest;
  const WebHttp(this.client, {this.onRequest});
}

Future<Object?> requestJson(
  WebHttp h,
  String service,
  String url, {
  String method = 'POST',
  Map<String, String>? headers,
  Object? body,
  Duration timeout = searchTimeout,
}) async {
  http.Response res;
  h.onRequest?.call();
  try {
    final uri = Uri.parse(url);
    final f = method == 'GET'
        ? h.client.get(uri, headers: {'Accept': 'application/json', ...?headers})
        : h.client.post(
            uri,
            headers: {'Content-Type': 'application/json', 'Accept': 'application/json', ...?headers},
            body: body is String ? body : jsonEncode(body ?? {}),
          );
    res = await f.timeout(timeout);
  } catch (e) {
    throw describeNetworkError(e, service);
  }
  final text = utf8.decode(res.bodyBytes, allowMalformed: true);
  if (res.statusCode < 200 || res.statusCode >= 300) throw statusError(service, res.statusCode, text);
  try {
    return jsonDecode(text);
  } catch (_) {
    final t = text.replaceAll(RegExp(r'\s+'), ' ');
    throw WebToolError('$service 返回了无法解析的响应（不是 JSON）：${t.length > 80 ? t.substring(0, 80) : t}', 'bad_mapping');
  }
}

/// 搜索词截断到 128 个字符（按 Unicode 码点）。
String clampQuery(String query) {
  final q = query.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = q.runes.toList();
  return runes.length <= 128 ? q : String.fromCharCodes(runes.take(128));
}

String clip(String? s, int n) {
  if (s == null || s.isEmpty) return '';
  return s.length > n ? '${s.substring(0, n)}…' : s;
}

String? _nz(String s) => s.isEmpty ? null : s;

String _s(Object? v) {
  if (v == null) return '';
  if (v is String) return v;
  if (v is num || v is bool) return '$v';
  return '';
}

int _clampCount(num count) {
  var n = count.isFinite ? count.round() : 0;
  if (n == 0) n = 8; // Math.round(count) || 8
  return n < 1 ? 1 : (n > 20 ? 20 : n);
}

// ===== 服务配置 =====

const searchKinds = ['deepseek', 'bocha', 'tavily', 'brave', 'exa', 'serper', 'jina', 'google', 'searxng', 'custom', 'model'];

const searchKindLabels = {
  'deepseek': 'DeepSeek 搜索',
  'bocha': '博查搜索',
  'tavily': 'Tavily',
  'brave': 'Brave Search',
  'exa': 'Exa',
  'serper': 'Serper（Google）',
  'jina': 'Jina 搜索',
  'google': 'Google 自定义搜索',
  'searxng': 'SearXNG（自建）',
  'custom': '自定义搜索接口',
  'model': '联网模型',
};

class CustomApiConfig {
  String method; // GET / POST
  String? queryParam;
  String? countParam;
  String? bodyTemplate;
  String keyIn; // none / header / query / bearer
  String? keyName;
  List<(String, String)> headers;
  Map<String, String> map; // results, title, url, snippet, content
  CustomApiConfig({
    this.method = 'GET',
    this.queryParam = 'q',
    this.countParam = '',
    this.bodyTemplate,
    this.keyIn = 'bearer',
    this.keyName = '',
    List<(String, String)>? headers,
    Map<String, String>? map,
  }) : headers = headers ?? [],
       map = map ?? {'results': 'results', 'title': 'title', 'url': 'url', 'snippet': 'snippet', 'content': ''};

  Map<String, dynamic> toJson() => {
    'method': method,
    if (queryParam != null) 'queryParam': queryParam,
    if (countParam != null) 'countParam': countParam,
    if (bodyTemplate != null) 'bodyTemplate': bodyTemplate,
    'keyIn': keyIn,
    if (keyName != null) 'keyName': keyName,
    'headers': [
      for (final h in headers) {'name': h.$1, 'value': h.$2},
    ],
    'map': map,
  };

  static CustomApiConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    return CustomApiConfig(
      method: j['method'] == 'POST' ? 'POST' : 'GET',
      queryParam: j['queryParam'] as String?,
      countParam: j['countParam'] as String?,
      bodyTemplate: j['bodyTemplate'] as String?,
      keyIn: const ['none', 'header', 'query', 'bearer'].contains(j['keyIn']) ? j['keyIn'] as String : 'bearer',
      keyName: j['keyName'] as String?,
      headers: [
        for (final h in (j['headers'] as List?) ?? const [])
          if (h is Map) ('${h['name'] ?? ''}', '${h['value'] ?? ''}'),
      ],
      map: j['map'] is Map ? {for (final e in (j['map'] as Map).entries) '${e.key}': '${e.value ?? ''}'} : null,
    );
  }

  CustomApiConfig copy() => CustomApiConfig.fromJson(jsonDecode(jsonEncode(toJson())))!;
}

class ModelSearchConfig {
  final String modelId;
  final String? extraBody;
  const ModelSearchConfig(this.modelId, [this.extraBody]);
  Map<String, dynamic> toJson() => {'modelId': modelId, if (extraBody != null && extraBody!.isNotEmpty) 'extraBody': extraBody};
  static ModelSearchConfig? fromJson(Object? j) => j is Map ? ModelSearchConfig('${j['modelId'] ?? ''}', j['extraBody'] as String?) : null;
}

class SearxngEngine {
  final String name;
  final List<String> categories;
  final bool enabled;
  const SearxngEngine(this.name, this.categories, this.enabled);
  Map<String, dynamic> toJson() => {'name': name, 'categories': categories, 'enabled': enabled};
}

class SearchAvailable {
  final List<SearxngEngine>? engines;
  final List<String>? categories;
  final List<String>? models;
  const SearchAvailable({this.engines, this.categories, this.models});
  Map<String, dynamic> toJson() => {
    if (engines != null) 'engines': [for (final e in engines!) e.toJson()],
    if (categories != null) 'categories': categories,
    if (models != null) 'models': models,
  };
  static SearchAvailable? fromJson(Object? j) {
    if (j is! Map) return null;
    return SearchAvailable(
      engines: j['engines'] is List
          ? [
              for (final e in j['engines'] as List)
                if (e is Map) SearxngEngine('${e['name']}', [for (final c in (e['categories'] as List?) ?? const []) '$c'], e['enabled'] != false),
            ]
          : null,
      categories: j['categories'] is List ? [for (final c in j['categories'] as List) '$c'] : null,
      models: j['models'] is List ? [for (final c in j['models'] as List) '$c'] : null,
    );
  }
}

/// 保存的搜索服务（Key 另存在安全存储 `search_key_<id>`）。
class SearchServiceStored {
  String id;
  String kind;
  String? name;
  bool enabled;
  String? baseUrl;
  String? cx;
  List<String>? engines;
  List<String>? categories;
  SearchAvailable? available;
  CustomApiConfig? custom;
  ModelSearchConfig? model;
  SearchServiceStored({
    required this.id,
    required this.kind,
    this.name,
    this.enabled = true,
    this.baseUrl,
    this.cx,
    this.engines,
    this.categories,
    this.available,
    this.custom,
    this.model,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    if (name != null) 'name': name,
    'enabled': enabled,
    if (baseUrl != null) 'baseUrl': baseUrl,
    if (cx != null) 'cx': cx,
    if (engines != null) 'engines': engines,
    if (categories != null) 'categories': categories,
    if (available != null) 'available': available!.toJson(),
    if (custom != null) 'custom': custom!.toJson(),
    if (model != null) 'model': model!.toJson(),
  };

  factory SearchServiceStored.fromJson(Map j) => SearchServiceStored(
    id: '${j['id']}',
    kind: searchKinds.contains(j['kind']) ? j['kind'] as String : 'custom',
    name: j['name'] as String?,
    enabled: j['enabled'] != false,
    baseUrl: j['baseUrl'] as String?,
    cx: j['cx'] as String?,
    engines: j['engines'] is List ? [for (final e in j['engines'] as List) '$e'] : null,
    categories: j['categories'] is List ? [for (final e in j['categories'] as List) '$e'] : null,
    available: SearchAvailable.fromJson(j['available']),
    custom: CustomApiConfig.fromJson(j['custom']),
    model: ModelSearchConfig.fromJson(j['model']),
  );

  SearchServiceStored copy() => SearchServiceStored.fromJson(jsonDecode(jsonEncode(toJson())) as Map);
}

/// 首次使用的默认服务链（Proma migrateSearchServices 的「自动」：DeepSeek → 博查 → Tavily，全部启用，没 Key 的会被跳过）。
List<SearchServiceStored> defaultSearchServices() => [
  for (final k in const ['deepseek', 'bocha', 'tavily']) SearchServiceStored(id: k, kind: k, enabled: true),
];

String serviceLabel(SearchServiceStored s) => (s.name ?? '').trim().isNotEmpty ? s.name!.trim() : searchKindLabels[s.kind]!;

class ResolvedSearchService {
  final String id, kind, label, key;
  final String? baseUrl, cx;
  final List<String>? engines, categories;
  final CustomApiConfig? custom;
  final ModelSearchConfig? model;
  const ResolvedSearchService({
    required this.id,
    required this.kind,
    required this.label,
    required this.key,
    this.baseUrl,
    this.cx,
    this.engines,
    this.categories,
    this.custom,
    this.model,
  });
}

/// 配置完整才参与搜索链；不完整返回 null。
ResolvedSearchService? resolveService(SearchServiceStored s, String ownKey, String officialDeepSeekChannelKey) {
  var key = ownKey;
  if (s.kind == 'deepseek') key = resolveDeepSeekServiceKey(key, s.baseUrl, officialDeepSeekChannelKey);
  final base = ResolvedSearchService(
    id: s.id,
    kind: s.kind,
    label: serviceLabel(s),
    key: key,
    baseUrl: s.baseUrl,
    cx: s.cx,
    engines: s.engines,
    categories: s.categories,
    custom: s.custom,
    model: s.model,
  );
  final hasBase = (s.baseUrl ?? '').isNotEmpty;
  switch (s.kind) {
    case 'searxng':
      return hasBase ? base : null;
    case 'custom':
      return hasBase && s.custom != null && (s.custom!.keyIn == 'none' || key.isNotEmpty) ? base : null;
    case 'model':
      return hasBase && (s.model?.modelId ?? '').isNotEmpty ? base : null;
    case 'google':
      return key.isNotEmpty && (s.cx ?? '').isNotEmpty ? base : null;
    default:
      return key.isNotEmpty ? base : null;
  }
}

// ===== 各服务请求 =====

Future<List<WebSearchResult>> _searchDeepSeek(WebHttp h, String key, String q, int n, String? baseUrl) async {
  final d = await requestJson(
    h,
    'DeepSeek 搜索',
    deepseekToolsUrl(baseUrl, 'search'),
    headers: {'Authorization': 'Bearer $key'},
    body: {'query': q, 'count': n, 'need_content': false},
  );
  final results = d is Map && d['results'] is List ? d['results'] as List : const [];
  return [
    for (final r in results.whereType<Map>())
      () {
        final summary = _s(r['summary'] ?? r['content']);
        final snippetSrc = _s(r['snippet']).trim().isNotEmpty ? _s(r['snippet']).trim() : summary;
        return WebSearchResult(
          title: _s(r['title']),
          url: _s(r['url']),
          snippet: clip(snippetSrc.replaceAll(RegExp(r'\s+'), ' ').trim(), 200),
          content: _nz(clip(summary, _searchContentChars)),
          site: r['site_name'] as String?,
          date: r['date'] as String?,
        );
      }(),
  ];
}

Object? getPath(Object? root, String path) {
  final p = path.trim().replaceFirst(RegExp(r'^\$\.?'), '');
  if (p.isEmpty) return root;
  final parts = p.replaceAllMapped(RegExp(r'\[(\d+)\]'), (m) => '.${m.group(1)}').split('.').where((x) => x.isNotEmpty);
  Object? cur = root;
  for (final part in parts) {
    if (cur is Map) {
      cur = cur[part];
    } else if (cur is List) {
      final i = int.tryParse(part);
      cur = i != null && i >= 0 && i < cur.length ? cur[i] : null;
    } else {
      return null;
    }
  }
  return cur;
}

String _pick(Object? item, String? path) {
  if (path == null || path.isEmpty) return '';
  for (final cand in path.split('|')) {
    final v = getPath(item, cand);
    final t = v is List ? v.map(_s).where((x) => x.isNotEmpty).join(' ') : _s(v);
    if (t.isNotEmpty) return t;
  }
  return '';
}

List<WebSearchResult> mapCustomResults(Object? data, Map<String, String> map, String service) {
  final arr = getPath(data, map['results'] ?? '');
  if (arr is! List) {
    throw WebToolError('$service 的结果映射不正确：路径「${(map['results'] ?? '').isEmpty ? r'$' : map['results']}」没有指向数组。请在编辑页用「检测」核对返回内容与映射', 'bad_mapping');
  }
  final out = <WebSearchResult>[];
  for (final it in arr) {
    final url = _pick(it, map['url']);
    if (url.isEmpty) continue;
    final content = _pick(it, map['content']);
    final snippet = _pick(it, map['snippet']);
    final title = _pick(it, map['title']);
    out.add(
      WebSearchResult(
        title: title.isEmpty ? url : title,
        url: url,
        snippet: clip(snippet.isEmpty ? content : snippet, _snippet),
        content: content.isEmpty ? null : clip(content, _searchContentChars),
      ),
    );
  }
  if (arr.isNotEmpty && out.isEmpty) {
    throw WebToolError('$service 的结果映射不正确：返回了 ${arr.length} 条，但按路径「${map['url']}」取不到网址', 'bad_mapping');
  }
  return out;
}

String _jsonEscape(String v) {
  final e = jsonEncode(v);
  return e.substring(1, e.length - 1);
}

({String url, String method, Map<String, String> headers, String? body}) buildCustomRequest(
  CustomApiConfig cfg,
  String baseUrl,
  String key,
  String query,
  int count,
) {
  final u0 = Uri.tryParse(baseUrl);
  if (u0 == null || !u0.hasScheme || u0.host.isEmpty) throw WebToolError('接口地址不是有效的网址：$baseUrl', 'bad_request');
  if (u0.scheme != 'http' && u0.scheme != 'https') throw const WebToolError('接口地址只能是 http / https', 'bad_request');
  final headers = <String, String>{};
  for (final h in cfg.headers) {
    if (h.$1.trim().isNotEmpty) headers[h.$1.trim()] = h.$2.replaceAll('{key}', key);
  }
  final qp = Map<String, String>.from(u0.queryParameters);
  if (key.isNotEmpty) {
    if (cfg.keyIn == 'bearer') {
      headers['Authorization'] = 'Bearer $key';
    } else if (cfg.keyIn == 'header') {
      headers[((cfg.keyName ?? '').isEmpty ? 'X-API-KEY' : cfg.keyName!).trim()] = key;
    } else if (cfg.keyIn == 'query') {
      qp[((cfg.keyName ?? '').isEmpty ? 'api_key' : cfg.keyName!).trim()] = key;
    }
  }
  if (cfg.method == 'GET') {
    qp[((cfg.queryParam ?? '').isEmpty ? 'q' : cfg.queryParam!).trim()] = query;
    if ((cfg.countParam ?? '').trim().isNotEmpty) qp[cfg.countParam!.trim()] = '$count';
    return (url: u0.replace(queryParameters: qp).toString(), method: 'GET', headers: headers, body: null);
  }
  final tpl = (cfg.bodyTemplate ?? '').trim().isEmpty ? '{"q":"{query}","num":{count}}' : cfg.bodyTemplate!.trim();
  final body = tpl.replaceAll('{query}', _jsonEscape(query)).replaceAll('{count}', '$count').replaceAll('{key}', _jsonEscape(key));
  try {
    jsonDecode(body);
  } catch (_) {
    throw const WebToolError('请求体模板不是有效的 JSON（注意 {query} 要放在引号里，{count} 不加引号）', 'bad_request');
  }
  final url = qp.isEmpty ? u0.toString() : u0.replace(queryParameters: qp).toString();
  return (url: url, method: 'POST', headers: headers, body: body);
}

String _modelBase(String baseUrl) {
  final u = Uri.tryParse(baseUrl);
  if (u == null || !u.hasScheme || u.host.isEmpty) throw WebToolError('接口地址不是有效的网址：$baseUrl', 'bad_request');
  if (u.scheme != 'http' && u.scheme != 'https') throw const WebToolError('接口地址只能是 http / https', 'bad_request');
  return baseUrl.replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/chat/completions$'), '');
}

List<WebSearchResult> parseModelAnswer(Object? data, String query) {
  final d = data is Map ? data : const {};
  final msg = getPath(d, 'choices.0.message');
  final answer = _s(msg is Map ? msg['content'] : null).trim();
  final sources = <String, (String, String, String?)>{};
  void add(Object? url, [Object? title, Object? snippet, Object? date]) {
    final u = _s(url);
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(u) || sources.containsKey(u)) return;
    sources[u] = (_s(title).isEmpty ? u : _s(title), _s(snippet), _nz(_s(date)));
  }

  for (final r in (d['search_results'] is List ? d['search_results'] as List : const []).whereType<Map>()) {
    add(r['url'], r['title'], r['snippet'], r['date']);
  }
  for (final c in d['citations'] is List ? d['citations'] as List : const []) {
    add(c is String ? c : (c is Map ? c['url'] : null), c is String ? '' : (c is Map ? c['title'] : null));
  }
  final si = getPath(d, 'search_info.search_results');
  for (final r in (si is List ? si : const []).whereType<Map>()) {
    add(r['url'], r['title'], r['snippet'] ?? r['site_name']);
  }
  final ann = msg is Map && msg['annotations'] is List ? msg['annotations'] as List : const [];
  for (final a in ann.whereType<Map>()) {
    final c = a['url_citation'] is Map ? a['url_citation'] as Map : a;
    add(c['url'], c['title']);
  }
  final out = <WebSearchResult>[];
  if (answer.isNotEmpty) {
    out.add(
      WebSearchResult(
        title: '「${clip(query, 30)}」联网回答',
        url: sources.keys.isEmpty ? '' : sources.keys.first,
        snippet: clip(answer, _snippet),
        content: clip(answer, 3000),
        site: '模型回答',
      ),
    );
  }
  for (final e in sources.entries) {
    out.add(WebSearchResult(title: e.value.$1, url: e.key, snippet: clip(e.value.$2, _snippet), date: e.value.$3));
  }
  return out;
}

Future<List<WebSearchResult>> searchViaModel(WebHttp h, ResolvedSearchService svc, String query) async {
  if ((svc.baseUrl ?? '').isEmpty) throw WebToolError('${svc.label} 还没有填写接口地址', 'not_configured');
  if ((svc.model?.modelId ?? '').isEmpty) throw WebToolError('${svc.label} 还没有选择模型', 'not_configured');
  var extra = <String, dynamic>{};
  final eb = svc.model!.extraBody?.trim() ?? '';
  if (eb.isNotEmpty) {
    try {
      final v = jsonDecode(eb);
      if (v is Map) extra = v.cast<String, dynamic>();
    } catch (_) {
      throw WebToolError('${svc.label} 的额外请求参数不是有效的 JSON 对象', 'bad_request');
    }
  }
  final base = _modelBase(svc.baseUrl!);
  final data = await requestJson(
    h,
    svc.label,
    '$base/chat/completions',
    headers: svc.key.isNotEmpty ? {'Authorization': 'Bearer ${svc.key}'} : {},
    body: {
      'model': svc.model!.modelId,
      'messages': [
        {'role': 'user', 'content': query},
      ],
      'stream': false,
      ...extra,
    },
    timeout: const Duration(seconds: 60),
  );
  return parseModelAnswer(data, query);
}

/// 拉取 OpenAI 兼容接口的模型列表（GET /models）。
Future<List<String>> pullModelList(WebHttp h, String baseUrl, String key) async {
  final base = _modelBase(baseUrl);
  final data = await requestJson(
    h,
    '模型列表',
    '$base/models',
    method: 'GET',
    headers: key.isNotEmpty ? {'Authorization': 'Bearer $key'} : {},
    timeout: const Duration(seconds: 15),
  );
  final arr = data is Map && data['data'] is List
      ? data['data'] as List
      : data is Map && data['models'] is List
      ? data['models'] as List
      : data is List
      ? data
      : const [];
  final ids = [
    for (final m in arr)
      if ((m is String ? m : _s(m is Map ? (m['id'] ?? m['name']) : null)).isNotEmpty) m is String ? m : _s((m as Map)['id'] ?? m['name']),
  ];
  if (ids.isEmpty) throw const WebToolError('接口没有返回模型列表（/models 为空或格式不是 OpenAI 兼容的）', 'empty');
  return ({...ids}.toList()..sort());
}

Future<({List<SearxngEngine> engines, List<String> categories})> pullSearxngConfig(WebHttp h, String baseUrl, String key) async {
  final base = _modelBase(baseUrl).replaceAll(RegExp(r'/search$'), '');
  final data = await requestJson(
    h,
    'SearXNG',
    '$base/config',
    method: 'GET',
    headers: key.isNotEmpty ? {'Authorization': 'Bearer $key'} : {},
    timeout: const Duration(seconds: 15),
  );
  final d = data is Map ? data : const {};
  final engines = [
    for (final e in (d['engines'] is List ? d['engines'] as List : const []).whereType<Map>())
      if (_s(e['name']).isNotEmpty)
        SearxngEngine(_s(e['name']), [
          for (final c in (e['categories'] is List ? e['categories'] as List : const []))
            if (_s(c).isNotEmpty) _s(c),
        ], e['enabled'] != false),
  ];
  final cats = d['categories'] is List
      ? [
          for (final c in d['categories'] as List)
            if (_s(c).isNotEmpty) _s(c),
        ]
      : [for (final e in engines) ...e.categories];
  if (engines.isEmpty && cats.isEmpty) {
    throw const WebToolError('SearXNG 的 /config 没有返回引擎或分类（是否填成了别的站点？）', 'empty');
  }
  return (engines: engines, categories: {...cats}.toList());
}

String _qs(Map<String, String> m) => Uri(queryParameters: m).query;

Future<List<WebSearchResult>> searchWithService(WebHttp h, ResolvedSearchService svc, String query, num count) async {
  final q = clampQuery(query);
  if (q.isEmpty) throw const WebToolError('搜索词不能为空', 'bad_request');
  final n = _clampCount(count);
  final l = svc.label;
  void needKey() {
    if (svc.key.isEmpty) throw WebToolError('$l 还没有填写 API Key', 'not_configured');
  }

  List<Map> listAt(Object? d, String path) {
    final v = getPath(d, path);
    return v is List ? v.whereType<Map>().toList() : const [];
  }

  switch (svc.kind) {
    case 'deepseek':
      needKey();
      return _searchDeepSeek(h, svc.key, q, n, svc.baseUrl);
    case 'bocha':
      needKey();
      final d = await requestJson(
        h,
        '博查搜索',
        'https://api.bocha.cn/v1/web-search',
        headers: {'Authorization': 'Bearer ${svc.key}'},
        body: {'query': q, 'count': n, 'summary': true, 'freshness': 'noLimit'},
      );
      if (d is Map && d['code'] is num && d['code'] != 200) {
        final c = (d['code'] as num).toInt();
        throw WebToolError('博查搜索返回错误（$c）：${d['msg'] ?? d['message'] ?? ''}', c == 401 || c == 403 ? 'auth' : 'http');
      }
      return [
        for (final r in listAt(d, 'data.webPages.value'))
          WebSearchResult(
            title: _s(r['name']),
            url: _s(r['url']),
            snippet: _s(r['snippet']),
            content: _nz(clip(_s(r['summary']), _searchContentChars)),
            site: r['siteName'] as String?,
            date: (r['datePublished'] ?? r['dateLastCrawled']) as String?,
          ),
      ];
    case 'tavily':
      needKey();
      final d = await requestJson(
        h,
        'Tavily',
        'https://api.tavily.com/search',
        headers: {'Authorization': 'Bearer ${svc.key}'},
        body: {'query': q, 'max_results': n, 'search_depth': 'basic'},
      );
      return [
        for (final r in listAt(d, 'results'))
          WebSearchResult(
            title: _s(r['title']),
            url: _s(r['url']),
            snippet: clip(_s(r['content']), 200),
            content: _nz(clip(_s(r['content']), _searchContentChars)),
            date: r['published_date'] as String?,
          ),
      ];
    case 'brave':
      needKey();
      final d = await requestJson(
        h,
        l,
        'https://api.search.brave.com/res/v1/web/search?${_qs({'q': q, 'count': '$n'})}',
        method: 'GET',
        headers: {'X-Subscription-Token': svc.key},
      );
      return [
        for (final r in listAt(d, 'web.results'))
          WebSearchResult(
            title: _s(r['title']),
            url: _s(r['url']),
            snippet: clip(_s(r['description']).replaceAll(RegExp(r'<[^>]+>'), ''), _snippet),
            content: _nz(
              clip(
                r['extra_snippets'] is List ? '${_s(r['description'])} ${(r['extra_snippets'] as List).map(_s).join(' ')}' : _s(r['description']),
                _searchContentChars,
              ),
            ),
            site: _nz(_s(r['profile'] is Map ? (r['profile'] as Map)['name'] : null)),
            date: _nz(_s(r['page_age'])),
          ),
      ];
    case 'exa':
      needKey();
      final d = await requestJson(
        h,
        l,
        'https://api.exa.ai/search',
        headers: {'x-api-key': svc.key},
        body: {
          'query': q,
          'numResults': n,
          'contents': {
            'text': {'maxCharacters': _searchContentChars},
          },
        },
      );
      return [
        for (final r in listAt(d, 'results'))
          WebSearchResult(
            title: _s(r['title']),
            url: _s(r['url']),
            snippet: clip(_s(r['text'] ?? r['summary']), _snippet),
            content: _nz(clip(_s(r['text'] ?? r['summary']), _searchContentChars)),
            date: _nz(_s(r['publishedDate'])),
          ),
      ];
    case 'serper':
      needKey();
      final d = await requestJson(h, l, 'https://google.serper.dev/search', headers: {'X-API-KEY': svc.key}, body: {'q': q, 'num': n});
      return [
        for (final r in listAt(d, 'organic'))
          WebSearchResult(title: _s(r['title']), url: _s(r['link']), snippet: clip(_s(r['snippet']), _snippet), date: _nz(_s(r['date']))),
      ];
    case 'jina':
      needKey();
      final d = await requestJson(
        h,
        l,
        'https://s.jina.ai/?${_qs({'q': q})}',
        method: 'GET',
        headers: {'Authorization': 'Bearer ${svc.key}', 'X-Respond-With': 'no-content'},
      );
      return [
        for (final r in listAt(d, 'data').take(n))
          WebSearchResult(
            title: _s(r['title']),
            url: _s(r['url']),
            snippet: clip(_s(r['description'] ?? r['content']), _snippet),
            content: _nz(clip(_s(r['content'] ?? r['description']), _searchContentChars)),
            date: _nz(_s(r['date'])),
          ),
      ];
    case 'google':
      needKey();
      if ((svc.cx ?? '').isEmpty) throw WebToolError('$l 还没有填写搜索引擎 ID（cx）', 'not_configured');
      final d = await requestJson(
        h,
        l,
        'https://www.googleapis.com/customsearch/v1?${_qs({'key': svc.key, 'cx': svc.cx!, 'q': q, 'num': '${n < 10 ? n : 10}'})}',
        method: 'GET',
      );
      return [
        for (final r in listAt(d, 'items'))
          WebSearchResult(title: _s(r['title']), url: _s(r['link']), snippet: clip(_s(r['snippet']), _snippet), site: _nz(_s(r['displayLink']))),
      ];
    case 'searxng':
      if ((svc.baseUrl ?? '').isEmpty) throw WebToolError('$l 还没有填写站点地址', 'not_configured');
      final base = _modelBase(svc.baseUrl!).replaceAll(RegExp(r'/search$'), '');
      final params = {'q': q, 'format': 'json'};
      if (svc.engines?.isNotEmpty ?? false) params['engines'] = svc.engines!.join(',');
      if (svc.categories?.isNotEmpty ?? false) params['categories'] = svc.categories!.join(',');
      final d = await requestJson(
        h,
        l,
        '$base/search?${_qs(params)}',
        method: 'GET',
        headers: svc.key.isNotEmpty ? {'Authorization': 'Bearer ${svc.key}'} : {},
      );
      return [
        for (final r in listAt(d, 'results').take(n))
          WebSearchResult(
            title: _s(r['title']),
            url: _s(r['url']),
            snippet: clip(_s(r['content']), _snippet),
            content: _nz(clip(_s(r['content']), _searchContentChars)),
            site: _nz(_s(r['engine'])),
            date: _nz(_s(r['publishedDate'])),
          ),
      ];
    case 'custom':
      if ((svc.baseUrl ?? '').isEmpty) throw WebToolError('$l 还没有填写接口地址', 'not_configured');
      if (svc.custom == null) throw WebToolError('$l 还没有配置请求与结果映射', 'not_configured');
      if (svc.custom!.keyIn != 'none' && svc.key.isEmpty) throw WebToolError('$l 还没有填写 API Key', 'not_configured');
      final r = buildCustomRequest(svc.custom!, svc.baseUrl!, svc.key, q, n);
      final d = await requestJson(h, l, r.url, method: r.method, headers: r.headers, body: r.body);
      return mapCustomResults(d, svc.custom!.map, l).take(n).toList();
    case 'model':
      return searchViaModel(h, svc, q);
  }
  throw WebToolError('不支持的搜索服务类型：${svc.kind}', 'bad_request');
}

List<WebSearchResult> _usable(List<WebSearchResult> r) => [
  for (final x in r)
    if (x.url.isNotEmpty || (x.content ?? '').isNotEmpty) x.title.isNotEmpty ? x : x.withTitle(x.url.isNotEmpty ? x.url : '（无标题）'),
];

const noSearchServiceMessage =
    '尚未配置可用的搜索服务：请到「AI 模型 → 联网搜索」添加并启用至少一个搜索服务（DeepSeek、博查、Tavily、Brave、Exa、Serper、Jina、Google、SearXNG、自定义接口或联网模型；已配置官方 DeepSeek 模型渠道时会自动复用其 Key）。网页读取（WebFetch）无需配置，仍可使用。';

/// 按顺序尝试搜索链：失败 / 无结果就换下一个。
Future<({List<WebSearchResult> results, ResolvedSearchService service})> searchChain(
  WebHttp h,
  List<ResolvedSearchService> chain,
  String query,
  num count, {
  void Function(ResolvedSearchService from, String reason)? onFallback,
}) async {
  if (chain.isEmpty) throw const WebToolError(noSearchServiceMessage, 'not_configured');
  final attempts = <ChainAttempt>[];
  ResolvedSearchService? emptyFrom;
  for (var i = 0; i < chain.length; i++) {
    final svc = chain[i];
    try {
      final results = _usable(await searchWithService(h, svc, query, count));
      if (results.isNotEmpty) return (results: results, service: svc);
      emptyFrom ??= svc;
      attempts.add(ChainAttempt(svc.id, svc.label, '没有返回结果', 'empty'));
      if (i < chain.length - 1) onFallback?.call(svc, '没有返回结果');
    } catch (e) {
      final msg = e is WebToolError ? e.message : '$e';
      attempts.add(ChainAttempt(svc.id, svc.label, msg, e is WebToolError ? e.code : null));
      if (i < chain.length - 1) onFallback?.call(svc, msg);
    }
  }
  if (emptyFrom != null) return (results: <WebSearchResult>[], service: emptyFrom);
  final detail = attempts.map((a) => '${a.label}：${a.error}').join('；');
  final codes = {for (final a in attempts) a.code};
  final code = attempts.length == 1 ? (attempts.first.code ?? 'http') : (codes.contains('quota') ? 'quota' : 'http');
  throw SearchChainError(attempts.length == 1 ? detail : '所有搜索服务都失败了（共 ${attempts.length} 个）——$detail。请到「AI 模型 → 联网搜索」检查，或改用 WebFetch 读取已知网址', code, attempts);
}

String formatSearchResults(List<WebSearchResult> results) => results.isEmpty ? '[]' : jsonEncode([for (final r in results) r.toJson()]);

// ===== 网页抓取 =====

class FetchedPage {
  final String url, title, content, via;
  final bool truncated;
  const FetchedPage({required this.url, required this.title, required this.content, required this.truncated, required this.via});
}

({String text, bool truncated}) truncateText(String text, [int max = fetchMaxChars]) {
  if (text.length <= max) return (text: text, truncated: false);
  return (text: '${text.substring(0, max)}\n\n…（内容过长，已截断，原文共约 ${text.length} 字）', truncated: true);
}

Uri assertPublicHttpUrl(String raw) {
  final u = Uri.tryParse(raw.trim());
  if (u == null || !u.hasScheme || u.host.isEmpty) {
    if (u != null && u.hasScheme && u.scheme != 'http' && u.scheme != 'https') {
      throw const WebToolError('只能抓取 http / https 网页', 'blocked');
    }
    throw WebToolError('不是有效的网址：$raw', 'bad_request');
  }
  if (u.scheme != 'http' && u.scheme != 'https') throw const WebToolError('只能抓取 http / https 网页', 'blocked');
  if (u.userInfo.isNotEmpty) throw const WebToolError('网址不能包含用户名或密码', 'blocked');
  final hst = u.host.toLowerCase().replaceAll(RegExp(r'^\[|\]$'), '');
  final privateV4 = RegExp(r'^(127\.|10\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.)');
  if (hst == 'localhost' ||
      hst.endsWith('.localhost') ||
      hst.endsWith('.local') ||
      hst == '::1' ||
      hst == '::' ||
      privateV4.hasMatch(hst) ||
      RegExp(r'^f[cd][0-9a-f]{2}:').hasMatch(hst) ||
      RegExp(r'^fe80:').hasMatch(hst)) {
    throw const WebToolError('出于安全考虑，不能抓取本机或局域网地址', 'blocked');
  }
  return u;
}

String _pickCharset(String contentType, List<int> head) {
  final h = RegExp(r'charset=([\w-]+)', caseSensitive: false).firstMatch(contentType)?.group(1);
  if (h != null) return h.toLowerCase();
  final sniff = latin1.decode(head.take(4096).toList(), allowInvalid: true);
  final meta = RegExp('<meta[^>]+charset=["\']?([\\w-]+)', caseSensitive: false).firstMatch(sniff)?.group(1);
  return (meta ?? 'utf-8').toLowerCase();
}

/// Dart 没有内置 GBK 解码器：GBK / GB2312 / GB18030 页面按 UTF-8 宽松解码（见对照清单）。
String _decode(List<int> bytes, String charset) {
  if (charset == 'iso-8859-1' || charset == 'latin1' || charset == 'windows-1252' || charset == 'us-ascii') {
    return latin1.decode(bytes, allowInvalid: true);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

const _ua = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126 Mobile Safari/537.36 WeeklyPerks';

Future<FetchedPage> fetchPageLocal(WebHttp h, String rawUrl) async {
  var url = assertPublicHttpUrl(rawUrl);
  http.StreamedResponse? res;
  final deadline = DateTime.now().add(fetchTimeout);
  Duration left() {
    final d = deadline.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  try {
    for (var hop = 0; hop < 6; hop++) {
      final req = http.Request('GET', url)
        ..followRedirects = false
        ..headers.addAll({
          'User-Agent': _ua,
          'Accept': 'text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.5',
          'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        });
      h.onRequest?.call();
      try {
        res = await h.client.send(req).timeout(left());
      } catch (e) {
        throw describeNetworkError(e, url.host);
      }
      final loc = res.headers['location'];
      if (res.statusCode >= 300 && res.statusCode < 400 && loc != null) {
        if (hop == 5) throw const WebToolError('网页跳转次数过多', 'http');
        url = assertPublicHttpUrl(url.resolve(loc).toString());
        continue;
      }
      break;
    }
    final r = res;
    if (r == null) throw const WebToolError('抓取失败', 'http');
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw WebToolError('网页返回 HTTP ${r.statusCode}', r.statusCode == 401 || r.statusCode == 403 ? 'blocked' : 'http');
    }
    final ct = (r.headers['content-type'] ?? '').toLowerCase();
    if (ct.isNotEmpty && !RegExp(r'text/|html|xml|json|javascript').hasMatch(ct)) {
      throw WebToolError('该链接不是网页（${ct.split(';').first}），无法读取正文', 'bad_request');
    }
    final bytes = <int>[];
    try {
      await for (final chunk in r.stream.timeout(left())) {
        bytes.addAll(chunk);
        if (bytes.length >= fetchMaxBytes) break;
      }
    } on TimeoutException catch (e) {
      throw describeNetworkError(e, url.host);
    }
    final body0 = bytes.length > fetchMaxBytes ? bytes.sublist(0, fetchMaxBytes) : bytes;
    final raw = _decode(body0, _pickCharset(ct, body0));
    final isHtml = ct.contains('html') || RegExp(r'^\s*<(!doctype|html)', caseSensitive: false).hasMatch(raw);
    final title = isHtml ? extractTitle(raw) : '';
    final body = isHtml ? htmlToText(raw) : raw.trim();
    final t = truncateText(body);
    return FetchedPage(url: url.toString(), title: title, content: t.text, truncated: t.truncated, via: 'local');
  } on WebToolError {
    rethrow;
  } catch (e) {
    throw describeNetworkError(e, url.host);
  }
}

Future<FetchedPage> fetchPageDeepSeek(WebHttp h, String rawUrl, String apiKey, [String? baseUrl]) async {
  final url = assertPublicHttpUrl(rawUrl);
  final d = await requestJson(
    h,
    'DeepSeek 网页抓取',
    deepseekToolsUrl(baseUrl, 'fetch'),
    headers: {'Authorization': 'Bearer $apiKey'},
    body: {'url': url.toString()},
    timeout: const Duration(seconds: 45),
  );
  final m = d is Map ? d : const {};
  final t = truncateText(_s(m['content']).trim());
  return FetchedPage(url: url.toString(), title: _s(m['title']), content: t.text, truncated: t.truncated, via: 'deepseek');
}

bool looksEmpty(FetchedPage p) => p.content.replaceAll(RegExp(r'\s+'), '').length < 200;

class DeepSeekFetchEndpoint {
  final String key;
  final String? baseUrl, label, id;
  const DeepSeekFetchEndpoint({required this.key, this.baseUrl, this.label, this.id});
}

/// 先本地抓取；失败（非离线 / 非地址被拒）或正文过短时，依次尝试 DeepSeek 类服务的抓取接口。
Future<FetchedPage> fetchPage(WebHttp h, String rawUrl, List<DeepSeekFetchEndpoint> endpoints) async {
  FetchedPage? local;
  WebToolError? localError;
  try {
    local = await fetchPageLocal(h, rawUrl);
    if (!looksEmpty(local) || endpoints.isEmpty) return local;
  } catch (e) {
    final host = Uri.tryParse(rawUrl)?.host;
    localError = describeNetworkError(e, (host ?? '').isEmpty ? rawUrl : host!);
    final fatal =
        localError.code == 'offline' ||
        (localError.code == 'blocked' && !localError.message.startsWith('网页返回')) ||
        (localError.code == 'bad_request' && localError.message.startsWith('不是有效的网址'));
    if (fatal) throw localError;
    if (endpoints.isEmpty) throw localError;
  }
  final attempts = <String>[];
  WebToolError? lastError;
  for (final ep in endpoints) {
    final label = (ep.label ?? '').isEmpty ? 'DeepSeek 网页抓取' : ep.label!;
    try {
      final remote = await fetchPageDeepSeek(h, rawUrl, ep.key, ep.baseUrl);
      if (local != null && looksEmpty(remote)) {
        attempts.add('$label：正文过短');
        continue;
      }
      return remote;
    } catch (e) {
      lastError = describeNetworkError(e, label);
      attempts.add('$label：${lastError.message}');
    }
  }
  if (local != null) return local;
  if (attempts.length > 1) {
    throw WebToolError('DeepSeek 网页抓取全部失败（共 ${attempts.length} 个）——${attempts.join('；')}', lastError?.code ?? 'http');
  }
  throw lastError ?? localError ?? const WebToolError('DeepSeek 网页抓取失败', 'http');
}

String formatFetchedPage(FetchedPage p) => '# ${p.title.isEmpty ? p.url : p.title}\n\n来源：${p.url}\n\n${p.content}';

// ===== 检测 =====

class ServiceTestPart {
  final bool ok;
  final int? count, ms;
  final String? sample, title, error, code, reason;
  const ServiceTestPart({required this.ok, this.count, this.ms, this.sample, this.title, this.error, this.code, this.reason});
}

class ServiceTestResult {
  final bool ok;
  final int? count, ms;
  final String? sample, error, code, reason;
  final List<WebSearchResult>? results;
  final ServiceTestPart? search, fetch;
  const ServiceTestResult({required this.ok, this.count, this.ms, this.sample, this.error, this.code, this.reason, this.results, this.search, this.fetch});
}

const testReasons = {
  'auth': 'Key 无效或没有权限',
  'quota': '余额不足或被限流',
  'offline': '无法连接（网络或地址不可达）',
  'timeout': '连接超时',
  'bad_mapping': '返回内容与映射对不上',
  'bad_request': '请求被拒绝或参数有误',
  'not_configured': '配置不完整',
  'empty': '没有返回结果',
  'http': '服务返回错误',
};

const testReasonTips = {
  'auth': '检查 Key 是否正确、是否已启用该服务',
  'quota': '稍后重试，或充值 / 换一个服务',
  'offline': '检查网络、代理或接口地址',
  'bad_mapping': '核对「结果映射」里的路径',
  'not_configured': '补全必填项',
  'bad_request': '检查请求参数',
};

/// 「检测」：用「Proma AI」真实搜索一次（5 条）；DeepSeek 另测一次网页抓取（https://example.com）。
Future<ServiceTestResult> testSearchService(WebHttp h, ResolvedSearchService svc, {String query = 'Proma AI'}) async {
  final sw = Stopwatch()..start();
  ServiceTestResult search;
  try {
    final results = _usable(await searchWithService(h, svc, query, 5));
    final ms = sw.elapsedMilliseconds;
    if (results.isEmpty) {
      search = ServiceTestResult(
        ok: false,
        ms: ms,
        code: 'empty',
        reason: testReasons['empty'],
        error: '${svc.label} 响应正常，但「$query」没有返回结果${svc.kind == 'custom' ? '（若接口确有结果，请检查结果数组路径）' : ''}',
      );
    } else {
      search = ServiceTestResult(ok: true, count: results.length, ms: ms, sample: results.first.title, results: results.take(5).toList());
    }
  } catch (e) {
    final err = e is WebToolError ? e : WebToolError('$e', 'http');
    search = ServiceTestResult(ok: false, ms: sw.elapsedMilliseconds, code: err.code, reason: testReasons[err.code] ?? '失败', error: err.message);
  }
  if (svc.kind != 'deepseek') return search;
  final sw2 = Stopwatch()..start();
  ServiceTestPart fetchPart;
  try {
    final page = await fetchPageDeepSeek(h, 'https://example.com', svc.key, svc.baseUrl);
    final body = page.content.replaceAll(RegExp(r'\s+'), ' ').trim();
    fetchPart = ServiceTestPart(
      ok: true,
      ms: sw2.elapsedMilliseconds,
      title: page.title.isEmpty ? page.url : page.title,
      sample: body.isEmpty ? null : (body.length > 80 ? '${body.substring(0, 80)}…' : body),
    );
  } catch (e) {
    final err = e is WebToolError ? e : WebToolError('$e', 'http');
    fetchPart = ServiceTestPart(ok: false, ms: sw2.elapsedMilliseconds, code: err.code, reason: testReasons[err.code] ?? '失败', error: err.message);
  }
  final searchPart = ServiceTestPart(
    ok: search.ok,
    count: search.count,
    ms: search.ms,
    sample: search.sample,
    error: search.error,
    code: search.code,
    reason: search.reason,
  );
  final ok = search.ok && fetchPart.ok;
  final bits = [if (!search.ok) '搜索：${search.error}', if (!fetchPart.ok) '抓取：${fetchPart.error}'];
  return ServiceTestResult(
    ok: ok,
    count: search.count,
    ms: search.ms,
    sample: search.sample,
    results: search.results,
    error: bits.isNotEmpty ? bits.join('；') : search.error,
    code: ok ? search.code : (!search.ok ? search.code : fetchPart.code),
    reason: ok ? search.reason : (!search.ok ? search.reason : fetchPart.reason),
    search: searchPart,
    fetch: fetchPart,
  );
}

/// 编辑页保存前的校验（ipc.ts validateDraft）；通过返回 null。
String? validateSearchDraft(SearchServiceStored d) {
  if (!searchKinds.contains(d.kind)) return '不支持的搜索服务类型';
  if (const ['searxng', 'custom', 'model'].contains(d.kind)) {
    final u = (d.baseUrl ?? '').trim();
    if (u.isEmpty) return '请填写接口地址';
    final p = Uri.tryParse(u);
    if (p == null || !p.hasScheme || p.host.isEmpty) return '接口地址不是有效的网址（需要以 http:// 或 https:// 开头）';
    if (p.scheme != 'http' && p.scheme != 'https') return '接口地址只能是 http / https';
  }
  if (d.kind == 'deepseek' && (d.baseUrl ?? '').trim().isNotEmpty) {
    try {
      normalizeDeepSeekBase(d.baseUrl);
    } on WebToolError catch (e) {
      return e.message;
    }
  }
  if (d.kind == 'custom') {
    final c = d.custom;
    if (c == null) return '请配置请求方式与结果映射';
    final results = c.map['results'];
    if (results == null || (results.trim().isEmpty && results.isNotEmpty)) return '请填写结果数组的路径（根就是数组时填 \$）';
    if ((c.map['url'] ?? '').trim().isEmpty) return '请填写「网址」字段的路径';
    if (c.method == 'POST' && (c.bodyTemplate ?? '').trim().isNotEmpty) {
      try {
        jsonDecode(c.bodyTemplate!.replaceAll('{query}', 'q').replaceAll('{count}', '5').replaceAll('{key}', 'k'));
      } catch (_) {
        return '请求体模板不是有效的 JSON（{query} 要放在引号里，{count} 不加引号）';
      }
    }
  }
  if (d.kind == 'model') {
    if ((d.model?.modelId ?? '').trim().isEmpty) return '请填写或拉取并选择模型';
    final eb = d.model!.extraBody?.trim() ?? '';
    if (eb.isNotEmpty) {
      try {
        final v = jsonDecode(eb);
        if (v is! Map) return '额外请求参数必须是 JSON 对象';
      } catch (_) {
        return '额外请求参数不是有效的 JSON';
      }
    }
  }
  return null;
}
