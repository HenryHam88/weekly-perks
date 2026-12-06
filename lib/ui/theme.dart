import 'package:material_ui/material_ui.dart';

/// 莫兰迪配色（沿用闪卡刷题）。
class C {
  static const bg = Color(0xFFECE8E2);
  static const sheet = Color(0xFFF4F1EC);
  static const card = Colors.white;
  static const sage = Color(0xFF8FA68B);
  static const sageDark = Color(0xFF66805F);
  static const greyBlue = Color(0xFFA3B1BD);
  static const oat = Color(0xFFD9CBB4);
  static const rose = Color(0xFFC79B9B);
  static const roseDark = Color(0xFFA86F6F);
  static const amber = Color(0xFFE2C48A);
  static const text = Color(0xFF3E3C39);
  static const sub = Color(0xFF7D7973);
  static const line = Color(0xFFE2DDD5);
}

ThemeData buildTheme({String? fontFamily, List<String>? fontFamilyFallback}) {
  final scheme = ColorScheme.fromSeed(seedColor: C.sage, surface: C.bg, primary: C.sageDark, error: C.roseDark);
  return ThemeData(
    fontFamily: fontFamily,
    fontFamilyFallback: fontFamilyFallback,
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: C.bg,
    appBarTheme: const AppBarTheme(backgroundColor: C.bg, foregroundColor: C.text, elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
    cardTheme: CardThemeData(color: C.card, elevation: 0, margin: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: C.sheet, indicatorColor: C.sage.withValues(alpha: 0.3)),
    dialogTheme: const DialogThemeData(backgroundColor: C.sheet),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: C.sheet),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
    ),
  );
}

/// 圆角白卡片。
class Box extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  final VoidCallback? onTap;
  const Box({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.color, this.onTap});
  @override
  Widget build(BuildContext context) => Material(
        color: color ?? C.card,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(borderRadius: BorderRadius.circular(16), onTap: onTap, child: Padding(padding: padding, child: child)),
      );
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Row(children: [
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13, color: C.sub, fontWeight: FontWeight.w600))),
          ?trailing,
        ]),
      );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = '确定', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
        FilledButton(
            style: danger ? FilledButton.styleFrom(backgroundColor: C.roseDark) : null, onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r == true;
}

/// 进度条。
class Bar extends StatelessWidget {
  final double value;
  final Color color;
  final double height;
  const Bar(this.value, {super.key, this.color = C.sage, this.height = 8});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(value: value.clamp(0, 1), minHeight: height, color: color, backgroundColor: C.line),
      );
}
