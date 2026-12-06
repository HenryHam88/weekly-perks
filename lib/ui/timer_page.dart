import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../services/notify.dart';
import '../state.dart';
import 'theme.dart';

/// 专注 / 精力计时：开始前写问题 → 计时 → 精力下降自己点停 → 写答案。
class TimerPage extends StatefulWidget {
  final String perkId;
  final String itemId;
  const TimerPage({super.key, required this.perkId, required this.itemId});
  @override
  State<TimerPage> createState() => _TimerPageState();
}

enum _Stage { before, running, after }

class _TimerPageState extends State<TimerPage> {
  late String perkId = widget.perkId;
  late String itemId = widget.itemId;
  _Stage stage = _Stage.before;
  final question = TextEditingController();
  final answer = TextEditingController();
  String domain = '';
  String status = 'solved';
  int startMs = 0;
  int endMs = 0;
  Timer? ticker;
  double pb = 0;
  List<Session> unsolved = [];
  bool loaded = false;

  AppState get st => context.read<AppState>();
  Perk? get perk => st.repo.perkById(perkId);
  Item? get item => perk?.items.where((i) => i.id == itemId).firstOrNull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final running = st.settings.runningTimer;
    if (running != null) {
      perkId = '${running['perkId']}';
      itemId = '${running['itemId']}';
      startMs = running['startMs'] as int;
      question.text = '${running['question'] ?? ''}';
      domain = '${running['domain'] ?? ''}';
      stage = _Stage.running;
      _tick();
    }
    final sessions = await st.repo.db.sessions(itemIds: {itemId});
    pb = sessions.isEmpty ? 0 : sessions.map((s) => s.minutes).reduce((a, b) => a > b ? a : b);
    unsolved = await st.repo.unsolvedSessions();
    if (domain.isEmpty && st.settings.domains.isNotEmpty) domain = st.settings.domains.first;
    setState(() => loaded = true);
    // 忘了停：超过 3 小时问一下实际几点停的
    if (stage == _Stage.running && DateTime.now().millisecondsSinceEpoch - startMs > 3 * 3600 * 1000 && mounted) {
      final ok = await confirm(context, '计时已经超过 3 小时', '是不是忘了点停？可以改成实际停下的时刻。', ok: '改结束时刻');
      if (ok && mounted) await _stop(askEnd: true);
    }
  }

  void _tick() {
    ticker?.cancel();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    question.dispose();
    answer.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final it = item;
    if (it == null) return;
    if (it.needQuestion && question.text.trim().isEmpty) {
      toast(context, '先写下这次要回答的问题——带着答案专注，不盲目专注');
      return;
    }
    startMs = DateTime.now().millisecondsSinceEpoch;
    await st.settings.setRunningTimer({'perkId': perkId, 'itemId': itemId, 'startMs': startMs, 'question': question.text.trim(), 'domain': domain});
    await Notify.timerOngoing(question.text.trim(), startMs);
    setState(() => stage = _Stage.running);
    _tick();
  }

  Future<void> _stop({bool askEnd = false}) async {
    var end = DateTime.now().millisecondsSinceEpoch;
    if (askEnd) {
      final s = DateTime.fromMillisecondsSinceEpoch(startMs);
      final t = await showTimePicker(
        context: context,
        helpText: '实际停下的时刻',
        initialTime: TimeOfDay.fromDateTime(s.add(const Duration(hours: 1))),
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
      );
      if (t != null) {
        var e = DateTime(s.year, s.month, s.day, t.hour, t.minute);
        if (e.isBefore(s)) e = e.add(const Duration(days: 1));
        if (e.millisecondsSinceEpoch < end) end = e.millisecondsSinceEpoch;
      }
    }
    ticker?.cancel();
    endMs = end;
    status = question.text.trim().isEmpty ? 'none' : 'solved';
    setState(() => stage = _Stage.after);
  }

  Future<void> _discard() async {
    if (!await confirm(context, '放弃这次计时？', '不会保存任何记录。', ok: '放弃', danger: true)) return;
    await st.settings.setRunningTimer(null);
    await Notify.cancelTimer();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _save() async {
    final minutes = (endMs - startMs) / 60000;
    if (minutes < 1 && !await confirm(context, '不到 1 分钟', '这次计时不到 1 分钟，还要保存吗？', ok: '保存')) return;
    final s = Session(
      itemId: itemId,
      perkId: perkId,
      date: Clock.dayOf(DateTime.fromMillisecondsSinceEpoch(startMs)),
      startMs: startMs,
      endMs: endMs,
      question: question.text.trim(),
      domain: domain,
      answer: answer.text.trim(),
      status: status,
    );
    await st.repo.db.saveSession(s, minutes: minutes);
    await st.settings.setRunningTimer(null);
    await Notify.cancelTimer();
    if (!mounted) return;
    toast(context, minutes > pb && pb > 0 ? '新纪录！${fmtMinutes(minutes)}' : '已保存 ${fmtMinutes(minutes)}');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final it = item;
    final p = perk;
    if (!loaded) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (it == null || p == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('这个计时项目已经不存在了')));
    return PopScope(
      canPop: stage != _Stage.after,
      child: Scaffold(
        appBar: AppBar(title: Text('${p.name} · ${it.title}')),
        body: ListView(padding: const EdgeInsets.all(20), children: switch (stage) {
          _Stage.before => _before(it),
          _Stage.running => _running(it),
          _Stage.after => _after(it),
        }),
      ),
    );
  }

  List<Widget> _before(Item it) => [
        Text(it.needQuestion ? '这次要回答的问题是？' : '这次的目标（可选）', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        TextField(controller: question, maxLines: 3, minLines: 2, decoration: const InputDecoration(hintText: '比如：搞懂 Python 装饰器怎么传参')),
        const SizedBox(height: 12),
        const Text('领域', style: TextStyle(color: C.sub)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final d in st.settings.domains) ChoiceChip(label: Text(d), selected: domain == d, onSelected: (_) => setState(() => domain = d)),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('添加'),
            onPressed: () async {
              final ctl = TextEditingController();
              final v = await showDialog<String>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('新领域'),
                  content: TextField(controller: ctl, autofocus: true),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('添加'))],
                ),
              );
              if (v != null && v.isNotEmpty && !st.settings.domains.contains(v)) {
                st.settings.domains = [...st.settings.domains, v];
                setState(() => domain = v);
              }
            },
          ),
        ]),
        if (unsolved.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text('还没答出的问题（点一下接着攻）', style: TextStyle(color: C.sub)),
          const SizedBox(height: 6),
          for (final s in unsolved.take(6))
            Card(
              child: ListTile(
                dense: true,
                title: Text(s.question, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('${s.domain} · ${s.date} · ${sessionStatusNames[s.status]}'),
                onTap: () => setState(() {
                  question.text = s.question;
                  if (s.domain.isNotEmpty) domain = s.domain;
                }),
              ),
            ),
        ],
        const SizedBox(height: 24),
        if (pb > 0) Center(child: Text('个人最佳 ${fmtMinutes(pb)}', style: const TextStyle(color: C.sub))),
        const SizedBox(height: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _start,
          icon: const Icon(Icons.play_arrow),
          label: const Text('开始', style: TextStyle(fontSize: 17)),
        ),
      ];

  List<Widget> _running(Item it) {
    final sec = ((DateTime.now().millisecondsSinceEpoch - startMs) / 1000).floor();
    final over = pb > 0 && sec / 60 > pb;
    return [
      const SizedBox(height: 30),
      Center(child: Text(fmtHms(sec), style: TextStyle(fontSize: 56, fontWeight: FontWeight.w300, color: over ? C.sageDark : C.text, fontFeatures: const [FontFeature.tabularFigures()]))),
      const SizedBox(height: 8),
      Center(child: Text(pb > 0 ? (over ? '已超过个人最佳 ${fmtMinutes(pb)}！' : '个人最佳 ${fmtMinutes(pb)}') : '第一次计时', style: const TextStyle(color: C.sub))),
      const SizedBox(height: 30),
      if (question.text.trim().isNotEmpty)
        Box(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('问题 · $domain', style: const TextStyle(color: C.sub, fontSize: 12)),
          const SizedBox(height: 4),
          Text(question.text.trim(), style: const TextStyle(fontSize: 16)),
        ])),
      const SizedBox(height: 40),
      FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: C.roseDark),
        onPressed: _stop,
        icon: const Icon(Icons.stop),
        label: const Text('精力下降，停', style: TextStyle(fontSize: 17)),
      ),
      const SizedBox(height: 10),
      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        TextButton(onPressed: () => _stop(askEnd: true), child: const Text('忘了停？改结束时刻')),
        TextButton(onPressed: _discard, child: const Text('放弃这次')),
      ]),
      const SizedBox(height: 8),
      const Text('可以切出去或锁屏，计时不会丢；通知栏会显示「专注中」。', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: C.sub)),
    ];
  }

  List<Widget> _after(Item it) {
    final minutes = (endMs - startMs) / 60000;
    final hasQ = question.text.trim().isNotEmpty;
    return [
      Center(child: Text('本次 ${fmtMinutes(minutes)}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600))),
      const SizedBox(height: 4),
      Center(
          child: Text(pb == 0 ? '第一条记录' : (minutes > pb ? '新纪录！之前最佳 ${fmtMinutes(pb)}' : '个人最佳 ${fmtMinutes(pb)}'),
              style: TextStyle(color: minutes > pb ? C.sageDark : C.sub))),
      const SizedBox(height: 20),
      if (hasQ) ...[
        Text('问题：${question.text.trim()}', style: const TextStyle(color: C.sub)),
        const SizedBox(height: 10),
        const Text('答案 / 收获', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextField(controller: answer, maxLines: 5, minLines: 3, decoration: const InputDecoration(hintText: '用自己的话写下答案；答不出来也写下卡在哪里')),
        const SizedBox(height: 12),
        Wrap(spacing: 8, children: [
          for (final s in ['solved', 'partial', 'unsolved'])
            ChoiceChip(label: Text(sessionStatusNames[s]!), selected: status == s, onSelected: (_) => setState(() => status = s)),
        ]),
        const SizedBox(height: 4),
        const Text('没答出来的问题会出现在下次开始计时的列表里。', style: TextStyle(fontSize: 12, color: C.sub)),
      ] else ...[
        const Text('收获（可选）', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        TextField(controller: answer, maxLines: 3, decoration: const InputDecoration(hintText: '写点什么')),
      ],
      const SizedBox(height: 24),
      FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)), onPressed: _save, child: const Text('保存')),
      TextButton(onPressed: _discard, child: const Text('不保存')),
    ];
  }
}
