import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state.dart';
import 'inputs.dart';
import 'item_editor.dart';
import 'theme.dart';

const _icons = ['⭐', '🌿', '🎯', '⚡', '📖', '🧠', '🧮', '💡', '♟️', '📈', '🏓', '⚔️', '🧭', '🍃', '🔤', '💪', '🎨', '🌙', '🔥', '🏃', '🧘', '✍️', '🎧', '💧'];

/// 新建 / 编辑词条。返回保存后的 Perk。
class PerkEditorPage extends StatefulWidget {
  final Perk? perk;
  final Perk? draft; // 预填（AI 推荐、AI 帮我填）
  const PerkEditorPage({super.key, this.perk, this.draft});
  @override
  State<PerkEditorPage> createState() => _PerkEditorPageState();
}

class _PerkEditorPageState extends State<PerkEditorPage> {
  late Perk perk;
  late final name = TextEditingController();
  late final goal = TextEditingController();
  final locked = <String>{}; // 有记录的项目
  bool aiBusy = false;

  bool get isNew => widget.perk == null;

  @override
  void initState() {
    super.initState();
    final src = widget.perk ?? widget.draft;
    perk = src == null ? Perk(name: '') : (Perk.fromMap(src.toMap())..items = [for (final i in src.items) i.copy()]);
    if (widget.perk == null && widget.draft != null) perk.id = widget.draft!.id;
    perk.items = perk.liveItems;
    name.text = perk.name;
    goal.text = perk.goal;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final db = context.read<AppState>().repo.db;
      for (final i in perk.items) {
        if ((await db.entriesOfItem(i.id)).isNotEmpty) locked.add(i.id);
      }
      if (mounted) setState(() {});
    });
  }

  Future<void> _editItem([Item? item]) async {
    final base = item ?? Item(perkId: perk.id, type: ItemType.check, title: '', op: TargetOp.gte, sort: perk.items.length);
    final r = await Navigator.of(context).push<Item>(MaterialPageRoute(builder: (_) => ItemEditorPage(item: base, lockType: locked.contains(base.id))));
    if (r == null) return;
    setState(() {
      final i = perk.items.indexWhere((x) => x.id == r.id);
      if (i >= 0) {
        perk.items[i] = r;
      } else {
        perk.items.add(r);
      }
    });
  }

  Future<void> _aiFill() async {
    final st = context.read<AppState>();
    if (name.text.trim().isEmpty) {
      toast(context, '先写词条名称');
      return;
    }
    final idea = await askText(context, 'AI 帮我填「${name.text.trim()}」', hint: '你的想法（可选），比如：每天早上做，重点是…', maxLines: 3);
    if (idea == null) return;
    if (perk.items.isNotEmpty && mounted && !await confirm(context, '替换现有项目？', '没有记录的项目会被 AI 生成的替换，有记录的会保留。')) return;
    setState(() => aiBusy = true);
    try {
      final r = await st.ai.fillPerk(name.text.trim(), idea);
      final p = r.perk;
      if (p == null) throw Exception(r.dropped.join('；'));
      setState(() {
        if (goal.text.trim().isEmpty) goal.text = p.goal;
        if (perk.icon == '⭐') perk.icon = p.icon;
        perk.items = [
          ...perk.items.where((i) => locked.contains(i.id)),
          for (final i in p.items) i..perkId = perk.id,
        ];
      });
      if (r.dropped.isNotEmpty && mounted) toast(context, '有些内容调整过：${r.dropped.join('；')}');
    } catch (e) {
      if (mounted) toast(context, 'AI 生成失败：$e');
    } finally {
      if (mounted) setState(() => aiBusy = false);
    }
  }

  Future<void> _save() async {
    final st = context.read<AppState>();
    final n = name.text.trim();
    if (n.isEmpty) {
      toast(context, '写一个词条名称');
      return;
    }
    if (st.repo.libraryPerks.any((p) => p.name == n && p.id != perk.id)) {
      toast(context, '已经有叫「$n」的词条了');
      return;
    }
    if (perk.items.isEmpty) {
      toast(context, '至少添加一个项目');
      return;
    }
    perk.name = n;
    perk.goal = goal.text.trim();
    for (var i = 0; i < perk.items.length; i++) {
      perk.items[i].sort = i;
    }
    // 编辑时保留已软删除的项目（历史记录要用）
    if (!isNew) {
      final old = st.repo.perkById(perk.id);
      if (old != null) perk.items = [...perk.items, ...old.items.where((i) => i.deletedAt != null)];
    }
    if (perk.source == 'template' && !isNew) perk.source = 'user';
    await st.repo.db.savePerk(perk);
    await st.refresh();
    if (mounted) Navigator.pop(context, perk);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? '新建词条' : '编辑词条'), actions: [TextButton(onPressed: _save, child: const Text('保存'))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [
          InkWell(
            onTap: () async {
              final v = await showModalBottomSheet<String>(
                context: context,
                builder: (c) => Padding(
                  padding: const EdgeInsets.all(16),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final i in _icons) InkWell(onTap: () => Navigator.pop(c, i), child: Padding(padding: const EdgeInsets.all(6), child: Text(i, style: const TextStyle(fontSize: 28)))),
                  ]),
                ),
              );
              if (v != null) setState(() => perk.icon = v);
            },
            child: Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
              child: Text(perk.icon, style: const TextStyle(fontSize: 30)),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: name, decoration: const InputDecoration(labelText: '名称，比如 专注'))),
        ]),
        const SizedBox(height: 12),
        TextField(controller: goal, maxLines: 2, decoration: const InputDecoration(labelText: '一句话目标')),
        if (perk.aiReason.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('AI 推荐依据：${perk.aiReason}', style: const TextStyle(fontSize: 12, color: C.sub)),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: aiBusy ? null : _aiFill,
            icon: aiBusy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
            label: const Text('AI 帮我填项目'),
          ),
        ),
        SectionTitle('项目（${perk.items.length}）· 长按拖动排序'),
        ReorderableListView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          onReorderItem: (a, b) => setState(() => perk.items.insert(b, perk.items.removeAt(a))),
          children: [
            for (var i = 0; i < perk.items.length; i++)
              Padding(
                key: ValueKey(perk.items[i].id),
                padding: const EdgeInsets.only(bottom: 8),
                child: ReorderableDelayedDragStartListener(
                  index: i,
                  child: Box(
                    padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
                    onTap: () => _editItem(perk.items[i]),
                    child: Row(children: [
                      Icon(typeIcon(perk.items[i].type), color: C.greyBlue, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(perk.items[i].title),
                          Text('${itemTypeNames[perk.items[i].type]} · ${perk.items[i].targetText()}', style: const TextStyle(fontSize: 12, color: C.sub)),
                        ]),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline, color: C.sub),
                        onPressed: () async {
                          final it = perk.items[i];
                          if (locked.contains(it.id) &&
                              !await confirm(context, '删除「${it.title}」？', '这个项目已经有记录。删除后今天起不再显示，历史记录和曲线会保留。', danger: true, ok: '删除')) {
                            return;
                          }
                          setState(() => perk.items.remove(it));
                        },
                      ),
                    ]),
                  ),
                ),
              ),
          ],
        ),
        OutlinedButton.icon(onPressed: () => _editItem(), icon: const Icon(Icons.add), label: const Text('添加项目')),
        const SizedBox(height: 16),
        const Text('改了达标条件会影响还没结算的周（重新计算），已结算的周按结算时的快照显示。', style: TextStyle(fontSize: 12, color: C.sub)),
      ]),
    );
  }
}
