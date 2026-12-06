/// 截图识别结果的处理（纯逻辑，便于测试）：校验类型、换算单位、识别日期、区分未匹配。
library;

import 'models.dart';
import 'time.dart';
import 'values.dart';

class RecogRow {
  final Perk? perk;
  final Item? item; // null = 未匹配
  final String label;
  final String rawValue;
  final String unit;
  final double confidence;
  final String sourceText;
  final int imageIndex;
  double? value;
  String? error;
  bool selected;
  String date;
  /// 冲突处理：overwrite / keep / skip
  String action = 'keep';
  String existing = ''; // 已有记录的显示文字
  RecogRow({
    this.perk,
    this.item,
    required this.label,
    required this.rawValue,
    this.unit = '',
    this.confidence = 0.5,
    this.sourceText = '',
    this.imageIndex = 0,
    this.value,
    this.error,
    this.selected = true,
    required this.date,
  });

  bool get lowConfidence => confidence < 0.7;
}

class RecogResult {
  final String date;
  final bool dateFromImage;
  final List<RecogRow> rows;
  final List<RecogRow> unmatched;
  const RecogResult(this.date, this.dateFromImage, this.rows, this.unmatched);
}

double _conf(Object? c) {
  final v = c is num ? c.toDouble() : double.tryParse('$c') ?? 0.5;
  return v > 1 ? (v / 100).clamp(0, 1).toDouble() : v.clamp(0, 1).toDouble();
}

/// 校验日期：合法且不在未来、不早于一年前。
String? validDate(Object? raw, String today) {
  final s = '${raw ?? ''}'.trim();
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (m == null) return null;
  try {
    final d = ymd(DateTime(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)));
    if (d.compareTo(today) > 0) return null;
    if (d.compareTo(Clock.addDays(today, -366)) < 0) return null;
    return d;
  } catch (_) {
    return null;
  }
}

/// 把模型返回的 JSON 变成确认表的行。[items]：item id → (词条, 项目)。
RecogResult parseRecognition(Map<String, dynamic> j, Map<String, (Perk, Item)> items, {required String today, int imageIndex = 0}) {
  final d = validDate(j['date'], today);
  final date = d ?? today;
  final rows = <RecogRow>[];
  final unmatched = <RecogRow>[];
  for (final raw in (j['items'] is List ? j['items'] as List : const [])) {
    if (raw is! Map) continue;
    final id = '${raw['item_id'] ?? ''}';
    final value = '${raw['value'] ?? ''}'.trim();
    final unit = '${raw['unit'] ?? ''}'.trim();
    final src = '${raw['source_text'] ?? ''}'.trim();
    if (value.isEmpty) continue;
    final hit = items[id];
    if (hit == null) {
      unmatched.add(RecogRow(label: '${raw['label'] ?? src}', rawValue: value, unit: unit, confidence: _conf(raw['confidence']), sourceText: src, imageIndex: imageIndex, date: date, selected: false));
      continue;
    }
    final (v, err) = valueFor(hit.$2, value, unit: unit);
    rows.add(RecogRow(
      perk: hit.$1,
      item: hit.$2,
      label: '${hit.$1.name} · ${hit.$2.title}',
      rawValue: value,
      unit: unit,
      confidence: _conf(raw['confidence']),
      sourceText: src,
      imageIndex: imageIndex,
      value: v,
      error: err,
      selected: v != null && err == null,
      date: date,
    ));
  }
  for (final raw in (j['unmatched'] is List ? j['unmatched'] as List : const [])) {
    if (raw is! Map) continue;
    final value = '${raw['value'] ?? ''}'.trim();
    if (value.isEmpty) continue;
    unmatched.add(RecogRow(
        label: '${raw['label'] ?? ''}'.trim(),
        rawValue: value,
        unit: '${raw['unit'] ?? ''}'.trim(),
        confidence: _conf(raw['confidence']),
        sourceText: '${raw['source_text'] ?? ''}'.trim(),
        imageIndex: imageIndex,
        date: date,
        selected: false));
  }
  return RecogResult(date, d != null, rows, unmatched);
}

/// 为未匹配的数值猜一个项目类型。
ItemType guessType(String value, String unit) {
  final u = '$value $unit';
  if (RegExp(r'\d{1,2}:\d{2}').hasMatch(value) && !RegExp(r'\d+:\d{2}:\d{2}').hasMatch(value) && (unit.isEmpty || unit.contains('时刻'))) {
    return ItemType.time;
  }
  if (RegExp(r'小时|分钟|min|hour|\bh\b|秒').hasMatch(u)) return ItemType.timer;
  return ItemType.number;
}

/// 发给识图模型的项目清单。
String itemCatalog(Map<String, (Perk, Item)> items) {
  final b = StringBuffer();
  for (final e in items.entries) {
    final (p, i) = e.value;
    final type = switch (i.type) {
      ItemType.check => '是否（value 写 是/否）',
      ItemType.timer => '时长（写原文，比如 1小时20分）',
      ItemType.usage => '时长（写原文）',
      ItemType.number => '数字${i.unit.isEmpty ? '' : '，单位 ${i.unit}'}',
      ItemType.rating => '评分 1–5',
      ItemType.time => '时刻 HH:MM',
    };
    b.writeln('- item_id=${e.key}｜词条「${p.name}」｜项目「${i.title}」｜$type');
  }
  return b.toString();
}
