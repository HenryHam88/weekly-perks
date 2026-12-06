import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/logic.dart';
import '../core/models.dart';
import '../core/time.dart';
import '../core/values.dart';
import '../state.dart';
import 'charts.dart';
import 'inputs.dart';
import 'theme.dart';

class RecordsPage extends StatelessWidget {
  const RecordsPage({super.key});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 5,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('记录'),
            bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
              Tab(text: '概览'),
              Tab(text: '精力'),
              Tab(text: '分心'),
              Tab(text: '专注记录'),
              Tab(text: '历史'),
            ]),
          ),
          body: const TabBarView(children: [_Overview(), _Energy(), _Distraction(), _Sessions(), _History()]),
        ),
      );
}

/// 概览：一周每天的完成度 + 各词条达标天数。
class _Overview extends StatefulWidget {
  const _Overview();
  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  String week = Clock.thisWeek();
  List<double?> ratios = [];
  Map<String, dynamic>? stats;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final repo = context.read<AppState>().repo;
    final today = Clock.today();
    ratios = [];
    for (final d in Clock.daysOfWeek(week)) {
      if (d.compareTo(today) > 0 || d.compareTo(repo.settings.firstDay ?? d) < 0) {
        ratios.add(null);
        continue;
      }
      final v = await repo.dayView(d);
      ratios.add(v.fold<int>(0, (a, x) => a + x.total) == 0 ? null : overallRatio(v));
    }
    stats = await repo.weekStats(week);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final repo = st.repo;
    final first = repo.settings.firstWeek ?? week;
    final th = st.settings.threshold;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        IconButton(
            onPressed: week.compareTo(first) <= 0
                ? null
                : () {
                    week = Clock.addDays(week, -7);
                    _load();
                  },
            icon: const Icon(Icons.chevron_left)),
        Expanded(child: Center(child: Text('第 ${repo.weekIndex(week)} 周 · ${Clock.md(week)} - ${Clock.md(Clock.addDays(week, 6))}', style: const TextStyle(fontWeight: FontWeight.w600)))),
        IconButton(
            onPressed: week == Clock.thisWeek()
                ? null
                : () {
                    week = Clock.addDays(week, 7);
                    _load();
                  },
            icon: const Icon(Icons.chevron_right)),
      ]),
      Box(
        child: SizedBox(
          height: 150,
          child: BarChart(
            values: ratios,
            labels: Clock.weekdayNames,
            max: 1,
            line: th,
            colorOf: (v) => v + 1e-9 >= th ? C.sageDark : C.sage.withValues(alpha: 0.6),
            valueLabel: (v) => '${(v * 100).round()}%',
          ),
        ),
      ),
      const Padding(padding: EdgeInsets.only(top: 6), child: Text('每天的完成度（虚线是达标线）', style: TextStyle(fontSize: 12, color: C.sub))),
      if (stats != null) ...[
        if (repo.plan(week).settled) const Padding(padding: EdgeInsets.only(top: 10), child: Text('这一周已结算，结算时的快照见周结算记录；这里是实时数据（含之后的补记）。', style: TextStyle(fontSize: 12, color: C.sub))),
        for (final p in (stats!['perks'] as List)) _perkStat(p as Map<String, dynamic>),
        const SizedBox(height: 10),
        Box(
          child: Text(
              '计时 ${stats!['sessions']} 次 · 共 ${fmtMinutes(stats!['focusMinutes'] as num)}${(stats!['unsolved'] as int) > 0 ? ' · ${stats!['unsolved']} 个问题没答出' : ''}'),
        ),
      ],
    ]);
  }

  Widget _perkStat(Map<String, dynamic> p) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${p['icon']} ${p['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
              if (p['weekly'] == true) const Text('  本周', style: TextStyle(fontSize: 11, color: C.sageDark)),
              const Spacer(),
              Text('达标 ${p['reached']}/${p['days']} 天'),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Container(
                    height: 18,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: switch ((p['flags'] as List)[i]) { true => C.sageDark, false => C.rose.withValues(alpha: 0.5), _ => C.line },
                      borderRadius: BorderRadius.circular(4),
                    ),
                    alignment: Alignment.center,
                    child: Text(Clock.weekdayNames[i], style: const TextStyle(fontSize: 10, color: Colors.white)),
                  ),
                ),
            ]),
            const SizedBox(height: 6),
            for (final i in (p['items'] as List))
              if ((i['counted'] as int) > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(children: [
                    Expanded(child: Text('${i['title']}', style: const TextStyle(fontSize: 12))),
                    Text('${i['met']}/${i['counted']}', style: const TextStyle(fontSize: 12, color: C.sub)),
                  ]),
                ),
          ]),
        ),
      );
}

/// 精力：每次计时的时长曲线、PB、7 日平均、趋势。
class _Energy extends StatefulWidget {
  const _Energy();
  @override
  State<_Energy> createState() => _EnergyState();
}

class _EnergyState extends State<_Energy> {
  List<Session> sessions = [];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      sessions = await context.read<AppState>().repo.energySessions();
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return const Center(
          child: Padding(padding: EdgeInsets.all(30), child: Text('还没有精力计时。\n在计时项目里打开「计入精力曲线」，开始计时、累了点停，就会画在这里。', textAlign: TextAlign.center, style: TextStyle(color: C.sub))));
    }
    final s = EnergyStats.of(sessions, today: Clock.today(), addDays: Clock.addDays);
    final last = sessions.length > 40 ? sessions.sublist(sessions.length - 40) : sessions;
    // 每天最长的一次
    final daily = <String, double>{};
    for (final x in sessions) {
      daily[x.date] = (daily[x.date] ?? 0) < x.minutes ? x.minutes : daily[x.date]!;
    }
    final days = daily.keys.toList()..sort();
    final dpts = [for (final d in days.length > 30 ? days.sublist(days.length - 30) : days) (d, daily[d]!)];
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        _stat('个人最佳', fmtMinutes(s.pb)),
        _stat('最近 7 天平均', fmtMinutes(s.avg7)),
        _stat('趋势（每 7 次）', '${s.slopePerWeek >= 0 ? '+' : ''}${s.slopePerWeek.toStringAsFixed(0)} 分'),
      ]),
      const SectionTitle('每次计时（最近 40 次）'),
      Box(child: SizedBox(height: 170, child: LineChart(points: [for (final x in last) (x.date, x.minutes)], labelOf: (v) => '${v.round()}分'))),
      const SectionTitle('每天最长的一次'),
      Box(child: SizedBox(height: 150, child: LineChart(points: dpts, color: C.greyBlue, labelOf: (v) => '${v.round()}分'))),
      const SizedBox(height: 10),
      Text('共 ${s.count} 次。趋势是最近 14 次计时的线性回归斜率：正数说明精力持续时间在变长。', style: const TextStyle(fontSize: 12, color: C.sub)),
    ]);
  }

  Widget _stat(String k, String v) => Expanded(
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Box(
            child: Column(children: [
              Text(v, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: C.sageDark), textAlign: TextAlign.center),
              const SizedBox(height: 2),
              Text(k, style: const TextStyle(fontSize: 11, color: C.sub)),
            ]),
          ),
        ),
      );
}

/// 分心：App 使用项目最近 14 天的曲线。
class _Distraction extends StatefulWidget {
  const _Distraction();
  @override
  State<_Distraction> createState() => _DistractionState();
}

class _DistractionState extends State<_Distraction> {
  final series = <(Perk, Item, List<(String, double)>)>[];
  List<(String, double)> total = [];
  bool loaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final repo = context.read<AppState>().repo;
    final today = Clock.today();
    final days = [for (var i = 13; i >= 0; i--) Clock.addDays(today, -i)];
    final items = <(Perk, Item)>[
      for (final p in repo.libraryPerks)
        for (final i in p.liveItems)
          if (i.type == ItemType.usage && repo.packagesOf(i).isNotEmpty) (p, i)
    ];
    final tot = <String, double>{};
    for (final (p, i) in items) {
      final pts = <(String, double)>[];
      for (final d in days) {
        final u = await repo.db.usageOn(d);
        final v = repo.packagesOf(i).fold<double>(0, (a, pkg) => a + (u[pkg] ?? 0));
        pts.add((d, v));
        if (i.op == TargetOp.lte) tot[d] = (tot[d] ?? 0) + v;
      }
      series.add((p, i, pts));
    }
    total = [for (final d in days) (d, tot[d] ?? 0)];
    if (mounted) setState(() => loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.watch<AppState>().repo;
    if (!loaded) return const Center(child: CircularProgressIndicator());
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (!repo.usagePermission) const Text('还没有「使用情况访问权限」，到「我的 → 使用情况与 App 分组」开启。', style: TextStyle(color: C.roseDark)),
      if (series.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('还没有设置了 App 的「App 使用」项目。', style: TextStyle(color: C.sub))),
      if (series.any((s) => s.$2.op == TargetOp.lte)) ...[
        const SectionTitle('分心总时长（所有「上限」项目相加，近 14 天）'),
        Box(child: SizedBox(height: 160, child: LineChart(points: total, color: C.roseDark, labelOf: (v) => fmtMinutesShort(v)))),
      ],
      for (final (p, i, pts) in series) ...[
        SectionTitle('${p.name} · ${i.title}（${i.targetText()}）'),
        Box(child: SizedBox(height: 130, child: LineChart(points: pts, color: i.op == TargetOp.lte ? C.rose : C.sageDark, target: i.target, labelOf: (v) => fmtMinutesShort(v)))),
      ],
    ]);
  }
}

/// 专注记录：每次计时的问题、答案、状态。
class _Sessions extends StatefulWidget {
  const _Sessions();
  @override
  State<_Sessions> createState() => _SessionsState();
}

class _SessionsState extends State<_Sessions> {
  List<Session> all = [];
  bool onlyUnsolved = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    all = (await context.read<AppState>().repo.db.sessions()).reversed.toList();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final repo = context.read<AppState>().repo;
    final list = onlyUnsolved ? all.where((s) => s.status == 'unsolved' || s.status == 'partial').toList() : all;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        FilterChip(label: const Text('只看没答出 / 部分解决'), selected: onlyUnsolved, onSelected: (b) => setState(() => onlyUnsolved = b)),
      ]),
      if (list.isEmpty) const Padding(padding: EdgeInsets.all(30), child: Center(child: Text('没有记录', style: TextStyle(color: C.sub)))),
      for (final s in list)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Box(
            onTap: () => _edit(s),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${s.date} · ${fmtMinutes(s.minutes)}', style: const TextStyle(fontSize: 12, color: C.sub)),
                const Spacer(),
                if (s.domain.isNotEmpty) Text(s.domain, style: const TextStyle(fontSize: 12, color: C.greyBlue)),
                const SizedBox(width: 8),
                Text(sessionStatusNames[s.status] ?? '', style: TextStyle(fontSize: 12, color: s.status == 'solved' ? C.sageDark : (s.status == 'none' ? C.sub : C.roseDark))),
              ]),
              if (s.question.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.question, style: const TextStyle(fontWeight: FontWeight.w500))),
              if (s.answer.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(s.answer, style: const TextStyle(fontSize: 13, color: C.text))),
              Text(repo.perkById(s.perkId)?.name ?? '', style: const TextStyle(fontSize: 11, color: C.sub)),
            ]),
          ),
        ),
    ]);
  }

  Future<void> _edit(Session s) async {
    final repo = context.read<AppState>().repo;
    final ctl = TextEditingController(text: s.answer);
    var status = s.status;
    final r = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(s.question.isEmpty ? '计时记录' : s.question, maxLines: 3, overflow: TextOverflow.ellipsis),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: ctl, maxLines: 5, minLines: 3, decoration: const InputDecoration(hintText: '答案 / 收获')),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              for (final k in ['solved', 'partial', 'unsolved', 'none'])
                ChoiceChip(label: Text(sessionStatusNames[k]!), selected: status == k, onSelected: (_) => set(() => status = k)),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, 'delete'), child: const Text('删除', style: TextStyle(color: C.roseDark))),
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, 'save'), child: const Text('保存')),
          ],
        ),
      ),
    );
    if (r == 'save') await repo.db.updateSessionNotes(s.id, answer: ctl.text.trim(), status: status);
    if (r == 'delete' && mounted && await confirm(context, '删除这次计时？', '对应的计时时长记录也会删除。', danger: true, ok: '删除')) await repo.db.deleteSession(s.id);
    await _load();
  }
}

/// 历史：按日期列出，点开在首页编辑那天。
class _History extends StatefulWidget {
  const _History();
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  List<String> days = [];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      days = await context.read<AppState>().repo.db.daysWithEntries();
      if (mounted) setState(() {});
    });
  }

  void _open(String d) {
    final st = context.read<AppState>();
    st.selectDay(d);
    st.goTab(0);
  }

  @override
  Widget build(BuildContext context) {
    final st = context.read<AppState>();
    return ListView(padding: const EdgeInsets.all(16), children: [
      OutlinedButton.icon(
        icon: const Icon(Icons.event),
        label: const Text('打开某一天补记 / 修改'),
        onPressed: () async {
          final d = await showDatePicker(
              context: context, initialDate: DateTime.now(), firstDate: parseYmd(st.settings.firstDay ?? Clock.today()).subtract(const Duration(days: 365)), lastDate: parseYmd(Clock.today()));
          if (d != null) _open(ymd(d));
        },
      ),
      const SizedBox(height: 6),
      const Text('打开后在首页编辑那一天（未来的日子不能记）。', style: TextStyle(fontSize: 12, color: C.sub)),
      for (final d in days) ListTile(title: Text(dayLabel(d)), subtitle: Text(d), trailing: const Icon(Icons.chevron_right), onTap: () => _open(d)),
    ]);
  }
}
