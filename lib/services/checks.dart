import 'package:workmanager/workmanager.dart';

import '../core/db.dart';
import '../core/logic.dart';
import '../core/models.dart';
import '../core/time.dart';
import 'ai.dart';
import 'notify.dart';
import 'repo.dart';
import 'providers.dart';
import 'settings.dart';

const _periodic = 'weekly-perks-check';

/// 后台入口：每 15 分钟左右（由系统调度）刷新使用时长、发提醒、跑每日推荐。
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    try {
      final settings = await Settings.load();
      final repo = Repo(await Db.open(), settings);
      await repo.init();
      await runChecks(repo);
    } catch (_) {}
    return true;
  });
}

Future<void> registerBackground() async {
  try {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerPeriodicTask(_periodic, _periodic,
        frequency: const Duration(minutes: 15), existingWorkPolicy: ExistingPeriodicWorkPolicy.keep, constraints: Constraints(networkType: NetworkType.notRequired));
  } catch (_) {}
}

int _nid(String s) => 1000 + (s.hashCode & 0x7ffff);

/// 前台打开应用和后台任务都会调用。
Future<void> runChecks(Repo repo, {bool allowRecs = true}) async {
  final s = repo.settings;
  final today = Clock.today();
  await repo.refreshUsage(today);
  final y = Clock.addDays(today, -1);
  if (s.prefs.getString('usage_final_day') != y) {
    await repo.refreshUsage(y);
    await s.prefs.setString('usage_final_day', y);
  }
  final now = Clock.now();
  final hour = now.hour < Clock.dayStartHour ? now.hour + 24 : now.hour;

  // 1. App 使用
  if (s.usageNotify && repo.usagePermission) {
    final views = await repo.dayView(today);
    for (final pd in views) {
      for (final iv in pd.items) {
        final it = iv.item;
        if (it.type != ItemType.usage || !it.hasTarget || !usageConfigured(it)) continue;
        final v = iv.value ?? 0;
        final t = it.target ?? 0;
        if (it.op == TargetOp.lte) {
          if (t == 0) {
            if (v >= 1 && await repo.db.markNotified(today, it.id, 'over')) {
              await Notify.usage(_nid('${it.id}over'), '「${it.title}」破戒了', '今天已经用了 ${fmtMinutes(v)}（目标：不用）· ${pd.perk.name}');
            }
          } else if (v > t) {
            if (await repo.db.markNotified(today, it.id, 'over')) {
              await Notify.usage(_nid('${it.id}over'), '「${it.title}」超过上限', '今天 ${fmtMinutes(v)} / 上限 ${fmtMinutes(t)} · ${pd.perk.name}');
            }
          } else if (v >= t * 0.8) {
            if (await repo.db.markNotified(today, it.id, 'near')) {
              await Notify.usage(_nid('${it.id}near'), '「${it.title}」快到上限了', '今天 ${fmtMinutes(v)} / 上限 ${fmtMinutes(t)}');
            }
          }
        } else if (hour >= s.eveningHour && v < t) {
          if (await repo.db.markNotified(today, it.id, 'min')) {
            await Notify.usage(_nid('${it.id}min'), '「${it.title}」还没达到', '今天 ${fmtMinutes(v)} / 至少 ${fmtMinutes(t)}');
          }
        }
      }
    }
  }

  // 2. 晚间未完成提醒
  if (s.eveningRemind && hour >= s.eveningHour) {
    final views = await repo.dayView(today);
    final total = views.fold<int>(0, (a, d) => a + d.total);
    final ratio = overallRatio(views);
    if (total > 0 && ratio < s.threshold && await repo.db.markNotified(today, '_evening', 'evening')) {
      final left = views.fold<int>(0, (a, d) => a + d.total - d.met);
      await Notify.remind(9001, '今天还有 $left 项没完成', '完成度 ${(ratio * 100).round()}%，达标线 ${(s.threshold * 100).round()}%');
    }
  }

  // 3. 周日结算提醒
  final week = Clock.thisWeek();
  if (Clock.weekdayName(today) == '日' && hour >= s.settleNotifyHour && repo.pendingSettlements().contains(week)) {
    if (await repo.db.markNotified(week, '_settle', 'settle')) {
      await Notify.remind(9002, '第 ${repo.weekIndex(week)} 周结算', '看看这周的数据，决定要不要永久装备「${repo.perkById(repo.plan(week).perkId)?.name ?? ''}」', payload: 'settle');
    }
  }

  // 4. 每日 AI 推荐
  if (allowRecs) await maybeDailyRecs(repo);
}

/// 今天还没跑过且已过设定时间：跑一次每日推荐。
Future<bool> maybeDailyRecs(Repo repo, {bool force = false, void Function(String)? onStatus}) async {
  final s = repo.settings;
  final today = Clock.today();
  if (!force) {
    if (!s.recEnabled || s.lastRecDay == today) return false;
    final n = Clock.now();
    if (n.hour * 60 + n.minute < s.recHour * 60 + s.recMinute) return false;
    if (s.client(LlmUse.general) == null) return false;
  }
  // 先占位，避免前台和后台同时跑
  await s.setRecRun(today, '运行中…');
  try {
    final n = await Ai(repo).dailyRecs(onStatus: onStatus);
    await s.setRecRun(today, n == 0 ? '没有新的推荐' : '新增 $n 条推荐');
    if (n > 0 && !force) await Notify.remind(9003, 'AI 推荐了 $n 个新词条', '去词条库的「AI 推荐」看看', payload: 'recs');
    return true;
  } catch (e) {
    await s.setRecRun(today, '失败：$e');
    return false;
  }
}
