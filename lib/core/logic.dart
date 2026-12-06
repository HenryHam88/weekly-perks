/// 打卡统计的纯逻辑（不碰数据库，便于测试）。
library;

import 'models.dart';

/// 按汇总方式合并当天多条记录。
double? aggregate(List<double> values, Agg agg) {
  if (values.isEmpty) return null;
  switch (agg) {
    case Agg.sum:
      return values.fold<double>(0, (a, b) => a + b);
    case Agg.last:
      return values.last;
    case Agg.max:
      return values.reduce((a, b) => a > b ? a : b);
    case Agg.min:
      return values.reduce((a, b) => a < b ? a : b);
  }
}

/// 时刻跨午夜：0:00–11:59 视为次日。
double normClock(double v, bool overnight) => overnight && v < 720 ? v + 1440 : v;

/// App 使用项目是否选了 App 或分组。
bool usageConfigured(Item i) => i.packages.isNotEmpty || i.groupId != null;

/// 是否达标。null 表示不计入（没设条件，或 App 使用没有权限）。
/// [dayOver]：这一天是否已经过完（没过完时，"至少"类还不算失败、"上限"类显示目前未超）。
bool? isMet(Item item, double? value, {bool usageAvailable = true}) {
  if (!item.hasTarget) return null;
  if (item.type == ItemType.usage && (!usageAvailable || !usageConfigured(item))) return null;
  final t = item.target ?? 0;
  switch (item.type) {
    case ItemType.check:
      return (value ?? 0) >= 1;
    case ItemType.usage:
      final v = value ?? 0;
      return item.op == TargetOp.lte ? (t == 0 ? v < 1 : v <= t) : v >= t;
    case ItemType.time:
      if (value == null) return false;
      final a = normClock(value, item.overnight), b = normClock(t, item.overnight);
      return item.op == TargetOp.lte ? a <= b : a >= b;
    default:
      if (value == null) return false; // 没记录算未完成（上限类也要记一个 0）
      return item.op == TargetOp.gte ? value >= t : value <= t;
  }
}

class ItemDay {
  final Item item;
  final double? value;
  final int count; // 当天记录条数
  final bool counted; // 是否计入完成度
  final bool? met;
  const ItemDay(this.item, this.value, this.count, this.counted, this.met);
}

class PerkDay {
  final Perk perk;
  final List<ItemDay> items;
  const PerkDay(this.perk, this.items);
  int get total => items.where((i) => i.counted && i.met != null).length;
  int get met => items.where((i) => i.counted && i.met == true).length;
  double get ratio => total == 0 ? 0 : met / total;
  bool reached(double threshold) => total > 0 && ratio + 1e-9 >= threshold;
}

/// 计算某个词条某一天的情况。
/// [entries]：这一天该词条的全部记录；[usageMinutes]：item id → 当天使用分钟（App 使用项目）。
PerkDay perkDay(Perk perk, String day, List<Entry> entries, {Map<String, double> usageMinutes = const {}, bool usageAvailable = true}) {
  final out = <ItemDay>[];
  for (final it in perk.itemsOn(day)) {
    final es = entries.where((e) => e.itemId == it.id).toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    double? v;
    if (it.type == ItemType.usage) {
      v = usageAvailable && usageConfigured(it) ? (usageMinutes[it.id] ?? 0) : null;
    } else {
      v = aggregate([for (final e in es) e.value], it.effectiveAgg);
    }
    final counted = it.countsOn(day, hasValue: es.isNotEmpty);
    out.add(ItemDay(it, v, es.length, counted, isMet(it, v, usageAvailable: usageAvailable)));
  }
  return PerkDay(perk, out);
}

/// 多个词条合在一起的完成度。
double overallRatio(List<PerkDay> days) {
  final t = days.fold<int>(0, (a, d) => a + d.total);
  final m = days.fold<int>(0, (a, d) => a + d.met);
  return t == 0 ? 0 : m / t;
}

/// 精力统计：每次计时的分钟数（按时间顺序）。
class EnergyStats {
  final double pb;
  final double avg7;
  final double slopePerWeek; // 最近 14 次的线性回归，每 7 次的变化（分钟）
  final int count;
  const EnergyStats(this.pb, this.avg7, this.slopePerWeek, this.count);

  static EnergyStats of(List<Session> sessions, {required String today, required String Function(String, int) addDays}) {
    if (sessions.isEmpty) return const EnergyStats(0, 0, 0, 0);
    final pb = sessions.map((s) => s.minutes).reduce((a, b) => a > b ? a : b);
    final from = addDays(today, -6);
    final recent = sessions.where((s) => s.date.compareTo(from) >= 0).toList();
    final avg = recent.isEmpty ? 0.0 : recent.map((s) => s.minutes).reduce((a, b) => a + b) / recent.length;
    final last = sessions.length > 14 ? sessions.sublist(sessions.length - 14) : sessions;
    return EnergyStats(pb, avg, slope([for (final s in last) s.minutes]) * 7, sessions.length);
  }
}

/// 最小二乘斜率（x = 0,1,2…）。
double slope(List<double> ys) {
  final n = ys.length;
  if (n < 2) return 0;
  final mx = (n - 1) / 2;
  final my = ys.reduce((a, b) => a + b) / n;
  var num = 0.0, den = 0.0;
  for (var i = 0; i < n; i++) {
    num += (i - mx) * (ys[i] - my);
    den += (i - mx) * (i - mx);
  }
  return den == 0 ? 0 : num / den;
}
