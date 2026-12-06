import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';
import 'spec.dart';
import 'templates.dart';
import 'time.dart';

/// 本地数据库（SQLite）。
class Db {
  final Database db;
  Db(this.db);

  static const version = 1;
  static const tables = [
    'perks',
    'items',
    'weeks',
    'entries',
    'sessions',
    'images',
    'usage_daily',
    'app_groups',
    'recs',
    'notif_log',
  ];

  static Future<Db> open({String? path, DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final dbPath =
        path ?? p.join(await f.getDatabasesPath(), 'weekly_perks.db');
    final d = await f.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: version,
        onCreate: (d, v) => createSchema(d),
        onConfigure: (d) => d.execute('PRAGMA foreign_keys = OFF'),
      ),
    );
    return Db(d);
  }

  static Future<void> createSchema(DatabaseExecutor d) async {
    await d.execute('''CREATE TABLE perks(id TEXT PRIMARY KEY, name TEXT, icon TEXT, goal TEXT, source TEXT,
      permanent_since TEXT, permanent_until TEXT, archived INTEGER DEFAULT 0, ai_reason TEXT, ai_sources TEXT,
      created_at INTEGER, updated_at INTEGER)''');
    await d.execute(
      '''CREATE TABLE items(id TEXT PRIMARY KEY, perk_id TEXT, sort INTEGER, type TEXT, title TEXT, unit TEXT,
      target_op TEXT, target REAL, agg TEXT, cfg TEXT, created_at INTEGER, deleted_at INTEGER)''',
    );
    await d.execute('CREATE INDEX idx_items_perk ON items(perk_id)');
    await d.execute(
      '''CREATE TABLE weeks(week TEXT PRIMARY KEY, perk_id TEXT, start_date TEXT, settled INTEGER DEFAULT 0,
      settled_at INTEGER, decision TEXT, next_perk_id TEXT, ai_comment TEXT, snapshot TEXT)''',
    );
    await d.execute(
      '''CREATE TABLE entries(id TEXT PRIMARY KEY, item_id TEXT, perk_id TEXT, date TEXT, value REAL, note TEXT,
      source TEXT, session_id TEXT, image_id TEXT, created_at INTEGER, updated_at INTEGER)''',
    );
    await d.execute('CREATE INDEX idx_entries_date ON entries(date)');
    await d.execute('CREATE INDEX idx_entries_item ON entries(item_id, date)');
    await d.execute(
      '''CREATE TABLE sessions(id TEXT PRIMARY KEY, item_id TEXT, perk_id TEXT, date TEXT, start_ms INTEGER, end_ms INTEGER,
      minutes REAL, question TEXT, domain TEXT, answer TEXT, status TEXT, created_at INTEGER)''',
    );
    await d.execute('CREATE INDEX idx_sessions_date ON sessions(date)');
    await d.execute(
      'CREATE TABLE images(id TEXT PRIMARY KEY, path TEXT, sha1 TEXT, result TEXT, created_at INTEGER)',
    );
    await d.execute(
      'CREATE TABLE usage_daily(date TEXT, package TEXT, minutes REAL, PRIMARY KEY(date, package))',
    );
    await d.execute(
      'CREATE TABLE app_groups(id TEXT PRIMARY KEY, name TEXT, packages TEXT)',
    );
    await d.execute(
      'CREATE TABLE recs(id TEXT PRIMARY KEY, date TEXT, json TEXT, web INTEGER, status TEXT, created_at INTEGER)',
    );
    await d.execute(
      'CREATE TABLE notif_log(date TEXT, item_id TEXT, kind TEXT, PRIMARY KEY(date, item_id, kind))',
    );
  }

  // ---------------- 词条 ----------------

  Future<List<Perk>> perks({bool includeArchived = false}) async {
    final rows = await db.query(
      'perks',
      where: includeArchived ? null : 'archived = 0',
      orderBy: 'created_at',
    );
    final items = await db.query('items', orderBy: 'sort');
    final byPerk = <String, List<Item>>{};
    for (final r in items) {
      final it = Item.fromMap(r);
      byPerk.putIfAbsent(it.perkId, () => []).add(it);
    }
    return [
      for (final r in rows) Perk.fromMap(r)..items = byPerk[r['id']] ?? [],
    ];
  }

  Future<Perk?> perk(String id) async {
    final r = await db.query('perks', where: 'id = ?', whereArgs: [id]);
    if (r.isEmpty) return null;
    final items = await db.query(
      'items',
      where: 'perk_id = ?',
      whereArgs: [id],
      orderBy: 'sort',
    );
    return Perk.fromMap(r.first)
      ..items = [for (final i in items) Item.fromMap(i)];
  }

  /// 保存词条和它的项目。项目被移除时：有记录就软删除，没有就真删除。
  Future<void> savePerk(Perk perk) async {
    perk.updatedAt = nowMs();
    await db.transaction((t) async {
      await t.insert(
        'perks',
        perk.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final old = await t.query(
        'items',
        columns: ['id'],
        where: 'perk_id = ?',
        whereArgs: [perk.id],
      );
      final keep = {for (final i in perk.items) i.id};
      for (final o in old) {
        final id = o['id'] as String;
        if (keep.contains(id)) continue;
        final n =
            Sqflite.firstIntValue(
              await t.rawQuery(
                'SELECT COUNT(*) FROM entries WHERE item_id = ?',
                [id],
              ),
            ) ??
            0;
        if (n > 0) {
          await t.update(
            'items',
            {'deleted_at': nowMs()},
            where: 'id = ? AND deleted_at IS NULL',
            whereArgs: [id],
          );
        } else {
          await t.delete('items', where: 'id = ?', whereArgs: [id]);
        }
      }
      for (final i in perk.items) {
        i.perkId = perk.id;
        await t.insert(
          'items',
          i.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<int> entryCountOfPerk(String perkId) async =>
      Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM entries WHERE perk_id = ?', [
          perkId,
        ]),
      ) ??
      0;

  /// 删除词条：有记录 → 归档；没有 → 真删除。返回 true 表示归档。
  Future<bool> deletePerk(String id) async {
    final n = await entryCountOfPerk(id);
    if (n > 0) {
      await db.update(
        'perks',
        {'archived': 1, 'updated_at': nowMs()},
        where: 'id = ?',
        whereArgs: [id],
      );
      return true;
    }
    await db.delete('items', where: 'perk_id = ?', whereArgs: [id]);
    await db.delete('perks', where: 'id = ?', whereArgs: [id]);
    return false;
  }

  Future<void> seedTemplates() async {
    final n =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM perks'),
        ) ??
        0;
    if (n > 0) return;
    var t = nowMs() - templateSpecs.length;
    for (final s in templateSpecs) {
      final r = perkFromSpec(s, source: 'template');
      final perk = r.perk;
      if (perk == null) continue;
      perk.createdAt = t;
      // 模板项目的创建时间设得很早，补记历史时也计入
      for (final i in perk.items) {
        i.createdAt = 0;
      }
      t++;
      await savePerk(perk);
    }
  }

  // ---------------- 周 ----------------

  Future<WeekPlan> week(String week) async {
    final r = await db.query('weeks', where: 'week = ?', whereArgs: [week]);
    return r.isEmpty ? WeekPlan(week: week) : WeekPlan.fromMap(r.first);
  }

  Future<List<WeekPlan>> weeks() async => [
    for (final r in await db.query('weeks', orderBy: 'week'))
      WeekPlan.fromMap(r),
  ];

  Future<void> saveWeek(WeekPlan w) => db.insert(
    'weeks',
    w.toMap(),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  // ---------------- 记录 ----------------

  Future<List<Entry>> entriesOn(String day) async => [
    for (final r in await db.query(
      'entries',
      where: 'date = ?',
      whereArgs: [day],
      orderBy: 'created_at',
    ))
      Entry.fromMap(r),
  ];

  Future<List<Entry>> entriesBetween(String from, String to) async => [
    for (final r in await db.query(
      'entries',
      where: 'date >= ? AND date <= ?',
      whereArgs: [from, to],
      orderBy: 'date, created_at',
    ))
      Entry.fromMap(r),
  ];

  Future<List<Entry>> entriesOfItem(String itemId) async => [
    for (final r in await db.query(
      'entries',
      where: 'item_id = ?',
      whereArgs: [itemId],
      orderBy: 'date, created_at',
    ))
      Entry.fromMap(r),
  ];

  Future<void> saveEntry(Entry e) async {
    e.updatedAt = nowMs();
    await db.insert(
      'entries',
      e.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 单值项目：替换当天所有记录为这一条。
  Future<void> replaceEntries(Entry e) async {
    await db.transaction((t) async {
      await t.delete(
        'entries',
        where: 'item_id = ? AND date = ? AND session_id IS NULL',
        whereArgs: [e.itemId, e.date],
      );
      e.updatedAt = nowMs();
      await t.insert('entries', e.toMap());
    });
  }

  Future<void> deleteEntry(String id) async {
    final r = await db.query(
      'entries',
      columns: ['session_id'],
      where: 'id = ?',
      whereArgs: [id],
    );
    await db.delete('entries', where: 'id = ?', whereArgs: [id]);
    final sid = r.isEmpty ? null : r.first['session_id'] as String?;
    if (sid != null) {
      await db.delete('sessions', where: 'id = ?', whereArgs: [sid]);
    }
  }

  Future<void> clearItemDay(String itemId, String day) => db.delete(
    'entries',
    where: 'item_id = ? AND date = ? AND session_id IS NULL',
    whereArgs: [itemId, day],
  );

  Future<int> lastEntryUpdate(String from, String to) async =>
      Sqflite.firstIntValue(
        await db.rawQuery(
          'SELECT MAX(updated_at) FROM entries WHERE date >= ? AND date <= ?',
          [from, to],
        ),
      ) ??
      0;

  Future<List<String>> daysWithEntries() async => [
    for (final r in await db.rawQuery(
      'SELECT DISTINCT date FROM entries ORDER BY date DESC',
    ))
      r['date'] as String,
  ];

  // ---------------- 计时 ----------------

  Future<void> saveSession(Session s, {required double minutes}) async {
    await db.transaction((t) async {
      await t.insert(
        'sessions',
        s.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await t.delete('entries', where: 'session_id = ?', whereArgs: [s.id]);
      if (s.itemId != null) {
        await t.insert(
          'entries',
          Entry(
            itemId: s.itemId!,
            perkId: s.perkId,
            date: s.date,
            value: double.parse(minutes.toStringAsFixed(1)),
            source: 'timer',
            sessionId: s.id,
          ).toMap(),
        );
      }
    });
  }

  Future<List<Session>> sessions({
    String? from,
    bool energyOnly = false,
    Set<String>? itemIds,
  }) async {
    final rows = await db.query(
      'sessions',
      where: from == null ? null : 'date >= ?',
      whereArgs: from == null ? null : [from],
      orderBy: 'start_ms',
    );
    var l = [for (final r in rows) Session.fromMap(r)];
    if (itemIds != null) {
      l = l
          .where((s) => s.itemId != null && itemIds.contains(s.itemId))
          .toList();
    }
    return l;
  }

  Future<void> deleteSession(String id) async {
    await db.delete('entries', where: 'session_id = ?', whereArgs: [id]);
    await db.delete('sessions', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateSessionNotes(
    String id, {
    required String answer,
    required String status,
  }) => db.update(
    'sessions',
    {'answer': answer, 'status': status},
    where: 'id = ?',
    whereArgs: [id],
  );

  // ---------------- 截图 ----------------

  Future<ImageRec?> imageBySha(String sha) async {
    final r = await db.query(
      'images',
      where: 'sha1 = ?',
      whereArgs: [sha],
      orderBy: 'created_at DESC',
      limit: 1,
    );
    return r.isEmpty ? null : ImageRec.fromMap(r.first);
  }

  Future<ImageRec?> image(String id) async {
    final r = await db.query('images', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : ImageRec.fromMap(r.first);
  }

  Future<void> saveImage(ImageRec i) => db.insert(
    'images',
    i.toMap(),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  // ---------------- 使用时长 ----------------

  Future<void> saveUsage(String day, Map<String, double> minutes) async {
    final b = db.batch();
    b.delete('usage_daily', where: 'date = ?', whereArgs: [day]);
    for (final e in minutes.entries) {
      if (e.value < 0.05) continue;
      b.insert('usage_daily', {
        'date': day,
        'package': e.key,
        'minutes': e.value,
      });
    }
    await b.commit(noResult: true);
  }

  Future<Map<String, double>> usageOn(String day) async => {
    for (final r in await db.query(
      'usage_daily',
      where: 'date = ?',
      whereArgs: [day],
    ))
      r['package'] as String: (r['minutes'] as num).toDouble(),
  };

  Future<bool> hasUsage(String day) async =>
      (Sqflite.firstIntValue(
            await db.rawQuery(
              'SELECT COUNT(*) FROM usage_daily WHERE date = ?',
              [day],
            ),
          ) ??
          0) >
      0;

  // ---------------- App 分组 ----------------

  Future<List<AppGroup>> groups() async => [
    for (final r in await db.query('app_groups', orderBy: 'name'))
      AppGroup.fromMap(r),
  ];
  Future<void> saveGroup(AppGroup g) => db.insert(
    'app_groups',
    g.toMap(),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );
  Future<void> deleteGroup(String id) =>
      db.delete('app_groups', where: 'id = ?', whereArgs: [id]);

  // ---------------- AI 推荐 ----------------

  Future<List<Rec>> recs({int days = 7}) async {
    final from = Clock.addDays(Clock.today(), -days);
    return [
      for (final r in await db.query(
        'recs',
        where: 'date >= ? AND status != ?',
        whereArgs: [from, 'dismissed'],
        orderBy: 'created_at DESC',
      ))
        Rec.fromMap(r),
    ];
  }

  Future<void> saveRec(Rec r) => db.insert(
    'recs',
    r.toMap(),
    conflictAlgorithm: ConflictAlgorithm.replace,
  );

  // ---------------- 提醒去重 ----------------

  /// 返回 true 表示这次是第一次（应该提醒）。
  Future<bool> wasNotified(String day, String itemId, String kind) async =>
      (await db.query(
        'notif_log',
        where: 'date = ? AND item_id = ? AND kind = ?',
        whereArgs: [day, itemId, kind],
        limit: 1,
      )).isNotEmpty;

  Future<bool> markNotified(String day, String itemId, String kind) async {
    final r = await db.insert('notif_log', {
      'date': day,
      'item_id': itemId,
      'kind': kind,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    return r > 0;
  }

  // ---------------- 备份 ----------------

  Future<Map<String, List<Map<String, Object?>>>> dumpAll() async => {
    for (final t in tables) t: await db.query(t),
  };

  Future<void> restoreAll(Map<String, dynamic> data) async {
    await db.transaction((t) async {
      for (final name in tables) {
        await t.delete(name);
        final rows = data[name];
        if (rows is! List) continue;
        for (final r in rows) {
          if (r is Map) {
            await t.insert(
              name,
              r.cast<String, Object?>(),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }
    });
  }
}
