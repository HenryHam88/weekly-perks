import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'conn_test.dart';
import 'providers.dart';
import 'web_search.dart';

export 'web_search.dart';

class LlmReply {
  final String content;
  final List<WebSource> sources;
  const LlmReply(this.content, {this.sources = const []});
}

class LlmException implements Exception {
  final String message;
  LlmException(this.message);
  @override
  String toString() => message;
}

/// OpenAI 兼容的对话接口客户端。
///
/// **不会自动重试**：一次调用最多发一次对话请求（Kimi 联网是多轮工具调用，最多 3 轮；
/// 另外只有「接口因为参数名拒绝了请求（400）」时才会换个参数名再发一次，那种请求不计费）。
/// 失败就把原因交给用户，由用户决定要不要再试。
class LlmClient {
  final String baseUrl;
  final String apiKey;
  final String model;
  final String kind;
  final String? reasoning;

  /// 已经解析好的联网方式（不会是 auto）。
  final WebMethod webMethod;
  final Map<String, dynamic> webExtra;

  /// 每发一次对话请求就调用一次（用来数今天的调用次数）。
  final void Function()? onRequest;
  final http.Client client;
  LlmClient({
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.kind = 'custom',
    this.reasoning,
    this.webMethod = WebMethod.none,
    this.webExtra = const {},
    this.onRequest,
    http.Client? client,
  }) : client = client ?? http.Client();

  String get _base {
    var b = baseUrl.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (b.endsWith('/chat/completions')) {
      b = b.substring(0, b.length - '/chat/completions'.length);
    }
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    return b;
  }

  Uri get endpoint => Uri.parse('$_base/chat/completions');

  bool get isDeepSeek =>
      kind == 'deepseek' ||
      Uri.tryParse(baseUrl.trim())?.host == 'api.deepseek.com';

  /// 这个客户端能不能联网。
  bool get canWeb => webMethod != WebMethod.none;

  /// 按模型名猜能不能看图（用户手动标记的在 [LlmProvider.canSee] 里算）。
  bool get canSeeImages => ModelCatalog.canSeeImages(model);

  Map<String, String> get _headers => {
    if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
    'Content-Type': 'application/json',
  };

  /// 构造一次对话请求的请求体（不发出）。
  Map<String, Object?> body(
    List<Map<String, Object?>> messages, {
    bool json = false,
    WebMode web = WebMode.off,
    double temperature = 0.7,
    int? maxTokens,
    String? maxKey,
  }) {
    final method = web == WebMode.off ? WebMethod.none : webMethod;
    var useModel = model;
    if (method == WebMethod.openrouter && !model.contains(':online')) {
      useModel = '$model:online';
    }
    final b = <String, Object?>{
      'model': useModel,
      'messages': messages,
      'temperature': temperature,
      'stream': false,
    };
    if (maxTokens != null) b[maxKey ?? 'max_tokens'] = maxTokens;
    switch (method) {
      case WebMethod.deepseek:
        b['tools'] = [
          {'type': 'deepseek_web_search'},
          {'type': 'deepseek_read_url'},
        ];
      case WebMethod.qwen:
        b['enable_search'] = true;
        b['search_options'] = {'enable_source': true, 'forced_search': true};
      case WebMethod.zhipu:
        b['tools'] = [
          {
            'type': 'web_search',
            'web_search': {
              'enable': true,
              'search_result': true,
              'search_engine': 'search_pro',
              'count': 5,
            },
          },
        ];
      case WebMethod.param:
        b.addAll(webExtra);
      case _:
        break;
    }
    // 联网时不要求 json_object（DeepSeek 的联网工具不能一起用，其他的也未必支持），靠提示词约束
    if (json && method == WebMethod.none) {
      b['response_format'] = {'type': 'json_object'};
    }
    // 思考档位：DeepSeek 联网时按普通 / 深度搜索的规则；其他请求按用户选的档位
    Reasoning.apply(
      b,
      kind: kind,
      model: model,
      level: reasoning,
      deepSearch: method == WebMethod.deepseek && web == WebMode.deep,
      normalSearch: method == WebMethod.deepseek && web == WebMode.normal,
    );
    return b;
  }

  /// 发一次对话请求。[web] 为 off 时不联网。
  Future<LlmReply> chat(
    List<Map<String, Object?>> messages, {
    bool json = false,
    WebMode web = WebMode.off,
    double temperature = 0.7,
    Duration? timeout,
    int? maxTokens,
  }) async {
    final on = web != WebMode.off && canWeb;
    final wait =
        timeout ??
        Duration(seconds: on ? (web == WebMode.deep ? 420 : 240) : 120);
    try {
      if (on && webMethod == WebMethod.xai) {
        return await _chatXai(messages, wait: wait, maxTokens: maxTokens);
      }
      if (on && webMethod == WebMethod.kimi) {
        return await _chatKimi(
          messages,
          json: json,
          temperature: temperature,
          wait: wait,
          maxTokens: maxTokens,
        );
      }
      final j = await _post(
        endpoint,
        (key) => body(
          messages,
          json: json,
          web: on ? web : WebMode.off,
          temperature: temperature,
          maxTokens: maxTokens,
          maxKey: key,
        ),
        wait,
        dropJson: json && !on,
      );
      return _reply(j);
    } on LlmException {
      rethrow;
    } on TimeoutException {
      throw LlmException('请求超时（${wait.inSeconds} 秒）');
    } on FormatException {
      throw LlmException('返回的内容不是合法 JSON');
    } catch (e) {
      throw LlmException(ConnTest.network(e).message);
    }
  }

  LlmReply _reply(Map<String, dynamic> j) {
    final msg = (j['choices'] is List && (j['choices'] as List).isNotEmpty)
        ? (j['choices'] as List).first['message']
        : null;
    final m = msg is Map ? msg.cast<String, dynamic>() : null;
    final c = m?['content'];
    final content = c is List
        ? c.map((x) => x is Map ? '${x['text'] ?? ''}' : '$x').join()
        : '${c ?? ''}';
    if (content.trim().isEmpty) {
      throw LlmException('模型返回了空内容（思考可能用完了输出上限，可以在「AI 模型」里把思考强度调低再试）');
    }
    return LlmReply(content, sources: parseWebSources(j, m));
  }

  /// 发一次 POST。[build] 拿到「长度参数的名字」返回请求体：个别新模型只认 max_completion_tokens，
  /// 个别接口不认 response_format，遇到 400 时换一下再发一次（400 不计费，也不算重试）。
  Future<Map<String, dynamic>> _post(
    Uri url,
    Map<String, Object?> Function(String maxKey) build,
    Duration wait, {
    bool dropJson = false,
  }) async {
    var maxKey = 'max_tokens';
    var drop = false;
    for (var attempt = 0; attempt < 3; attempt++) {
      final b = build(maxKey);
      if (drop) b.remove('response_format');
      onRequest?.call();
      final r = await client
          .post(url, headers: _headers, body: jsonEncode(b))
          .timeout(wait);
      final text = utf8.decode(r.bodyBytes, allowMalformed: true);
      if (r.statusCode == 400) {
        if (maxKey == 'max_tokens' &&
            text.contains('max_completion_tokens') &&
            b.containsKey('max_tokens')) {
          maxKey = 'max_completion_tokens';
          continue;
        }
        if (dropJson && !drop && text.contains('response_format')) {
          drop = true;
          continue;
        }
      }
      if (r.statusCode != 200) {
        throw LlmException(ConnTest.explain(r.statusCode, text).message);
      }
      final j = jsonDecode(text);
      if (j is! Map) throw LlmException('返回的内容不是模型接口的格式，检查接口地址是否写到 /v1 这一级');
      if (j['error'] != null && j['choices'] == null) {
        throw LlmException('服务商返回了错误：${ConnTest.detail(text)}');
      }
      return j.cast<String, dynamic>();
    }
    throw LlmException('请求被服务商拒绝（400）');
  }

  /// Grok 联网：走 Responses 接口 + web_search 工具（xAI 文档：docs.x.ai/docs/guides/tools/search-tools）。
  Future<LlmReply> _chatXai(
    List<Map<String, Object?>> messages, {
    required Duration wait,
    int? maxTokens,
  }) async {
    Map<String, Object?> build(String _) {
      final b = <String, Object?>{
        'model': model,
        'input': [
          for (final m in messages)
            {'role': m['role'], 'content': m['content']},
        ],
        'tools': [
          {'type': 'web_search'},
        ],
        'stream': false,
        'store': false,
        'max_output_tokens': ?maxTokens,
      };
      final tmp = <String, Object?>{};
      Reasoning.apply(tmp, kind: kind, model: model, level: reasoning);
      if (tmp['reasoning_effort'] != null) {
        b['reasoning'] = {'effort': tmp['reasoning_effort']};
      }
      return b;
    }

    final j = await _post(Uri.parse('$_base/responses'), build, wait);
    final texts = StringBuffer();
    final sources = <String, WebSource>{};
    final out = j['output'];
    if (out is List) {
      for (final it in out) {
        if (it is! Map || it['type'] != 'message') continue;
        for (final c in (it['content'] as List?) ?? const []) {
          if (c is! Map) continue;
          if (c['type'] == 'output_text') texts.write('${c['text'] ?? ''}');
          for (final a in (c['annotations'] as List?) ?? const []) {
            if (a is Map && '${a['url'] ?? ''}'.startsWith('http')) {
              sources.putIfAbsent(
                '${a['url']}',
                () => WebSource('${a['url']}', '${a['title'] ?? ''}'),
              );
            }
          }
        }
      }
    }
    var content = texts.toString();
    if (content.trim().isEmpty && j['output_text'] is String) {
      content = j['output_text'] as String;
    }
    if (content.trim().isEmpty) throw LlmException('模型返回了空内容');
    for (final s in parseWebSources(j, null)) {
      sources.putIfAbsent(s.url, () => s);
    }
    return LlmReply(content, sources: sources.values.take(12).toList());
  }

  /// Kimi 联网：官方 Formula 工具 moonshot/web-search（platform.kimi.ai/docs/guide/use-official-tools）。
  /// 取工具声明 → 对话 → 模型要搜就执行 → 把结果回给模型；最多 3 轮，最后一轮不再给工具，强制回答。
  Future<LlmReply> _chatKimi(
    List<Map<String, Object?>> messages, {
    required bool json,
    required double temperature,
    required Duration wait,
    int? maxTokens,
  }) async {
    const formula = 'moonshot/web-search:latest';
    final tr = await client
        .get(Uri.parse('$_base/formulas/$formula/tools'), headers: _headers)
        .timeout(const Duration(seconds: 30));
    if (tr.statusCode != 200) {
      throw LlmException(
        ConnTest.explain(
          tr.statusCode,
          utf8.decode(tr.bodyBytes, allowMalformed: true),
          model: false,
        ).message,
      );
    }
    final tools = (jsonDecode(utf8.decode(tr.bodyBytes)) as Map)['tools'];
    final msgs = [...messages];
    final seen = <String, WebSource>{};
    for (var round = 0; round < 3; round++) {
      final last = round == 2;
      final j = await _post(endpoint, (key) {
        final b = body(
          msgs,
          web: WebMode.off,
          temperature: temperature,
          maxTokens: maxTokens,
          maxKey: key,
        );
        if (!last) b['tools'] = tools;
        return b;
      }, wait);
      final msg = ((j['choices'] as List).first as Map)['message'] as Map;
      final calls = (msg['tool_calls'] as List?) ?? const [];
      if (calls.isEmpty || last) {
        final r = _reply(j);
        return LlmReply(
          r.content,
          sources: [...seen.values, ...r.sources].take(12).toList(),
        );
      }
      msgs.add({
        'role': 'assistant',
        'content': msg['content'] ?? '',
        'tool_calls': calls,
      });
      for (final tc in calls.take(3)) {
        final fn = (tc as Map)['function'] as Map;
        final fr = await client
            .post(
              Uri.parse('$_base/formulas/$formula/fibers'),
              headers: _headers,
              body: jsonEncode({
                'name': fn['name'],
                'arguments': fn['arguments'],
              }),
            )
            .timeout(wait);
        String result;
        if (fr.statusCode == 200) {
          final ctx =
              ((jsonDecode(utf8.decode(fr.bodyBytes)) as Map)['context']
                  as Map?) ??
              const {};
          result = '${ctx['output'] ?? ctx['encrypted_output'] ?? ''}';
        } else {
          result = '搜索失败（${fr.statusCode}）';
        }
        msgs.add({'role': 'tool', 'tool_call_id': tc['id'], 'content': result});
      }
    }
    throw LlmException('模型没有给出回答');
  }

  /// 要 JSON：只发一次请求。解析失败直接报错（附上原文开头），不自动重试。
  Future<Map<String, dynamic>> chatJson(
    List<Map<String, Object?>> messages, {
    Duration? timeout,
    int? maxTokens,
    WebMode web = WebMode.off,
    double temperature = 0.4,
  }) async {
    final r = await chat(
      messages,
      json: true,
      temperature: temperature,
      timeout: timeout,
      maxTokens: maxTokens,
      web: web,
    );
    final m = extractJson(r.content);
    if (m != null) return m;
    final head = r.content.trim().replaceAll(RegExp(r'\s+'), ' ');
    throw LlmException(
      '模型没有返回合法的 JSON（开头：${head.length > 80 ? '${head.substring(0, 80)}…' : head}）。可以稍后重试，或换一个模型',
    );
  }
}

/// 从模型输出里取 JSON 对象（容忍 ```json 包裹和前后多余文字）。
Map<String, dynamic>? extractJson(String s) {
  var t = s.trim();
  final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  try {
    final v = jsonDecode(t);
    if (v is Map) return v.cast<String, dynamic>();
  } catch (_) {}
  final a = t.indexOf('{'), b = t.lastIndexOf('}');
  if (a >= 0 && b > a) {
    try {
      final v = jsonDecode(t.substring(a, b + 1));
      if (v is Map) return v.cast<String, dynamic>();
    } catch (_) {}
  }
  return null;
}
