import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'providers.dart';

/// 联网方式（DeepSeek 服务端联网工具）：普通联网关闭思考；深度搜索开启思考，搜得更多。
enum WebMode { off, normal, deep }

class WebSource {
  final String url;
  final String title;
  const WebSource(this.url, this.title);
  Map<String, String> toJson() => {'url': url, 'title': title.isEmpty ? (Uri.tryParse(url)?.host ?? url) : title};
}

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
class LlmClient {
  final String baseUrl;
  final String apiKey;
  final String model;
  final String kind;
  final http.Client client;
  LlmClient({required this.baseUrl, required this.apiKey, required this.model, this.kind = 'custom', http.Client? client})
      : client = client ?? http.Client();

  Uri get endpoint {
    var b = baseUrl.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (b.endsWith('/chat/completions')) return Uri.parse(b);
    return Uri.parse('$b/chat/completions');
  }

  bool get isDeepSeek => kind == 'deepseek' || Uri.tryParse(baseUrl.trim())?.host == 'api.deepseek.com';

  /// DeepSeek 联网工具只支持 deepseek-flash。
  bool get canWeb => isDeepSeek && const {'deepseek-flash', 'deepseek-v4-flash'}.contains(model.trim());

  bool get canSeeImages => ModelCatalog.canSeeImages(model);

  Map<String, Object?> body(List<Map<String, Object?>> messages, {bool json = false, WebMode web = WebMode.off, double temperature = 0.7}) {
    final on = web != WebMode.off && canWeb;
    final b = <String, Object?>{
      'model': model,
      'messages': messages,
      'temperature': temperature,
      'stream': false,
      if (on) 'tools': [
        {'type': 'deepseek_web_search'},
        {'type': 'deepseek_read_url'},
      ],
      // 联网工具不能和 json_object 一起用
      if (json && !on) 'response_format': {'type': 'json_object'},
    };
    if (on) Reasoning.apply(b, kind: kind, model: model, deepSearch: web == WebMode.deep, normalSearch: web == WebMode.normal);
    return b;
  }

  Future<LlmReply> chat(List<Map<String, Object?>> messages,
      {bool json = false, WebMode web = WebMode.off, double temperature = 0.7, Duration? timeout, int retries = 3}) async {
    final wait = timeout ?? Duration(seconds: web == WebMode.deep ? 420 : (web == WebMode.normal ? 240 : 180));
    Object? last;
    for (var attempt = 0; attempt < retries; attempt++) {
      try {
        final r = await client
            .post(endpoint,
                headers: {if (apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey', 'Content-Type': 'application/json'},
                body: jsonEncode(body(messages, json: json, web: web, temperature: temperature)))
            .timeout(wait);
        if (r.statusCode == 401 || r.statusCode == 403) throw LlmException('API 密钥无效（${r.statusCode}）');
        if (r.statusCode == 402) throw LlmException('账户余额不足（402）');
        if (r.statusCode == 429 || r.statusCode >= 500) {
          last = LlmException('服务繁忙（${r.statusCode}）');
          await Future.delayed(Duration(seconds: 2 << attempt));
          continue;
        }
        final text = utf8.decode(r.bodyBytes);
        if (r.statusCode != 200) {
          throw LlmException('请求失败（${r.statusCode}）：${text.length > 300 ? text.substring(0, 300) : text}');
        }
        final j = jsonDecode(text);
        final msg = j['choices']?[0]?['message'];
        final content = '${msg?['content'] ?? ''}';
        if (content.trim().isEmpty) {
          last = LlmException('模型返回了空内容');
          continue;
        }
        return LlmReply(content, sources: parseSources(msg is Map ? msg.cast<String, dynamic>() : null));
      } on LlmException catch (e) {
        if (!e.message.startsWith('服务繁忙') && !e.message.startsWith('模型返回')) rethrow;
        last = e;
      } on TimeoutException {
        last = LlmException('请求超时（${wait.inSeconds} 秒）');
      } on FormatException {
        last = LlmException('返回的内容不是合法 JSON');
      } catch (e) {
        last = LlmException('网络错误：$e');
        await Future.delayed(Duration(seconds: 1 << attempt));
      }
    }
    throw last ?? LlmException('请求失败');
  }

  /// 要 JSON：解析失败重试一次。
  Future<Map<String, dynamic>> chatJson(List<Map<String, Object?>> messages, {Duration? timeout}) async {
    for (var i = 0; i < 2; i++) {
      final r = await chat(i == 0 ? messages : [...messages, {'role': 'user', 'content': '上一次的输出不是合法 JSON。只输出一个 JSON 对象，不要任何其他文字。'}],
          json: true, temperature: 0.4, timeout: timeout);
      final m = extractJson(r.content);
      if (m != null) return m;
    }
    throw LlmException('模型没有返回合法的 JSON');
  }

  /// 测试连接：发一句很短的话。
  Future<String> ping() async {
    final r = await chat([
      {'role': 'user', 'content': '只回复：OK'}
    ], retries: 1, timeout: const Duration(seconds: 30), temperature: 0);
    return r.content.trim();
  }

  static List<WebSource> parseSources(Map<String, dynamic>? message, {int max = 10}) {
    if (message == null) return const [];
    final out = <String, WebSource>{};
    final ann = message['annotations'];
    if (ann is List) {
      for (final a in ann) {
        final u = a is Map ? a['url_citation'] : null;
        if (u is Map && '${u['url'] ?? ''}'.startsWith('http')) out.putIfAbsent('${u['url']}', () => WebSource('${u['url']}', '${u['title'] ?? ''}'));
      }
    }
    final steps = message['server_tool_calls'];
    if (steps is List) {
      for (final st in steps) {
        final calls = st is Map ? st['calls'] : null;
        if (calls is! List) continue;
        for (final c in calls) {
          final srcs = c is Map ? c['sources'] : null;
          if (srcs is! List) continue;
          for (final x in srcs) {
            if (x is Map && '${x['url'] ?? ''}'.startsWith('http')) out.putIfAbsent('${x['url']}', () => WebSource('${x['url']}', '${x['title'] ?? ''}'));
          }
        }
      }
    }
    return out.values.take(max).toList();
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
