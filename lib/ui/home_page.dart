import 'package:material_ui/material_ui.dart';
import 'package:perk_native/perk_native.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../services/settings.dart';
import '../state.dart';
import 'import_page.dart';
import 'inputs.dart';
import 'ai_settings_page.dart';
import 'perk_card.dart';
import 'picker.dart';
import 'settle_page.dart';
import 'theme.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final expanded = <String>{};

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final repo = st.repo;
    final week = Clock.weekOf(st.day);
    final thisWeek = Clock.thisWeek();
    final weekly = repo.weeklyPerkOn(st.day);
    final weeklyPlanned = repo.perkById(repo.plan(week).perkId);
    final days = Clock.daysOfWeek(week);
    final pending = repo.pendingSettlements();
    final views = st.views;
    final weeklyView = views.where((v) => v.perk.id == weekly?.id).firstOrNull;
    final perms = views.where((v) => v.perk.id != weekly?.id).toList();
    final total = views.fold<int>(0, (a, d) => a + d.total);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '第 ${repo.weekIndex(week)} 周 · ${weeklyPlanned == null ? '还没选词条' : '本周词条：${weeklyPlanned.name}'}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            Text(
              '${Clock.md(days.first)} - ${Clock.md(days.last)} · ${st.isToday ? '今天' : '正在编辑'}周${Clock.weekdayName(st.day)}',
              style: const TextStyle(fontSize: 12, color: C.sub),
            ),
          ],
        ),
        actions: [
          IconButton.filledTonal(onPressed: () => _plus(context), icon: const Icon(Icons.add)),
          const SizedBox(width: 12),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => st.refresh(usage: true),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            _dateStrip(st, days),
            if (st.settings.migrationNotice != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: MigrationNoticeCard(
                  notice: st.settings.migrationNotice!,
                  onDismiss: () async {
                    await st.settings.clearMigrationNotice();
                    st.touch();
                  },
                ),
              ),
            if (!st.settings.onboardingDone) _onboarding(context, st),
            for (final w in pending)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Box(
                  color: const Color(0xFFFBF3E4),
                  onTap: () => _settle(context, w),
                  child: Row(
                    children: [
                      const Icon(Icons.flag_outlined, color: C.roseDark),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(w == thisWeek ? '本周可以结算了' : '第 ${repo.weekIndex(w)} 周还没结算', style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      const Text('去结算', style: TextStyle(color: C.sageDark)),
                      const Icon(Icons.chevron_right, color: C.sageDark),
                    ],
                  ),
                ),
              ),
            const SectionTitle('⚡ 本周词条'),
            if (weeklyView != null)
              PerkDayCard(pd: weeklyView, weekly: true)
            else
              Box(
                onTap: week == thisWeek ? () => _pickWeekly(context) : null,
                child: Row(
                  children: [
                    const Icon(Icons.add_circle_outline, color: C.sageDark),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        weeklyPlanned != null
                            ? '「${weeklyPlanned.name}」从 ${Clock.md(repo.plan(week).startDate ?? week)} 开始'
                            : (week == thisWeek ? '选一个本周词条（词条库、新建或 AI 推荐）' : '这一周没有本周词条'),
                        style: const TextStyle(color: C.text),
                      ),
                    ),
                  ],
                ),
              ),
            if (perms.isNotEmpty) ...[
              SectionTitle(
                '🛡 永久装备',
                trailing: TextButton(
                  onPressed: () => setState(() => expanded.length == perms.length ? expanded.clear() : expanded.addAll(perms.map((p) => p.perk.id))),
                  child: Text(expanded.length == perms.length ? '全部收起' : '全部展开'),
                ),
              ),
              for (final pd in perms)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: PerkDayCard(
                    pd: pd,
                    expanded: expanded.contains(pd.perk.id),
                    onToggle: () => setState(() => expanded.contains(pd.perk.id) ? expanded.remove(pd.perk.id) : expanded.add(pd.perk.id)),
                  ),
                ),
            ],
            const SizedBox(height: 14),
            Box(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('${st.isToday ? '今日' : dayLabel(st.day)}完成度', style: const TextStyle(fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text(
                        total == 0 ? '—' : '${(st.ratio * 100).round()}%',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: C.sageDark),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Bar(st.ratio, color: st.ratio >= st.settings.threshold ? C.sageDark : C.sage),
                  const SizedBox(height: 6),
                  Text('达标线 ${(st.settings.threshold * 100).round()}%（「我的 → 提醒与时间」可改）· 长按项目可看当天明细', style: const TextStyle(fontSize: 11, color: C.sub)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dateStrip(AppState st, List<String> days) {
    final today = Clock.today();
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          for (final d in days)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Material(
                  color: d == st.day ? C.sageDark : (d == today ? C.sage.withValues(alpha: 0.25) : Colors.white),
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: d.compareTo(today) > 0 ? null : () => st.selectDay(d),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          Text(
                            Clock.weekdayName(d),
                            style: TextStyle(fontSize: 12, color: d == st.day ? Colors.white : (d.compareTo(today) > 0 ? C.line : C.sub)),
                          ),
                          Text(
                            '${parseYmd(d).day}',
                            style: TextStyle(fontWeight: FontWeight.w600, color: d == st.day ? Colors.white : (d.compareTo(today) > 0 ? C.line : C.text)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (Clock.weekOf(st.day) != Clock.thisWeek())
            IconButton(
              onPressed: () => st.selectDay(today),
              icon: const Icon(Icons.today, color: C.sageDark),
              tooltip: '回到今天',
            ),
        ],
      ),
    );
  }

  Widget _onboarding(BuildContext context, AppState st) {
    final repo = st.repo;
    final hasPerk = repo.plan(Clock.thisWeek()).perkId != null;
    final aiOk = st.settings.client(LlmUse.general) != null;
    final usageOk = repo.usagePermission;
    Widget step(int n, String text, bool done, VoidCallback onTap) => ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 12,
        backgroundColor: done ? C.sageDark : C.line,
        child: done ? const Icon(Icons.check, size: 14, color: Colors.white) : Text('$n', style: const TextStyle(fontSize: 12)),
      ),
      title: Text(text, style: TextStyle(decoration: done ? TextDecoration.lineThrough : null)),
      trailing: done ? null : const Icon(Icons.chevron_right),
      onTap: done ? null : onTap,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('开始用「每周一词条」', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
                TextButton(
                  onPressed: () {
                    st.settings.onboardingDone = true;
                    st.touch();
                  },
                  child: const Text('不再显示'),
                ),
              ],
            ),
            step(1, '选本周词条（库里有 16 个模板，可以改）', hasPerk, () => _pickWeekly(context)),
            step(2, '配置 AI（可跳过：推荐、截图识别要用）', aiOk, () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiSettingsPage()));
              await st.refresh();
            }),
            step(3, '授权「使用情况访问」（可跳过：统计 App 时长要用）', usageOk, () async {
              await PerkNative.openUsageSettings();
            }),
          ],
        ),
      ),
    );
  }

  Future<void> _pickWeekly(BuildContext context) async {
    final st = context.read<AppState>();
    final p = await pickPerk(context, title: '选本周词条');
    if (p == null) return;
    final week = Clock.thisWeek();
    final today = Clock.today();
    // 周一选：从周一算；周中选：从今天算（之前的日子不算这个词条）
    await st.repo.setWeekPerk(week, p.id, startDate: today == week ? week : today);
    await st.refresh();
    if (context.mounted) toast(context, '本周词条：${p.name}');
  }

  Future<void> _settle(BuildContext context, String week) async {
    final st = context.read<AppState>();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => SettlePage(week: week)));
    await st.refresh();
  }

  Future<void> _plus(BuildContext context) async {
    final st = context.read<AppState>();
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('截图识别 · 从相册选（可多选）'), onTap: () => Navigator.pop(c, 'gallery')),
            ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('截图识别 · 拍照'), onTap: () => Navigator.pop(c, 'camera')),
            ListTile(leading: const Icon(Icons.timer_outlined), title: const Text('开始计时'), enabled: st.isToday, onTap: () => Navigator.pop(c, 'timer')),
            ListTile(leading: const Icon(Icons.edit_note), title: const Text('手动记一笔'), onTap: () => Navigator.pop(c, 'manual')),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('也可以在别的 App（手环、睡眠、训练软件、屏幕使用时间）里点「分享」→ 选「每周一词条」', style: TextStyle(fontSize: 12, color: C.sub)),
            ),
          ],
        ),
      ),
    );
    if (v == null || !context.mounted) return;
    switch (v) {
      case 'gallery':
        await openImport(context, source: 'gallery');
      case 'camera':
        await openImport(context, source: 'camera');
      case 'timer':
        final pair = await _pickItem(context, (i) => i.type == ItemType.timer, '用哪个计时项目？');
        if (pair != null && context.mounted) await openTimer(context, pair.$1, pair.$2);
      case 'manual':
        final pair = await _pickItem(context, (i) => i.type != ItemType.usage, '记哪一项？');
        if (pair == null || !context.mounted) return;
        if (pair.$2.type == ItemType.check) {
          await st.addValue(pair.$1, pair.$2, 1);
        } else {
          final r = await askValue(context, pair.$2, allowTimer: st.isToday);
          if (r?.startTimer == true && context.mounted) {
            await openTimer(context, pair.$1, pair.$2);
          } else if (r?.value != null) {
            await st.addValue(pair.$1, pair.$2, r!.value!, note: r.note);
          }
        }
    }
    await st.refresh();
  }

  Future<(Perk, Item)?> _pickItem(BuildContext context, bool Function(Item) test, String title) async {
    final st = context.read<AppState>();
    final options = <(Perk, Item)>[
      for (final pd in st.views)
        for (final iv in pd.items)
          if (test(iv.item)) (pd.perk, iv.item),
    ];
    if (options.isEmpty) {
      toast(context, '装备中的词条里没有这类项目');
      return null;
    }
    if (options.length == 1) return options.first;
    return showModalBottomSheet<(Perk, Item)>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final o in options)
              ListTile(
                leading: Text(o.$1.icon, style: const TextStyle(fontSize: 20)),
                title: Text(o.$2.title),
                subtitle: Text(o.$1.name),
                onTap: () => Navigator.pop(c, o),
              ),
          ],
        ),
      ),
    );
  }
}
