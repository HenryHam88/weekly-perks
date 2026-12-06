import 'dart:convert';

/// 联网搜索的强度（DeepSeek 服务端联网工具用）：普通联网关闭思考；深度搜索开启思考，搜得更多。
enum WebMode { off, normal, deep }

/// 联网方式：同一个「联网」模型，按服务商用不同的办法让它上网。
/// 照闪卡刷题的 DeepSeek 联网工具，再加上 Proma 的「联网模型 + 额外请求参数」思路。
enum WebMethod {
  auto, // 按服务商自动识别
  deepseek, // deepseek_web_search / deepseek_read_url 服务端工具（deepseek-flash）
  xai, // Grok：Responses 接口 + web_search 工具
  qwen, // 通义千问：enable_search
  kimi, // Kimi：官方 Formula 工具 moonshot/web-search（多轮）
  zhipu, // 智谱：tools 里的 web_search
  openrouter, // OpenRouter：模型名后加 :online
  builtin, // 模型本身就会联网（Perplexity sonar、中转站的联网模型等），不加任何参数
  param, // 自己写要合并进请求的 JSON 参数
  none, // 不联网，只用模型自身知识
}

const webMethodNames = {
  WebMethod.auto: '自动识别',
  WebMethod.deepseek: 'DeepSeek 联网工具',
  WebMethod.xai: 'Grok 联网搜索',
  WebMethod.qwen: '通义千问 enable_search',
  WebMethod.kimi: 'Kimi 联网搜索',
  WebMethod.zhipu: '智谱 web_search',
  WebMethod.openrouter: 'OpenRouter :online',
  WebMethod.builtin: '模型自带联网',
  WebMethod.param: '自定义请求参数',
  WebMethod.none: '不联网',
};

const webMethodHints = {
  WebMethod.auto:
      '按服务商判断：DeepSeek、Grok、通义千问、Kimi、智谱、OpenRouter 都有对应的办法；其他服务商请手动选。',
  WebMethod.deepseek: '请求里带 deepseek_web_search 和 deepseek_read_url 工具。官方只支持 deepseek-flash；中转站转发的也可以选这个。',
  WebMethod.xai: '改走 /responses 接口并带 web_search 工具，按 xAI 的工具调用计费。',
  WebMethod.qwen: '请求里加 enable_search，并要求返回来源。',
  WebMethod.kimi: '用 Kimi 官方的 moonshot/web-search 工具，最多来回 3 轮，每次搜索另计费。',
  WebMethod.zhipu: '请求里加 web_search 工具，并要求返回来源。',
  WebMethod.openrouter: '在模型名后加 :online，由 OpenRouter 代为联网。',
  WebMethod.builtin: '什么都不加，直接问。适合本身就会联网的模型（比如 Perplexity sonar）。',
  WebMethod.param: '把你填的 JSON 合并进请求体，例如 {"enable_search": true}。',
  WebMethod.none: '这个模型只用自身知识，推荐卡片上会标「未联网」。',
};

/// DeepSeek 官方联网工具只支持这两个模型。
const deepseekWebModels = {'deepseek-flash', 'deepseek-v4-flash'};

/// 「联网」设置：方式 + 强度 + 自定义参数。
class WebConfig {
  final WebMethod method;
  final WebMode mode;
  final String extra;
  const WebConfig({
    this.method = WebMethod.auto,
    this.mode = WebMode.normal,
    this.extra = '',
  });

  WebConfig copyWith({WebMethod? method, WebMode? mode, String? extra}) =>
      WebConfig(
        method: method ?? this.method,
        mode: mode ?? this.mode,
        extra: extra ?? this.extra,
      );

  Map<String, dynamic> toJson() => {
    'method': method.name,
    'mode': mode.name,
    if (extra.isNotEmpty) 'extra': extra,
  };

  factory WebConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const WebConfig();
    return WebConfig(
      method: WebMethod.values.firstWhere(
        (m) => m.name == j['method'],
        orElse: () => WebMethod.auto,
      ),
      mode: j['mode'] == 'deep' ? WebMode.deep : WebMode.normal,
      extra: '${j['extra'] ?? ''}',
    );
  }

  /// 自定义参数的 JSON 对象；空返回 {}；不合法返回 null。
  Map<String, dynamic>? get extraMap {
    final t = extra.trim();
    if (t.isEmpty) return <String, dynamic>{};
    try {
      final v = jsonDecode(t);
      if (v is Map) return v.cast<String, dynamic>();
    } catch (_) {}
    return null;
  }
}

/// 自动识别：按服务商类型决定用哪种联网方式。认不出来返回 none。
WebMethod autoWebMethod(String kind, String model) {
  switch (kind) {
    case 'deepseek':
      return deepseekWebModels.contains(model.trim())
          ? WebMethod.deepseek
          : WebMethod.none;
    case 'xai':
      return WebMethod.xai;
    case 'qwen':
      return WebMethod.qwen;
    case 'kimi':
      return WebMethod.kimi;
    case 'zhipu':
      return WebMethod.zhipu;
    case 'openrouter':
      return WebMethod.openrouter;
  }
  return WebMethod.none;
}

WebMethod resolveWebMethod(
  WebConfig c, {
  required String kind,
  required String model,
}) => c.method == WebMethod.auto ? autoWebMethod(kind, model) : c.method;

/// 当前设置下为什么不能联网（能联网返回 null），写给用户看。
String? webProblem(WebConfig c, {required String kind, required String model}) {
  final m = resolveWebMethod(c, kind: kind, model: model);
  if (m == WebMethod.none) {
    if (c.method == WebMethod.auto) {
      if (kind == 'deepseek') {
        return 'DeepSeek 联网工具只支持 deepseek-flash，当前模型是 ${model.trim().isEmpty ? '（未填写）' : model.trim()}。换模型，或在「联网方式」里手动选。';
      }
      return '这个服务商没有可自动识别的联网方式。如果模型本身会联网，选「模型自带联网」；要加参数选「自定义请求参数」。';
    }
    return null; // 用户明确选了「不联网」
  }
  if (m == WebMethod.param) {
    if (c.extra.trim().isEmpty) return '还没有填写自定义请求参数。';
    if (c.extraMap == null) return '自定义请求参数不是合法的 JSON 对象。';
  }
  return null;
}

/// 从一次回复里收集引用来源，认多种格式：
/// OpenAI annotations、DeepSeek server_tool_calls、Perplexity citations / search_results、
/// 通义 search_info、智谱 web_search、Responses 接口的 url_citation。按 URL 去重。
List<WebSource> parseWebSources(
  Map<String, dynamic>? resp,
  Map<String, dynamic>? message, {
  int max = 12,
}) {
  final out = <String, WebSource>{};
  void add(Object? url, [Object? title]) {
    final u = '${url ?? ''}'.trim();
    if (!u.startsWith('http') || out.containsKey(u)) return;
    out[u] = WebSource(u, '${title ?? ''}'.trim());
  }

  Map? asMap(Object? x) => x is Map ? x : null;

  final ann = message?['annotations'];
  if (ann is List) {
    for (final a in ann) {
      final m = asMap(a);
      final u = asMap(m?['url_citation']) ?? m;
      add(u?['url'], u?['title']);
    }
  }
  final steps = message?['server_tool_calls'];
  if (steps is List) {
    for (final st in steps) {
      final calls = asMap(st)?['calls'];
      if (calls is! List) continue;
      for (final c in calls) {
        final srcs = asMap(c)?['sources'];
        if (srcs is! List) continue;
        for (final x in srcs) {
          add(asMap(x)?['url'], asMap(x)?['title']);
        }
      }
    }
  }
  if (resp != null) {
    final results = resp['search_results'];
    if (results is List) {
      for (final r in results) {
        add(asMap(r)?['url'], asMap(r)?['title']);
      }
    }
    final cit = resp['citations'];
    if (cit is List) {
      for (final c in cit) {
        if (c is String) {
          add(c);
        } else {
          add(asMap(c)?['url'], asMap(c)?['title']);
        }
      }
    }
    final info = asMap(resp['search_info'])?['search_results'];
    if (info is List) {
      for (final r in info) {
        add(asMap(r)?['url'], asMap(r)?['title']);
      }
    }
    final zhipu = resp['web_search'];
    if (zhipu is List) {
      for (final r in zhipu) {
        add(asMap(r)?['link'], asMap(r)?['title']);
      }
    }
  }
  return out.values.take(max).toList();
}

class WebSource {
  final String url;
  final String title;
  const WebSource(this.url, this.title);
  Map<String, String> toJson() => {
    'url': url,
    'title': title.isEmpty ? (Uri.tryParse(url)?.host ?? url) : title,
  };
}
