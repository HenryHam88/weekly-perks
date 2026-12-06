// 闪卡刷题「AI 模型」页用到的几个小部件，换成这个 App 的样式（让页面代码可以几乎原样搬过来）。
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 颜色别名：闪卡刷题里叫 M。
class M {
  static const bg = C.bg;
  static const sheet = C.sheet;
  static const sage = C.sage;
  static const sageDark = C.sageDark;
  static const roseDark = C.roseDark;
  static const text = C.text;
  static const sub = C.sub;
  static const line = C.line;
}

/// 圆角卡片；[tint] 有值时整块染色（选中状态）。
class Glass extends StatelessWidget {
  final Widget child;
  final double radius;
  final Color? tint;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  const Glass({
    super.key,
    required this.child,
    this.radius = 16,
    this.tint,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: tint ?? C.card,
    borderRadius: BorderRadius.circular(radius),
    child: InkWell(
      borderRadius: BorderRadius.circular(radius),
      onTap: onTap,
      child: Padding(padding: padding, child: child),
    ),
  );
}

class GlassButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool expand;
  final Color? tint;
  final VoidCallback? onTap;
  const GlassButton({
    super.key,
    required this.label,
    this.icon,
    this.expand = false,
    this.tint,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) {
    final btn = tint != null
        ? FilledButton.icon(
            onPressed: onTap,
            style: FilledButton.styleFrom(backgroundColor: tint),
            icon: Icon(icon ?? Icons.check, size: 18),
            label: Text(label),
          )
        : OutlinedButton.icon(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              backgroundColor: C.card,
              side: const BorderSide(color: C.line),
              foregroundColor: C.text,
              minimumSize: const Size(0, 44),
            ),
            icon: Icon(icon ?? Icons.check, size: 18),
            label: Text(label),
          );
    return expand ? SizedBox(width: double.infinity, child: btn) : btn;
  }
}

/// 底部弹出面板，内容在 [builder] 给的 ScrollController 上滚动。
Future<T?> showGlassSheet<T>(
  BuildContext context,
  Widget Function(BuildContext, ScrollController) builder, {
  double initial = 0.55,
  double maxSize = 0.92,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: initial,
      minChildSize: 0.3,
      maxChildSize: maxSize,
      expand: false,
      builder: (ctx, sc) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: Container(
          decoration: const BoxDecoration(
            color: C.sheet,
            border: Border(top: BorderSide(color: C.line)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: C.sub.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Expanded(child: builder(ctx, sc)),
            ],
          ),
        ),
      ),
    ),
  );
}

/// 密钥输入框：打字就保存，可以显示 / 隐藏。
class KeyField extends StatefulWidget {
  final String label;
  final Future<String> Function() load;
  final Future<void> Function(String) save;
  final String hint;
  const KeyField({
    super.key,
    required this.label,
    required this.load,
    required this.save,
    this.hint = 'sk-...',
  });
  @override
  State<KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends State<KeyField> {
  final c = TextEditingController();
  bool obscure = true;
  @override
  void initState() {
    super.initState();
    widget.load().then((v) => mounted ? setState(() => c.text = v) : null);
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      obscureText: obscure,
      onChanged: widget.save,
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        suffixIcon: IconButton(
          icon: Icon(
            obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => obscure = !obscure),
        ),
      ),
    ),
  );
}

Widget settingsTextField(
  String label,
  String value,
  void Function(String) onChanged, {
  String? hint,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 12),
  child: TextFormField(
    initialValue: value,
    onChanged: onChanged,
    decoration: InputDecoration(labelText: label, hintText: hint),
  ),
);
