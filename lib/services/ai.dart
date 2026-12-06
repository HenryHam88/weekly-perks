import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../core/models.dart';
import '../core/recognize.dart';
import '../core/spec.dart';
import '../core/time.dart';
import 'ai/chat.dart';
import 'ai/chat_runner.dart';
import 'repo.dart';
import 'settings.dart';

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
/// 每次请求都走 [runChat]（Proma 的对话循环：流式、重试、工具调用）。
class Ai {
  final Repo repo;
  Ai(this.repo);

  FeatureTarget _target(LlmUse u) {
    final why = <String>[];
    final t = repo.settings.client(u, why: why);
    if (t == null) throw LlmException(why.first, kind: 'config');
    return t;
  }

  Future<ChatOutcome> _run(
    LlmUse u, {
    required String system,
    required String user,
    List<ChatImage> images = const [],
    bool web = false,
    required int maxTokens,
    void Function(String)? onStatus,
  }) async {
    final s = repo.settings;
    final t = _target(u);
    final client = http.Client();
    try {
      return await runChat(
        client: client,
        channel: t.channel,
        apiKey: t.apiKey,
        modelId: t.model,
        systemMessage: system,
        userMessage: user,
        images: images,
        thinkingLevel: s.featureThinking(u),
        web: web,
        webCtx: web ? s.webContext(client) : null,
        maxTokens: maxTokens,
        today: Clock.today(),
        onRequest: () => s.bumpCall(u.name),
        onStatus: onStatus,
      );
    } finally {
      client.close();
    }
  }

  Map<String, dynamic> _json(ChatOutcome r) {
    final m = extractJson(r.lastContent) ?? extractJson(r.content);
    if (m == null) throw LlmException('模型没有返回合法的 JSON，可以稍后重试或换一个模型', kind: 'format');
    return m;
  }

  /// 每日推荐。返回新增的条数；失败抛 [LlmException]。
  Future<int> dailyRecs({void Function(String)? onStatus}) async {
    final s = repo.settings;
    final summary = await repo.recentSummary();
    final existing = {for (final p in repo.perks) p.name};
    final n = s.recCount;
    final web = s.recWeb;
    final system =
        '你是成长教练，把方法整理成「词条」。词条是一周的训练主题。'
        '推荐 $n 个词条，不要推荐用户已有的词条：${existing.join('、')}。\n$perkSchemaText';
    onStatus?.call(web ? '正在联网搜索并整理成词条…' : '正在整理成词条…');
    final r = await _run(
      LlmUse.general,
      system: system,
      user: web
          ? '【用户数据】\n$summary\n\n请先联网搜索与他的短板相关、有研究或可靠实践依据的训练方法（睡眠、专注、精力、学习、运动、心理、英语等），'
                '再据此推荐，sources 填你实际读到的网页。最后只输出 JSON。'
          : '【用户数据】\n$summary\n\n最后只输出 JSON。',
      web: web,
      maxTokens: 6000,
      onStatus: onStatus,
    );
    final j = _json(r);
    final sources = r.sources;
    final usedWeb = r.native != null || r.activities.isNotEmpty;
    final today = Clock.today();
    var added = 0;
    final names = {...existing, for (final r in await repo.db.recs()) r.name};
    for (final raw in (j['perks'] is List ? j['perks'] as List : const [])) {
      if (raw is! Map) continue;
      final m = raw.cast<String, dynamic>();
      final p = perkFromSpec(m, existingNames: names);
      if (p.perk == null) continue;
      names.add(p.perk!.name);
      if ((m['sources'] is! List || (m['sources'] as List).isEmpty) && sources.isNotEmpty) {
        m['sources'] = [
          for (final x in sources.take(3)) {'title': x.title, 'url': x.url},
        ];
      }
      await repo.db.saveRec(Rec(date: today, spec: m, web: usedWeb));
      added++;
    }
    return added;
  }

  /// AI 帮我填：根据名称和想法生成一个词条。
  Future<SpecResult> fillPerk(String name, String idea) async {
    final r = await _run(
      LlmUse.general,
      system: '你是成长教练，帮用户设计一个一周的「词条」。只输出 JSON，perks 数组里只放 1 个词条，reason 可以为空。\n$perkSchemaText',
      user: '词条名称：$name\n我的想法：${idea.isEmpty ? '（没写）' : idea}\n用户背景：物理/数学本科生，自学 Python、机器学习和英语。',
      maxTokens: 4000,
    );
    final j = _json(r);
    final l = j['perks'] is List ? j['perks'] as List : [j];
    if (l.isEmpty || l.first is! Map) throw LlmException('AI 没有生成词条', kind: 'format');
    final m = (l.first as Map).cast<String, dynamic>();
    m['name'] = name.trim().isEmpty ? m['name'] : name.trim();
    return perkFromSpec(m, source: 'user');
  }

  /// 周结算点评。
  Future<String> weekComment(Map<String, dynamic> snap) async {
    final r = await _run(
      LlmUse.general,
      system: '你是严格但友善的成长教练。根据这周的打卡统计，用中文写一段点评（不超过 200 字）：做得好的 1 点、最大的问题 1 点（引用具体数字）、下周可执行的 2 条建议。不要客套，不要用 Markdown 标题。',
      user: describeSnapshot(snap),
      maxTokens: 1200,
    );
    return r.content.trim();
  }

  /// 识别一张截图。[items]：要匹配的项目。返回模型原始 JSON。
  Future<Map<String, dynamic>> recognize(Uint8List jpeg, Map<String, (Perk, Item)> items) async {
    final today = Clock.today();
    final r = await _run(
      LlmUse.vision,
      system:
          '你是数据录入助手。从截图中提取与下列项目对应的数值。只输出 JSON。不确定的给低置信度，绝对不要编造截图里没有的数据。'
          '时刻写 HH:MM；时长写原文（如"7小时32分"）并给出 unit；数字去掉千分位。'
          '截图里与项目无关、但明显是健康/学习/训练/屏幕时间数据的数值放进 unmatched。'
          '如果截图上能看出日期就填 date（YYYY-MM-DD，年份不明时用今天的年份），看不出就填 null。\n'
          '输出格式：{"date":"YYYY-MM-DD 或 null","items":[{"item_id":"…","value":"…","unit":"…","confidence":0.0-1.0,"source_text":"截图上的原文"}],'
          '"unmatched":[{"label":"…","value":"…","unit":"…","source_text":"…"}]}',
      user: '今天是 $today。\n项目清单：\n${itemCatalog(items)}',
      images: [ChatImage('image/jpeg', base64Encode(jpeg))],
      maxTokens: 2500,
    );
    return _json(r);
  }
}

/// 结算快照 → 给 AI 看的文字。
String describeSnapshot(Map<String, dynamic> s) {
  final b = StringBuffer('第 ${s['index']} 周（${s['week']} 起），本周词条：${s['perkName'] ?? '无'}。达标线 ${((s['threshold'] as num) * 100).round()}%。\n');
  for (final p in (s['perks'] as List? ?? const [])) {
    b.writeln('${p['weekly'] == true ? '【本周】' : '【永久】'}${p['name']}：达标 ${p['reached']}/${p['days']} 天');
    for (final i in (p['items'] as List? ?? const [])) {
      final vals = [for (final v in (i['values'] as List)) v == null ? '-' : fmtNum(v as num)].join(' ');
      b.writeln('  · ${i['title']}（${i['target'] == '' ? '只记录' : i['target']}）：${i['counted'] == 0 ? '' : '达标 ${i['met']}/${i['counted']} 天，'}每天 $vals');
    }
  }
  b.writeln('计时 ${s['sessions']} 次，共 ${(s['focusMinutes'] as num).round()} 分钟，其中没答出的问题 ${s['unsolved']} 个。');
  if ((s['energyBest'] as num) > 0) {
    b.writeln('精力计时本周最佳 ${(s['energyBest'] as num).round()} 分钟，平均 ${(s['energyAvg'] as num).round()} 分钟，历史最佳 ${(s['energyPb'] as num).round()} 分钟。');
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
    out = im.width >= im.height ? img.copyResize(im, width: 1600) : img.copyResize(im, height: 1600);
  }
  return Uint8List.fromList(img.encodeJpg(out, quality: 85));
}
