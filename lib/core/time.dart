/// 逻辑日与周：一天从 [dayStartHour] 点开始（默认 0 点），一周从周一的分界点开始。
library;

String _two(int v) => v.toString().padLeft(2, '0');

/// `YYYY-MM-DD`
String ymd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

DateTime parseYmd(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

class Clock {
  /// 一天的分界（0–5 点）。
  static int dayStartHour = 0;

  /// 测试时可替换。
  static DateTime Function() now = DateTime.now;

  /// 时刻 [t] 属于哪一个逻辑日。
  static String dayOf(DateTime t) => ymd(t.subtract(Duration(hours: dayStartHour)));

  static String today() => dayOf(now());

  /// 逻辑日 [day] 的起止时刻 [start, end)。
  static (DateTime, DateTime) rangeOf(String day) {
    final d = parseYmd(day);
    final s = DateTime(d.year, d.month, d.day, dayStartHour);
    final e = DateTime(d.year, d.month, d.day + 1, dayStartHour);
    return (s, e);
  }

  /// 逻辑日所在周的周一。
  static String weekOf(String day) {
    final d = parseYmd(day);
    return ymd(DateTime(d.year, d.month, d.day - (d.weekday - 1)));
  }

  static String thisWeek() => weekOf(today());

  static String addDays(String day, int n) {
    final d = parseYmd(day);
    return ymd(DateTime(d.year, d.month, d.day + n));
  }

  static String nextWeek(String week) => addDays(week, 7);

  /// 一周的 7 个逻辑日。
  static List<String> daysOfWeek(String week) => [for (var i = 0; i < 7; i++) addDays(week, i)];

  static int daysBetween(String a, String b) {
    final x = parseYmd(a), y = parseYmd(b);
    return DateTime.utc(y.year, y.month, y.day).difference(DateTime.utc(x.year, x.month, x.day)).inDays;
  }

  /// 第几周：首次使用那周为第 1 周。
  static int weekIndex(String week, String firstWeek) => daysBetween(firstWeek, week) ~/ 7 + 1;

  static const weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];

  static String weekdayName(String day) => weekdayNames[parseYmd(day).weekday - 1];

  /// 12月7日
  static String md(String day) {
    final d = parseYmd(day);
    return '${d.month}月${d.day}日';
  }

  /// 本周的结算是否已开放：周日 18 点之后（按逻辑日）。
  static bool settlementOpen(String week, {int hour = 18}) {
    final sunday = addDays(week, 6);
    final t = today();
    if (t.compareTo(sunday) > 0) return true;
    if (t != sunday) return false;
    final n = now();
    final h = n.hour < dayStartHour ? n.hour + 24 : n.hour;
    return h >= hour;
  }
}

/// 分钟数 → "1 小时 12 分"
String fmtMinutes(num m) {
  final total = m.round();
  if (total < 60) return '$total 分';
  final h = total ~/ 60, r = total % 60;
  return r == 0 ? '$h 小时' : '$h 小时 $r 分';
}

/// 时刻分钟（可能 ≥ 1440 表示次日）→ "23:10"
String fmtClock(num minutes) {
  final m = minutes.round() % 1440;
  return '${_two(m ~/ 60)}:${_two(m % 60)}';
}

/// 秒 → 01:12:36
String fmtHms(int sec) => '${_two(sec ~/ 3600)}:${_two(sec % 3600 ~/ 60)}:${_two(sec % 60)}';
