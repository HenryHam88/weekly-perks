import 'package:material_ui/material_ui.dart';
import 'package:perk_native/perk_native.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../core/values.dart';
import '../state.dart';
import 'app_picker.dart';
import 'theme.dart';
import 'usage_settings_page.dart';

/// 新建 / 编辑一个项目。返回编辑后的 Item（null = 取消）。
class ItemEditorPage extends StatefulWidget {
  final Item item;
  final bool lockType; // 已有记录的项目不能改类型
  const ItemEditorPage({super.key, required this.item, this.lockType = false});
  @override
  State<ItemEditorPage> createState() => _ItemEditorPageState();
}

class _ItemEditorPageState extends State<ItemEditorPage> {
  late final Item it = widget.item.copy();
  late final title = TextEditingController(text: it.title);
  late final unit = TextEditingController(text: it.unit);
  late final target = TextEditingController(text: _targetText());
  String appsLabel = '';

  String _targetText() {
    final t = it.target;
    if (t == null) return '';
    return it.type == ItemType.time ? showValue(it, t) : fmtNum(t);
  }

  @override
  void initState() {
    super.initState();
    _labels();
  }

  Future<void> _labels() async {
    final l = await appLabels(it.packages);
    if (mounted) setState(() => appsLabel = l);
  }

  void _setType(ItemType t) {
    setState(() {
      it.type = t;
      it.agg = Item.defaultAgg(t);
      if (t == ItemType.check) {
        it.op = TargetOp.gte;
        it.target = null;
      } else if (t == ItemType.usage) {
        it.op = it.op == TargetOp.none ? TargetOp.lte : it.op;
      } else if (t == ItemType.time) {
        it.op = TargetOp.lte;
      }
      target.text = '';
      it.target = null;
    });
  }

  void _save() {
    if (title.text.trim().isEmpty) {
      toast(context, '写一个项目名称');
      return;
    }
    it.title = title.text.trim();
    it.unit = it.type == ItemType.number ? unit.text.trim() : '';
    if (it.type == ItemType.check) {
      it.target = null;
    } else if (it.op != TargetOp.none) {
      final s = target.text.trim();
      final double? v = switch (it.type) {
        ItemType.time => parseClock(s)?.toDouble(),
        ItemType.timer || ItemType.usage => parseMinutes(s),
        _ => firstNumber(s),
      };
      if (v == null) {
        toast(context, '达标数值看不懂，或者把条件改成「只记录」');
        return;
      }
      if (it.type == ItemType.rating && (v < 1 || v > 5)) {
        toast(context, '评分在 1–5 之间');
        return;
      }
      it.target = v;
    } else {
      it.target = null;
    }
    if (it.type == ItemType.usage && it.packages.isEmpty && it.groupId == null) {
      toast(context, '提示：还没选 App 或分组，这一项暂时不计入完成度');
    }
    Navigator.pop(context, it);
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final groups = st.repo.groups;
    return Scaffold(
      appBar: AppBar(title: Text(widget.item.title.isEmpty ? '添加项目' : '编辑项目'), actions: [TextButton(onPressed: _save, child: const Text('完成'))]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('类型', style: TextStyle(color: C.sub)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final t in ItemType.values)
            ChoiceChip(label: Text(itemTypeNames[t]!), selected: it.type == t, onSelected: widget.lockType ? null : (_) => _setType(t)),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(widget.lockType ? '这个项目已经有记录，不能改类型（可以删掉重建）' : itemTypeHints[it.type]!, style: const TextStyle(fontSize: 12, color: C.sub)),
        ),
        const SizedBox(height: 16),
        TextField(controller: title, decoration: const InputDecoration(labelText: '名称')),
        if (it.type == ItemType.number) ...[
          const SizedBox(height: 12),
          TextField(controller: unit, decoration: const InputDecoration(labelText: '单位（可空），比如 页、个、秒、kg、%')),
          const SizedBox(height: 12),
          const Text('同一天记多次时', style: TextStyle(color: C.sub)),
          Wrap(spacing: 6, children: [
            for (final a in Agg.values) ChoiceChip(label: Text(aggNames[a]!), selected: it.agg == a, onSelected: (_) => setState(() => it.agg = a)),
          ]),
          const Text('俯卧撑、页数用求和；体重用取最新；舒尔特用时用取最小', style: TextStyle(fontSize: 12, color: C.sub)),
        ],
        const SizedBox(height: 16),
        const Text('达标条件', style: TextStyle(color: C.sub)),
        const SizedBox(height: 6),
        if (it.type == ItemType.check)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('计入每日完成度'),
            subtitle: const Text('关掉就只记录'),
            value: it.op != TargetOp.none,
            onChanged: (b) => setState(() => it.op = b ? TargetOp.gte : TargetOp.none),
          )
        else ...[
          Wrap(spacing: 6, children: [
            for (final o in it.type == ItemType.usage ? [TargetOp.lte, TargetOp.gte] : TargetOp.values)
              ChoiceChip(
                label: Text(_opName(o)),
                selected: it.op == o,
                onSelected: (_) => setState(() => it.op = o),
              ),
          ]),
          if (it.op != TargetOp.none) ...[
            const SizedBox(height: 10),
            if (it.type == ItemType.time)
              OutlinedButton.icon(
                icon: const Icon(Icons.schedule),
                label: Text(target.text.isEmpty ? '选择时刻' : target.text),
                onPressed: () async {
                  final m = (parseClock(target.text) ?? 1380);
                  final t = await showTimePicker(
                    context: context,
                    initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
                    builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
                  );
                  if (t != null) setState(() => target.text = fmtClock(t.hour * 60 + t.minute));
                },
              )
            else
              TextField(
                controller: target,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: it.type == ItemType.usage && it.op == TargetOp.lte ? '上限（0 = 完全不用）' : '数值',
                  suffixText: switch (it.type) {
                    ItemType.timer || ItemType.usage => '分钟',
                    ItemType.rating => '分',
                    ItemType.number => unit.text,
                    _ => '',
                  },
                ),
              ),
          ],
        ],
        if (it.type == ItemType.time)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('跨午夜'),
            subtitle: const Text('适合「入睡」：0:00–11:59 按次日算，所以 0:30 比 23:00 晚'),
            value: it.overnight,
            onChanged: (b) => setState(() => it.cfg['overnight'] = b),
          ),
        if (it.type == ItemType.timer) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('开始前必须写问题'),
            subtitle: const Text('带着答案专注（专注、高精力建议打开；静坐可以关）'),
            value: it.needQuestion,
            onChanged: (b) => setState(() => it.cfg['needQuestion'] = b),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('计入精力曲线'),
            subtitle: const Text('每次计时的时长画在「记录 → 精力」里'),
            value: it.energy,
            onChanged: (b) => setState(() => it.cfg['energy'] = b),
          ),
        ],
        if (it.type == ItemType.usage) ...[
          const SizedBox(height: 16),
          const Text('统计哪些 App', style: TextStyle(color: C.sub)),
          if (!st.repo.usagePermission)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.lock_outline, color: C.roseDark),
              title: const Text('还没有「使用情况访问权限」'),
              subtitle: const Text('不拦截任何 App，只读使用时长'),
              trailing: TextButton(onPressed: PerkNative.openUsageSettings, child: const Text('去开启')),
            ),
          if ((it.cfg['appsHint'] as List?)?.isNotEmpty == true)
            Text('建议：${(it.cfg['appsHint'] as List).join('、')}', style: const TextStyle(fontSize: 12, color: C.sub)),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.apps),
            title: Text(it.packages.isEmpty ? '选择 App' : appsLabel),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final r = await Navigator.of(context).push<List<String>>(MaterialPageRoute(builder: (_) => AppPickerPage(selected: it.packages)));
              if (r != null) {
                it.cfg['packages'] = r;
                await _labels();
              }
            },
          ),
          DropdownButtonFormField<String?>(
            initialValue: groups.any((g) => g.id == it.groupId) ? it.groupId : null,
            decoration: const InputDecoration(labelText: '或者用一个 App 分组'),
            items: [
              const DropdownMenuItem(value: null, child: Text('不用分组')),
              for (final g in groups) DropdownMenuItem(value: g.id, child: Text('${g.name}（${g.packages.length} 个）')),
            ],
            onChanged: (v) => setState(() => it.cfg['groupId'] = v),
          ),
          TextButton(
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UsageSettingsPage()));
              await st.refresh();
            },
            child: const Text('管理 App 分组'),
          ),
          const Text('上限：快到 80% 和超过时各提醒一次；上限为 0 时用了就提醒。至少：晚间还没达到时提醒。', style: TextStyle(fontSize: 12, color: C.sub)),
        ],
        const SizedBox(height: 30),
        Text('当前：${it.op == TargetOp.none ? '只记录' : '计入完成度'}', style: const TextStyle(fontSize: 12, color: C.sub)),
        Text('一天的分界：${Clock.dayStartHour}:00', style: const TextStyle(fontSize: 12, color: C.sub)),
      ]),
    );
  }

  String _opName(TargetOp o) {
    if (it.type == ItemType.usage) return o == TargetOp.lte ? '上限' : '至少';
    if (it.type == ItemType.time) return switch (o) { TargetOp.none => '只记录', TargetOp.lte => '不晚于', TargetOp.gte => '不早于' };
    return switch (o) { TargetOp.none => '只记录', TargetOp.gte => '≥ 至少', TargetOp.lte => '≤ 不超过' };
  }
}
