import 'dart:convert';

import 'package:perk_native/perk_native.dart';

import '../core/db.dart';
import '../core/logic.dart';
import '../core/models.dart';
import '../core/time.dart';
import 'settings.dart';

/// 业务逻辑层：前台界面和后台任务共用。
class Repo {
  final Db db;
  final Settings settings;
  Repo(this.db, this.settings);

  List<Perk> perks = [];
  List<AppGroup> groups = [];
  Map<String, WeekPlan> weekPlans = {};
  bool usagePermission = false;

  /// 测试 / 截图用：覆盖权限检查。
  static bool? debugUsagePermission;

  Future<void> init() async {
    await db.seedTemplates();
    final today = Clock.today();
    settings.firstWeek ??= Clock.weekOf(today);
    settings.firstDay ??= today;
    await reload();
  }

  Future<void> reload() async {
    perks = await db.perks(includeArchived: true);
    groups = await db.groups();
    weekPlans = {for (final w in await db.weeks()) w.week: w};
    usagePermission = debugUsagePermission ?? await PerkNative.hasUsagePermission();
  }

  Perk? perkById(String? id) {
    for (final p in perks) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<Perk> get libraryPerks => perks.where((p) => !p.archived).toList();

  WeekPlan plan(String week) => weekPlans[week] ?? WeekPlan(week: week);

  int weekIndex(String week) => Clock.weekIndex(week, settings.firstWeek ?? week);

  /// 这一周的本周词条（如果当天在开始日之前则不算）。
  Perk? weeklyPerkOn(String day) {
    final w = plan(Clock.weekOf(day));
    final p = perkById(w.perkId);
    if (p == null || p.archived) return null;
    if (w.startDate != null && day.compareTo(w.startDate!) < 0) return null;
    return p;
  }

  /// 某天的永久装备词条。
  List<Perk> permanentsOn(String day) {
    final week = Clock.weekOf(day);
    final weekly = plan(week).perkId;
    return perks.where((p) => !p.archived && p.permanentIn(week) && p.id != weekly).toList();
  }

  List<Perk> perksOn(String day) => [?weeklyPerkOn(day), ...permanentsOn(day)];

  // ---------------- App 使用 ----------------

  List<String> packagesOf(Item it) {
    final g = it.groupId;
    final out = <String>{...it.packages};
    if (g != null) {
      for (final x in groups) {
        if (x.id == g) out.addAll(x.packages);
      }
    }
    return out.toList();
  }

  /// 刷新某天的使用时长到本地表（只能取到系统还保留的那几天）。
  Future<void> refreshUsage(String day) async {
    usagePermission = debugUsagePermission ?? await PerkNative.hasUsagePermission();
    if (!usagePermission) return;
    final (s, e) = Clock.rangeOf(day);
    final ms = await PerkNative.usage(s, e);
    if (ms.isEmpty && await db.hasUsage(day)) return; // 系统已经清掉那天的明细：保留本地
    await db.saveUsage(day, {for (final x in ms.entries) x.key: x.value / 60000.0});
  }

  Future<Map<String, double>> usageMinutes(List<Perk> ps, String day) async {
    final byPkg = await db.usageOn(day);
    final out = <String, double>{};
    for (final p in ps) {
      for (final it in p.items) {
        if (it.type != ItemType.usage) continue;
        out[it.id] = packagesOf(it).fold<double>(0, (a, pkg) => a + (byPkg[pkg] ?? 0));
      }
    }
    return out;
  }

  /// 某一天的打卡情况。
  Future<List<PerkDay>> dayView(String day, {List<Perk>? only}) async {
    final ps = only ?? perksOn(day);
    final entries = await db.entriesOn(day);
    final usage = await usageMinutes(ps, day);
    return [
      for (final p in ps)
        perkDay(p, day, entries.where((e) => e.perkId == p.id).toList(), usageMinutes: usage, usageAvailable: usagePermission || day != Clock.today() && usage.values.any((v) => v > 0))
    ];
  }

  // ---------------- 记录 ----------------

  Future<void> addValue(Perk perk, Item item, String day, double value, {String source = 'manual', String note = '', String? imageId}) async {
    final e = Entry(itemId: item.id, perkId: perk.id, date: day, value: value, source: source, note: note, imageId: imageId);
    if (item.singleValue) {
      await db.replaceEntries(e);
    } else {
      await db.saveEntry(e);
    }
  }

  // ---------------- 周计划 ----------------

  Future<void> setWeekPerk(String week, String? perkId, {String? startDate}) async {
    final w = plan(week);
    w.perkId = perkId;
    w.startDate = startDate ?? week;
    await db.saveWeek(w);
    weekPlans[week] = w;
  }

  /// 卸下永久装备：从本周起不再计入。
  Future<void> unequip(Perk p) async {
    p.permanentUntil = Clock.thisWeek();
    if (p.permanentSince != null && p.permanentSince!.compareTo(p.permanentUntil!) >= 0) {
      p.permanentSince = null;
      p.permanentUntil = null;
    }
    await db.savePerk(p);
  }

  Future<void> makePermanent(Perk p, {required String fromWeek}) async {
    p.permanentSince = fromWeek;
    p.permanentUntil = null;
    await db.savePerk(p);
  }

  /// 需要结算的周（按时间顺序）。没有本周词条的周不需要结算。
  List<String> pendingSettlements() {
    final cur = Clock.thisWeek();
    final out = <String>[];
    for (final w in weekPlans.values) {
      if (w.settled || w.perkId == null || perkById(w.perkId) == null) continue;
      if (w.week.compareTo(cur) < 0 || (w.week == cur && Clock.settlementOpen(cur, hour: settings.settleHour))) out.add(w.week);
    }
    out.sort();
    return out;
  }

  /// 结算后，"下一周"实际写到哪一周：如果已经过了下一周，就写当前周。
  String targetWeekAfter(String week) {
    final next = Clock.nextWeek(week);
    final cur = Clock.thisWeek();
    return next.compareTo(cur) >= 0 ? next : cur;
  }

  Future<void> settle(String week, {required String decision, String? nextPerkId, String aiComment = '', required Map<String, dynamic> snapshot}) async {
    final w = plan(week);
    final perk = perkById(w.perkId);
    final target = targetWeekAfter(week);
    if (perk != null && decision == 'permanent') await makePermanent(perk, fromWeek: target);
    w.settled = true;
    w.settledAt = nowMs();
    w.decision = decision;
    w.nextPerkId = nextPerkId;
    w.aiComment = aiComment;
    w.snapshot = jsonEncode(snapshot);
    await db.saveWeek(w);
    weekPlans[week] = w;
    if (nextPerkId != null) {
      final cur = Clock.thisWeek();
      final tp = plan(target);
      // 下一周如果已经有词条且还没结算，不覆盖
      if (tp.perkId == null) await setWeekPerk(target, nextPerkId, startDate: target == cur ? Clock.today() : target);
    }
    await reload();
  }

  // ---------------- 统计 ----------------

  /// 某周要统计的日子：不早于首次使用、不晚于今天。
  List<String> countedDays(String week, {String? from}) {
    final today = Clock.today();
    final first = settings.firstDay ?? week;
    return [
      for (final d in Clock.daysOfWeek(week))
        if (d.compareTo(today) <= 0 && d.compareTo(first) >= 0 && (from == null || d.compareTo(from) >= 0)) d
    ];
  }

  /// 周统计快照（结算页与记录页共用）。
  Future<Map<String, dynamic>> weekStats(String week) async {
    final days = Clock.daysOfWeek(week);
    final w = plan(week);
    final weekly = perkById(w.perkId);
    final perkList = <Perk>[?weekly, ...permanentsOn(week).where((p) => p.id != weekly?.id)];
    final perkOut = <Map<String, dynamic>>[];
    final threshold = settings.threshold;
    final views = <String, List<PerkDay>>{};
    for (final d in days) {
      views[d] = d.compareTo(Clock.today()) <= 0 ? await dayView(d, only: perkList) : const [];
    }
    for (final p in perkList) {
      final isWeekly = p.id == weekly?.id;
      final counted = countedDays(week, from: isWeekly ? w.startDate : null);
      final flags = <bool?>[];
      final items = <String, Map<String, dynamic>>{};
      for (var di = 0; di < 7; di++) {
        final d = days[di];
        final pd = views[d]!.where((x) => x.perk.id == p.id).firstOrNull;
        if (pd == null || !counted.contains(d)) {
          flags.add(null);
          continue;
        }
        flags.add(pd.total == 0 ? null : pd.reached(threshold));
        for (final idv in pd.items) {
          final m = items.putIfAbsent(idv.item.id, () => _itemStat(idv.item));
          (m['values'] as List)[di] = idv.value;
          if (idv.counted && idv.met != null) {
            m['counted'] = (m['counted'] as int) + 1;
            if (idv.met == true) m['met'] = (m['met'] as int) + 1;
          }
        }
      }
      perkOut.add({
        'id': p.id,
        'name': p.name,
        'icon': p.icon,
        'weekly': isWeekly,
        'flags': flags,
        'reached': flags.where((f) => f == true).length,
        'days': flags.where((f) => f != null).length,
        'items': items.values.toList(),
      });
    }
    final sessions = (await db.sessions(from: days.first)).where((s) => s.date.compareTo(days.last) <= 0).toList();
    final energy = await energySessions();
    final weekEnergy = sessions.where((s) => energy.any((e) => e.id == s.id)).toList();
    return {
      'week': week,
      'index': weekIndex(week),
      'perkId': weekly?.id,
      'perkName': weekly?.name,
      'threshold': threshold,
      'perks': perkOut,
      'focusMinutes': sessions.fold<double>(0, (a, s) => a + s.minutes),
      'sessions': sessions.length,
      'unsolved': sessions.where((s) => s.status == 'unsolved').length,
      'energyBest': weekEnergy.isEmpty ? 0 : weekEnergy.map((s) => s.minutes).reduce((a, b) => a > b ? a : b),
      'energyAvg': weekEnergy.isEmpty ? 0 : weekEnergy.map((s) => s.minutes).reduce((a, b) => a + b) / weekEnergy.length,
      'energyPb': energy.isEmpty ? 0 : energy.map((s) => s.minutes).reduce((a, b) => a > b ? a : b),
      'createdAt': nowMs(),
    };
  }

  Map<String, dynamic> _itemStat(Item it) => {
        'id': it.id,
        'title': it.title,
        'type': it.type.name,
        'unit': it.unit,
        'target': it.hasTarget ? it.targetText() : '',
        'op': it.op.name,
        'limit': it.target,
        'met': 0,
        'counted': 0,
        'values': List<double?>.filled(7, null),
      };

  /// 计入精力曲线的计时。
  Future<List<Session>> energySessions({String? from}) async {
    final ids = <String>{
      for (final p in perks)
        for (final i in p.items)
          if (i.type == ItemType.timer && i.energy) i.id
    };
    return db.sessions(from: from, itemIds: ids);
  }

  Future<List<Session>> unsolvedSessions() async {
    final all = await db.sessions();
    // 同一个问题后来解决了就不再列出
    final solved = {for (final s in all) if (s.status == 'solved') s.question.trim()};
    final seen = <String>{};
    return [
      for (final s in all.reversed)
        if ((s.status == 'unsolved' || s.status == 'partial') && s.question.trim().isNotEmpty && !solved.contains(s.question.trim()) && seen.add(s.question.trim())) s
    ];
  }

  /// 最近 N 天的摘要（发给 AI；只发统计，不发问题和答案原文）。
  Future<String> recentSummary({int days = 14}) async {
    final today = Clock.today();
    final from = Clock.addDays(today, -(days - 1));
    final buf = StringBuffer();
    final week = Clock.thisWeek();
    final weekly = perkById(plan(week).perkId);
    buf.writeln('今天：$today（第 ${weekIndex(week)} 周）。本周词条：${weekly?.name ?? '未选'}。');
    final perm = permanentsOn(today);
    buf.writeln('永久装备：${perm.isEmpty ? '无' : perm.map((p) => p.name).join('、')}。');
    buf.writeln('词条库：${libraryPerks.map((p) => p.name).join('、')}。');
    buf.writeln('最近 $days 天（只统计装备中的词条）：');
    final stats = <String, List<int>>{}; // item key -> [met, counted]
    for (var d = from; d.compareTo(today) <= 0; d = Clock.addDays(d, 1)) {
      if (d.compareTo(settings.firstDay ?? d) < 0) continue;
      for (final pd in await dayView(d)) {
        for (final i in pd.items) {
          if (!i.counted || i.met == null) continue;
          final k = '${pd.perk.name}·${i.item.title}（${i.item.targetText()}）';
          final s = stats.putIfAbsent(k, () => [0, 0]);
          s[1]++;
          if (i.met == true) s[0]++;
        }
      }
    }
    if (stats.isEmpty) buf.writeln('- 还没有打卡数据');
    for (final e in stats.entries) {
      buf.writeln('- ${e.key}：达标 ${e.value[0]}/${e.value[1]} 天');
    }
    final energy = await energySessions();
    if (energy.isNotEmpty) {
      final st = EnergyStats.of(energy, today: today, addDays: Clock.addDays);
      buf.writeln('精力计时：共 ${st.count} 次，个人最佳 ${st.pb.round()} 分钟，最近 7 天平均 ${st.avg7.round()} 分钟，趋势每 7 次 ${st.slopePerWeek >= 0 ? '+' : ''}${st.slopePerWeek.toStringAsFixed(1)} 分钟。');
    }
    return buf.toString();
  }
}
