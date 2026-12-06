// AI 设置页共用的小部件（对应 Proma 的 SettingsSection / SettingsCard / 结果提示行）。
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

class AiSection extends StatelessWidget {
  final String title;
  final String? description;
  final Widget? action;
  const AiSection(this.title, {super.key, this.description, this.action});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: C.text),
              ),
              if (description != null) ...[const SizedBox(height: 2), Text(description!, style: const TextStyle(fontSize: 12, color: C.sub, height: 1.45))],
            ],
          ),
        ),
        ?action,
      ],
    ),
  );
}

class SettingsCard extends StatelessWidget {
  final List<Widget> children;
  const SettingsCard({super.key, required this.children});
  @override
  Widget build(BuildContext context) => Material(
    color: C.card,
    borderRadius: BorderRadius.circular(16),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    ),
  );
}

/// 成功（绿）/ 失败（红）一行提示。
class ResultLine extends StatelessWidget {
  final bool success;
  final String message;
  const ResultLine(this.success, this.message, {super.key});
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(success ? Icons.check_circle_outline : Icons.highlight_off, size: 14, color: success ? C.sageDark : C.roseDark),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: Text(message, style: TextStyle(fontSize: 12, height: 1.4, color: success ? C.sageDark : C.roseDark)),
      ),
    ],
  );
}

Future<bool> confirmDialog(BuildContext context, String title, String body, {String ok = '确认删除'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
        ],
      ),
    ) ??
    false;
