import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:weekly_perks/core/db.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/services/checks.dart';
import 'package:weekly_perks/services/llm.dart';
import 'package:weekly_perks/services/providers.dart';
import 'package:weekly_perks/services/repo.dart';
import 'package:weekly_perks/services/settings.dart';

http.Response _json(Object body, [int code = 200]) => http.Response(
  jsonEncode(body),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

http.Response _ok(String content, {Map<String, Object?> extra = const {}}) =>
    http.Response(
      jsonEncode({
        'choices': [
          {
            'message': {'content': content},
          },
        ],
        ...extra,
      }),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

LlmClient _client(
  MockClient m, {
  String kind = 'custom',
  String model = 'm1',
  WebMethod web = WebMethod.none,
  Map<String, dynamic> extra = const {},
  String base = 'https://x.test/v1',
  String? reasoning,
}) => LlmClient(
  baseUrl: base,
  apiKey: 'k',
  model: model,
  kind: kind,
  webMethod: web,
  webExtra: extra,
  reasoning: reasoning,
  client: m,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('AI 服务商与模型配置（照闪卡刷题）', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('自定义服务商：任意地址、任意模型 ID、昵称、能看图、重启后还在', () async {
      var s = await Settings.load();
      final p = await s.addPreset(
        ProviderPreset.of('custom'),
        name: '公司中转',
        baseUrl: 'https://relay.example.com/v1',
      );
      p.models.addAll(['my-model-x', 'qwen-vl-max']);
      p.setModelName('my-model-x', '我的模型');
      p.visionModels.add('my-model-x');
      await s.upsertProvider(p);
      await s.setChoice(
        LlmUse.general,
        ModelChoice(providerId: p.id, modelId: 'my-model-x'),
      );
      await s.setChoice(
        LlmUse.web,
        ModelChoice(providerId: p.id, modelId: 'my-model-x'),
      );
      await s.setWebConfig(
        const WebConfig(
          method: WebMethod.param,
          mode: WebMode.deep,
          extra: '{"enable_search": true}',
        ),
      );
      await s.setReasoning(LlmUse.general, p.id, 'my-model-x', 'high');
      await s.renameProvider(p.id, '公司接口');
      await s.setKey(p.id, 'sk-test');

      s = await Settings.load(); // 模拟重启
      final q = s.providerById(p.id)!;
      expect(q.name, '公司接口');
      expect(q.baseUrl, 'https://relay.example.com/v1');
      expect(q.models, containsAll(['my-model-x', 'qwen-vl-max']));
      expect(q.labelOf('my-model-x'), '我的模型');
      expect(q.canSee('my-model-x'), isTrue); // 手动标记
      expect(q.canSee('qwen-vl-max'), isTrue); // 按名字猜
      expect(q.canSee('plain-chat'), isFalse);
      expect(s.choice(LlmUse.web).modelId, 'my-model-x');
      final wc = s.webConfig;
      expect(wc.method, WebMethod.param);
      expect(wc.mode, WebMode.deep);
      expect(wc.extraMap, {'enable_search': true});
      final c = s.client(LlmUse.web)!;
      expect(c.webMethod, WebMethod.param);
      expect(c.webExtra, {'enable_search': true});
      expect(s.modelCanSee(LlmUse.general), isTrue);

      // 删除模型：正在用它的功能变成没选
      await s.removeModel(p.id, 'my-model-x');
      expect(s.providerById(p.id)!.models, ['qwen-vl-max']);
      expect(s.providerById(p.id)!.visionModels, isEmpty);
      expect(s.choice(LlmUse.web).empty, isTrue);
      expect(s.client(LlmUse.web), isNull);
    });

    test('联网模型可以选任何服务商的任何模型；自动识别 / 手动指定', () async {
      expect(autoWebMethod('deepseek', 'deepseek-flash'), WebMethod.deepseek);
      expect(autoWebMethod('deepseek', 'deepseek-v4-pro'), WebMethod.none);
      expect(autoWebMethod('xai', 'grok-4.7'), WebMethod.xai);
      expect(autoWebMethod('qwen', 'qwen-plus'), WebMethod.qwen);
      expect(autoWebMethod('kimi', 'kimi-k3'), WebMethod.kimi);
      expect(autoWebMethod('zhipu', 'glm-4-air'), WebMethod.zhipu);
      expect(autoWebMethod('openrouter', 'openai/gpt-5'), WebMethod.openrouter);
      expect(autoWebMethod('custom', 'sonar'), WebMethod.none);
      // 自定义服务商：auto 认不出来，要有提示；手动选「模型自带联网」就没问题
      expect(
        webProblem(const WebConfig(), kind: 'custom', model: 'sonar'),
        contains('没有可自动识别'),
      );
      expect(
        webProblem(
          const WebConfig(method: WebMethod.builtin),
          kind: 'custom',
          model: 'sonar',
        ),
        isNull,
      );
      // DeepSeek 中转站：手动选 DeepSeek 联网工具，不受模型名限制
      expect(
        resolveWebMethod(
          const WebConfig(method: WebMethod.deepseek),
          kind: 'custom',
          model: 'ds-relay-flash',
        ),
        WebMethod.deepseek,
      );
      expect(
        webProblem(
          const WebConfig(method: WebMethod.param, extra: '{bad'),
          kind: 'custom',
          model: 'x',
        ),
        contains('JSON'),
      );
      expect(
        webProblem(
          const WebConfig(method: WebMethod.none),
          kind: 'custom',
          model: 'x',
        ),
        isNull,
      );
    });

    test('思考强度：默认能关就关，用户选了按选的', () async {
      final s = await Settings.load();
      final p = s.providerById('deepseek')!;
      final spec = Reasoning.of(p.kind, 'deepseek-flash')!;
      expect(spec.levels.any((l) => l.id == 'none'), isTrue);
      expect(s.reasoningFor(LlmUse.general, p, 'deepseek-flash'), 'none');
      await s.setReasoning(LlmUse.general, p.id, 'deepseek-flash', 'high');
      expect(s.reasoningFor(LlmUse.general, p, 'deepseek-flash'), 'high');
      expect(
        s.reasoningFor(LlmUse.vision, p, 'deepseek-flash'),
        'none',
      ); // 按功能分开存
    });

    test('调用次数：按天按用途计数，保留 14 天', () async {
      final s = await Settings.load();
      Clock.now = () => DateTime(2026, 12, 6, 9);
      await s.bumpCall('web');
      await s.bumpCall('general');
      await s.bumpCall('general');
      expect(s.callsOn('2026-12-06'), {'web': 1, 'general': 2});
      expect(s.callsTotal('2026-12-06'), 3);
      Clock.now = () => DateTime(2026, 12, 7, 9);
      await s.bumpCall('vision');
      expect(s.callsRecent(7), 4);
      for (var i = 0; i < 20; i++) {
        Clock.now = () => DateTime(2026, 12, 8).add(Duration(days: i));
        await s.bumpCall('test');
      }
      expect(s.callsOn('2026-12-06'), isEmpty);
      Clock.now = DateTime.now;
    });

    test('备份：服务商、模型昵称、联网设置带走，密钥默认不带', () async {
      final s = await Settings.load();
      final p = await s.addPreset(
        ProviderPreset.of('custom'),
        name: 'R',
        baseUrl: 'https://r.test/v1',
      );
      p.models.add('zzz');
      await s.upsertProvider(p);
      await s.setKey(p.id, 'sk-secret');
      await s.setWebConfig(const WebConfig(method: WebMethod.builtin));
      final d = s.dump();
      expect(jsonEncode(d), isNot(contains('sk-secret')));
      expect(d['web_cfg'], isNotNull);
      expect(jsonEncode(s.dump(withKeys: true)), contains('sk-secret'));
      SharedPreferences.setMockInitialValues({});
      final s2 = await Settings.load();
      await s2.restore(jsonDecode(jsonEncode(d)) as Map<String, dynamic>);
      expect(s2.providerById(p.id)!.models, contains('zzz'));
      expect(s2.webConfig.method, WebMethod.builtin);
    });
  });

  group('请求：各服务商的联网方式', () {
    final msgs = [
      {'role': 'user', 'content': 'hi'},
    ];
    final mock = MockClient((r) async => _ok('x'));

    test('DeepSeek 联网工具；普通联网关思考', () {
      final b = _client(
        mock,
        kind: 'deepseek',
        model: 'deepseek-flash',
        web: WebMethod.deepseek,
      ).body(msgs, web: WebMode.normal, json: true);
      expect((b['tools'] as List).map((t) => (t as Map)['type']), [
        'deepseek_web_search',
        'deepseek_read_url',
      ]);
      expect(b['thinking'], {'type': 'disabled'});
      expect(
        b.containsKey('response_format'),
        isFalse,
      ); // 联网工具不能和 json_object 一起
    });
    test('通义 enable_search', () {
      final b = _client(
        mock,
        kind: 'qwen',
        model: 'qwen-plus',
        web: WebMethod.qwen,
      ).body(msgs, web: WebMode.normal);
      expect(b['enable_search'], true);
      expect((b['search_options'] as Map)['enable_source'], true);
    });
    test('智谱 web_search 工具', () {
      final b = _client(
        mock,
        kind: 'zhipu',
        model: 'glm-4-air',
        web: WebMethod.zhipu,
      ).body(msgs, web: WebMode.normal);
      final t = (b['tools'] as List).single as Map;
      expect(t['type'], 'web_search');
      expect((t['web_search'] as Map)['search_result'], true);
    });
    test('OpenRouter 加 :online（不重复加）', () {
      expect(
        _client(
          mock,
          kind: 'openrouter',
          model: 'openai/gpt-5',
          web: WebMethod.openrouter,
        ).body(msgs, web: WebMode.normal)['model'],
        'openai/gpt-5:online',
      );
      expect(
        _client(
          mock,
          kind: 'openrouter',
          model: 'a/b:online',
          web: WebMethod.openrouter,
        ).body(msgs, web: WebMode.normal)['model'],
        'a/b:online',
      );
    });
    test('自定义参数合并进请求体；模型自带联网不加任何东西；不联网时都不加', () {
      final p = _client(
        mock,
        web: WebMethod.param,
        extra: {'enable_search': true, 'x': 1},
      ).body(msgs, web: WebMode.normal);
      expect(p['enable_search'], true);
      expect(p['x'], 1);
      final b = _client(
        mock,
        web: WebMethod.builtin,
      ).body(msgs, web: WebMode.normal);
      expect(b.keys.toSet(), {'model', 'messages', 'temperature', 'stream'});
      final off = _client(
        mock,
        kind: 'qwen',
        model: 'qwen-plus',
        web: WebMethod.qwen,
      ).body(msgs, web: WebMode.off, json: true);
      expect(off.containsKey('enable_search'), isFalse);
      expect(off['response_format'], {'type': 'json_object'});
    });
    test('max_tokens 写进请求', () {
      expect(_client(mock).body(msgs, maxTokens: 123)['max_tokens'], 123);
      expect(
        _client(mock).body(
          msgs,
          maxTokens: 123,
          maxKey: 'max_completion_tokens',
        )['max_completion_tokens'],
        123,
      );
      expect(_client(mock).body(msgs).containsKey('max_tokens'), isFalse);
    });
    test('思考档位按用户选的写进请求（没选就不加字段）', () {
      expect(
        _client(
          mock,
          kind: 'deepseek',
          model: 'deepseek-flash',
          reasoning: 'none',
        ).body(msgs)['thinking'],
        {'type': 'disabled'},
      );
      expect(
        _client(mock, kind: 'custom').body(msgs).containsKey('thinking'),
        isFalse,
      );
    });
  });

  group('不浪费额度：不自动重试', () {
    final msgs = [
      {'role': 'user', 'content': 'hi'},
    ];

    test('服务端 500 / 429：只发一次', () async {
      for (final code in [500, 429, 503]) {
        var n = 0;
        final m = MockClient((r) async {
          n++;
          return http.Response('{"error":{"message":"busy"}}', code);
        });
        await expectLater(_client(m).chat(msgs), throwsA(isA<LlmException>()));
        expect(n, 1, reason: '$code');
      }
    });
    test('空内容 / 非 JSON：只发一次', () async {
      var n = 0;
      final m = MockClient((r) async {
        n++;
        return _ok('   ');
      });
      await expectLater(_client(m).chat(msgs), throwsA(isA<LlmException>()));
      expect(n, 1);
      n = 0;
      final m2 = MockClient((r) async {
        n++;
        return _ok('这不是 JSON');
      });
      await expectLater(
        _client(m2).chatJson(msgs),
        throwsA(isA<LlmException>()),
      );
      expect(n, 1);
    });
    test('网络错误、超时：只发一次', () async {
      var n = 0;
      final m = MockClient((r) async {
        n++;
        throw http.ClientException('Connection refused');
      });
      await expectLater(_client(m).chat(msgs), throwsA(isA<LlmException>()));
      expect(n, 1);
    });
    test('400 说要 max_completion_tokens：换参数名再发一次（400 不计费）', () async {
      final seen = <Map>[];
      final m = MockClient((r) async {
        final b = jsonDecode(r.body) as Map;
        seen.add(b);
        if (b.containsKey('max_tokens')) {
          return http.Response(
            '{"error":{"message":"Use max_completion_tokens instead"}}',
            400,
          );
        }
        return _ok('ok');
      });
      final r = await _client(m).chat(msgs, maxTokens: 50);
      expect(r.content, 'ok');
      expect(seen.length, 2);
      expect(seen.last['max_completion_tokens'], 50);
    });
    test('接口不认 response_format：去掉再发一次', () async {
      var n = 0;
      final m = MockClient((r) async {
        n++;
        if (r.body.contains('response_format')) {
          return http.Response(
            '{"error":{"message":"response_format unsupported"}}',
            400,
          );
        }
        return _ok('{"a":1}');
      });
      expect(await _client(m).chatJson(msgs), {'a': 1});
      expect(n, 2);
    });
    test('每发一次请求计一次数', () async {
      var counted = 0;
      final m = MockClient((r) async => _ok('hi'));
      final c = LlmClient(
        baseUrl: 'https://x.test/v1',
        apiKey: 'k',
        model: 'm',
        client: m,
        onRequest: () => counted++,
      );
      await c.chat(msgs);
      await c.chat(msgs);
      expect(counted, 2);
    });
  });

  group('联网：来源解析与特殊接口', () {
    test('各家来源格式', () {
      final src = parseWebSources(
        {
          'citations': [
            'https://a.com/1',
            {'url': 'https://b.com', 'title': 'B'},
          ],
          'search_results': [
            {'url': 'https://c.com', 'title': 'C'},
          ],
          'search_info': {
            'search_results': [
              {'url': 'https://d.com', 'title': 'D'},
            ],
          },
          'web_search': [
            {'link': 'https://e.com', 'title': 'E'},
          ],
        },
        {
          'annotations': [
            {
              'type': 'url_citation',
              'url_citation': {'url': 'https://f.com', 'title': 'F'},
            },
          ],
          'server_tool_calls': [
            {
              'calls': [
                {
                  'sources': [
                    {'url': 'https://g.com', 'title': 'G'},
                    {'url': 'https://a.com/1'},
                  ],
                },
              ],
            },
          ],
        },
      );
      expect(
        src.map((x) => x.url),
        containsAll([
          'https://a.com/1',
          'https://b.com',
          'https://c.com',
          'https://d.com',
          'https://e.com',
          'https://f.com',
          'https://g.com',
        ]),
      );
      expect(src.where((x) => x.url == 'https://a.com/1').length, 1);
    });

    test('xAI 走 /responses + web_search 工具，解析 url_citation', () async {
      Map? sent;
      Uri? url;
      final m = MockClient((r) async {
        url = r.url;
        sent = jsonDecode(r.body) as Map;
        return _json({
          'output': [
            {'type': 'web_search_call'},
            {
              'type': 'message',
              'content': [
                {
                  'type': 'output_text',
                  'text': '答案',
                  'annotations': [
                    {
                      'type': 'url_citation',
                      'url': 'https://x.ai/n',
                      'title': 'N',
                    },
                  ],
                },
              ],
            },
          ],
        });
      });
      final r =
          await _client(
            m,
            kind: 'xai',
            model: 'grok-4.7',
            web: WebMethod.xai,
            base: 'https://api.x.ai/v1',
          ).chat(
            [
              {'role': 'system', 'content': 's'},
              {'role': 'user', 'content': 'q'},
            ],
            web: WebMode.normal,
            maxTokens: 500,
          );
      expect(url.toString(), 'https://api.x.ai/v1/responses');
      expect((sent!['tools'] as List).single, {'type': 'web_search'});
      expect(sent!['max_output_tokens'], 500);
      expect(r.content, '答案');
      expect(r.sources.single.url, 'https://x.ai/n');
    });

    test('Kimi：取工具声明 → 对话 → 执行搜索 → 回传 → 回答（对话请求 2 次，不超过 3 轮）', () async {
      final chats = <Map>[];
      var fibers = 0;
      final m = MockClient((r) async {
        final path = r.url.path;
        if (path.endsWith('/formulas/moonshot/web-search:latest/tools')) {
          return http.Response(
            jsonEncode({
              'tools': [
                {
                  'type': 'function',
                  'function': {'name': 'web_search', 'parameters': {}},
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/fibers')) {
          fibers++;
          return _json({
            'context': {'output': '搜索结果'},
          });
        }
        final b = jsonDecode(r.body) as Map;
        chats.add(b);
        if (chats.length == 1) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '',
                    'tool_calls': [
                      {
                        'id': 't1',
                        'type': 'function',
                        'function': {
                          'name': 'web_search',
                          'arguments': '{"query":"q"}',
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return _ok('最终回答');
      });
      final r =
          await _client(
            m,
            kind: 'kimi',
            model: 'kimi-k3',
            web: WebMethod.kimi,
            base: 'https://api.moonshot.cn/v1',
          ).chat([
            {'role': 'user', 'content': 'q'},
          ], web: WebMode.normal);
      expect(r.content, '最终回答');
      expect(chats.length, 2);
      expect(fibers, 1);
      expect(
        (chats.last['messages'] as List).last,
        containsPair('role', 'tool'),
      );
    });

    test('Kimi 一直要搜：最多 3 轮就强制回答', () async {
      var chats = 0;
      final m = MockClient((r) async {
        final path = r.url.path;
        if (path.endsWith('/tools')) {
          return http.Response(jsonEncode({'tools': []}), 200);
        }
        if (path.endsWith('/fibers')) {
          return http.Response(
            jsonEncode({
              'context': {'output': 'r'},
            }),
            200,
          );
        }
        chats++;
        final b = jsonDecode(r.body) as Map;
        if (b.containsKey('tools')) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'content': '',
                    'tool_calls': [
                      {
                        'id': 't$chats',
                        'type': 'function',
                        'function': {'name': 'web_search', 'arguments': '{}'},
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return _ok('被迫回答');
      });
      final r = await _client(m, kind: 'kimi', web: WebMethod.kimi).chat([
        {'role': 'user', 'content': 'q'},
      ], web: WebMode.normal);
      expect(r.content, '被迫回答');
      expect(chats, 3);
    });
  });

  group('每日推荐：不重复跑', () {
    late Repo repo;
    late int requests;
    const recJson =
        '{"perks":[{"name":"测试词条","icon":"⭐","goal":"g","reason":"r","items":[{"type":"check","title":"做了"},{"type":"timer","title":"练","target_op":"gte","target":10}]}]}';

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      Clock.now = () => DateTime(2026, 12, 8, 9, 0);
      Clock.dayStartHour = 0;
      final s = await Settings.load();
      await s.setKey('deepseek', 'sk-test');
      await s.setChoice(LlmUse.web, const ModelChoice()); // 不联网：整理一次请求
      await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
      repo = Repo(
        await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi),
        s,
      );
      await repo.init();
      requests = 0;
    });
    tearDown(() async {
      Clock.now = DateTime.now;
      await repo.db.db.close();
    });

    Future<T> withMock<T>(
      Future<http.Response> Function(http.Request) h,
      Future<T> Function() body,
    ) => http.runWithClient(
      body,
      () => MockClient((r) async {
        requests++;
        return h(r);
      }),
    );

    test('前台和后台同时触发：只发一次', () async {
      final res = await withMock(
        (r) async {
          await Future.delayed(const Duration(milliseconds: 50));
          return _ok(recJson);
        },
        () => Future.wait([
          maybeDailyRecs(repo),
          maybeDailyRecs(repo),
          maybeDailyRecs(repo),
        ]),
      );
      expect(res.where((x) => x).length, 1);
      expect(requests, 1);
      expect((await repo.db.recs()).length, 1);
      // 之后再触发（比如 15 分钟后的后台任务、打开词条库）：不再请求
      await withMock((r) async => _ok(recJson), () => maybeDailyRecs(repo));
      expect(requests, 1);
    });

    test('失败（密钥无效）：当天不再自动重试', () async {
      await withMock(
        (r) async => http.Response('{"error":{"message":"bad key"}}', 401),
        () => maybeDailyRecs(repo),
      );
      expect(requests, 1);
      await withMock((r) async => _ok(recJson), () => maybeDailyRecs(repo));
      expect(requests, 1);
      expect(repo.settings.lastRecStatus, startsWith('失败'));
      // 用户手动点「立即刷新」可以再来一次
      await withMock(
        (r) async => _ok(recJson),
        () => maybeDailyRecs(repo, force: true),
      );
      expect(requests, 2);
    });

    test('没连上网：当天最多再自动试一次', () async {
      Future<http.Response> down(http.Request r) async =>
          throw http.ClientException('Failed host lookup');
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 1);
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 2);
      await withMock(down, () => maybeDailyRecs(repo));
      expect(requests, 2);
    });

    test('时间没到 / 关闭 / 没有密钥：一次请求都不发', () async {
      Clock.now = () => DateTime(2026, 12, 8, 6, 30);
      await withMock((r) async => _ok(recJson), () => maybeDailyRecs(repo));
      Clock.now = () => DateTime(2026, 12, 8, 9, 0);
      repo.settings.recEnabled = false;
      await withMock((r) async => _ok(recJson), () => maybeDailyRecs(repo));
      repo.settings.recEnabled = true;
      await repo.settings.setKey('deepseek', '');
      await withMock((r) async => _ok(recJson), () => maybeDailyRecs(repo));
      expect(requests, 0);
    });

    test('联网模型和整理模型相同：搜索 + 整理合成一次请求；不同：两次', () async {
      final s = repo.settings;
      await s.setChoice(
        LlmUse.web,
        const ModelChoice(providerId: 'deepseek', modelId: 'deepseek-flash'),
      );
      await s.setChoice(
        LlmUse.general,
        const ModelChoice(providerId: 'deepseek', modelId: 'deepseek-flash'),
      );
      Map? body;
      await withMock((r) async {
        body = jsonDecode(r.body) as Map;
        return _ok(recJson);
      }, () => maybeDailyRecs(repo, force: true));
      expect(requests, 1);
      expect((body!['tools'] as List).length, 2); // 带了联网工具
      expect(s.callsOn('2026-12-08'), {'web': 1});

      // 换成两个不同的模型
      final p = s.providerById('deepseek')!;
      p.models.add('deepseek-v4-pro');
      await s.upsertProvider(p);
      await s.setChoice(
        LlmUse.general,
        const ModelChoice(providerId: 'deepseek', modelId: 'deepseek-v4-pro'),
      );
      requests = 0;
      var n = 0;
      await withMock((r) async {
        n++;
        return n == 1 ? _ok('要点：……') : _ok(recJson.replaceAll('测试词条', '另一个'));
      }, () => maybeDailyRecs(repo, force: true));
      expect(requests, 2);
    });
  });
}
