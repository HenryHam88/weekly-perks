import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../core/values.dart';
import '../state.dart';
import 'charts.dart';
import 'inputs.dart';
import 'perk_editor_page.dart';
import 'theme.dart';

class PerkDetailPage extends StatefulWidget {
  final String perkId;
  const PerkDetailPage({super.key, required this.perkId});
  @override
  State<PerkDetailPage> createState() => _PerkDetailPageState();
}

class _PerkDetailPageState extends State<PerkDetailPage> {
  Map<String, List<Entry>> byItem = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    final p = st.repo.perkById(widget.perkId);
    if (p == null) return;
    byItem = {for (final i in p.items) i.id: await st.repo.db.entriesOfItem(i.id)};
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final repo = st.repo;
    final p = repo.perkById(widget.perkId);
    if (p == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('词条不存在')));
    final week = Clock.thisWeek();
    final isWeekly = repo.plan(week).perkId == p.id;
    final perm = p.permanentNowOrSoon(week);
    final history = repo.weekPlans.values.where((w) => w.perkId == p.id).toList()..sort((a, b) => a.week.compareTo(b.week));
    return Scaffold(
      appBar: AppBar(title: Text('${p.icon} ${p.name}'), actions: [
        IconButton(
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PerkEditorPage(perk: p)));
            await st.refresh();
            await _load();
          },
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (p.goal.isNotEmpty) Text(p.goal, style: const TextStyle(fontSize: 15)),
        if (p.aiReason.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('AI 推荐依据：${p.aiReason}', style: const TextStyle(fontSize: 12, color: C.sub))),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (!isWeekly && !perm)
            FilledButton.icon(
              icon: const Icon(Icons.bolt),
              label: Text(repo.plan(week).perkId == null ? '设为本周词条' : '换成本周词条'),
              onPressed: () => _setWeekly(p),
            ),
          if (perm)
            OutlinedButton.icon(
              icon: const Icon(Icons.shield_outlined),
              label: const Text('卸下永久装备'),
              onPressed: () async {
                if (!await confirm(context, '卸下「${p.name}」？', '从本周起不再计入每天的完成度，历史记录不变。以后可以再装备。', ok: '卸下')) return;
                await repo.unequip(p);
                await st.refresh();
              },
            ),
          if (!perm && !isWeekly)
            OutlinedButton.icon(
              icon: const Icon(Icons.shield),
              label: const Text('永久装备（下周起）'),
              onPressed: () async {
                if (!await confirm(context, '永久装备「${p.name}」？', '下周一起每周都会带着它。通常在周结算时决定，这里用于重新装备卸下过的词条。')) return;
                await repo.makePermanent(p, fromWeek: Clock.nextWeek(week));
                await st.refresh();
              },
            ),
          if (!perm && !isWeekly)
            TextButton.icon(
              icon: const Icon(Icons.delete_outline, color: C.roseDark),
              label: const Text('删除', style: TextStyle(color: C.roseDark)),
              onPressed: () async {
                final n = await repo.db.entryCountOfPerk(p.id);
                if (!context.mounted) return;
                if (!await confirm(context, '删除「${p.name}」？', n > 0 ? '它有 $n 条记录，会改为归档（不再显示，记录保留，可以恢复）。' : '它还没有记录，会直接删除。', danger: true, ok: n > 0 ? '归档' : '删除')) return;
                await repo.db.deletePerk(p.id);
                await st.refresh();
                if (context.mounted) Navigator.pop(context);
              },
            ),
        ]),
        if (isWeekly) const Padding(padding: EdgeInsets.only(top: 8), child: Text('这是本周词条，周日结算时决定是否永久装备。', style: TextStyle(color: C.sub, fontSize: 12))),
        const SectionTitle('项目'),
        for (final i in p.liveItems)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Box(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(typeIcon(i.type), color: C.greyBlue, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(i.title, style: const TextStyle(fontWeight: FontWeight.w500))),
                  Text(i.targetText(), style: const TextStyle(fontSize: 12, color: C.sub)),
                ]),
                if (_series(i).length >= 2) ...[
                  const SizedBox(height: 8),
                  SizedBox(height: 90, child: LineChart(points: _series(i), color: C.sageDark, target: i.type == ItemType.time ? null : i.target, labelOf: (v) => showValue(i, v))),
                ] else if ((byItem[i.id] ?? []).isNotEmpty)
                  Text('最近：${showValue(i, byItem[i.id]!.last.value)}（${byItem[i.id]!.last.date}）', style: const TextStyle(fontSize: 12, color: C.sub)),
              ]),
            ),
          ),
        const SectionTitle('历史'),
        if (p.permanentSince != null)
          Text('永久装备：${p.permanentSince} 起${p.permanentUntil == null ? '' : '，${p.permanentUntil} 卸下'}', style: const TextStyle(color: C.sub)),
        for (final w in history)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('第 ${repo.weekIndex(w.week)} 周（${Clock.md(w.week)} 起）'),
            trailing: Text(w.settled ? (w.decision == 'permanent' ? '→ 永久装备' : '本周结束') : '进行中 / 未结算', style: const TextStyle(color: C.sub)),
          ),
        if (history.isEmpty && p.permanentSince == null) const Text('还没装备过', style: TextStyle(color: C.sub)),
      ]),
    );
  }

  /// 每天一个点（按项目的汇总方式）。
  List<(String, double)> _series(Item i) {
    if (i.type == ItemType.check) return const [];
    final es = byItem[i.id] ?? const [];
    final byDay = <String, List<double>>{};
    for (final e in es) {
      byDay.putIfAbsent(e.date, () => []).add(e.value);
    }
    final days = byDay.keys.toList()..sort();
    return [
      for (final d in days.length > 30 ? days.sublist(days.length - 30) : days)
        (d, switch (i.effectiveAgg) {
          Agg.sum => byDay[d]!.reduce((a, b) => a + b),
          Agg.last => byDay[d]!.last,
          Agg.max => byDay[d]!.reduce((a, b) => a > b ? a : b),
          Agg.min => byDay[d]!.reduce((a, b) => a < b ? a : b),
        })
    ];
  }

  Future<void> _setWeekly(Perk p) async {
    final st = context.read<AppState>();
    final repo = st.repo;
    final week = Clock.thisWeek();
    final cur = repo.perkById(repo.plan(week).perkId);
    if (cur != null && !await confirm(context, '换成「${p.name}」？', '「${cur.name}」回到词条库（不算结算），它这周的记录保留。新词条从今天开始算。', ok: '换')) return;
    final today = Clock.today();
    await repo.setWeekPerk(week, p.id, startDate: today == week ? week : today);
    await st.refresh();
    if (mounted) toast(context, '本周词条：${p.name}');
  }
}
