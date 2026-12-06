import 'package:material_ui/material_ui.dart';
import 'package:perk_native/perk_native.dart';
import 'package:provider/provider.dart';

import '../core/logic.dart';
import '../core/models.dart';
import '../core/values.dart';
import '../state.dart';
import 'import_page.dart';
import 'inputs.dart';
import 'perk_detail_page.dart';
import 'perk_editor_page.dart';
import 'theme.dart';
import 'timer_page.dart';

/// 首页的词条卡片：标题 + 今日进度，展开后是项目列表。
class PerkDayCard extends StatelessWidget {
  final PerkDay pd;
  final bool weekly;
  final bool expanded;
  final VoidCallback? onToggle;
  const PerkDayCard({super.key, required this.pd, this.weekly = false, this.expanded = true, this.onToggle});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final reached = pd.reached(st.settings.threshold);
    return Box(
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 10),
      color: weekly ? const Color(0xFFF7FAF5) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: onToggle,
          child: Row(children: [
            Text(pd.perk.icon, style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(pd.perk.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: C.text)),
                if (expanded && pd.perk.goal.isNotEmpty)
                  Text(pd.perk.goal, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.sub)),
              ]),
            ),
            Text(pd.total == 0 ? '只记录' : '${st.isToday ? '今日' : ''} ${pd.met}/${pd.total}',
                style: TextStyle(color: reached ? C.sageDark : C.sub, fontWeight: reached ? FontWeight.w600 : FontWeight.normal)),
            if (reached) const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.verified, size: 16, color: C.sageDark)),
            if (onToggle != null) Icon(expanded ? Icons.expand_less : Icons.expand_more, color: C.sub),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, color: C.sub, size: 20),
              onSelected: (v) => _menu(context, v),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'image', child: Text('截图识别（只匹配这个词条）')),
                PopupMenuItem(value: 'edit', child: Text('编辑词条')),
                PopupMenuItem(value: 'detail', child: Text('查看记录')),
              ],
            ),
          ]),
        ),
        if (expanded) ...[
          const SizedBox(height: 4),
          for (final iv in pd.items) ItemRow(perk: pd.perk, iv: iv),
          if (pd.items.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('这个词条还没有项目，点右上角编辑添加', style: TextStyle(color: C.sub))),
        ],
      ]),
    );
  }

  void _menu(BuildContext context, String v) async {
    final st = context.read<AppState>();
    switch (v) {
      case 'image':
        await openImport(context, perkIds: [pd.perk.id]);
      case 'edit':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PerkEditorPage(perk: pd.perk)));
      case 'detail':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PerkDetailPage(perkId: pd.perk.id)));
    }
    await st.refresh();
  }
}

class ItemRow extends StatelessWidget {
  final Perk perk;
  final ItemDay iv;
  const ItemRow({super.key, required this.perk, required this.iv});

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final it = iv.item;
    final met = iv.met;
    Widget trailing;
    String valueText = showValue(it, iv.value);
    Color valueColor = C.text;
    if (it.type == ItemType.check) {
      trailing = Checkbox(value: (iv.value ?? 0) >= 1, onChanged: (b) => st.addValue(perk, it, b == true ? 1 : 0), activeColor: C.sageDark);
      valueText = '';
    } else if (it.type == ItemType.usage) {
      if (!usageConfigured(it)) {
        valueText = '还没选 App';
        valueColor = C.sub;
      } else if (iv.value == null) {
        valueText = '未授权';
        valueColor = C.sub;
      } else if (met == false && it.op == TargetOp.lte) {
        valueColor = C.roseDark;
      }
      trailing = Icon(met == true ? Icons.check_circle : (met == false ? Icons.error_outline : Icons.remove_circle_outline),
          color: met == true ? C.sageDark : (met == false ? C.roseDark : C.line));
    } else {
      trailing = Row(mainAxisSize: MainAxisSize.min, children: [
        if (it.type == ItemType.timer && st.isToday)
          IconButton(
            tooltip: '开始计时',
            icon: const Icon(Icons.play_circle_outline, color: C.sageDark),
            onPressed: () => openTimer(context, perk, it),
          ),
        Icon(met == true ? Icons.check_circle : Icons.circle_outlined, color: met == true ? C.sageDark : (met == null ? Colors.transparent : C.line)),
      ]);
    }
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _tap(context),
      onLongPress: () => showItemDay(context, perk, it),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Icon(typeIcon(it.type), size: 18, color: C.greyBlue),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(it.title, style: const TextStyle(color: C.text)),
              Text(it.targetText() + (iv.counted || !it.hasTarget ? '' : ' · 当天还没有这个项目'), style: const TextStyle(fontSize: 11, color: C.sub)),
            ]),
          ),
          if (valueText.isNotEmpty) Text(valueText, style: TextStyle(color: valueColor, fontWeight: FontWeight.w500)),
          if (iv.count > 1 && it.effectiveAgg == Agg.sum) Text(' ×${iv.count}', style: const TextStyle(fontSize: 11, color: C.sub)),
          trailing,
        ]),
      ),
    );
  }

  Future<void> _tap(BuildContext context) async {
    final st = context.read<AppState>();
    final it = iv.item;
    if (it.type == ItemType.check) {
      await st.addValue(perk, it, (iv.value ?? 0) >= 1 ? 0 : 1);
      return;
    }
    if (it.type == ItemType.usage) {
      if (!usageConfigured(it)) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PerkEditorPage(perk: perk)));
        await st.refresh();
      } else if (!st.repo.usagePermission) {
        await PerkNative.openUsageSettings();
      } else {
        await showItemDay(context, perk, it);
      }
      return;
    }
    final r = await askValue(context, it, current: iv.value, allowTimer: st.isToday);
    if (r == null || !context.mounted) return;
    if (r.startTimer) {
      await openTimer(context, perk, it);
      return;
    }
    if (r.value != null) await st.addValue(perk, it, r.value!, note: r.note);
  }
}

Future<void> openTimer(BuildContext context, Perk perk, Item item) async {
  final st = context.read<AppState>();
  final running = st.settings.runningTimer;
  if (running != null && running['itemId'] != item.id) {
    toast(context, '已经有一个计时在进行，先结束它');
  }
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TimerPage(perkId: perk.id, itemId: item.id)));
  await st.refresh();
}

/// 某项目当天的全部记录（可删除、看原图）。
Future<void> showItemDay(BuildContext context, Perk perk, Item item) async {
  final st = context.read<AppState>();
  final day = st.day;
  final entries = (await st.repo.db.entriesOn(day)).where((e) => e.itemId == item.id).toList();
  final usage = item.type == ItemType.usage ? await st.repo.db.usageOn(day) : const <String, double>{};
  final apps = item.type == ItemType.usage ? await PerkNative.listApps(icons: false) : const <InstalledApp>[];
  final images = <String, String>{};
  for (final e in entries) {
    if (e.imageId != null) {
      final im = await st.repo.db.image(e.imageId!);
      if (im != null) images[e.id] = im.path;
    }
  }
  if (!context.mounted) return;
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${perk.name} · ${item.title}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          Text('${dayLabel(day)} · ${item.targetText()}', style: const TextStyle(color: C.sub)),
          const SizedBox(height: 10),
          if (item.type == ItemType.usage) ...[
            for (final pkg in st.repo.packagesOf(item))
              ListTile(
                dense: true,
                title: Text(apps.where((a) => a.package == pkg).firstOrNull?.label ?? pkg),
                trailing: Text(fmtMinutesShort(usage[pkg] ?? 0)),
              ),
            const Text('使用时长由系统统计，每 15 分钟左右刷新一次；打开应用时立即刷新。', style: TextStyle(fontSize: 12, color: C.sub)),
          ] else if (entries.isEmpty)
            const Text('这天还没有记录', style: TextStyle(color: C.sub))
          else
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final e in entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: images[e.id] != null ? ImgThumb(images[e.id]!, size: 44) : Icon(typeIcon(item.type), color: C.greyBlue),
                    title: Text(showValue(item, e.value)),
                    subtitle: Text([
                      sourceNames[e.source] ?? e.source,
                      TimeOfDay.fromDateTime(DateTime.fromMillisecondsSinceEpoch(e.createdAt)).format(c),
                      if (e.note.isNotEmpty) e.note,
                    ].join(' · ')),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (e.sessionId != null && !await confirm(c, '删除计时记录？', '这次计时（含问题和答案）会一起删除。', danger: true)) return;
                        await st.repo.db.deleteEntry(e.id);
                        if (c.mounted) Navigator.pop(c);
                        await st.refresh();
                      },
                    ),
                  ),
              ]),
            ),
        ]),
      ),
    ),
  );
}
