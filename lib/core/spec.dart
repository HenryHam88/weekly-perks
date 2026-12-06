/// 词条的 JSON 描述（模板、AI 推荐、AI 帮我填共用），以及容错解析。
library;

import 'dart:convert';

import 'models.dart';
import 'values.dart';

class SpecResult {
  final Perk? perk;
  final List<String> dropped; // 丢掉的项目及原因
  final List<String> appsHints; // App 使用项目里模型建议的 App 名称
  const SpecResult(this.perk, this.dropped, this.appsHints);
}

ItemType? _type(Object? t) {
  final s = '$t'.trim().toLowerCase();
  for (final v in ItemType.values) {
    if (v.name == s) return v;
  }
  return switch (s) {
    'yesno' || 'bool' || 'boolean' || '打卡' || '是否' => ItemType.check,
    'duration' || 'minutes' || '计时' => ItemType.timer,
    'int' || 'float' || 'count' || '数字' => ItemType.number,
    'score' || '评分' => ItemType.rating,
    'clock' || '时刻' => ItemType.time,
    'app' || 'app_usage' || 'screen_time' || 'App 使用' => ItemType.usage,
    _ => null,
  };
}

TargetOp _op(Object? o, ItemType t, Object? mode) {
  if (t == ItemType.check) return TargetOp.gte;
  if (t == ItemType.usage) {
    final m = '${mode ?? o}'.toLowerCase();
    return m.contains('min') || m == 'gte' || m == '>=' ? TargetOp.gte : TargetOp.lte;
  }
  final s = '$o'.toLowerCase().trim();
  if (s == 'gte' || s == '>=' || s == '≥' || s == 'min' || s == 'at_least') return TargetOp.gte;
  if (s == 'lte' || s == '<=' || s == '≤' || s == 'max' || s == 'at_most') return TargetOp.lte;
  return TargetOp.none;
}

/// 解析一个词条描述。[existingNames] 用来去重（重名返回 null）。
SpecResult perkFromSpec(Map<String, dynamic> j, {String source = 'ai', Set<String> existingNames = const {}}) {
  final name = '${j['name'] ?? ''}'.trim();
  if (name.isEmpty) return const SpecResult(null, ['没有名称'], []);
  if (existingNames.contains(name)) return SpecResult(null, ['已有同名词条「$name」'], const []);
  final perk = Perk(
    name: name.length > 20 ? name.substring(0, 20) : name,
    icon: _icon('${j['icon'] ?? ''}'),
    goal: '${j['goal'] ?? ''}'.trim(),
    source: source,
    aiReason: '${j['reason'] ?? ''}'.trim(),
    aiSources: jsonEncode(j['sources'] is List ? j['sources'] : const []),
  );
  final dropped = <String>[];
  final hints = <String>[];
  var sort = 0;
  for (final raw in (j['items'] is List ? j['items'] as List : const [])) {
    if (raw is! Map) continue;
    final m = raw.cast<String, dynamic>();
    final title = '${m['title'] ?? m['name'] ?? ''}'.trim();
    final t = _type(m['type']);
    if (title.isEmpty || t == null) {
      dropped.add('${title.isEmpty ? '（无名项目）' : title}：类型不支持');
      continue;
    }
    final op = _op(m['target_op'], t, m['mode']);
    double? target;
    final rawT = m['target'];
    if (op != TargetOp.none && t != ItemType.check) {
      if (rawT == null) {
        dropped.add('$title：缺少达标数值，改为只记录');
      } else {
        target = switch (t) {
          ItemType.time => parseClock('$rawT')?.toDouble(),
          ItemType.timer || ItemType.usage => rawT is num ? rawT.toDouble() : parseMinutes('$rawT'),
          _ => rawT is num ? rawT.toDouble() : firstNumber('$rawT'),
        };
        if (target == null) dropped.add('$title：达标数值「$rawT」看不懂，改为只记录');
      }
    }
    final cfg = <String, dynamic>{};
    if (t == ItemType.timer) {
      cfg['needQuestion'] = m['need_question'] == true;
      cfg['energy'] = m['energy'] == true;
    }
    if (t == ItemType.time) {
      cfg['overnight'] = m['overnight'] == true || (target != null && (target >= 1200 || target < 300));
    }
    if (t == ItemType.usage) {
      cfg['packages'] = <String>[];
      final h = m['apps_hint'];
      if (h is List) hints.addAll([for (final x in h) '$x']);
      if (h is List) cfg['appsHint'] = [for (final x in h) '$x'];
    }
    Agg? agg;
    final a = '${m['agg'] ?? ''}';
    for (final v in Agg.values) {
      if (v.name == a) agg = v;
    }
    if (t == ItemType.rating && target != null) target = target.clamp(1, 5).toDouble();
    perk.items.add(Item(
      perkId: perk.id,
      sort: sort++,
      type: t,
      title: title.length > 24 ? title.substring(0, 24) : title,
      unit: t == ItemType.number ? '${m['unit'] ?? ''}'.trim() : '',
      op: target == null && t != ItemType.check ? TargetOp.none : op,
      target: target,
      agg: agg,
      cfg: cfg,
    ));
  }
  if (perk.items.isEmpty) return SpecResult(null, [...dropped, '没有可用的项目'], hints);
  return SpecResult(perk, dropped, hints);
}

String _icon(String s) {
  final t = s.trim();
  if (t.isEmpty || t.length > 8 || RegExp(r'^[\x00-\x7F]+$').hasMatch(t)) return '⭐';
  return t;
}

/// 词条 → 描述（备份、预览、发给 AI）。
Map<String, dynamic> perkToSpec(Perk p) => {
      'name': p.name,
      'icon': p.icon,
      'goal': p.goal,
      'items': [
        for (final i in p.liveItems)
          {
            'type': i.type.name,
            'title': i.title,
            if (i.unit.isNotEmpty) 'unit': i.unit,
            'target_op': i.op.name,
            if (i.target != null) 'target': i.type == ItemType.time ? showValue(i, i.target) : i.target,
            if (i.type == ItemType.number) 'agg': i.agg.name,
            ...i.cfg,
          }
      ],
    };
