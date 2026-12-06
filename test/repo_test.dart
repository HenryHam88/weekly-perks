import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:weekly_perks/core/db.dart';
import 'package:weekly_perks/core/models.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/services/providers.dart';
import 'package:weekly_perks/services/repo.dart';
import 'package:weekly_perks/services/settings.dart';

/// 模拟一个用户用两周：周三安装 → 选健康 → 打卡 → 周日结算永久装备 → 第二周选专注 → 漏结算 → 补结算。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Repo repo;
  var now = DateTime(2026, 12, 9, 9); // 周三

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Clock.now = () => now;
    Clock.dayStartHour = 0;
    final s = await Settings.load();
    await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
    final db = await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
    repo = Repo(db, s);
    await repo.init();
  });

  tearDown(() async {
    Clock.now = DateTime.now;
    await repo.db.db.close();
  });

  test('首次启动：16 个模板、第 1 周从安装那天算', () async {
    expect(repo.libraryPerks.length, 16);
    expect(repo.settings.firstWeek, '2026-12-07');
    expect(repo.settings.firstDay, '2026-12-09');
    expect(repo.weekIndex('2026-12-07'), 1);
    expect(repo.perksOn('2026-12-09'), isEmpty);
    expect(repo.pendingSettlements(), isEmpty);
    // 默认服务商 DeepSeek，但没有密钥 → 客户端为空
    final why = <String>[];
    expect(repo.settings.providers.single.kind, 'deepseek');
    expect(repo.settings.client(LlmUse.general, why: why), isNull);
    expect(why.single, contains('密钥'));
  });

  test('一周走完：打卡、统计、结算、永久装备、下一周', () async {
    final health = repo.libraryPerks.firstWhere((p) => p.name == '健康');
    final focus = repo.libraryPerks.firstWhere((p) => p.name == '专注');
    await repo.setWeekPerk('2026-12-07', health.id, startDate: '2026-12-09');
    await repo.reload();
    expect(repo.perksOn('2026-12-09').single.name, '健康');
    expect(repo.perksOn('2026-12-08'), isEmpty, reason: '周中选的，之前的日子不算');

    final sleep = health.items.firstWhere((i) => i.title == '入睡');
    final wake = health.items.firstWhere((i) => i.title == '起床');
    final cardio = health.items.firstWhere((i) => i.title == '有氧运动');
    final strength = health.items.firstWhere((i) => i.title.startsWith('无氧'));
    final diet = health.items.firstWhere((i) => i.type == ItemType.check);
    final weight = health.items.firstWhere((i) => i.title == '体重');

    for (final d in ['2026-12-09', '2026-12-10', '2026-12-11', '2026-12-12', '2026-12-13']) {
      final good = d != '2026-12-11';
      await repo.addValue(health, sleep, d, good ? 22 * 60 + 50 : 40); // 周五 0:40 才睡
      await repo.addValue(health, wake, d, 6 * 60 + 50);
      await repo.addValue(health, cardio, d, 10);
      await repo.addValue(health, cardio, d, 15); // 求和 = 25
      await repo.addValue(health, strength, d, good ? 20 : 0);
      await repo.addValue(health, diet, d, 1);
      await repo.addValue(health, diet, d, good ? 1 : 0); // 单值：覆盖
      await repo.addValue(health, weight, d, 63);
    }
    final fri = (await repo.dayView('2026-12-11')).single;
    expect(fri.total, 5, reason: '体重只记录不计入');
    expect(fri.met, 2); // 起床、有氧
    final thu = (await repo.dayView('2026-12-10')).single;
    expect(thu.met, 5);
    expect((await repo.db.entriesOn('2026-12-10')).where((e) => e.itemId == diet.id).length, 1);

    // 周日 17 点还不能结算，18 点后可以
    now = DateTime(2026, 12, 13, 17);
    expect(repo.pendingSettlements(), isEmpty);
    now = DateTime(2026, 12, 13, 20);
    expect(repo.pendingSettlements(), ['2026-12-07']);

    final snap = await repo.weekStats('2026-12-07');
    final hp = (snap['perks'] as List).single as Map;
    expect(hp['days'], 5);
    expect(hp['reached'], 4);
    expect((hp['flags'] as List).sublist(0, 2), [null, null]);
    expect(jsonDecode(jsonEncode(snap)), isA<Map>(), reason: '快照能存成 JSON');

    await repo.settle('2026-12-07', decision: 'permanent', nextPerkId: focus.id, snapshot: snap);
    expect(repo.pendingSettlements(), isEmpty);
    expect(repo.perkById(health.id)!.permanentSince, '2026-12-14');
    expect(repo.plan('2026-12-14').perkId, focus.id);
    expect(repo.plan('2026-12-14').startDate, '2026-12-14');

    // 第二周周一
    now = DateTime(2026, 12, 14, 8);
    final on = repo.perksOn('2026-12-14').map((p) => p.name).toList();
    expect(on, ['专注', '健康']);
    expect(repo.weekIndex(Clock.thisWeek()), 2);

    // 周日没结算，下周三才打开：上一周排队等结算
    now = DateTime(2026, 12, 23, 10);
    expect(repo.pendingSettlements(), ['2026-12-14']);
    expect(repo.targetWeekAfter('2026-12-14'), '2026-12-21');
    expect(repo.perksOn('2026-12-23').map((p) => p.name), ['健康'], reason: '本周还没选词条，永久的照常');
    final read = repo.libraryPerks.firstWhere((p) => p.name == '阅读');
    await repo.settle('2026-12-14', decision: 'end', nextPerkId: read.id, snapshot: await repo.weekStats('2026-12-14'));
    expect(repo.plan('2026-12-21').perkId, read.id);
    expect(repo.plan('2026-12-21').startDate, '2026-12-23', reason: '迟到的结算：从今天算起');
    expect(repo.perkById(focus.id)!.permanentSince, isNull);

    // 卸下健康：从本周起不再计入
    await repo.unequip(repo.perkById(health.id)!);
    await repo.reload();
    expect(repo.perksOn('2026-12-23').map((p) => p.name), ['阅读']);
    expect(repo.permanentsOn('2026-12-16').map((p) => p.name), ['健康'], reason: '历史不变');
  });

  test('删除有记录的项目是软删除；有记录的词条删除改为归档', () async {
    final p = repo.libraryPerks.firstWhere((p) => p.name == '阅读');
    final pages = p.items.first;
    await repo.addValue(p, pages, '2026-12-09', 30);
    p.items.remove(pages);
    await repo.db.savePerk(p);
    final again = await repo.db.perk(p.id);
    expect(again!.items.length, 3);
    expect(again.items.firstWhere((i) => i.id == pages.id).deletedAt, isNotNull);
    expect(again.liveItems.length, 2);
    expect(await repo.db.deletePerk(p.id), isTrue);
    final empty = repo.libraryPerks.firstWhere((p) => p.name == '创造');
    expect(await repo.db.deletePerk(empty.id), isFalse);
  });

  test('计时：保存会话同时写入计时记录，删除时一起删', () async {
    final p = repo.libraryPerks.firstWhere((p) => p.name == '高精力');
    final t = p.items.first;
    final s = Session(itemId: t.id, perkId: p.id, date: '2026-12-09', startMs: 0, endMs: 72 * 60000, question: '装饰器怎么传参', status: 'unsolved');
    await repo.db.saveSession(s, minutes: 72);
    expect((await repo.db.entriesOn('2026-12-09')).single.value, 72);
    expect((await repo.energySessions()).single.minutes, 72);
    expect((await repo.unsolvedSessions()).single.question, '装饰器怎么传参');
    await repo.db.deleteSession(s.id);
    expect(await repo.db.entriesOn('2026-12-09'), isEmpty);
  });

  test('备份往返', () async {
    final p = repo.libraryPerks.first;
    await repo.addValue(p, p.items.first, '2026-12-09', 1);
    final dump = jsonDecode(jsonEncode(await repo.db.dumpAll())) as Map<String, dynamic>;
    final settings = repo.settings.dump();
    expect(settings.containsKey('_api_keys'), isFalse);
    await repo.db.restoreAll({});
    expect(await repo.db.perks(), isEmpty);
    await repo.db.restoreAll(dump);
    await repo.reload();
    expect(repo.libraryPerks.length, 16);
    expect((await repo.db.entriesOn('2026-12-09')).length, 1);
  });
}
