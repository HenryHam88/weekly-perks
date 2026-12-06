import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../core/spec.dart';
import '../core/time.dart';
import '../services/checks.dart';
import '../services/providers.dart';
import '../state.dart';
import 'llm_settings_page.dart';
import 'perk_detail_page.dart';
import 'perk_editor_page.dart';
import 'picker.dart';
import 'theme.dart';

class LibraryPage extends StatefulWidget {
  final int initialTab;
  const LibraryPage({super.key, this.initialTab = 0});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('词条库'),
          bottom: const TabBar(
            tabs: [
              Tab(text: '我的词条'),
              Tab(text: 'AI 推荐'),
            ],
          ),
        ),
        floatingActionButton: Builder(
          builder: (c) => FloatingActionButton.extended(
            onPressed: () async {
              final st = context.read<AppState>();
              await Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const PerkEditorPage()));
              await st.refresh();
            },
            icon: const Icon(Icons.add),
            label: const Text('新建词条'),
          ),
        ),
        body: const TabBarView(children: [_Mine(), RecsTab()]),
      ),
    );
  }
}

class _Mine extends StatelessWidget {
  const _Mine();
  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final repo = st.repo;
    final week = Clock.thisWeek();
    final weekly = repo.perkById(repo.plan(week).perkId);
    final perms = repo.libraryPerks
        .where((p) => p.permanentNowOrSoon(week) && p.id != weekly?.id)
        .toList();
    final rest = repo.libraryPerks
        .where((p) => p.id != weekly?.id && !perms.contains(p))
        .toList();
    final archived = repo.perks.where((p) => p.archived).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
      children: [
        const SectionTitle('本周'),
        if (weekly != null)
          PerkTile(weekly, badge: '本周')
        else
          const Text('  还没选本周词条', style: TextStyle(color: C.sub)),
        if (perms.isNotEmpty) ...[
          const SectionTitle('永久装备中'),
          for (final p in perms)
            PerkTile(p, badge: p.permanentIn(week) ? '永久' : '下周起永久'),
        ],
        SectionTitle('库中（${rest.length}）'),
        for (final p in rest)
          PerkTile(
            p,
            badge: p.source == 'template'
                ? '模板'
                : (p.source == 'ai' ? 'AI' : null),
          ),
        if (archived.isNotEmpty)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: Text(
              '已归档（${archived.length}）',
              style: const TextStyle(color: C.sub, fontSize: 13),
            ),
            children: [
              for (final p in archived)
                ListTile(
                  leading: Text(p.icon, style: const TextStyle(fontSize: 22)),
                  title: Text(p.name),
                  trailing: TextButton(
                    onPressed: () async {
                      p.archived = false;
                      await repo.db.savePerk(p);
                      await st.refresh();
                    },
                    child: const Text('恢复'),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class PerkTile extends StatelessWidget {
  final Perk p;
  final String? badge;
  const PerkTile(this.p, {super.key, this.badge});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Box(
      onTap: () async {
        final st = context.read<AppState>();
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => PerkDetailPage(perkId: p.id)));
        await st.refresh();
      },
      child: Row(
        children: [
          Text(p.icon, style: const TextStyle(fontSize: 26)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      p.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    if (badge != null) Tag(badge!),
                  ],
                ),
                if (p.goal.isNotEmpty)
                  Text(
                    p.goal,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: C.sub),
                  ),
                const SizedBox(height: 2),
                Text(
                  p.liveItems.map((i) => i.title).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: C.greyBlue),
                ),
              ],
            ),
          ),
          const Icon(Icons.chevron_right, color: C.sub),
        ],
      ),
    ),
  );
}

/// 「AI 推荐」标签页。
class RecsTab extends StatefulWidget {
  const RecsTab({super.key});
  @override
  State<RecsTab> createState() => _RecsTabState();
}

class _RecsTabState extends State<RecsTab> {
  List<Rec> recs = [];
  bool running = false;
  String status = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _load();
      // 后台没跑（被系统杀了）：打开时补跑
      if (!mounted) return;
      final st = context.read<AppState>();
      final s = st.settings;
      final n = DateTime.now();
      if (s.recEnabled &&
          s.lastRecDay != Clock.today() &&
          n.hour * 60 + n.minute >= s.recHour * 60 + s.recMinute &&
          s.client(LlmUse.general) != null) {
        await _run(force: false);
      }
    });
  }

  Future<void> _load() async {
    final st = context.read<AppState>();
    recs = await st.repo.db.recs(days: 14);
    if (mounted) setState(() {});
  }

  Future<void> _run({bool force = true}) async {
    final st = context.read<AppState>();
    setState(() {
      running = true;
      status = '准备中…';
    });
    await maybeDailyRecs(
      st.repo,
      force: force,
      onStatus: (s) {
        if (mounted) setState(() => status = s);
      },
    );
    await _load();
    if (mounted) setState(() => running = false);
  }

  Future<void> _add(Rec r) async {
    final st = context.read<AppState>();
    final res = perkFromSpec(
      r.spec,
      existingNames: {for (final p in st.repo.libraryPerks) p.name},
    );
    if (res.perk == null) {
      toast(context, res.dropped.join('；'));
      return;
    }
    final saved = await Navigator.of(context).push<Perk>(
      MaterialPageRoute(builder: (_) => PerkEditorPage(draft: res.perk)),
    );
    if (saved == null) return;
    r.status = 'added';
    await st.repo.db.saveRec(r);
    await _load();
    if (mounted) toast(context, '已加入词条库：${saved.name}。周结算或词条库里可以选它当本周词条');
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final s = st.settings;
    final ok = s.client(LlmUse.general) != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
      children: [
        if (!ok)
          Box(
            color: const Color(0xFFFBF3E4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('还没配置 AI 模型。配置后每天会根据你的词条和打卡数据推荐新词条。'),
                TextButton(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const LlmSettingsPage(),
                      ),
                    );
                    await st.refresh();
                  },
                  child: const Text('去配置'),
                ),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                running
                    ? status
                    : '${s.recEnabled ? '每天 ${s.recHour.toString().padLeft(2, '0')}:${s.recMinute.toString().padLeft(2, '0')} 后自动推荐' : '每日推荐已关闭'}'
                          '${s.lastRecDay.isEmpty ? '' : '\n上次：${s.lastRecDay} ${s.lastRecStatus}'}',
                style: const TextStyle(fontSize: 12, color: C.sub),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: running || !ok ? null : () => _run(),
              icon: running
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: const Text('立即刷新'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        const Text(
          '推荐不会自动生效：预览后点「加入词条库」才会进你的库。',
          style: TextStyle(fontSize: 12, color: C.sub),
        ),
        const SizedBox(height: 10),
        if (recs.isEmpty && !running)
          const Padding(
            padding: EdgeInsets.all(30),
            child: Center(
              child: Text('还没有推荐', style: TextStyle(color: C.sub)),
            ),
          ),
        for (final r in recs) _card(r),
      ],
    );
  }

  Widget _card(Rec r) {
    final items = (r.spec['items'] as List?) ?? const [];
    final sources = [
      for (final x in (r.spec['sources'] as List?) ?? const [])
        if (x is Map && '${x['url']}'.startsWith('http')) x,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Box(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '${r.spec['icon'] ?? '⭐'}',
                  style: const TextStyle(fontSize: 24),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    r.name,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Tag(r.web ? '已联网' : '未联网'),
                if (r.status == 'added') const Tag('已加入'),
              ],
            ),
            if ('${r.spec['goal'] ?? ''}'.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('${r.spec['goal']}'),
              ),
            if (r.reason.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '依据：${r.reason}',
                  style: const TextStyle(fontSize: 12, color: C.sageDark),
                ),
              ),
            const SizedBox(height: 6),
            for (final i in items.take(6))
              if (i is Map)
                Text(
                  '· ${i['title'] ?? ''}',
                  style: const TextStyle(fontSize: 12, color: C.sub),
                ),
            if (sources.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                children: [
                  for (final x in sources.take(4))
                    ActionChip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.link, size: 14),
                      label: Text(
                        '${x['title'] ?? Uri.tryParse('${x['url']}')?.host}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                      onPressed: () => launchUrl(
                        Uri.parse('${x['url']}'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                ],
              ),
            ],
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () async {
                    r.status = 'dismissed';
                    await context.read<AppState>().repo.db.saveRec(r);
                    await _load();
                  },
                  child: const Text('忽略'),
                ),
                if (r.status != 'added')
                  FilledButton(
                    onPressed: () => _add(r),
                    child: const Text('预览并加入词条库'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
