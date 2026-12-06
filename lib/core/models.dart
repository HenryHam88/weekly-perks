import 'dart:convert';
import 'dart:math';

import 'time.dart';

final _rnd = Random.secure();

/// 16 位随机 id。
String newId() => List.generate(16, (_) => _rnd.nextInt(16).toRadixString(16)).join();

int nowMs() => DateTime.now().millisecondsSinceEpoch;

enum ItemType { check, timer, number, rating, time, usage }

const itemTypeNames = {
  ItemType.check: '打卡',
  ItemType.timer: '计时',
  ItemType.number: '数字',
  ItemType.rating: '评分 1–5',
  ItemType.time: '时刻',
  ItemType.usage: 'App 使用',
};

const itemTypeHints = {
  ItemType.check: '做到了就勾一下，比如「饮食健康」',
  ItemType.timer: '记录时长（分钟），可以直接填，也可以开计时',
  ItemType.number: '任意数字加单位，比如俯卧撑次数、舒尔特用时',
  ItemType.rating: '给自己打 1–5 分，比如今天的精力状态',
  ItemType.time: '几点几分，比如入睡、起床时刻',
  ItemType.usage: '自动统计某些 App 的使用时长，设上限或下限',
};

enum TargetOp { none, gte, lte }

enum Agg { sum, last, max, min }

const aggNames = {Agg.sum: '求和', Agg.last: '取最新', Agg.max: '取最大', Agg.min: '取最小'};

T _enumOf<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

/// 词条里的一个项目（打卡项或记录数据）。
class Item {
  String id;
  String perkId;
  int sort;
  ItemType type;
  String title;
  String unit;
  TargetOp op;
  double? target;
  Agg agg;
  Map<String, dynamic> cfg;
  int createdAt;
  int? deletedAt;

  Item({
    String? id,
    required this.perkId,
    this.sort = 0,
    required this.type,
    required this.title,
    this.unit = '',
    this.op = TargetOp.none,
    this.target,
    Agg? agg,
    Map<String, dynamic>? cfg,
    int? createdAt,
    this.deletedAt,
  })  : id = id ?? newId(),
        agg = agg ?? defaultAgg(type),
        cfg = cfg ?? {},
        createdAt = createdAt ?? nowMs();

  static Agg defaultAgg(ItemType t) => switch (t) {
        ItemType.timer => Agg.sum,
        ItemType.number => Agg.sum,
        _ => Agg.last,
      };

  /// 实际使用的汇总方式（计时永远求和；是否、评分、时刻永远取最新）。
  Agg get effectiveAgg => switch (type) {
        ItemType.timer => Agg.sum,
        ItemType.number => agg,
        _ => Agg.last,
      };

  bool get hasTarget => op != TargetOp.none && (type == ItemType.check || target != null);
  bool get needQuestion => cfg['needQuestion'] == true;
  bool get energy => cfg['energy'] == true;
  bool get overnight => cfg['overnight'] == true;
  List<String> get packages => [for (final p in (cfg['packages'] as List?) ?? const []) '$p'];
  String? get groupId => (cfg['groupId'] as String?)?.isEmpty == true ? null : cfg['groupId'] as String?;

  /// 单值类型：同一天只留一条。
  bool get singleValue => type == ItemType.check || type == ItemType.rating || type == ItemType.time;

  /// 这一天是否显示（删除前的日子都显示，新建之前的日子也显示，方便补记）。
  bool existsOn(String day) {
    if (deletedAt == null) return true;
    final (s, _) = Clock.rangeOf(day);
    return deletedAt! > s.millisecondsSinceEpoch;
  }

  /// 这一天是否计入完成度：当天结束前已建好，或者当天有记录（补记）。
  bool countsOn(String day, {bool hasValue = false}) {
    if (!existsOn(day)) return false;
    if (hasValue) return true;
    final (_, e) = Clock.rangeOf(day);
    return createdAt < e.millisecondsSinceEpoch;
  }

  /// 达标条件的文字说明。
  String targetText() {
    if (!hasTarget) return '只记录';
    final t = target ?? 0;
    switch (type) {
      case ItemType.check:
        return '完成';
      case ItemType.timer:
        return '${op == TargetOp.gte ? '≥' : '≤'} ${fmtMinutes(t)}';
      case ItemType.time:
        return '${op == TargetOp.lte ? '不晚于' : '不早于'} ${fmtClock(t)}';
      case ItemType.usage:
        return op == TargetOp.lte ? (t == 0 ? '不用' : '上限 ${fmtMinutes(t)}') : '至少 ${fmtMinutes(t)}';
      case ItemType.rating:
        return '${op == TargetOp.gte ? '≥' : '≤'} $t 分'.replaceAll('.0 分', ' 分');
      case ItemType.number:
        return '${op == TargetOp.gte ? '≥' : '≤'} ${fmtNum(t)}${unit.isEmpty ? '' : ' $unit'}';
    }
  }

  Map<String, Object?> toMap() => {
        'id': id,
        'perk_id': perkId,
        'sort': sort,
        'type': type.name,
        'title': title,
        'unit': unit,
        'target_op': op.name,
        'target': target,
        'agg': agg.name,
        'cfg': jsonEncode(cfg),
        'created_at': createdAt,
        'deleted_at': deletedAt,
      };

  factory Item.fromMap(Map<String, Object?> m) => Item(
        id: m['id'] as String,
        perkId: m['perk_id'] as String,
        sort: (m['sort'] as int?) ?? 0,
        type: _enumOf(ItemType.values, m['type'], ItemType.check),
        title: (m['title'] as String?) ?? '',
        unit: (m['unit'] as String?) ?? '',
        op: _enumOf(TargetOp.values, m['target_op'], TargetOp.none),
        target: (m['target'] as num?)?.toDouble(),
        agg: _enumOf(Agg.values, m['agg'], Agg.sum),
        cfg: _decodeMap(m['cfg']),
        createdAt: (m['created_at'] as int?) ?? 0,
        deletedAt: m['deleted_at'] as int?,
      );

  Item copy() => Item.fromMap(toMap());
}

Map<String, dynamic> _decodeMap(Object? s) {
  if (s is! String || s.isEmpty) return {};
  try {
    final v = jsonDecode(s);
    return v is Map ? v.cast<String, dynamic>() : {};
  } catch (_) {
    return {};
  }
}

String fmtNum(num v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

/// 词条。
class Perk {
  String id;
  String name;
  String icon;
  String goal;
  String source; // template / user / ai
  String? permanentSince;
  String? permanentUntil;
  bool archived;
  String aiReason;
  String aiSources; // JSON [{title,url}]
  int createdAt;
  int updatedAt;
  List<Item> items;

  Perk({
    String? id,
    required this.name,
    this.icon = '⭐',
    this.goal = '',
    this.source = 'user',
    this.permanentSince,
    this.permanentUntil,
    this.archived = false,
    this.aiReason = '',
    this.aiSources = '',
    int? createdAt,
    int? updatedAt,
    List<Item>? items,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs(),
        items = items ?? [];

  List<Item> get liveItems => items.where((i) => i.deletedAt == null).toList()..sort((a, b) => a.sort.compareTo(b.sort));

  List<Item> itemsOn(String day) => items.where((i) => i.existsOn(day)).toList()..sort((a, b) => a.sort.compareTo(b.sort));

  bool permanentIn(String week) =>
      permanentSince != null && permanentSince!.compareTo(week) <= 0 && (permanentUntil == null || permanentUntil!.compareTo(week) > 0);

  /// 当前或将来会永久装备（结算后「下周起」）。
  bool permanentNowOrSoon(String week) => permanentSince != null && (permanentUntil == null || permanentUntil!.compareTo(week) > 0);

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'icon': icon,
        'goal': goal,
        'source': source,
        'permanent_since': permanentSince,
        'permanent_until': permanentUntil,
        'archived': archived ? 1 : 0,
        'ai_reason': aiReason,
        'ai_sources': aiSources,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory Perk.fromMap(Map<String, Object?> m) => Perk(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? '',
        icon: (m['icon'] as String?) ?? '⭐',
        goal: (m['goal'] as String?) ?? '',
        source: (m['source'] as String?) ?? 'user',
        permanentSince: m['permanent_since'] as String?,
        permanentUntil: m['permanent_until'] as String?,
        archived: (m['archived'] as int?) == 1,
        aiReason: (m['ai_reason'] as String?) ?? '',
        aiSources: (m['ai_sources'] as String?) ?? '',
        createdAt: (m['created_at'] as int?) ?? 0,
        updatedAt: (m['updated_at'] as int?) ?? 0,
      );

  List<Map<String, String>> get sources {
    try {
      final l = jsonDecode(aiSources);
      if (l is! List) return const [];
      return [
        for (final x in l)
          if (x is Map && '${x['url'] ?? ''}'.startsWith('http')) {'title': '${x['title'] ?? x['url']}', 'url': '${x['url']}'}
      ];
    } catch (_) {
      return const [];
    }
  }
}

/// 一条记录。
class Entry {
  String id;
  String itemId;
  String perkId;
  String date;
  double value;
  String note;
  String source; // manual / timer / image
  String? sessionId;
  String? imageId;
  int createdAt;
  int updatedAt;

  Entry({
    String? id,
    required this.itemId,
    required this.perkId,
    required this.date,
    required this.value,
    this.note = '',
    this.source = 'manual',
    this.sessionId,
    this.imageId,
    int? createdAt,
    int? updatedAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs();

  Map<String, Object?> toMap() => {
        'id': id,
        'item_id': itemId,
        'perk_id': perkId,
        'date': date,
        'value': value,
        'note': note,
        'source': source,
        'session_id': sessionId,
        'image_id': imageId,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory Entry.fromMap(Map<String, Object?> m) => Entry(
        id: m['id'] as String,
        itemId: m['item_id'] as String,
        perkId: m['perk_id'] as String,
        date: m['date'] as String,
        value: (m['value'] as num?)?.toDouble() ?? 0,
        note: (m['note'] as String?) ?? '',
        source: (m['source'] as String?) ?? 'manual',
        sessionId: m['session_id'] as String?,
        imageId: m['image_id'] as String?,
        createdAt: (m['created_at'] as int?) ?? 0,
        updatedAt: (m['updated_at'] as int?) ?? 0,
      );
}

const sourceNames = {'manual': '手动', 'timer': '计时', 'image': '截图', 'usage': '自动统计'};

/// 一次专注 / 精力计时。
class Session {
  String id;
  String? itemId;
  String perkId;
  String date;
  int startMs;
  int endMs;
  String question;
  String domain;
  String answer;
  String status; // solved / partial / unsolved / none
  int createdAt;

  Session({
    String? id,
    this.itemId,
    required this.perkId,
    required this.date,
    required this.startMs,
    required this.endMs,
    this.question = '',
    this.domain = '',
    this.answer = '',
    this.status = 'none',
    int? createdAt,
  })  : id = id ?? newId(),
        createdAt = createdAt ?? nowMs();

  double get minutes => (endMs - startMs) / 60000.0;

  Map<String, Object?> toMap() => {
        'id': id,
        'item_id': itemId,
        'perk_id': perkId,
        'date': date,
        'start_ms': startMs,
        'end_ms': endMs,
        'minutes': minutes,
        'question': question,
        'domain': domain,
        'answer': answer,
        'status': status,
        'created_at': createdAt,
      };

  factory Session.fromMap(Map<String, Object?> m) => Session(
        id: m['id'] as String,
        itemId: m['item_id'] as String?,
        perkId: (m['perk_id'] as String?) ?? '',
        date: m['date'] as String,
        startMs: (m['start_ms'] as int?) ?? 0,
        endMs: (m['end_ms'] as int?) ?? 0,
        question: (m['question'] as String?) ?? '',
        domain: (m['domain'] as String?) ?? '',
        answer: (m['answer'] as String?) ?? '',
        status: (m['status'] as String?) ?? 'none',
        createdAt: (m['created_at'] as int?) ?? 0,
      );
}

const sessionStatusNames = {'solved': '已解决', 'partial': '部分解决', 'unsolved': '没答出来', 'none': '—'};

/// 一周的计划与结算。
class WeekPlan {
  String week;
  String? perkId;
  String? startDate;
  bool settled;
  int? settledAt;
  String? decision; // permanent / end / skip
  String? nextPerkId;
  String aiComment;
  String snapshot;

  WeekPlan({
    required this.week,
    this.perkId,
    this.startDate,
    this.settled = false,
    this.settledAt,
    this.decision,
    this.nextPerkId,
    this.aiComment = '',
    this.snapshot = '',
  });

  Map<String, Object?> toMap() => {
        'week': week,
        'perk_id': perkId,
        'start_date': startDate,
        'settled': settled ? 1 : 0,
        'settled_at': settledAt,
        'decision': decision,
        'next_perk_id': nextPerkId,
        'ai_comment': aiComment,
        'snapshot': snapshot,
      };

  factory WeekPlan.fromMap(Map<String, Object?> m) => WeekPlan(
        week: m['week'] as String,
        perkId: m['perk_id'] as String?,
        startDate: m['start_date'] as String?,
        settled: (m['settled'] as int?) == 1,
        settledAt: m['settled_at'] as int?,
        decision: m['decision'] as String?,
        nextPerkId: m['next_perk_id'] as String?,
        aiComment: (m['ai_comment'] as String?) ?? '',
        snapshot: (m['snapshot'] as String?) ?? '',
      );
}

/// AI 推荐的一个词条。
class Rec {
  String id;
  String date;
  Map<String, dynamic> spec;
  bool web;
  String status; // new / added / dismissed
  int createdAt;
  Rec({String? id, required this.date, required this.spec, this.web = false, this.status = 'new', int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? nowMs();

  String get name => '${spec['name'] ?? ''}';
  String get reason => '${spec['reason'] ?? ''}';

  Map<String, Object?> toMap() => {
        'id': id,
        'date': date,
        'json': jsonEncode(spec),
        'web': web ? 1 : 0,
        'status': status,
        'created_at': createdAt,
      };

  factory Rec.fromMap(Map<String, Object?> m) => Rec(
        id: m['id'] as String,
        date: m['date'] as String,
        spec: _decodeMap(m['json']),
        web: (m['web'] as int?) == 1,
        status: (m['status'] as String?) ?? 'new',
        createdAt: (m['created_at'] as int?) ?? 0,
      );
}

/// App 分组（比如「短视频」= 抖音 + 快手 + 小红书）。
class AppGroup {
  String id;
  String name;
  List<String> packages;
  AppGroup({String? id, required this.name, List<String>? packages})
      : id = id ?? newId(),
        packages = packages ?? [];

  Map<String, Object?> toMap() => {'id': id, 'name': name, 'packages': jsonEncode(packages)};
  factory AppGroup.fromMap(Map<String, Object?> m) => AppGroup(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? '',
        packages: [
          for (final p in (() {
            try {
              return jsonDecode((m['packages'] as String?) ?? '[]') as List;
            } catch (_) {
              return const [];
            }
          })())
            '$p'
        ],
      );
}

/// 截图记录。
class ImageRec {
  String id;
  String path;
  String sha1;
  String result;
  int createdAt;
  ImageRec({String? id, required this.path, required this.sha1, this.result = '', int? createdAt})
      : id = id ?? newId(),
        createdAt = createdAt ?? nowMs();
  Map<String, Object?> toMap() => {'id': id, 'path': path, 'sha1': sha1, 'result': result, 'created_at': createdAt};
  factory ImageRec.fromMap(Map<String, Object?> m) => ImageRec(
      id: m['id'] as String,
      path: (m['path'] as String?) ?? '',
      sha1: (m['sha1'] as String?) ?? '',
      result: (m['result'] as String?) ?? '',
      createdAt: (m['created_at'] as int?) ?? 0);
}
