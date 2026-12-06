import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// 画布上的文字字体（null = 系统字体；截图测试里指定）。
String? chartFont;

/// 折线图：每个点 (标签, 数值)。可画一条目标线。
class LineChart extends StatelessWidget {
  final List<(String, double)> points;
  final Color color;
  final double? target;
  final String Function(double)? labelOf;
  final bool showDots;
  const LineChart({super.key, required this.points, this.color = C.sageDark, this.target, this.labelOf, this.showDots = true});
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _LinePainter(points, color, target, labelOf ?? (v) => v.toStringAsFixed(0), showDots), size: Size.infinite);
}

class _LinePainter extends CustomPainter {
  final List<(String, double)> pts;
  final Color color;
  final double? target;
  final String Function(double) labelOf;
  final bool dots;
  _LinePainter(this.pts, this.color, this.target, this.labelOf, this.dots);

  void _text(Canvas c, String s, Offset o, {double size = 9, Color color = C.sub, bool right = false}) {
    final tp = TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: size, color: color, fontFamily: chartFont)), textDirection: TextDirection.ltr)..layout();
    tp.paint(c, right ? o - Offset(tp.width, 0) : o);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.isEmpty) return;
    const left = 4.0, bottom = 14.0, top = 12.0;
    final w = size.width - left - 4, h = size.height - bottom - top;
    var lo = pts.map((p) => p.$2).reduce(math.min);
    var hi = pts.map((p) => p.$2).reduce(math.max);
    if (target != null) {
      lo = math.min(lo, target!);
      hi = math.max(hi, target!);
    }
    if (hi - lo < 1e-6) {
      hi += 1;
      lo = math.max(0, lo - 1);
    }
    final pad = (hi - lo) * 0.1;
    lo = math.max(0, lo - pad);
    hi += pad;
    double x(int i) => left + (pts.length == 1 ? w / 2 : w * i / (pts.length - 1));
    double y(double v) => top + h * (1 - (v - lo) / (hi - lo));
    final grid = Paint()
      ..color = C.line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(left, top + h), Offset(left + w, top + h), grid);
    if (target != null) {
      final tp = Paint()
        ..color = C.amber
        ..strokeWidth = 1.2;
      final ty = y(target!);
      for (var dx = left; dx < left + w; dx += 8) {
        canvas.drawLine(Offset(dx, ty), Offset(math.min(dx + 4, left + w), ty), tp);
      }
      _text(canvas, '目标 ${labelOf(target!)}', Offset(left + w, ty - 12), color: const Color(0xFFB8964E), right: true);
    }
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final o = Offset(x(i), y(pts[i].$2));
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round);
    if (dots) {
      for (var i = 0; i < pts.length; i++) {
        canvas.drawCircle(Offset(x(i), y(pts[i].$2)), 2.6, Paint()..color = color);
      }
    }
    // 最大值标签 + 首尾日期
    var mi = 0;
    for (var i = 1; i < pts.length; i++) {
      if (pts[i].$2 > pts[mi].$2) mi = i;
    }
    _text(canvas, labelOf(pts[mi].$2), Offset(x(mi) - 10, y(pts[mi].$2) - 12), color: color);
    _text(canvas, _short(pts.first.$1), Offset(left, top + h + 2));
    if (pts.length > 1) _text(canvas, _short(pts.last.$1), Offset(left + w, top + h + 2), right: true);
  }

  String _short(String s) => s.length == 10 ? s.substring(5) : s;

  @override
  bool shouldRepaint(covariant _LinePainter old) => true;
}

/// 柱状图：每天一根，null 表示没有数据。
class BarChart extends StatelessWidget {
  final List<double?> values;
  final List<String> labels;
  final double max;
  final double? line;
  final Color Function(double v)? colorOf;
  final String Function(double v)? valueLabel;
  const BarChart({super.key, required this.values, required this.labels, this.max = 1, this.line, this.colorOf, this.valueLabel});
  @override
  Widget build(BuildContext context) => CustomPaint(painter: _BarPainter(this), size: Size.infinite);
}

class _BarPainter extends CustomPainter {
  final BarChart c;
  _BarPainter(this.c);
  @override
  void paint(Canvas canvas, Size size) {
    const bottom = 16.0, top = 12.0;
    final n = c.values.length;
    if (n == 0) return;
    final h = size.height - bottom - top;
    final slot = size.width / n;
    final mx = math.max(c.max, c.values.whereType<double>().fold<double>(0, math.max));
    for (var i = 0; i < n; i++) {
      final v = c.values[i];
      final cx = slot * i + slot / 2;
      final tp = TextPainter(text: TextSpan(text: c.labels[i], style: TextStyle(fontSize: 10, color: C.sub, fontFamily: chartFont)), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(cx - tp.width / 2, size.height - bottom + 2));
      final bw = math.min(22.0, slot * 0.6);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx - bw / 2, top, bw, h), const Radius.circular(5)), Paint()..color = const Color(0xFFF1EEE9));
      if (v == null) continue;
      final bh = mx <= 0 ? 0.0 : h * (v / mx).clamp(0, 1);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(cx - bw / 2, top + h - bh, bw, bh), const Radius.circular(5)), Paint()..color = c.colorOf?.call(v) ?? C.sage);
      if (c.valueLabel != null) {
        final vp = TextPainter(text: TextSpan(text: c.valueLabel!(v), style: TextStyle(fontSize: 9, color: C.text, fontFamily: chartFont)), textDirection: TextDirection.ltr)..layout();
        vp.paint(canvas, Offset(cx - vp.width / 2, top + h - bh - 11));
      }
    }
    if (c.line != null && mx > 0) {
      final y = top + h * (1 - (c.line! / mx).clamp(0, 1));
      final p = Paint()
        ..color = C.amber
        ..strokeWidth = 1.2;
      for (var dx = 0.0; dx < size.width; dx += 8) {
        canvas.drawLine(Offset(dx, y), Offset(dx + 4, y), p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => true;
}
