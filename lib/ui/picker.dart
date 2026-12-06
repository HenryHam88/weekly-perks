import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../state.dart';
import 'perk_editor_page.dart';
import 'theme.dart';

/// 从词条库选一个词条（已永久装备的不能选）。可以新建。
Future<Perk?> pickPerk(BuildContext context, {String title = '选择词条', String? forWeek}) async {
  final st = context.read<AppState>();
  final week = forWeek ?? Clock.thisWeek();
  final list = st.repo.libraryPerks.where((p) => !p.permanentNowOrSoon(week)).toList();
  final current = st.repo.plan(week).perkId;
  final r = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    builder: (c) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      builder: (c, scroll) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 12, 4),
          child: Row(children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
            TextButton.icon(onPressed: () => Navigator.pop(c, 'new'), icon: const Icon(Icons.add), label: const Text('新建词条')),
          ]),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Text('已经永久装备的词条每周都会带着，这里不再列出。', style: TextStyle(fontSize: 12, color: C.sub)),
        ),
        Expanded(
          child: ListView(controller: scroll, padding: const EdgeInsets.all(12), children: [
            for (final p in list)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Box(
                  onTap: () => Navigator.pop(c, p),
                  child: Row(children: [
                    Text(p.icon, style: const TextStyle(fontSize: 24)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          if (p.source == 'template') const _Tag('模板'),
                          if (p.source == 'ai') const _Tag('AI'),
                          if (p.id == current) const _Tag('本周'),
                        ]),
                        if (p.goal.isNotEmpty) Text(p.goal, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: C.sub)),
                        Text('${p.liveItems.length} 个项目', style: const TextStyle(fontSize: 11, color: C.greyBlue)),
                      ]),
                    ),
                  ]),
                ),
              ),
          ]),
        ),
      ]),
    ),
  );
  if (r is Perk) return r;
  if (r == 'new' && context.mounted) {
    final p = await Navigator.of(context).push<Perk>(MaterialPageRoute(builder: (_) => const PerkEditorPage()));
    await st.refresh();
    return p;
  }
  return null;
}

class _Tag extends StatelessWidget {
  final String text;
  const _Tag(this.text);
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(color: C.oat.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: const TextStyle(fontSize: 10, color: C.text)),
      );
}

class Tag extends _Tag {
  const Tag(super.text);
}
