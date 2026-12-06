import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/time.dart';
import '../core/values.dart';
import 'theme.dart';

IconData typeIcon(ItemType t) => switch (t) {
      ItemType.check => Icons.check_circle_outline,
      ItemType.timer => Icons.timer_outlined,
      ItemType.number => Icons.tag,
      ItemType.rating => Icons.star_outline,
      ItemType.time => Icons.schedule,
      ItemType.usage => Icons.phone_android,
    };

/// 结果：数值，或者 'timer' 表示要开计时。
class InputResult {
  final double? value;
  final bool startTimer;
  final String note;
  const InputResult({this.value, this.startTimer = false, this.note = ''});
}

/// 给一个项目填值。check 类型不用弹窗。
Future<InputResult?> askValue(BuildContext context, Item item, {double? current, bool allowTimer = true}) async {
  switch (item.type) {
    case ItemType.time:
      final m = (current ?? item.target ?? 1380).round() % 1440;
      final t = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
        helpText: item.title,
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
      );
      return t == null ? null : InputResult(value: (t.hour * 60 + t.minute).toDouble());
    case ItemType.rating:
      return showDialog<InputResult>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(item.title),
          content: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 1; i <= 5; i++)
              IconButton(
                iconSize: 36,
                onPressed: () => Navigator.pop(c, InputResult(value: i.toDouble())),
                icon: Icon((current ?? 0) >= i ? Icons.star_rounded : Icons.star_outline_rounded, color: C.amber),
              ),
          ]),
        ),
      );
    case ItemType.timer:
    case ItemType.number:
      return showDialog<InputResult>(context: context, builder: (c) => _NumberDialog(item: item, allowTimer: allowTimer));
    case ItemType.check:
    case ItemType.usage:
      return null;
  }
}

class _NumberDialog extends StatefulWidget {
  final Item item;
  final bool allowTimer;
  const _NumberDialog({required this.item, required this.allowTimer});
  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

class _NumberDialogState extends State<_NumberDialog> {
  final ctl = TextEditingController();
  final note = TextEditingController();
  String? err;

  bool get timer => widget.item.type == ItemType.timer;

  void _ok() {
    final (v, e) = valueFor(widget.item, ctl.text, unit: timer ? '分钟' : widget.item.unit);
    if (v == null) {
      setState(() => err = e ?? '请输入数字');
      return;
    }
    Navigator.pop(context, InputResult(value: v, note: note.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final sumHint = it.effectiveAgg == Agg.sum ? '同一天多次记录会相加' : '同一天按「${aggNames[it.effectiveAgg]}」汇总';
    return AlertDialog(
      title: Text(it.title),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: timer ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true, signed: true),
          decoration: InputDecoration(
            hintText: timer ? '分钟，或 1小时20分' : '数字',
            suffixText: timer ? '分钟' : it.unit,
            errorText: err,
          ),
          onSubmitted: (_) => _ok(),
        ),
        if (timer) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            for (final m in [10, 20, 30, 45, 60, 90])
              ActionChip(label: Text('$m'), onPressed: () => setState(() => ctl.text = '$m')),
          ]),
        ],
        const SizedBox(height: 8),
        TextField(controller: note, decoration: const InputDecoration(hintText: '备注（可选）')),
        const SizedBox(height: 6),
        Text(sumHint, style: const TextStyle(fontSize: 12, color: C.sub)),
      ]),
      actions: [
        if (timer && widget.allowTimer)
          TextButton.icon(onPressed: () => Navigator.pop(context, const InputResult(startTimer: true)), icon: const Icon(Icons.play_arrow), label: const Text('开计时')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(onPressed: _ok, child: const Text('记录')),
      ],
    );
  }
}

/// 简单的文字输入框。
Future<String?> askText(BuildContext context, String title, {String initial = '', String hint = '', int maxLines = 1}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, autofocus: true, maxLines: maxLines, decoration: InputDecoration(hintText: hint)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('确定')),
      ],
    ),
  );
}

/// 小图预览。
class ImgThumb extends StatelessWidget {
  final String path;
  final double size;
  const ImgThumb(this.path, {super.key, this.size = 56});
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => Scaffold(
                backgroundColor: Colors.black,
                appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
                body: Center(child: InteractiveViewer(child: Image.file(File(path))))))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.file(File(path), width: size, height: size, fit: BoxFit.cover, cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => Container(width: size, height: size, color: C.line, child: const Icon(Icons.broken_image, color: C.sub))),
        ),
      );
}

String dayLabel(String day) {
  final t = Clock.today();
  if (day == t) return '今天';
  if (day == Clock.addDays(t, -1)) return '昨天';
  return '${Clock.md(day)} 周${Clock.weekdayName(day)}';
}
