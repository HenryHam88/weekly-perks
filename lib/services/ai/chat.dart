// 对话请求：照搬 Proma `packages/core/src/providers/{openai-adapter,anthropic-adapter,sse-reader}.ts`。
// 两种协议（OpenAI Chat Completions / Anthropic Messages），一律流式（SSE）；首字节前按 Proma 的策略自动重试。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'channels.dart';
import 'thinking.dart';

const appUserAgent = 'WeeklyPerks/0.1.2 (+https://github.com/HenryHam88/weekly-perks)';

/// 给界面看的错误。[kind]：config / network / timeout / http / stream / format
class LlmException implements Exception {
  final String message;
  final String kind;
  final int? status;
  LlmException(this.message, {this.kind = 'config', this.status});

  /// 请求根本没连上（断网 / 超时）。
  bool get noConnection => kind == 'network' || kind == 'timeout';
  @override
  String toString() => message;
}

class HttpError implements Exception {
  final String message;
  final int status;
  final String body;
  HttpError(this.message, this.status, this.body);
  @override
  String toString() => message;
}

/// 200 之后流里返回的 error 事件：不重试。
class ProviderStreamError implements Exception {
  final String message;
  ProviderStreamError(this.message);
  @override
  String toString() => message;
}

class ToolDef {
  final String name, description;
  final Map<String, Object?> parameters;
  const ToolDef(this.name, this.description, this.parameters);
}

class ToolCall {
  final String id, name;
  final Map<String, dynamic> arguments;
  const ToolCall(this.id, this.name, this.arguments);
}

class ToolResult {
  final String toolCallId, content;
  final bool isError;
  const ToolResult(this.toolCallId, this.content, {this.isError = false});
}

class ThinkingBlock {
  String thinking;
  String? signature;
  ThinkingBlock(this.thinking, [this.signature]);
}

/// 工具续接消息：assistant（本轮输出 + 工具调用）或 tool（工具结果）。
class ContinuationMessage {
  final String role;
  final String content;
  final String reasoning;
  final List<ThinkingBlock> thinkingBlocks;
  final List<ToolCall> toolCalls;
  final List<Map<String, dynamic>>? serverBlocks;
  final List<ToolResult> results;
  const ContinuationMessage.assistant({
    required this.content,
    this.reasoning = '',
    this.thinkingBlocks = const [],
    this.toolCalls = const [],
    this.serverBlocks,
  }) : role = 'assistant',
       results = const [];
  const ContinuationMessage.tool(this.results)
    : role = 'tool',
      content = '',
      reasoning = '',
      thinkingBlocks = const [],
      toolCalls = const [],
      serverBlocks = null;
}

class ChatImage {
  final String mediaType;
  final String data; // base64
  const ChatImage(this.mediaType, this.data);
}

class StreamRequestInput {
  final String provider;
  final String baseUrl;
  final String apiKey;
  final String modelId;
  final String? systemMessage;
  final String userMessage;
  final List<ChatImage> images;
  final List<ToolDef>? tools;
  final List<Map<String, dynamic>>? serverTools;
  final Map<String, dynamic>? extraBody;
  final List<ContinuationMessage>? continuationMessages;
  final ThinkingControl thinkingControl;
  final String? thinkingLevel;
  final int? thinkingBudget;

  /// 本 App 的输出上限（Proma 的 Chat 不设；Anthropic 协议的基础上限 8192 用它替换）。
  final int? maxTokens;
  const StreamRequestInput({
    required this.provider,
    required this.baseUrl,
    required this.apiKey,
    required this.modelId,
    this.systemMessage,
    required this.userMessage,
    this.images = const [],
    this.tools,
    this.serverTools,
    this.extraBody,
    this.continuationMessages,
    required this.thinkingControl,
    this.thinkingLevel,
    this.thinkingBudget,
    this.maxTokens,
  });
}

class ProviderRequest {
  final String url;
  final Map<String, String> headers;
  final String body;
  const ProviderRequest(this.url, this.headers, this.body);
}

/// SSE 事件：type = chunk / reasoning / reasoning_signature / reasoning_block_start / reasoning_block_stop /
/// tool_call_start / tool_call_delta / server_tool_block / done / error
class StreamEvent {
  final String type;
  final String? delta;
  final String? toolCallId;
  final String? toolName;
  final String? stopReason;
  final Map<String, dynamic>? block;
  const StreamEvent(this.type, {this.delta, this.toolCallId, this.toolName, this.stopReason, this.block});
}

({ThinkingControl control, ThinkingSelection? selection, bool active}) resolveChatThinking(StreamRequestInput i) {
  final c = i.thinkingControl;
  final requested = ThinkingSelection(i.thinkingLevel ?? 'off', i.thinkingBudget);
  final sel = resolveEffectiveThinking(c, explicit: requested);
  return (control: c, selection: sel, active: isThinkingActive(c, sel?.level));
}

abstract class ProviderAdapter {
  String get providerType;
  ProviderRequest buildStreamRequest(StreamRequestInput input);
  List<StreamEvent> parseSseLine(String jsonLine);
}

ProviderAdapter adapterFor(String provider) => isAnthropicProtocol(provider) ? AnthropicAdapter(provider) : OpenAiAdapter(provider);

// ===== OpenAI Chat Completions =====

class OpenAiAdapter implements ProviderAdapter {
  @override
  final String providerType;
  OpenAiAdapter([this.providerType = 'openai']);

  Object _content(String text, List<ChatImage> images) {
    if (images.isEmpty) return text;
    return [
      for (final img in images)
        {
          'type': 'image_url',
          'image_url': {'url': 'data:${img.mediaType};base64,${img.data}'},
        },
      if (text.isNotEmpty) {'type': 'text', 'text': text},
    ];
  }

  @override
  ProviderRequest buildStreamRequest(StreamRequestInput input) {
    final url = resolveOpenAIChatCompletionsUrl(input.baseUrl);
    final messages = <Map<String, Object?>>[
      if ((input.systemMessage ?? '').isNotEmpty) {'role': 'system', 'content': input.systemMessage},
      {'role': 'user', 'content': _content(input.userMessage, input.images)},
    ];
    var body = <String, Object?>{'model': input.modelId, 'messages': messages, 'stream': true};
    if (input.maxTokens != null) {
      // 官方 OpenAI 的推理模型只认 max_completion_tokens，其他兼容接口用 max_tokens（本 App 扩展）
      body[providerType == 'openai' ? 'max_completion_tokens' : 'max_tokens'] = input.maxTokens;
    }
    final t = resolveChatThinking(input);
    body = applyThinkingToBody(body, t.control, t.selection);
    if (input.tools != null && input.tools!.isNotEmpty) {
      body['tools'] = [
        for (final tool in input.tools!)
          {
            'type': 'function',
            'function': {'name': tool.name, 'description': tool.description, 'parameters': tool.parameters},
          },
      ];
    }
    for (final c in input.continuationMessages ?? const <ContinuationMessage>[]) {
      if (c.role == 'assistant') {
        messages.add({
          'role': 'assistant',
          'content': c.content.isEmpty ? null : c.content,
          // DeepSeek 等思考模式下的工具调用要求回传 reasoning_content（本 App 扩展，见对照清单）
          if (c.reasoning.isNotEmpty) 'reasoning_content': c.reasoning,
          'tool_calls': [
            for (final tc in c.toolCalls)
              {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': jsonEncode(tc.arguments)},
              },
          ],
        });
      } else {
        for (final r in c.results) {
          messages.add({'role': 'tool', 'content': r.content, 'tool_call_id': r.toolCallId});
        }
      }
    }
    for (final e in (input.extraBody ?? const <String, dynamic>{}).entries) {
      if (!body.containsKey(e.key)) body[e.key] = e.value;
    }
    return ProviderRequest(url, {'Authorization': 'Bearer ${input.apiKey}', 'content-type': 'application/json'}, jsonEncode(body));
  }

  @override
  List<StreamEvent> parseSseLine(String jsonLine) {
    try {
      final chunk = jsonDecode(jsonLine);
      if (chunk is! Map) return const [];
      final choices = chunk['choices'];
      final choice = choices is List && choices.isNotEmpty && choices.first is Map ? choices.first as Map : null;
      final delta = choice?['delta'] is Map ? choice!['delta'] as Map : null;
      final events = <StreamEvent>[];
      final content = delta?['content'];
      if (content is String && content.isNotEmpty) events.add(StreamEvent('chunk', delta: content));
      final rc = delta?['reasoning_content'];
      if (rc is String && rc.isNotEmpty) events.add(StreamEvent('reasoning', delta: rc));
      final tcs = delta?['tool_calls'];
      if (tcs is List) {
        for (final tc in tcs.whereType<Map>()) {
          final f = tc['function'] is Map ? tc['function'] as Map : const {};
          final id = '${tc['id'] ?? ''}';
          final name = f['name'];
          if (name is String && name.isNotEmpty) {
            events.add(StreamEvent('tool_call_start', toolCallId: id.isNotEmpty ? id : 'tc_${tc['index'] ?? 0}', toolName: name));
          }
          final args = f['arguments'];
          if (args is String && args.isNotEmpty) events.add(StreamEvent('tool_call_delta', toolCallId: id, delta: args));
        }
      }
      if (choice?['finish_reason'] == 'tool_calls') events.add(const StreamEvent('done', stopReason: 'tool_use'));
      return events;
    } catch (_) {
      return const [];
    }
  }
}

// ===== Anthropic Messages =====

bool isServerToolBlockType(String? type) => type != null && (type == 'server_tool_use' || (type.endsWith('_tool_result') && type != 'tool_result'));

class AnthropicAdapter implements ProviderAdapter {
  @override
  final String providerType;
  AnthropicAdapter([this.providerType = 'anthropic']);

  Map<String, String> _headers(String apiKey) {
    final h = {'anthropic-version': '2023-06-01', 'content-type': 'application/json'};
    final p = providerType;
    if (p == 'kimi-coding' || p == 'zhipu-coding' || p == 'zhipu-coding-team') {
      return {...h, 'Authorization': 'Bearer $apiKey', 'User-Agent': appUserAgent};
    }
    if (p == 'xiaomi-token-plan' || p == 'qwen-token-plan') {
      return {...h, 'Authorization': 'Bearer $apiKey', 'User-Agent': appUserAgent};
    }
    if (p == 'minimax' || p == 'qwen-anthropic') return {...h, 'Authorization': 'Bearer $apiKey'};
    if (p == 'xiaomi') return {...h, 'api-key': apiKey};
    return {...h, 'x-api-key': apiKey, 'Authorization': 'Bearer $apiKey'};
  }

  Object _content(String text, List<ChatImage> images) {
    if (images.isEmpty) return text;
    return [
      for (final img in images)
        {
          'type': 'image',
          'source': {'type': 'base64', 'media_type': img.mediaType, 'data': img.data},
        },
      if (text.isNotEmpty) {'type': 'text', 'text': text},
    ];
  }

  @override
  ProviderRequest buildStreamRequest(StreamRequestInput input) {
    final url = resolveAnthropicMessagesUrl(input.baseUrl, providerType);
    final messages = <Map<String, Object?>>[
      {'role': 'user', 'content': _content(input.userMessage, input.images)},
    ];
    final t = resolveChatThinking(input);
    final baseMax = input.maxTokens ?? (providerType == 'minimax' ? 2048 : 8192);
    var body = <String, Object?>{'model': input.modelId, 'max_tokens': baseMax, 'messages': messages, 'stream': true};
    if (providerType != 'minimax') body = applyThinkingToBody(body, t.control, t.selection);
    if ((input.systemMessage ?? '').isNotEmpty) body['system'] = input.systemMessage;
    final allTools = [
      for (final tool in input.tools ?? const <ToolDef>[]) {'name': tool.name, 'description': tool.description, 'input_schema': tool.parameters},
      ...?input.serverTools,
    ];
    if (allTools.isNotEmpty) body['tools'] = allTools;
    for (final c in input.continuationMessages ?? const <ContinuationMessage>[]) {
      if (c.role == 'assistant') {
        final content = <Map<String, Object?>>[];
        if (t.active) {
          if (c.thinkingBlocks.isNotEmpty) {
            for (final b in c.thinkingBlocks) {
              content.add({'type': 'thinking', 'thinking': b.thinking, if (b.signature != null) 'signature': b.signature});
            }
          } else if (c.reasoning.isNotEmpty) {
            content.add({'type': 'thinking', 'thinking': c.reasoning});
          }
        }
        if (c.serverBlocks != null) content.addAll(c.serverBlocks!);
        if (c.content.isNotEmpty) content.add({'type': 'text', 'text': c.content});
        for (final tc in c.toolCalls) {
          content.add({'type': 'tool_use', 'id': tc.id, 'name': tc.name, 'input': tc.arguments});
        }
        messages.add({'role': 'assistant', 'content': content});
      } else {
        messages.add({
          'role': 'user',
          'content': [
            for (final r in c.results) {'type': 'tool_result', 'tool_use_id': r.toolCallId, 'content': r.content, 'is_error': r.isError},
          ],
        });
      }
    }
    return ProviderRequest(url, _headers(input.apiKey), jsonEncode(body));
  }

  @override
  List<StreamEvent> parseSseLine(String jsonLine) {
    try {
      final e = jsonDecode(jsonLine);
      if (e is! Map) return const [];
      final events = <StreamEvent>[];
      final type = e['type'];
      if (type == 'content_block_start') {
        final b = e['content_block'] is Map ? (e['content_block'] as Map).cast<String, dynamic>() : null;
        if (b?['type'] == 'tool_use') {
          events.add(StreamEvent('tool_call_start', toolCallId: '${b!['id'] ?? ''}', toolName: '${b['name'] ?? ''}'));
        } else if (b?['type'] == 'thinking') {
          events.add(const StreamEvent('reasoning_block_start'));
        } else if (b != null && isServerToolBlockType(b['type'] as String?)) {
          events.add(StreamEvent('server_tool_block', block: {...b}));
        }
      }
      if (type == 'error') {
        final err = e['error'] is Map ? e['error'] as Map : const {};
        events.add(StreamEvent('error', delta: '${err['message'] ?? err['type'] ?? '模型生成失败'}'));
      }
      if (type == 'content_block_stop') events.add(const StreamEvent('reasoning_block_stop'));
      if (type == 'content_block_delta') {
        final d = e['delta'] is Map ? e['delta'] as Map : const {};
        if (d['type'] == 'thinking_delta' && '${d['thinking'] ?? ''}'.isNotEmpty) {
          events.add(StreamEvent('reasoning', delta: d['thinking'] as String));
        } else if (d['type'] == 'signature_delta' && '${d['signature'] ?? ''}'.isNotEmpty) {
          events.add(StreamEvent('reasoning_signature', delta: d['signature'] as String));
        } else if (d['type'] == 'input_json_delta' && '${d['partial_json'] ?? ''}'.isNotEmpty) {
          events.add(StreamEvent('tool_call_delta', toolCallId: '', delta: d['partial_json'] as String));
        } else if (d['text'] is String && (d['text'] as String).isNotEmpty) {
          events.add(StreamEvent('chunk', delta: d['text'] as String));
        }
      }
      if (type == 'message_delta') {
        final d = e['delta'] is Map ? e['delta'] as Map : const {};
        if (d['stop_reason'] is String) events.add(StreamEvent('done', stopReason: d['stop_reason'] as String));
      }
      return events;
    } catch (_) {
      return const [];
    }
  }
}

// ===== 流式读取 + 首字节前重试 =====

class StreamResult {
  final String content;
  final String reasoning;
  final List<ThinkingBlock> thinkingBlocks;
  final List<ToolCall> toolCalls;
  final String? stopReason;
  final List<Map<String, dynamic>> serverBlocks;
  const StreamResult(this.content, this.reasoning, this.thinkingBlocks, this.toolCalls, this.stopReason, this.serverBlocks);
}

/// Proma sse-reader 的重试参数：最多 5 次尝试，退避 1/2/4/8 秒（±20% 抖动，单次 ≤8 秒），总等待 ≤30 秒；
/// 只在首个事件之前重试；408/425/429/5xx 与网络错误可重试；流内 error 事件不重试；首字节超时 30 秒。
class RetryPolicy {
  final int maxAttempts;
  final Duration maxTotalWait;
  final Duration maxDelay;
  final Duration firstByteTimeout;
  final Future<void> Function(Duration) sleep;
  final Random random;
  RetryPolicy({
    this.maxAttempts = 5,
    this.maxTotalWait = const Duration(seconds: 30),
    this.maxDelay = const Duration(seconds: 8),
    this.firstByteTimeout = const Duration(seconds: 30),
    Future<void> Function(Duration)? sleep,
    Random? random,
  }) : sleep = sleep ?? ((d) => Future<void>.delayed(d)),
       random = random ?? Random();

  int delayMs(int attempt, int elapsedMs) {
    final remaining = maxTotalWait.inMilliseconds - elapsedMs;
    if (remaining <= 0) return 0;
    final base = min(1000 * pow(2, attempt - 1).toInt(), maxDelay.inMilliseconds);
    final jitter = base * (random.nextDouble() * 0.4 - 0.2);
    return min(remaining, max(0, (base + jitter).round()));
  }
}

/// 测试用：替换默认重试策略（注入 sleep）。
RetryPolicy Function()? debugRetryPolicyOverride;

bool isRetriableError(Object e) {
  if (e is ProviderStreamError) return false;
  if (e is HttpError) return e.status == 408 || e.status == 425 || e.status == 429 || e.status >= 500;
  return true;
}

Future<StreamResult> streamSse({
  required http.Client client,
  required ProviderRequest request,
  required ProviderAdapter adapter,
  void Function(StreamEvent)? onEvent,
  void Function()? onAttempt,
  RetryPolicy? policy,
}) async {
  final p = policy ?? debugRetryPolicyOverride?.call() ?? RetryPolicy();
  var elapsed = 0;
  for (var attempt = 1; ; attempt++) {
    var emitted = false;
    try {
      onAttempt?.call();
      return await _runStreamAttempt(client, request, adapter, (e) {
        emitted = true;
        onEvent?.call(e);
      }, p.firstByteTimeout);
    } catch (e) {
      if (emitted) rethrow;
      if (!isRetriableError(e) || attempt >= p.maxAttempts) rethrow;
      final d = p.delayMs(attempt, elapsed);
      if (d <= 0) rethrow;
      elapsed += d;
      await p.sleep(Duration(milliseconds: d));
    }
  }
}

class FirstByteTimeout implements Exception {
  @override
  String toString() => 'First byte timeout';
}

Future<StreamResult> _runStreamAttempt(
  http.Client client,
  ProviderRequest request,
  ProviderAdapter adapter,
  void Function(StreamEvent) onEvent,
  Duration timeout,
) async {
  final abort = Completer<void>();
  final req = http.AbortableRequest('POST', Uri.parse(request.url), abortTrigger: abort.future)
    ..headers.addAll(request.headers)
    ..bodyBytes = utf8.encode(request.body);
  http.StreamedResponse res;
  try {
    res = await client
        .send(req)
        .timeout(
          timeout,
          onTimeout: () {
            if (!abort.isCompleted) abort.complete();
            throw FirstByteTimeout();
          },
        );
  } on http.RequestAbortedException {
    throw FirstByteTimeout();
  }
  if (res.statusCode < 200 || res.statusCode >= 300) {
    var text = '';
    try {
      text = await res.stream.bytesToString();
    } catch (_) {}
    throw HttpError('${adapter.providerType} API 错误 (${res.statusCode}): ${text.length > 300 ? text.substring(0, 300) : text}', res.statusCode, text);
  }
  var content = '', reasoning = '';
  String? stopReason;
  final pending = <String, ({String id, String name, StringBuffer args})>{};
  String? currentToolCallId;
  final thinkingBlocks = <ThinkingBlock>[];
  ThinkingBlock? currentThinking;
  final serverBlocks = <Map<String, dynamic>>[];
  ({Map<String, dynamic> block, StringBuffer args})? currentServer;
  var buffer = '';
  await for (final piece in res.stream.transform(utf8.decoder)) {
    buffer += piece;
    final lines = buffer.split('\n');
    buffer = lines.removeLast();
    for (final rawLine in lines) {
      final line = rawLine.endsWith('\r') ? rawLine.substring(0, rawLine.length - 1) : rawLine;
      String data;
      if (line.startsWith('data: ')) {
        data = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        data = line.substring(5).trim();
      } else {
        continue;
      }
      if (data == '[DONE]' || data.isEmpty) continue;
      for (final ev in adapter.parseSseLine(data)) {
        switch (ev.type) {
          case 'chunk':
            currentServer = null;
            content += ev.delta ?? '';
          case 'reasoning':
            reasoning += ev.delta ?? '';
            if (currentThinking != null) {
              currentThinking.thinking += ev.delta ?? '';
            } else {
              currentThinking = ThinkingBlock(ev.delta ?? '');
              thinkingBlocks.add(currentThinking);
            }
          case 'reasoning_signature':
            if (currentThinking != null) {
              currentThinking.signature = (currentThinking.signature ?? '') + (ev.delta ?? '');
            } else {
              currentThinking = ThinkingBlock('', ev.delta);
              thinkingBlocks.add(currentThinking);
            }
          case 'server_tool_block':
            currentThinking = null;
            currentToolCallId = null;
            currentServer = (block: ev.block!, args: StringBuffer());
            serverBlocks.add(ev.block!);
          case 'tool_call_delta' when currentServer != null && (ev.toolCallId ?? '').isEmpty:
            final cs = currentServer;
            cs.args.write(ev.delta ?? '');
            try {
              cs.block['input'] = jsonDecode(cs.args.toString());
            } catch (_) {}
            continue;
          case 'reasoning_block_start':
            currentThinking = ThinkingBlock('');
            thinkingBlocks.add(currentThinking);
          case 'reasoning_block_stop':
            currentThinking = null;
            currentServer = null;
          case 'tool_call_start':
            currentServer = null;
            currentToolCallId = ev.toolCallId;
            final existing = pending[ev.toolCallId!];
            pending[ev.toolCallId!] = (id: ev.toolCallId!, name: ev.toolName ?? '', args: existing?.args ?? StringBuffer());
          case 'tool_call_delta':
            final id = (ev.toolCallId ?? '').isNotEmpty ? ev.toolCallId : currentToolCallId;
            if (id != null) pending[id]?.args.write(ev.delta ?? '');
          case 'done':
            if (ev.stopReason != null) stopReason = ev.stopReason;
          case 'error':
            throw ProviderStreamError(ev.delta ?? '模型生成失败');
        }
        onEvent(ev);
      }
    }
  }
  final toolCalls = <ToolCall>[];
  for (final p in pending.values) {
    Map<String, dynamic> args = {};
    final s = p.args.toString();
    if (s.isNotEmpty) {
      try {
        final v = jsonDecode(s);
        if (v is Map) args = v.cast<String, dynamic>();
      } catch (_) {}
    }
    toolCalls.add(ToolCall(p.id, p.name, args));
  }
  if (toolCalls.isNotEmpty && stopReason == null) stopReason = 'tool_use';
  onEvent(StreamEvent('done', stopReason: stopReason));
  return StreamResult(content, reasoning, thinkingBlocks, toolCalls, stopReason, serverBlocks);
}
