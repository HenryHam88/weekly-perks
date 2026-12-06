import 'package:flutter_test/flutter_test.dart';
import 'package:weekly_perks/core/logic.dart';
import 'package:weekly_perks/core/models.dart';
import 'package:weekly_perks/core/recognize.dart';
import 'package:weekly_perks/core/spec.dart';
import 'package:weekly_perks/core/templates.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/core/values.dart';

void main() {
  tearDown(() {
    Clock.dayStartHour = 0;
    Clock.now = DateTime.now;
  });

  group('时间', () {
    test('周一到周日', () {
      expect(Clock.weekOf('2026-12-06'), '2026-11-30'); // 周日
      expect(Clock.weekOf('2026-12-07'), '2026-12-07'); // 周一
      expect(Clock.daysOfWeek('2026-12-07').last, '2026-12-13');
      expect(Clock.weekIndex('2026-12-14', '2026-11-30'), 3);
    });
    test('一天的分界', () {
      Clock.dayStartHour = 4;
      expect(Clock.dayOf(DateTime(2026, 12, 8, 0, 40)), '2026-12-07');
      expect(Clock.dayOf(DateTime(2026, 12, 8, 4, 0)), '2026-12-08');
      // 周一凌晨 1 点仍属于上一周的周日
      expect(Clock.weekOf(Clock.dayOf(DateTime(2026, 12, 14, 1))), '2026-12-07');
    });
    test('结算开放时间', () {
      Clock.now = () => DateTime(2026, 12, 13, 17, 0);
      expect(Clock.settlementOpen('2026-12-07'), isFalse);
      Clock.now = () => DateTime(2026, 12, 13, 18, 1);
      expect(Clock.settlementOpen('2026-12-07'), isTrue);
      Clock.now = () => DateTime(2026, 12, 15, 9);
      expect(Clock.settlementOpen('2026-12-07'), isTrue);
    });
  });

  group('数值解析', () {
    test('时长', () {
      expect(parseMinutes('7小时32分'), 452);
      expect(parseMinutes('1h20m'), 80);
      expect(parseMinutes('80 分钟'), 80);
      expect(parseMinutes('01:20:00'), 80);
      expect(parseMinutes('1:20'), 80);
      expect(parseMinutes('7.5', unit: '小时'), 450);
      expect(parseMinutes('90', unit: '秒'), 1.5);
      expect(parseMinutes('18.2s'), closeTo(0.303, 0.001));
    });
    test('时刻', () {
      expect(parseClock('23:41'), 23 * 60 + 41);
      expect(parseClock('晚上11点41'), 23 * 60 + 41);
      expect(parseClock('11:41 PM'), 23 * 60 + 41);
      expect(parseClock('上午7点13分'), 7 * 60 + 13);
      expect(parseClock('7点半'), 450);
      expect(parseClock('凌晨0:30'), 30);
      expect(parseClock('abc'), isNull);
    });
    test('数字与单位换算', () {
      expect(parseNumber('8,532'), 8532);
      expect(parseNumber('3.2', unit: 'km', target: '米'), closeTo(3200, 1e-6));
      expect(parseNumber('120', unit: '斤', target: 'kg'), 60);
      expect(parseNumber('1.5', unit: '小时', target: '分钟'), 90);
      expect(parseNumber('62.5kg', target: '公斤'), 62.5);
    });
    test('按项目类型', () {
      final rating = Item(perkId: 'p', type: ItemType.rating, title: 'r');
      expect(valueFor(rating, '4').$1, 4);
      expect(valueFor(rating, '7').$2, isNotNull);
      final check = Item(perkId: 'p', type: ItemType.check, title: 'c');
      expect(valueFor(check, '完成').$1, 1);
      expect(valueFor(check, '否').$1, 0);
      expect(valueFor(check, '也许').$1, isNull);
    });
  });

  group('达标判断', () {
    test('跨午夜的入睡时刻', () {
      final sleep = Item(perkId: 'p', type: ItemType.time, title: '入睡', op: TargetOp.lte, target: 23 * 60, cfg: {'overnight': true});
      expect(isMet(sleep, 22 * 60 + 50), isTrue);
      expect(isMet(sleep, 30), isFalse); // 0:30 比 23:00 晚
      expect(isMet(sleep, 23 * 60 + 10), isFalse);
      final wake = Item(perkId: 'p', type: ItemType.time, title: '起床', op: TargetOp.lte, target: 7 * 60);
      expect(isMet(wake, 6 * 60 + 50), isTrue);
      expect(isMet(wake, 7 * 60 + 13), isFalse);
    });
    test('App 使用上限 0 与至少', () {
      final zero = Item(perkId: 'p', type: ItemType.usage, title: '短视频', op: TargetOp.lte, target: 0, cfg: {'packages': ['a']});
      expect(isMet(zero, 0.4), isTrue);
      expect(isMet(zero, 1), isFalse);
      final unset = Item(perkId: 'p', type: ItemType.usage, title: '游戏', op: TargetOp.lte, target: 0);
      expect(isMet(unset, 0), isNull, reason: '没选 App 不计入');
      final min = Item(perkId: 'p', type: ItemType.usage, title: '训练', op: TargetOp.gte, target: 20, cfg: {'groupId': 'g'});
      expect(isMet(min, 25), isTrue);
      expect(isMet(min, 5), isFalse);
      expect(isMet(min, 25, usageAvailable: false), isNull);
    });
    test('汇总方式与完成度', () {
      final p = Perk(name: '体质');
      final push = Item(perkId: p.id, type: ItemType.number, title: '俯卧撑', op: TargetOp.gte, target: 50, agg: Agg.sum, createdAt: 0);
      final weight = Item(perkId: p.id, type: ItemType.number, title: '体重', agg: Agg.last, createdAt: 0);
      final schulte = Item(perkId: p.id, type: ItemType.number, title: '舒尔特', op: TargetOp.lte, target: 20, agg: Agg.min, createdAt: 0);
      p.items = [push, weight, schulte];
      final es = [
        Entry(itemId: push.id, perkId: p.id, date: '2026-12-07', value: 20, createdAt: 1),
        Entry(itemId: push.id, perkId: p.id, date: '2026-12-07', value: 35, createdAt: 2),
        Entry(itemId: weight.id, perkId: p.id, date: '2026-12-07', value: 63, createdAt: 1),
        Entry(itemId: weight.id, perkId: p.id, date: '2026-12-07', value: 62.5, createdAt: 2),
        Entry(itemId: schulte.id, perkId: p.id, date: '2026-12-07', value: 24, createdAt: 1),
        Entry(itemId: schulte.id, perkId: p.id, date: '2026-12-07', value: 19.5, createdAt: 2),
      ];
      final d = perkDay(p, '2026-12-07', es);
      expect(d.items[0].value, 55);
      expect(d.items[1].value, 62.5);
      expect(d.items[1].met, isNull);
      expect(d.items[2].value, 19.5);
      expect(d.total, 2);
      expect(d.met, 2);
      expect(d.reached(0.8), isTrue);
    });
    test('新项目不影响之前的完成度，补记了才计入', () {
      final p = Perk(name: 'x');
      final created = DateTime(2026, 12, 9, 10).millisecondsSinceEpoch;
      final it = Item(perkId: p.id, type: ItemType.check, title: 'a', op: TargetOp.gte, createdAt: created);
      p.items = [it];
      expect(perkDay(p, '2026-12-08', const []).total, 0);
      expect(perkDay(p, '2026-12-08', [Entry(itemId: it.id, perkId: p.id, date: '2026-12-08', value: 1)]).met, 1);
      expect(perkDay(p, '2026-12-09', const []).total, 1);
    });
    test('软删除的项目从删除当天起不显示', () {
      final p = Perk(name: 'x');
      final it = Item(perkId: p.id, type: ItemType.check, title: 'a', op: TargetOp.gte, createdAt: 0, deletedAt: DateTime(2026, 12, 9, 10).millisecondsSinceEpoch);
      p.items = [it];
      expect(p.itemsOn('2026-12-09').length, 1, reason: '删除当天的日子开始于删除之前');
      expect(p.itemsOn('2026-12-10').length, 0);
    });
    test('趋势斜率', () {
      expect(slope([10, 20, 30, 40]), closeTo(10, 1e-9));
      expect(slope([5]), 0);
    });
  });

  group('词条描述', () {
    test('模板都能解析，项目都合法', () {
      final names = <String>{};
      for (final s in templateSpecs) {
        final r = perkFromSpec(s, source: 'template');
        expect(r.perk, isNotNull, reason: '${s['name']} ${r.dropped}');
        expect(r.dropped, isEmpty, reason: '${s['name']} ${r.dropped}');
        expect(names.add(r.perk!.name), isTrue);
      }
      expect(names, containsAll(['健康', '专注', '高精力', '阅读', '脑训练', '计算', '脑算力', '聪慧游戏训练', '金融模拟战', '反应力', '果断', '顺序', '安静', '英语', '体质', '创造']));
    });
    test('AI 返回的脏数据', () {
      final r = perkFromSpec({
        'name': '深度睡眠',
        'icon': 'moon',
        'items': [
          {'type': 'time', 'title': '入睡', 'target_op': 'lte', 'target': '23:00'},
          {'type': 'weird', 'title': '奇怪'},
          {'type': 'number', 'title': '咖啡', 'unit': '杯', 'target_op': '<=', 'target': '1杯'},
          {'type': 'usage', 'title': '短视频', 'mode': 'max', 'target': 0, 'apps_hint': ['抖音']},
          {'type': 'timer', 'title': '冥想', 'target_op': 'gte'},
        ],
      }, existingNames: {'健康'});
      final p = r.perk!;
      expect(p.icon, '⭐');
      expect(p.items.length, 4);
      expect(p.items[0].overnight, isTrue);
      expect(p.items[0].target, 1380);
      expect(p.items[1].op, TargetOp.lte);
      expect(p.items[1].target, 1);
      expect(p.items[2].op, TargetOp.lte);
      expect(p.items[2].packages, isEmpty);
      expect(r.appsHints, ['抖音']);
      expect(p.items[3].op, TargetOp.none, reason: '缺少数值改为只记录');
      expect(r.dropped.length, 2);
      expect(perkFromSpec({'name': '健康', 'items': []}, existingNames: {'健康'}).perk, isNull);
    });
  });

  group('截图识别结果', () {
    final p = Perk(name: '健康');
    final sleep = Item(perkId: p.id, type: ItemType.time, title: '入睡', op: TargetOp.lte, target: 1380, cfg: {'overnight': true});
    final dur = Item(perkId: p.id, type: ItemType.timer, title: '运动', op: TargetOp.gte, target: 30);
    final rate = Item(perkId: p.id, type: ItemType.rating, title: '精力');
    final items = {sleep.id: (p, sleep), dur.id: (p, dur), rate.id: (p, rate)};

    test('正常解析、单位换算、日期', () {
      final r = parseRecognition({
        'date': '2026-12-07',
        'items': [
          {'item_id': sleep.id, 'value': '23:41', 'confidence': 0.95, 'source_text': '入睡 23:41'},
          {'item_id': dur.id, 'value': '1小时5分', 'unit': '', 'confidence': 0.6},
          {'item_id': rate.id, 'value': '8', 'confidence': 0.9},
          {'item_id': 'nope', 'value': '8532', 'label': '步数', 'unit': '步'},
        ],
        'unmatched': [
          {'label': '睡眠时长', 'value': '7小时32分', 'unit': ''}
        ],
      }, items, today: '2026-12-07');
      expect(r.date, '2026-12-07');
      expect(r.dateFromImage, isTrue);
      expect(r.rows.length, 3);
      expect(r.rows[0].value, 1421);
      expect(r.rows[0].selected, isTrue);
      expect(r.rows[1].value, 65);
      expect(r.rows[1].lowConfidence, isTrue);
      expect(r.rows[2].error, isNotNull);
      expect(r.rows[2].selected, isFalse);
      expect(r.unmatched.length, 2);
      expect(guessType('7小时32分', ''), ItemType.timer);
      expect(guessType('8532', '步'), ItemType.number);
      expect(guessType('23:41', ''), ItemType.time);
    });
    test('未来日期、无日期 → 今天', () {
      expect(parseRecognition({'date': '2026-12-31', 'items': []}, items, today: '2026-12-07').date, '2026-12-07');
      final r = parseRecognition({'date': null, 'items': []}, items, today: '2026-12-07');
      expect(r.date, '2026-12-07');
      expect(r.dateFromImage, isFalse);
    });
    test('置信度百分数', () {
      final r = parseRecognition({
        'items': [
          {'item_id': sleep.id, 'value': '23:00', 'confidence': 85}
        ]
      }, items, today: '2026-12-07');
      expect(r.rows.single.confidence, closeTo(0.85, 1e-9));
    });
  });
}
