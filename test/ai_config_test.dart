// v0.1.2 AI 配置（照搬 Proma）：渠道与模型、拉取合并、迁移、搜索链、工具循环、重试策略、调用计数、每日推荐单次运行。
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:weekly_perks/core/db.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/services/ai/channels.dart';
import 'package:weekly_perks/services/ai/chat.dart';
import 'package:weekly_perks/services/ai/chat_runner.dart';
import 'package:weekly_perks/services/ai/search/search.dart';
import 'package:weekly_perks/services/checks.dart';
import 'package:weekly_perks/services/repo.dart';
import 'package:weekly_perks/services/settings.dart';

const _sseHeaders = {'content-type': 'text/event-stream; charset=utf-8'};
const _jsonHeaders = {'content-type': 'application/json; charset=utf-8'};

http.Response _json(Object body, [int code = 200]) => http.Response(jsonEncode(body), code, headers: _jsonHeaders);

http.Response _sse(List<Map<String, Object?>> events) =>
    http.Response([for (final e in events) 'data: ${jsonEncode(e)}\n\n', 'data: [DONE]\n\n'].join(), 200, headers: _sseHeaders);

// ---- OpenAI Chat Completions 流 ----
List<Map<String, Object?>> oaText(String t) => [
  {
    'choices': [
      {
        'delta': {'content': t},
      },
    ],
  },
  {
    'choices': [
      {'delta': {}, 'finish_reason': 'stop'},
    ],
  },
];

List<Map<String, Object?>> oaTool(String id, String name, Map<String, Object?> args) => [
  {
    'choices': [
      {
        'delta': {
          'tool_calls': [
            {
              'index': 0,
              'id': id,
              'function': {'name': name, 'arguments': jsonEncode(args)},
            },
          ],
        },
      },
    ],
  },
  {
    'choices': [
      {'delta': {}, 'finish_reason': 'tool_calls'},
    ],
  },
];

// ---- Anthropic Messages 流 ----
List<Map<String, Object?>> anText(String t) => [
  {'type': 'message_start', 'message': {}},
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'text', 'text': ''},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'text_delta', 'text': t},
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'end_turn'},
  },
  {'type': 'message_stop'},
];

List<Map<String, Object?>> anTool(String id, String name, Map<String, Object?> input) => [
  {'type': 'message_start', 'message': {}},
  {
    'type': 'content_block_start',
    'index': 0,
    'content_block': {'type': 'tool_use', 'id': id, 'name': name, 'input': {}},
  },
  {
    'type': 'content_block_delta',
    'index': 0,
    'delta': {'type': 'input_json_delta', 'partial_json': jsonEncode(input)},
  },
  {'type': 'content_block_stop', 'index': 0},
  {
    'type': 'message_delta',
    'delta': {'stop_reason': 'tool_use'},
  },
  {'type': 'message_stop'},
];

Map<String, Object?> _body(http.Request r) => (jsonDecode(r.body) as Map).cast<String, Object?>();

List<String> _toolNames(http.Request r) => [
  for (final t in (_body(r)['tools'] as List?) ?? const []) '${(t as Map)['name'] ?? (t['function'] as Map?)?['name']}',
];

/// 不真等待的重试策略（记录每次等待）。
RetryPolicy fastPolicy(List<Duration> waits, {Duration firstByte = const Duration(seconds: 30)}) =>
    RetryPolicy(sleep: (d) async => waits.add(d), random: Random(1), firstByteTimeout: firstByte);

Channel _custom({String id = 'c1', String model = 'm1'}) => Channel(
  id: id,
  name: '中转',
  provider: 'custom',
  baseUrl: 'https://relay.example.com/v1',
  models: [ChannelModel(id: model, name: model, source: 'manual')],
);

ResolvedSearchService _svc(String kind, {String key = 'k', String? baseUrl, String? id}) =>
    ResolvedSearchService(id: id ?? kind, kind: kind, label: searchKindLabels[kind]!, key: key, baseUrl: baseUrl);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    debugRetryPolicyOverride = null;
  });

  group('渠道与模型（Proma channel-manager / ChannelForm）', () {
    test('首次使用：自动建一个未启用的 DeepSeek 渠道（预设模型）+ 默认搜索服务 DeepSeek → 博查 → Tavily', () async {
      final s = await Settings.load();
      final ds = s.channels.single;
      expect(ds.provider, 'deepseek');
      expect(ds.enabled, isFalse);
      expect(ds.baseUrl, 'https://api.deepseek.com/anthropic');
      expect(ds.models.map((m) => m.id), containsAll(['deepseek-v4-pro', 'deepseek-v4-flash', 'deepseek-flash', 'deepseek-v4-flash-vision-exp']));
      expect(s.searchServices.map((x) => x.kind), ['deepseek', 'bocha', 'tavily']);
      expect(s.searchServices.every((x) => x.enabled), isTrue);
      // 渠道没启用 → 功能不可用，并说明原因
      final why = <String>[];
      expect(s.client(LlmUse.general, why: why), isNull);
      expect(why.single, contains('未启用'));
      // 启用但没填 Key
      await s.upsertChannel(ds..enabled = true);
      why.clear();
      expect(s.client(LlmUse.general, why: why), isNull);
      expect(why.single, contains('API Key'));
      await s.setChannelKey(ds.id, 'sk-1');
      expect(s.client(LlmUse.general)!.model, 'deepseek-v4-flash');
      expect(s.modelCanSee(LlmUse.vision), isTrue);
      // 重新加载：渠道、Key 都还在
      final s2 = await Settings.load();
      expect(s2.channels.single.enabled, isTrue);
      expect(s2.channelKey(ds.id), 'sk-1');
      expect(s2.channels.length, 1); // 不会重复建 DeepSeek 渠道
    });

    test('拉取合并：手动模型保留；已有模型保留启用 / 思考声明 / 能看图；新模型默认未启用；消失的旧拉取模型丢弃', () {
      final prev = [
        ChannelModel(id: 'manual-x', name: '我的', source: 'manual'),
        ChannelModel(id: 'a', name: 'A', enabled: true, source: 'fetched', vision: true),
        ChannelModel(id: 'gone', name: 'Gone', enabled: true, source: 'fetched'),
      ];
      final fetched = [ChannelModel(id: 'a', name: 'A2', enabled: false), ChannelModel(id: 'b', name: 'B', enabled: true)];
      final m = mergeFetchedModels(prev, fetched);
      expect(m.map((x) => x.id), ['manual-x', 'a', 'b']);
      expect(m[1].enabled, isTrue);
      expect(m[1].vision, isTrue);
      expect(m[2].enabled, isFalse);
    });

    test('手动添加：名称留空用 ID；重复 ID 不加', () {
      final l = [ChannelModel(id: 'x', name: 'x')];
      expect(manualModel(l, 'x', ''), isNull);
      final m = manualModel(l, ' my-model ', '')!;
      expect(m.id, 'my-model');
      expect(m.name, 'my-model');
      expect(m.enabled, isTrue);
      expect(m.source, 'manual');
    });

    test('第三方地址判断与预览地址', () {
      expect(isThirdPartyBaseUrl('deepseek', 'https://api.deepseek.com/anthropic'), isFalse);
      expect(isThirdPartyBaseUrl('deepseek', 'https://relay.example.com/anthropic'), isTrue);
      expect(buildPreviewUrl('https://api.deepseek.com/anthropic', 'deepseek'), 'https://api.deepseek.com/anthropic/v1/messages');
      expect(buildPreviewUrl('https://relay.example.com/v1', 'custom'), 'https://relay.example.com/v1/chat/completions');
    });

    test('删除渠道：选了它的功能一起清空', () async {
      final s = await Settings.load();
      final c = _custom();
      await s.upsertChannel(c);
      await s.setChannelKey(c.id, 'k');
      await s.setFeatureModel(LlmUse.general, ModelRef(c.id, 'm1'));
      expect(s.client(LlmUse.general), isNotNull);
      await s.removeChannel(c.id);
      expect(s.featureModel(LlmUse.general), isNull);
      expect(s.channelKey(c.id), '');
    });
  });

  group('从 v0.1.1 迁移', () {
    Map<String, Object> oldPrefs({required Map<String, Object?> web, String webMethod = 'auto'}) => {
      'providers': jsonEncode([
        {
          'id': 'deepseek',
          'kind': 'deepseek',
          'name': 'DeepSeek',
          'baseUrl': 'https://api.deepseek.com',
          'models': ['deepseek-flash'],
          'modelNames': {},
          'visionModels': [],
        },
        {
          'id': 'jiu',
          'kind': 'custom',
          'name': 'jiu联网',
          'baseUrl': 'https://jiu.example.com/v1',
          'models': ['deepseek-search', 'gpt-x'],
          'modelNames': {'gpt-x': '我的 GPT'},
          'visionModels': ['gpt-x'],
        },
        {
          'id': 'grok',
          'kind': 'xai',
          'name': 'xAI',
          'baseUrl': 'https://api.x.ai/v1',
          'models': ['grok-4'],
          'modelNames': {},
          'visionModels': [],
        },
      ]),
      'use_general': jsonEncode({'providerId': 'deepseek', 'modelId': 'deepseek-flash'}),
      'use_vision': jsonEncode({'providerId': 'jiu', 'modelId': 'gpt-x'}),
      'use_web': jsonEncode(web),
      'web_cfg': jsonEncode({'method': webMethod}),
      'llm_reasoning': jsonEncode({'general|deepseek|deepseek-flash': 'high', 'vision|jiu|gpt-x': 'none'}),
      'ai_calls': jsonEncode({
        '2026-12-06': {'web': 3},
      }),
    };

    test('服务商 → 渠道（同 id、Key、模型名、能看图），功能模型与思考档位；jiu联网 → DeepSeek 搜索服务（中转站，Key 跟过去）', () async {
      SharedPreferences.setMockInitialValues(oldPrefs(web: {'providerId': 'jiu', 'modelId': 'deepseek-search'}));
      FlutterSecureStorage.setMockInitialValues({'key_deepseek': 'sk-ds', 'key_jiu': 'sk-jiu', 'key_grok': 'xai-k'});
      final s = await Settings.load();
      final ds = s.channelById('deepseek')!;
      expect(ds.provider, 'deepseek');
      expect(ds.baseUrl, 'https://api.deepseek.com/anthropic');
      expect(s.channelKey('deepseek'), 'sk-ds');
      final jiu = s.channelById('jiu')!;
      expect(jiu.provider, 'custom');
      expect(jiu.baseUrl, 'https://jiu.example.com/v1/chat/completions'); // Proma：自定义地址按原样请求
      expect(jiu.model('gpt-x')!.name, '我的 GPT');
      expect(jiu.model('gpt-x')!.vision, isTrue);
      expect(s.channelKey('jiu'), 'sk-jiu');
      expect(s.channelById('grok')!.provider, 'custom');
      expect(s.channels.where((c) => c.provider == 'deepseek').length, 1); // 已有 DeepSeek，不再自动建
      expect(s.choiceLabel(LlmUse.general), 'DeepSeek · deepseek-flash');
      expect(s.featureThinking(LlmUse.general), 'high');
      expect(s.featureThinking(LlmUse.vision), 'off');
      // 搜索服务：迁移来的 DeepSeek 搜索排第一，地址规范成 {base}/v1，Key 用中转站自己的
      final first = s.searchServices.first;
      expect(first.kind, 'deepseek');
      expect(first.name, 'jiu联网');
      expect(first.baseUrl, 'https://jiu.example.com/v1');
      expect(s.searchKey(first.id), 'sk-jiu');
      expect(s.resolveSearchChain().first.label, 'jiu联网');
      expect(s.recWeb, isTrue);
      expect(s.migrationNotice, isNull);
      expect(s.callsOn('2026-12-06'), {'web': 3}); // 调用计数保留
      // 只迁移一次
      await s.upsertChannel(jiu..name = '改名');
      final s2 = await Settings.load();
      expect(s2.channelById('jiu')!.name, '改名');
    });

    test('官方 DeepSeek 的旧联网槽位 → 官方 DeepSeek 搜索（不单独存 Key，复用渠道 Key）', () async {
      SharedPreferences.setMockInitialValues(oldPrefs(web: {'providerId': 'deepseek', 'modelId': 'deepseek-flash'}, webMethod: 'deepseek'));
      FlutterSecureStorage.setMockInitialValues({'key_deepseek': 'sk-ds'});
      final s = await Settings.load();
      final first = s.searchServices.first;
      expect(first.kind, 'deepseek');
      expect(first.baseUrl, isNull);
      expect(s.searchKey(first.id), '');
      expect(s.resolveSearch(first)!.key, 'sk-ds');
    });

    test('联网槽位指向非 DeepSeek（xAI）：丢弃并留一次提示', () async {
      SharedPreferences.setMockInitialValues(oldPrefs(web: {'providerId': 'grok', 'modelId': 'grok-4'}));
      FlutterSecureStorage.setMockInitialValues({'key_grok': 'xai-k'});
      final s = await Settings.load();
      expect(s.searchServices.map((x) => x.kind), ['deepseek', 'bocha', 'tavily']);
      expect(s.migrationNotice, contains('xAI'));
      await s.clearMigrationNotice();
      expect((await Settings.load()).migrationNotice, isNull);
    });

    test('备份：新格式带走渠道 / 搜索服务，Key 只在勾选时带；旧版备份恢复时走迁移', () async {
      final s = await Settings.load();
      final c = _custom();
      await s.upsertChannel(c);
      await s.setChannelKey(c.id, 'sk-secret');
      await s.setSearchKey('bocha', 'bocha-secret');
      expect(jsonEncode(s.dump()), isNot(contains('secret')));
      final withKeys = jsonDecode(jsonEncode(s.dump(withKeys: true))) as Map<String, dynamic>;
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final s2 = await Settings.load();
      await s2.restore(withKeys);
      expect(s2.channelById('c1')!.name, '中转');
      expect(s2.channelKey('c1'), 'sk-secret');
      expect(s2.searchKey('bocha'), 'bocha-secret');

      // v0.1.1 的备份
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final s3 = await Settings.load();
      final legacy = <String, dynamic>{
        ...oldPrefs(web: {'providerId': 'jiu', 'modelId': 'deepseek-search'}),
      };
      legacy['_api_keys'] = {'jiu': 'sk-jiu'};
      await s3.restore(legacy);
      expect(s3.channelById('jiu'), isNotNull);
      expect(s3.channelKey('jiu'), 'sk-jiu');
      expect(s3.searchServices.first.name, 'jiu联网');
      expect(s3.searchKey(s3.searchServices.first.id), 'sk-jiu');
    });
  });

  group('搜索服务链（Proma web-tools）', () {
    test('DeepSeek 搜索：POST {base}/v1/tools/search，Bearer 自己的 Key', () async {
      final seen = <http.Request>[];
      final h = WebHttp(
        MockClient((r) async {
          seen.add(r);
          return _json({
            'results': [
              {'title': 'T', 'url': 'https://a.example/1', 'snippet': 's'},
            ],
          });
        }),
      );
      final r = await searchChain(h, [_svc('deepseek', key: 'sk-jiu', baseUrl: 'https://jiu.example.com')], 'q', 5);
      expect(r.results.single.url, 'https://a.example/1');
      expect(seen.single.url.toString(), 'https://jiu.example.com/v1/tools/search');
      expect(seen.single.headers['Authorization'], 'Bearer sk-jiu');
      expect(_body(seen.single)['query'], 'q');
    });

    test('DeepSeek Key 隔离：中转站不复用官方渠道 Key；官方地址留空 Key 时复用', () {
      final relay = SearchServiceStored(id: 'd', kind: 'deepseek', baseUrl: 'https://jiu.example.com/v1');
      expect(resolveService(relay, '', 'sk-official'), isNull);
      expect(resolveService(relay, 'sk-jiu', 'sk-official')!.key, 'sk-jiu');
      final official = SearchServiceStored(id: 'd', kind: 'deepseek');
      expect(resolveService(official, '', 'sk-official')!.key, 'sk-official');
      expect(resolveService(official, '', ''), isNull);
    });

    test('失败自动换下一个；没结果也换；全部失败汇总原因', () async {
      final order = <String>[];
      final h = WebHttp(
        MockClient((r) async {
          order.add(r.url.host);
          if (r.url.host == 'api.bocha.cn') return _json({'error': 'bad key'}, 401);
          if (r.url.host == 'api.tavily.com') return _json({'results': []});
          return _json({
            'results': [
              {'title': 'D', 'url': 'https://d.example', 'snippet': 'x'},
            ],
          });
        }),
      );
      final r = await searchChain(h, [_svc('bocha'), _svc('tavily'), _svc('deepseek')], 'q', 5);
      expect(order, ['api.bocha.cn', 'api.tavily.com', 'api.deepseek.com']);
      expect(r.service.kind, 'deepseek');

      final bad = WebHttp(MockClient((r) async => _json({'error': 'x'}, 500)));
      await expectLater(
        searchChain(bad, [_svc('bocha'), _svc('tavily')], 'q', 5),
        throwsA(isA<SearchChainError>().having((e) => e.message, 'message', allOf(contains('所有搜索服务都失败了（共 2 个）'), contains('博查搜索'), contains('Tavily')))),
      );
      await expectLater(searchChain(bad, const [], 'q', 5), throwsA(isA<WebToolError>().having((e) => e.code, 'code', 'not_configured')));
    });

    test('每个搜索请求计一次数', () async {
      var n = 0;
      final h = WebHttp(MockClient((r) async => _json({'error': 'x'}, 500)), onRequest: () => n++);
      await expectLater(searchChain(h, [_svc('bocha'), _svc('tavily')], 'q', 5), throwsA(anything));
      expect(n, 2);
    });

    test('WebFetch：不抓本机 / 局域网地址', () async {
      final h = WebHttp(MockClient((r) async => http.Response('<html><title>x</title></html>', 200)));
      await expectLater(fetchPage(h, 'http://192.168.1.2/', const []), throwsA(isA<WebToolError>()));
      await expectLater(fetchPage(h, 'http://localhost:8080/', const []), throwsA(isA<WebToolError>()));
    });
  });

  group('工具循环（Proma chat-service）', () {
    test('OpenAI 协议：模型调 WebSearch → App 执行搜索链 → 带结果续接 → 最终回答；来源收集', () async {
      final chat = <http.Request>[];
      final client = MockClient((r) async {
        if (r.url.host == 'api.bocha.cn') {
          return _json({
            'data': {
              'webPages': {
                'value': [
                  {'name': '睡眠研究', 'url': 'https://sleep.example/a', 'snippet': '7 小时'},
                ],
              },
            },
          });
        }
        chat.add(r);
        return chat.length == 1 ? _sse(oaTool('call_1', 'WebSearch', {'query': '睡眠 研究'})) : _sse(oaText('{"ok":true}'));
      });
      final out = await runChat(
        client: client,
        channel: _custom(),
        apiKey: 'k',
        modelId: 'm1',
        systemMessage: 'SYS',
        userMessage: 'U',
        web: true,
        webCtx: WebToolsContext([_svc('bocha')], const [], WebHttp(client)),
        today: '2026-12-06',
        policy: fastPolicy([]),
      );
      expect(chat.length, 2);
      expect(chat.first.url.toString(), 'https://relay.example.com/v1/chat/completions');
      expect(_toolNames(chat.first), ['WebSearch', 'WebFetch']);
      expect(((_body(chat.first)['messages'] as List).first as Map)['content'], contains('<web_access>'));
      final msgs = _body(chat[1])['messages'] as List;
      final toolMsg = msgs.lastWhere((m) => (m as Map)['role'] == 'tool') as Map;
      expect(toolMsg['tool_call_id'], 'call_1');
      expect(toolMsg['content'], contains('https://sleep.example/a'));
      expect(out.lastContent, '{"ok":true}');
      expect(out.sources.single.url, 'https://sleep.example/a');
      expect(out.rounds, 2);
    });

    test('Anthropic 协议：tool_use → tool_result 续接', () async {
      final chat = <http.Request>[];
      final client = MockClient((r) async {
        if (r.url.host == 'api.tavily.com') {
          return _json({
            'results': [
              {'title': 'T', 'url': 'https://t.example', 'content': 'c'},
            ],
          });
        }
        chat.add(r);
        return chat.length == 1 ? _sse(anTool('tu_1', 'WebSearch', {'query': 'x'})) : _sse(anText('done'));
      });
      final ch = Channel(
        id: 'a',
        name: 'Kimi',
        provider: 'kimi-api',
        baseUrl: 'https://api.moonshot.cn/anthropic',
        models: [ChannelModel(id: 'kimi-k3', name: 'Kimi K3')],
      );
      final out = await runChat(
        client: client,
        channel: ch,
        apiKey: 'k',
        modelId: 'kimi-k3',
        userMessage: 'U',
        web: true,
        webCtx: WebToolsContext([_svc('tavily')], const [], WebHttp(client)),
        policy: fastPolicy([]),
      );
      expect(chat.first.url.toString(), 'https://api.moonshot.cn/anthropic/v1/messages');
      final msgs = _body(chat[1])['messages'] as List;
      final last = msgs.last as Map;
      expect(last['role'], 'user');
      expect(((last['content'] as List).first as Map)['type'], 'tool_result');
      expect(((last['content'] as List).first as Map)['tool_use_id'], 'tu_1');
      expect(out.content, 'done');
    });

    test('达到轮数上限：最后再发一轮不带工具，让模型基于结果作答', () async {
      final chat = <http.Request>[];
      final client = MockClient((r) async {
        if (r.url.host == 'api.tavily.com') return _json({'results': []});
        chat.add(r);
        return _body(r)['tools'] == null ? _sse(oaText('final')) : _sse(oaTool('c${chat.length}', 'WebSearch', {'query': 'x'}));
      });
      final out = await runChat(
        client: client,
        channel: _custom(),
        apiKey: 'k',
        modelId: 'm1',
        userMessage: 'U',
        web: true,
        webCtx: WebToolsContext([_svc('tavily')], const [], WebHttp(client)),
        maxRounds: 3,
        policy: fastPolicy([]),
      );
      expect(chat.length, 4);
      expect(_body(chat.last)['tools'], isNull);
      expect(out.lastContent, 'final');
      expect(maxToolRounds, 999);
    });

    test('没有搜索服务：WebSearch 返回「尚未配置」，WebFetch 仍可用', () async {
      final chat = <http.Request>[];
      final client = MockClient((r) async {
        chat.add(r);
        return chat.length == 1 ? _sse(oaTool('c1', 'WebSearch', {'query': 'x'})) : _sse(oaText('ok'));
      });
      final out = await runChat(
        client: client,
        channel: _custom(),
        apiKey: 'k',
        modelId: 'm1',
        userMessage: 'U',
        web: true,
        webCtx: WebToolsContext(const [], const [], WebHttp(client)),
        policy: fastPolicy([]),
      );
      final r = out.activities.where((a) => a.type == 'result').single;
      expect(r.isError, isTrue);
      expect(r.result, contains('尚未配置可用的搜索服务'));
    });

    test('官方 DeepSeek：用自带联网（服务端工具）；400 时降级为客户端 WebSearch / WebFetch', () async {
      final chat = <http.Request>[];
      final client = MockClient((r) async {
        chat.add(r);
        if (chat.length == 1) {
          return _json({
            'error': {'message': 'unknown tool type'},
          }, 400);
        }
        return _sse(anText('ok'));
      });
      final ch = Channel(id: 'd', name: 'DeepSeek', provider: 'deepseek', baseUrl: 'https://api.deepseek.com/anthropic', models: deepseekPresetModels());
      final out = await runChat(
        client: client,
        channel: ch,
        apiKey: 'k',
        modelId: 'deepseek-v4-flash',
        userMessage: 'U',
        web: true,
        webCtx: WebToolsContext(const [], const [], WebHttp(client)),
        policy: fastPolicy([]),
      );
      expect(chat.length, 2); // 400 不重试，直接降级
      final firstTools = (_body(chat.first)['tools'] as List).map((t) => (t as Map)['type']).toList();
      expect(firstTools, ['deepseek_web_search', 'deepseek_read_url']);
      expect(_toolNames(chat[1]), ['WebSearch', 'WebFetch']);
      expect(out.native, 'deepseek');
    });

    test('不联网时不挂工具', () async {
      late http.Request seen;
      final client = MockClient((r) async {
        seen = r;
        return _sse(oaText('x'));
      });
      await runChat(client: client, channel: _custom(), apiKey: 'k', modelId: 'm1', userMessage: 'U', maxTokens: 1200, policy: fastPolicy([]));
      expect(_body(seen)['tools'], isNull);
      expect(_body(seen)['max_tokens'], 1200);
    });
  });

  group('重试（Proma sse-reader）', () {
    Future<(int, List<Duration>, Object?)> run(Future<http.Response> Function(int n) h, {Duration firstByte = const Duration(seconds: 30)}) async {
      var n = 0;
      final waits = <Duration>[];
      Object? err;
      try {
        await runChat(
          client: MockClient((r) async => h(++n)),
          channel: _custom(),
          apiKey: 'k',
          modelId: 'm1',
          userMessage: 'U',
          policy: fastPolicy(waits, firstByte: firstByte),
        );
      } catch (e) {
        err = e;
      }
      return (n, waits, err);
    }

    test('退避 1/2/4/8 秒 ±20%，单次 ≤8 秒，总等待 ≤30 秒', () {
      final p = RetryPolicy(random: Random(7));
      for (var a = 1; a <= 6; a++) {
        final d = p.delayMs(a, 0);
        final base = min(1000 * pow(2, a - 1).toInt(), 8000);
        expect(d, inInclusiveRange((base * 0.8).floor(), (base * 1.2).ceil()));
      }
      expect(p.delayMs(4, 29500), lessThanOrEqualTo(500));
      expect(p.delayMs(4, 30000), 0);
    });

    test('503 / 429 / 408 / 网络错误：最多 5 次尝试（4 次重试）', () async {
      for (final code in [503, 429, 408, 500, 425]) {
        final (n, waits, err) = await run((_) async => _json({'error': 'busy'}, code));
        expect(n, 5, reason: '$code');
        expect(waits.length, 4);
        expect(waits.fold<int>(0, (a, b) => a + b.inMilliseconds), lessThanOrEqualTo(30000));
        expect(err, isA<LlmException>());
      }
      final (n, _, err) = await run((_) async => throw http.ClientException('Failed host lookup'));
      expect(n, 5);
      expect((err as LlmException).noConnection, isTrue);
    });

    test('第二次成功就停', () async {
      final (n, waits, err) = await run((i) async => i == 1 ? _json({}, 502) : _sse(oaText('ok')));
      expect(n, 2);
      expect(waits.length, 1);
      expect(err, isNull);
    });

    test('400 / 401 / 403：不重试', () async {
      for (final code in [400, 401, 403, 404]) {
        final (n, _, err) = await run(
          (_) async => _json({
            'error': {'message': 'no'},
          }, code),
        );
        expect(n, 1, reason: '$code');
        expect(err, isA<LlmException>());
      }
    });

    test('已经收到内容后断流：不重试', () async {
      var n = 0;
      final client = MockClient.streaming((req, body) async {
        n++;
        final c = StreamController<List<int>>();
        c.add(utf8.encode('data: ${jsonEncode(oaText('半句').first)}\n\n'));
        scheduleMicrotask(() {
          c.addError(http.ClientException('Connection closed while receiving data'));
          c.close();
        });
        return http.StreamedResponse(c.stream, 200, headers: _sseHeaders);
      });
      await expectLater(
        runChat(client: client, channel: _custom(), apiKey: 'k', modelId: 'm1', userMessage: 'U', policy: fastPolicy([])),
        throwsA(isA<LlmException>()),
      );
      expect(n, 1);
    });

    test('流里的 error 事件（ProviderStreamError）：不重试', () async {
      var n = 0;
      final ch = Channel(
        id: 'a',
        name: 'A',
        provider: 'anthropic',
        baseUrl: 'https://api.anthropic.com',
        models: [ChannelModel(id: 'claude-x', name: 'c')],
      );
      final client = MockClient((r) async {
        n++;
        return _sse([
          {
            'type': 'error',
            'error': {'type': 'overloaded_error', 'message': 'Overloaded'},
          },
        ]);
      });
      await expectLater(
        runChat(client: client, channel: ch, apiKey: 'k', modelId: 'claude-x', userMessage: 'U', policy: fastPolicy([])),
        throwsA(isA<LlmException>().having((e) => e.kind, 'kind', 'stream')),
      );
      expect(n, 1);
    });

    test('首字节超时：重试', () async {
      final (n, waits, err) = await run((i) async {
        if (i < 3) await Future.delayed(const Duration(milliseconds: 200));
        return _sse(oaText('ok'));
      }, firstByte: const Duration(milliseconds: 50));
      expect(n, 3);
      expect(waits.length, 2);
      expect(err, isNull);
    });

    test('每次 HTTP 尝试都计数', () async {
      var counted = 0;
      try {
        await runChat(
          client: MockClient((r) async => _json({}, 503)),
          channel: _custom(),
          apiKey: 'k',
          modelId: 'm1',
          userMessage: 'U',
          onRequest: () => counted++,
          policy: fastPolicy([]),
        );
      } catch (_) {}
      expect(counted, 5);
    });
  });

  group('每日推荐：不重复跑', () {
    late Repo repo;
    late int requests;
    const recJson =
        '{"perks":[{"name":"测试词条","icon":"⭐","goal":"g","reason":"r","items":[{"type":"check","title":"做了"},{"type":"timer","title":"练","target_op":"gte","target":10}]}]}';

    setUp(() async {
      Clock.now = () => DateTime(2026, 12, 8, 9, 0);
      Clock.dayStartHour = 0;
      final s = await Settings.load();
      final c = _custom();
      await s.upsertChannel(c);
      await s.setChannelKey(c.id, 'sk-test');
      await s.setFeatureModel(LlmUse.general, ModelRef(c.id, 'm1'));
      s.recWeb = false; // 不联网：一次请求
      await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
      repo = Repo(await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi), s);
      await repo.init();
      requests = 0;
      debugRetryPolicyOverride = () => fastPolicy([]);
    });
    tearDown(() async {
      Clock.now = DateTime.now;
      debugRetryPolicyOverride = null;
      await repo.db.db.close();
    });

    Future<T> withMock<T>(Future<http.Response> Function(http.Request) h, Future<T> Function() body) => http.runWithClient(
      body,
      () => MockClient((r) async {
        requests++;
        return h(r);
      }),
    );

    test('前台和后台同时触发：只跑一次', () async {
      final res = await withMock((r) async {
        await Future.delayed(const Duration(milliseconds: 50));
        return _sse(oaText(recJson));
      }, () => Future.wait([maybeDailyRecs(repo), maybeDailyRecs(repo), maybeDailyRecs(repo)]));
      expect(res.where((x) => x).length, 1);
      expect(requests, 1);
      expect((await repo.db.recs()).length, 1);
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo));
      expect(requests, 1);
      expect(repo.settings.callsOn('2026-12-08'), {'general': 1});
    });

    test('失败（密钥无效）：不重试，当天不再自动跑', () async {
      await withMock(
        (r) async => _json({
          'error': {'message': 'bad key'},
        }, 401),
        () => maybeDailyRecs(repo),
      );
      expect(requests, 1);
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo));
      expect(requests, 1);
      expect(repo.settings.lastRecStatus, startsWith('失败'));
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo, force: true));
      expect(requests, 2);
    });

    test('没连上网：每次运行按 Proma 规则最多 5 次尝试；当天最多再自动跑一次', () async {
      Future<http.Response> down(http.Request r) async => throw http.ClientException('Failed host lookup');
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 5);
      expect(repo.settings.lastRecStatus, contains('稍后自动再试'));
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 10);
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 10);
    });

    test('时间没到 / 关闭 / 没有 Key：一次请求都不发', () async {
      Clock.now = () => DateTime(2026, 12, 8, 6, 30);
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo));
      Clock.now = () => DateTime(2026, 12, 8, 9, 0);
      repo.settings.recEnabled = false;
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo));
      repo.settings.recEnabled = true;
      await repo.settings.setChannelKey('c1', '');
      await withMock((r) async => _sse(oaText(recJson)), () => maybeDailyRecs(repo));
      expect(requests, 0);
    });

    test('联网推荐：一次对话里模型自己搜索；来源写进推荐卡片；搜索也计数', () async {
      repo.settings.recWeb = true;
      await repo.settings.saveSearchServices([SearchServiceStored(id: 'tavily', kind: 'tavily')]);
      await repo.settings.setSearchKey('tavily', 'tv');
      var chatN = 0;
      await withMock((r) async {
        if (r.url.host == 'api.tavily.com') {
          return _json({
            'results': [
              {'title': '专注研究', 'url': 'https://focus.example', 'content': 'c'},
            ],
          });
        }
        chatN++;
        return chatN == 1 ? _sse(oaTool('c1', 'WebSearch', {'query': '专注'})) : _sse(oaText('好的：\n```json\n$recJson\n```'));
      }, () => maybeDailyRecs(repo));
      final recs = await repo.db.recs();
      expect(recs.single.web, isTrue);
      expect(recs.single.spec['sources'], [
        {'title': '专注研究', 'url': 'https://focus.example'},
      ]);
      expect(repo.settings.callsOn('2026-12-08'), {'general': 2, 'search': 1});
    });
  });
}
