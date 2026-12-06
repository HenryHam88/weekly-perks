import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../core/models.dart';
import '../core/recognize.dart';
import '../core/spec.dart';
import '../core/time.dart';
import 'llm.dart';
import 'providers.dart';
import 'repo.dart';

const perkSchemaText = '''
输出格式（只输出 JSON）：
{"perks":[{"name":"词条名（2-6 字）","icon":"一个 emoji","goal":"一句话目标",
"reason":"为什么推荐给这个用户（必须引用用户数据里的具体数字）",
"items":[
 {"type":"check","title":"…"},
 {"type":"timer","title":"…","target_op":"gte","target":30,"need_question":false,"energy":false},
 {"type":"number","title":"…","unit":"页","target_op":"gte|lte|none","target":20,"agg":"sum|last|max|min"},
 {"type":"rating","title":"…","target_op":"gte","target":4},
 {"type":"time","title":"入睡","target_op":"lte","target":"23:00","overnight":true},
 {"type":"usage","title":"短视频","mode":"max|min","target":0,"apps_hint":["抖音","快手"]}
],
"sources":[{"title":"…","url":"https://…"}]}]}
项目类型只能是 check / timer / number / rating / time / usage。timer 与 usage 的 target 单位是分钟。
每个词条 3–6 个项目，每天能执行、能量化。不要内置游戏或模拟盘，训练类成绩用 number 记录。''';

/// AI 功能：每日推荐、AI 帮我填、周结算点评、截图识别。
class Ai {
  final Repo repo;
  Ai(this.repo);

  /// 每日推荐。返回新增的条数；失败抛 [LlmException]。
  Future<int> dailyRecs({void Function(String)? onStatus}) async {
    final s = repo.settings;
    final why = <String>[];
    final general = s.client(LlmUse.general, why: why);
    if (general == null) throw LlmException(why.first);
    final summary = await repo.recentSummary();
    final existing = {for (final p in repo.perks) p.name};
    final n = s.recCount;
    final system =
        '你是成长教练，把方法整理成「词条」。词条是一周的训练主题。只输出 JSON。'
        '推荐 $n 个词条，不要推荐用户已有的词条：${existing.join('、')}。\n$perkSchemaText';
    var findings = '';
    var sources = <WebSource>[];
    var web = false;
    final searcher = s.client(LlmUse.web);
    final wc = s.webConfig;
    final canSearch =
        searcher != null && searcher.canWeb && s.webProblemNow() == null;
    final wc0 = s.choice(LlmUse.web), gc0 = s.choice(LlmUse.general);
    final sameModel =
        wc0.providerId == gc0.providerId && wc0.modelId == gc0.modelId;
    Map<String, dynamic> j;
    if (canSearch && sameModel) {
      // 联网模型和整理模型是同一个：一次请求搞定（搜索 + 整理成 JSON），比分两步省一次调用
      onStatus?.call('正在联网搜索并整理成词条…');
      final r = await searcher.chat(
        [
          {'role': 'system', 'content': system},
          {
            'role': 'user',
            'content':
                '【用户数据】\n$summary\n\n请先联网搜索与他的短板相关、有研究或可靠实践依据的训练方法，再据此推荐。',
          },
        ],
        web: wc.mode,
        maxTokens: 6000,
        temperature: 0.4,
      );
      final m = extractJson(r.content);
      if (m == null) {
        throw LlmException('模型没有返回合法的 JSON。可以稍后重试，或在「AI 模型」里给联网和整理选不同的模型');
      }
      j = m;
      sources = r.sources;
      web = true;
    } else {
      if (canSearch) {
        onStatus?.call('正在联网搜索方法…');
        try {
          final r = await searcher.chat(
            [
              {
                'role': 'system',
                'content':
                    '你是联网检索助手。用户在用「每周一词条」做自我提升（每周装备一个成长词条，每天打卡）。'
                    '请根据他的词条和最近数据，搜索与他的短板相关、有研究或可靠实践依据的训练方法（睡眠、专注、精力、学习、运动、心理、英语等），'
                    '整理成要点，每条注明来源网站和链接。只写查到的内容，不超过 1500 字。',
              },
              {'role': 'user', 'content': summary},
            ],
            web: wc.mode,
            maxTokens: 4000,
          );
          findings = r.content;
          sources = r.sources;
          web = true;
        } catch (e) {
          // 密钥、余额、网址这类问题直接报出来；其他情况跳过联网，用模型自身知识整理（不重试）
          final t = '$e';
          if (t.contains('密钥') ||
              t.contains('余额') ||
              t.contains('接口地址') ||
              t.contains('权限')) {
            rethrow;
          }
          findings = '';
        }
      }
      onStatus?.call('正在整理成词条…');
      j = await general.chatJson([
        {'role': 'system', 'content': system},
        {
          'role': 'user',
          'content':
              '【用户数据】\n$summary\n'
              '${findings.isEmpty ? '' : '\n【联网检索结果】\n$findings\n'}'
              '${sources.isEmpty ? '' : '\n可引用的链接：\n${sources.map((x) => '- ${x.title} ${x.url}').join('\n')}\n'}',
        },
      ], maxTokens: 6000);
    }
    final today = Clock.today();
    var added = 0;
    final names = {...existing, for (final r in await repo.db.recs()) r.name};
    for (final raw in (j['perks'] is List ? j['perks'] as List : const [])) {
      if (raw is! Map) continue;
      final m = raw.cast<String, dynamic>();
      final r = perkFromSpec(m, existingNames: names);
      if (r.perk == null) continue;
      names.add(r.perk!.name);
      if ((m['sources'] is! List || (m['sources'] as List).isEmpty) &&
          sources.isNotEmpty) {
        m['sources'] = [for (final x in sources.take(3)) x.toJson()];
      }
      await repo.db.saveRec(Rec(date: today, spec: m, web: web));
      added++;
    }
    return added;
  }

  /// AI 帮我填：根据名称和想法生成一个词条。
  Future<SpecResult> fillPerk(String name, String idea) async {
    final why = <String>[];
    final c = repo.settings.client(LlmUse.general, why: why);
    if (c == null) throw LlmException(why.first);
    final j = await c.chatJson([
      {
        'role': 'system',
        'content':
            '你是成长教练，帮用户设计一个一周的「词条」。只输出 JSON，perks 数组里只放 1 个词条，reason 可以为空。\n$perkSchemaText',
      },
      {
        'role': 'user',
        'content':
            '词条名称：$name\n我的想法：${idea.isEmpty ? '（没写）' : idea}\n用户背景：物理/数学本科生，自学 Python、机器学习和英语。',
      },
    ], maxTokens: 4000);
    final l = j['perks'] is List ? j['perks'] as List : [j];
    if (l.isEmpty || l.first is! Map) throw LlmException('AI 没有生成词条');
    final m = (l.first as Map).cast<String, dynamic>();
    m['name'] = name.trim().isEmpty ? m['name'] : name.trim();
    return perkFromSpec(m, source: 'user');
  }

  /// 周结算点评。
  Future<String> weekComment(Map<String, dynamic> snap) async {
    final why = <String>[];
    final c = repo.settings.client(LlmUse.general, why: why);
    if (c == null) throw LlmException(why.first);
    final r = await c.chat(
      [
        {
          'role': 'system',
          'content': '你是严格但友善的成长教练。根据这周的打卡统计，用中文写一段点评（不超过 200 字）：做得好的 1 点、最大的问题 1 点（引用具体数字）、下周可执行的 2 条建议。不要客套，不要用 Markdown 标题。',
        },
        {'role': 'user', 'content': describeSnapshot(snap)},
      ],
      temperature: 0.6,
      maxTokens: 1200,
    );
    return r.content.trim();
  }

  /// 识别一张截图。[items]：要匹配的项目。返回模型原始 JSON。
  Future<Map<String, dynamic>> recognize(
    Uint8List jpeg,
    Map<String, (Perk, Item)> items,
  ) async {
    final why = <String>[];
    final c = repo.settings.client(LlmUse.vision, why: why);
    if (c == null) throw LlmException(why.first);
    final today = Clock.today();
    return c.chatJson(
      [
        {
          'role': 'system',
          'content':
              '你是数据录入助手。从截图中提取与下列项目对应的数值。只输出 JSON。不确定的给低置信度，绝对不要编造截图里没有的数据。'
              '时刻写 HH:MM；时长写原文（如"7小时32分"）并给出 unit；数字去掉千分位。'
              '截图里与项目无关、但明显是健康/学习/训练/屏幕时间数据的数值放进 unmatched。'
              '如果截图上能看出日期就填 date（YYYY-MM-DD，年份不明时用今天的年份），看不出就填 null。\n'
              '输出格式：{"date":"YYYY-MM-DD 或 null","items":[{"item_id":"…","value":"…","unit":"…","confidence":0.0-1.0,"source_text":"截图上的原文"}],'
              '"unmatched":[{"label":"…","value":"…","unit":"…","source_text":"…"}]}',
        },
        {
          'role': 'user',
          'content': [
            {
              'type': 'text',
              'text': '今天是 $today。\n项目清单：\n${itemCatalog(items)}',
            },
            {
              'type': 'image_url',
              'image_url': {
                'url': 'data:image/jpeg;base64,${base64Encode(jpeg)}',
              },
            },
          ],
        },
      ],
      timeout: const Duration(seconds: 90),
      maxTokens: 2500,
    );
  }
}

/// 结算快照 → 给 AI 看的文字。
String describeSnapshot(Map<String, dynamic> s) {
  final b = StringBuffer(
    '第 ${s['index']} 周（${s['week']} 起），本周词条：${s['perkName'] ?? '无'}。达标线 ${((s['threshold'] as num) * 100).round()}%。\n',
  );
  for (final p in (s['perks'] as List? ?? const [])) {
    b.writeln(
      '${p['weekly'] == true ? '【本周】' : '【永久】'}${p['name']}：达标 ${p['reached']}/${p['days']} 天',
    );
    for (final i in (p['items'] as List? ?? const [])) {
      final vals = [
        for (final v in (i['values'] as List))
          v == null ? '-' : fmtNum(v as num),
      ].join(' ');
      b.writeln(
        '  · ${i['title']}（${i['target'] == '' ? '只记录' : i['target']}）：${i['counted'] == 0 ? '' : '达标 ${i['met']}/${i['counted']} 天，'}每天 $vals',
      );
    }
  }
  b.writeln(
    '计时 ${s['sessions']} 次，共 ${(s['focusMinutes'] as num).round()} 分钟，其中没答出的问题 ${s['unsolved']} 个。',
  );
  if ((s['energyBest'] as num) > 0) {
    b.writeln(
      '精力计时本周最佳 ${(s['energyBest'] as num).round()} 分钟，平均 ${(s['energyAvg'] as num).round()} 分钟，历史最佳 ${(s['energyPb'] as num).round()} 分钟。',
    );
  }
  return b.toString();
}

/// 图片缩放到长边 ≤ 1600、JPEG 85（在后台 isolate 里做）。返回 null 表示不是图片。
Future<Uint8List?> prepareImage(Uint8List bytes) => compute(_prepare, bytes);

Uint8List? _prepare(Uint8List bytes) {
  final im = img.decodeImage(bytes);
  if (im == null) return null;
  var out = im;
  final long = im.width > im.height ? im.width : im.height;
  if (long > 1600) {
    out = im.width >= im.height
        ? img.copyResize(im, width: 1600)
        : img.copyResize(im, height: 1600);
  }
  return Uint8List.fromList(img.encodeJpg(out, quality: 85));
}
