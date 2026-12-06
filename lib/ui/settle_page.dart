import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../services/settings.dart';
import '../state.dart';
import 'picker.dart';
import 'theme.dart';

/// 周结算：看数据 → 决定本周词条「永久装备」或「本周结束」→ 选下周词条 → 可选 AI 点评。
class SettlePage extends StatefulWidget {
  final String week;
  const SettlePage({super.key, required this.week});
  @override
  State<SettlePage> createState() => _SettlePageState();
}

class _SettlePageState extends State<SettlePage> {
  Map<String, dynamic>? snap;
  String? decision;
  Perk? next;
  String comment = '';
  bool aiBusy = false;
  bool saving = false;
  bool editedAfter = false;

  AppState get st => context.read<AppState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final w = st.repo.plan(widget.week);
    if (w.settled && w.snapshot.isNotEmpty) {
      snap = (jsonDecode(w.snapshot) as Map).cast<String, dynamic>();
      decision = w.decision;
      comment = w.aiComment;
      next = st.repo.perkById(w.nextPerkId);
      final last = await st.repo.db.lastEntryUpdate(widget.week, Clock.addDays(widget.week, 6));
      editedAfter = last > (w.settledAt ?? 0);
    } else {
      snap = await st.repo.weekStats(widget.week);
    }
    if (mounted) setState(() {});
  }

  Future<void> _ai() async {
    setState(() => aiBusy = true);
    try {
      comment = await st.ai.weekComment(snap!);
    } catch (e) {
      if (mounted) toast(context, 'AI 点评失败：$e');
    }
    if (mounted) setState(() => aiBusy = false);
  }

  Future<void> _finish({bool skip = false}) async {
    if (!skip && decision == null) {
      toast(context, '先决定本周词条：永久装备，还是本周结束');
      return;
    }
    if (skip && !await confirm(context, '直接结束这一周？', '等同于「本周结束」，不写点评，下周词条以后再选。', ok: '直接结束')) return;
    setState(() => saving = true);
    await st.repo.settle(widget.week, decision: skip ? 'skip' : decision!, nextPerkId: skip ? null : next?.id, aiComment: comment, snapshot: snap!);
    await st.refresh();
    if (!mounted) return;
    final perk = st.repo.perkById(st.repo.plan(widget.week).perkId);
    toast(context, decision == 'permanent' && !skip ? '「${perk?.name}」已永久装备' : '第 ${snap!['index']} 周结算完成');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = snap;
    final repo = context.watch<AppState>().repo;
    final w = repo.plan(widget.week);
    final perk = repo.perkById(w.perkId);
    final target = repo.targetWeekAfter(widget.week);
    final preset = repo.perkById(repo.plan(target).perkId);
    return Scaffold(
      appBar: AppBar(
        title: Text('第 ${repo.weekIndex(widget.week)} 周结算'),
        actions: [if (!w.settled) TextButton(onPressed: saving || s == null ? null : () => _finish(skip: true), child: const Text('直接结束'))],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('${Clock.md(widget.week)} - ${Clock.md(Clock.addDays(widget.week, 6))}', style: const TextStyle(color: C.sub)),
                if (w.settled)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      '已结算（${w.decision == 'permanent' ? '永久装备' : '本周结束'}）。下面是结算时的快照${editedAfter ? '，之后有补记，实时数据见「记录」' : ''}。',
                      style: const TextStyle(fontSize: 12, color: C.sub),
                    ),
                  ),
                for (final p in (s['perks'] as List)) _perkBlock(p as Map<String, dynamic>),
                const SizedBox(height: 10),
                Box(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('计时 ${s['sessions']} 次 · 共 ${fmtMinutes(s['focusMinutes'] as num)}'),
                      if ((s['unsolved'] as int) > 0) Text('${s['unsolved']} 个问题没答出来', style: const TextStyle(color: C.roseDark)),
                      if ((s['energyBest'] as num) > 0)
                        Text('精力：本周最佳 ${fmtMinutes(s['energyBest'] as num)}，平均 ${fmtMinutes(s['energyAvg'] as num)}，历史最佳 ${fmtMinutes(s['energyPb'] as num)}'),
                    ],
                  ),
                ),
                if (!w.settled && perk != null) ...[
                  SectionTitle('要把「${perk.name}」永久装备吗？'),
                  Row(
                    children: [
                      Expanded(child: _choice('permanent', '永久装备', '以后每周都带着它', Icons.shield)),
                      const SizedBox(width: 10),
                      Expanded(child: _choice('end', '本周结束', '回到词条库，以后可以再练', Icons.inventory_2_outlined)),
                    ],
                  ),
                  SectionTitle(target == Clock.thisWeek() ? '这周的词条（已经到了新的一周，从今天算起）' : '下周词条'),
                  if (preset != null)
                    Text('已选好「${preset.name}」，想换可以在词条库里换。', style: const TextStyle(color: C.sub))
                  else
                    Box(
                      onTap: () async {
                        final p = await pickPerk(context, title: '选下周词条', forWeek: target);
                        if (p != null && p.id == perk.id && decision == 'permanent') {
                          if (context.mounted) toast(context, '它已经要永久装备了，选别的吧');
                          return;
                        }
                        if (p != null) setState(() => next = p);
                      },
                      child: Row(
                        children: [
                          Text(next?.icon ?? '➕', style: const TextStyle(fontSize: 22)),
                          const SizedBox(width: 10),
                          Expanded(child: Text(next == null ? '选择 / 新建（也可以先不选）' : next!.name)),
                          if (next != null) IconButton(onPressed: () => setState(() => next = null), icon: const Icon(Icons.close, size: 18)),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                    ),
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text('想看 AI 推荐：先去「词条库 → AI 推荐」把喜欢的加入词条库，再回来选。', style: TextStyle(fontSize: 12, color: C.sub)),
                  ),
                ],
                const SectionTitle('AI 点评（可选）'),
                if (comment.isNotEmpty) Box(child: Text(comment, style: const TextStyle(height: 1.5))),
                if (!w.settled)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: aiBusy || st.settings.client(LlmUse.general) == null ? null : _ai,
                      icon: aiBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
                      label: Text(st.settings.client(LlmUse.general) == null ? '没有配置 AI 模型' : (comment.isEmpty ? '让 AI 点评这一周' : '重新点评')),
                    ),
                  ),
                const SizedBox(height: 20),
                if (!w.settled)
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: saving ? null : () => _finish(),
                    child: const Text('完成结算'),
                  ),
              ],
            ),
    );
  }

  Widget _choice(String v, String title, String sub, IconData icon) => Material(
    color: decision == v ? C.sage.withValues(alpha: 0.25) : Colors.white,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => setState(() {
        decision = v;
        if (v == 'permanent' && next?.id == st.repo.plan(widget.week).perkId) next = null;
      }),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: decision == v ? C.sageDark : C.line, width: 1.5),
        ),
        child: Column(
          children: [
            Icon(icon, color: decision == v ? C.sageDark : C.sub),
            const SizedBox(height: 4),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(
              sub,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: C.sub),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _perkBlock(Map<String, dynamic> p) {
    final flags = p['flags'] as List;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Box(
        color: p['weekly'] == true ? const Color(0xFFF7FAF5) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text('${p['icon']} ${p['name']}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                Text(p['weekly'] == true ? '  本周词条' : '  永久', style: const TextStyle(fontSize: 11, color: C.sub)),
                const Spacer(),
                Text(
                  '${p['reached']}/${p['days']} 天达标',
                  style: const TextStyle(fontWeight: FontWeight.w600, color: C.sageDark),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Container(
                      height: 26,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: switch (flags[i]) {
                          true => C.sageDark,
                          false => C.rose.withValues(alpha: 0.45),
                          _ => C.line,
                        },
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(Clock.weekdayNames[i], style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            for (final i in (p['items'] as List))
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    Expanded(child: Text('${i['title']}', style: const TextStyle(fontSize: 13))),
                    Text(
                      (i['counted'] as int) > 0 ? '${i['met']}/${i['counted']} 天 · ${i['target']}' : '只记录',
                      style: const TextStyle(fontSize: 12, color: C.sub),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
