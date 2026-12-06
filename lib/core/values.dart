/// 把识别出来（或手动输入）的文字转换成项目的统一数值。应用自己换算单位，不信任模型的换算。
library;

import 'models.dart';

String _clean(String s) => s.trim().replaceAll(RegExp(r'[,，\s]'), '').replaceAll('：', ':');

final _num = RegExp(r'-?\d+(?:\.\d+)?');

double? firstNumber(String s) {
  final m = _num.firstMatch(_clean(s));
  return m == null ? null : double.tryParse(m.group(0)!);
}

/// 时长 → 分钟。支持 "1h20m"、"1小时20分"、"80 分钟"、"01:20:00"、"1:20"、"7.5小时"、"90s"。
/// [unit] 是模型单独给出的单位（可空）。
double? parseMinutes(String text, {String unit = ''}) {
  var s = _clean(text).toLowerCase();
  final u = _clean(unit).toLowerCase();
  if (s.isEmpty) return null;
  // hh:mm:ss / h:mm
  final hms = RegExp(r'^(\d+):(\d{1,2})(?::(\d{1,2}))?$').firstMatch(s);
  if (hms != null) {
    final a = int.parse(hms.group(1)!), b = int.parse(hms.group(2)!);
    final c = hms.group(3) == null ? null : int.parse(hms.group(3)!);
    // 有秒：h:mm:ss；没有秒：按 h:mm 理解（单位是分/秒时按 mm:ss）
    if (c != null) return a * 60 + b + c / 60;
    if (u.contains('秒') || u == 's' || u.startsWith('sec') || u.contains('分') || u.startsWith('min')) return a + b / 60;
    return a * 60.0 + b;
  }
  double total = 0;
  var matched = false;
  final parts = RegExp(r'(\d+(?:\.\d+)?)(小时|时|h|hr|hrs|hour|hours|分钟|分|min|mins|minute|minutes|m|秒钟|秒|s|sec|secs|second|seconds)')
      .allMatches(s);
  for (final p in parts) {
    final v = double.parse(p.group(1)!);
    final k = p.group(2)!;
    matched = true;
    if (k.startsWith('小') || k == '时' || k.startsWith('h')) {
      total += v * 60;
    } else if (k.startsWith('秒') || k.startsWith('s')) {
      total += v / 60;
    } else {
      total += v;
    }
  }
  if (matched) return total;
  final v = firstNumber(s);
  if (v == null) return null;
  if (u.contains('小时') || u == 'h' || u.startsWith('hour') || u == 'hr') return v * 60;
  if (u.contains('秒') || u == 's' || u.startsWith('sec')) return v / 60;
  return v; // 默认分钟
}

/// 时刻 → 从 0:00 起的分钟（0–1439）。支持 "23:41"、"晚上11点41"、"11:41 PM"、"上午7点13分"、"7点半"。
int? parseClock(String text) {
  final raw = text.trim();
  if (raw.isEmpty) return null;
  final s = _clean(raw).toLowerCase();
  final pm = s.contains('pm') || s.contains('下午') || s.contains('晚上') || s.contains('傍晚') || s.contains('夜里') && !s.contains('凌晨');
  final am = s.contains('am') || s.contains('上午') || s.contains('早上') || s.contains('凌晨') || s.contains('清晨');
  int? h, m;
  final c = RegExp(r'(\d{1,2}):(\d{2})').firstMatch(s);
  if (c != null) {
    h = int.parse(c.group(1)!);
    m = int.parse(c.group(2)!);
  } else {
    final d = RegExp(r'(\d{1,2})(?:点|时)(半|(\d{1,2})分?)?').firstMatch(s);
    if (d != null) {
      h = int.parse(d.group(1)!);
      m = d.group(2) == '半' ? 30 : (d.group(3) == null ? 0 : int.parse(d.group(3)!));
    }
  }
  if (h == null || m == null || m > 59 || h > 24) return null;
  if (pm && h < 12) h += 12;
  if (am && h == 12) h = 0;
  if (h == 24) h = 0;
  return h * 60 + m;
}

bool? parseCheck(String text) {
  final s = _clean(text).toLowerCase();
  if (s.isEmpty) return null;
  const yes = ['是', 'yes', 'y', 'true', '1', '完成', '已完成', '达成', '已达成', '✓', '✔', '√', 'done', '有'];
  const no = ['否', 'no', 'n', 'false', '0', '未完成', '没有', '未达成', '×', '✗', '无'];
  if (yes.contains(s)) return true;
  if (no.contains(s)) return false;
  return null;
}

/// 单位换算表：单位 → (量纲, 换算到基本单位的系数)。
const _units = <String, (String, double)>{
  'km': ('len', 1000), '公里': ('len', 1000), '千米': ('len', 1000), 'm': ('len', 1), '米': ('len', 1),
  'kg': ('mass', 1000), '公斤': ('mass', 1000), '千克': ('mass', 1000), '斤': ('mass', 500), 'g': ('mass', 1), '克': ('mass', 1),
  'kcal': ('energy', 1000), '千卡': ('energy', 1000), '大卡': ('energy', 1000), 'cal': ('energy', 1), '卡': ('energy', 1),
  '小时': ('time', 60), 'h': ('time', 60), '分钟': ('time', 1), '分': ('time', 1), 'min': ('time', 1), '秒': ('time', 1 / 60), 's': ('time', 1 / 60),
  '%': ('pct', 1), '百分比': ('pct', 1),
};

(String, double)? _unitOf(String u) {
  final k = _clean(u).toLowerCase();
  if (k.isEmpty) return null;
  return _units[k] ?? (k.endsWith('钟') ? _units[k.substring(0, k.length - 1)] : null);
}

/// 数字：去千分位，按单位换算到 [target] 单位。返回 null 表示无法解析。
double? parseNumber(String value, {String unit = '', String target = ''}) {
  final s = _clean(value);
  final from = _unitOf(unit) ?? _unitFromText(s);
  final to = _unitOf(target);
  if (from != null && to != null && from.$1 == to.$1) {
    if (from.$1 == 'time') {
      final m = parseMinutes(s, unit: unit);
      return m == null ? null : m / to.$2;
    }
    final v = firstNumber(s);
    return v == null ? null : v * from.$2 / to.$2;
  }
  return firstNumber(s);
}

(String, double)? _unitFromText(String s) {
  final m = RegExp(r'-?\d+(?:\.\d+)?\s*([a-zA-Z%\u4e00-\u9fa5]+)').firstMatch(s);
  return m == null ? null : _unitOf(m.group(1)!);
}

/// 把文字转换成某个项目的数值。返回 (数值, 错误说明)。
(double?, String?) valueFor(Item item, String value, {String unit = ''}) {
  switch (item.type) {
    case ItemType.check:
      final b = parseCheck(value);
      return b == null ? (null, '不是"是/否"') : (b ? 1 : 0, null);
    case ItemType.timer:
    case ItemType.usage:
      final m = parseMinutes(value, unit: unit);
      if (m == null || m < 0) return (null, '无法识别时长');
      if (m > 24 * 60) return (m, '超过 24 小时，请确认');
      return (double.parse(m.toStringAsFixed(1)), null);
    case ItemType.time:
      final c = parseClock(value);
      return c == null ? (null, '无法识别时刻') : (c.toDouble(), null);
    case ItemType.rating:
      final v = firstNumber(value);
      if (v == null) return (null, '不是数字');
      if (v < 1 || v > 5) return (v, '评分应在 1–5 之间');
      return (v, null);
    case ItemType.number:
      final v = parseNumber(value, unit: unit, target: item.unit);
      return v == null ? (null, '不是数字') : (v, null);
  }
}

/// 数值的显示文字。
String showValue(Item item, double? v) {
  if (v == null) return '—';
  switch (item.type) {
    case ItemType.check:
      return v >= 1 ? '是' : '否';
    case ItemType.timer:
    case ItemType.usage:
      return fmtMinutesShort(v);
    case ItemType.time:
      final m = v.round() % 1440;
      return '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    case ItemType.rating:
      return '${fmtNum(v)} 分';
    case ItemType.number:
      return '${fmtNum(v)}${item.unit.isEmpty ? '' : ' ${item.unit}'}';
  }
}

String fmtMinutesShort(num m) {
  final t = m.round();
  if (t < 60) return '$t 分';
  final h = t ~/ 60, r = t % 60;
  return r == 0 ? '$h 小时' : '$h 小时 $r 分';
}
