import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:http/http.dart' as http;

import '../core/models.dart' show newId;
import '../core/time.dart';
import 'ai/channels.dart';
import 'ai/chat_runner.dart' show WebToolsContext;
import 'ai/migrate_v011.dart';
import 'ai/search/search.dart';

export 'ai/migrate_v011.dart' show ModelRef;

/// 设置：普通项存 SharedPreferences，API 密钥存系统安全存储。
class Settings {
  final SharedPreferences prefs;
  final FlutterSecureStorage secure;
  Settings(this.prefs, this.secure);

  static Future<Settings> load() async {
    final s = Settings(await SharedPreferences.getInstance(), const FlutterSecureStorage());
    await s._init();
    return s;
  }

  /// 渠道 API Key（安全存储 `channel_key_<id>`）与搜索服务 Key（`search_key_<id>`）的内存缓存。
  final Map<String, String> _channelKeys = {};
  final Map<String, String> _searchKeys = {};

  Future<String> _readSecure(String k) async {
    try {
      return await secure.read(key: k) ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> _writeSecure(String k, String v) async {
    try {
      if (v.isEmpty) {
        await secure.delete(key: k);
      } else {
        await secure.write(key: k, value: v);
      }
    } catch (_) {}
  }

  Future<void> _init() async {
    if (!prefs.containsKey('channels')) {
      if (prefs.containsKey('providers')) {
        await _migrateLegacy();
      } else {
        await _saveChannelsConfig([], {});
        await saveSearchServices(defaultSearchServices());
      }
    }
    await _ensureChannelDefaults();
    for (final c in channels) {
      _channelKeys[c.id] = await _readSecure('channel_key_${c.id}');
    }
    for (final s in searchServices) {
      _searchKeys[s.id] = await _readSecure('search_key_${s.id}');
    }
    Clock.dayStartHour = dayStartHour;
  }

  /// 首次使用：没有 DeepSeek 渠道时自动建一个（Proma listChannels 的做法：预设模型、未启用、没有 Key）；
  /// 并执行尚未应用的一次性模型候选更新。
  Future<void> _ensureChannelDefaults() async {
    final cfg = _channelsConfig();
    final list = cfg.$1;
    final applied = cfg.$2;
    var changed = false;
    final hasDeepSeek = list.any((c) => c.provider == 'deepseek' || c.baseUrl.contains('api.deepseek.com'));
    if (!hasDeepSeek) {
      final ch = Channel(
        id: newId(),
        name: 'DeepSeek',
        provider: 'deepseek',
        baseUrl: providerDefaultUrls['deepseek']!,
        models: providerChangePresetModels('deepseek'),
        enabled: false,
      );
      list.add(ch);
      changed = true;
      if (featureModel(LlmUse.general) == null) await setFeatureModel(LlmUse.general, ModelRef(ch.id, 'deepseek-v4-flash'));
      if (featureModel(LlmUse.vision) == null) await setFeatureModel(LlmUse.vision, ModelRef(ch.id, 'deepseek-v4-flash-vision-exp'));
    }
    if (applyPresetModelCandidateUpdates(list, applied)) changed = true;
    if (changed) await _saveChannelsConfig(list, applied);
    if (!prefs.containsKey('search_services')) await saveSearchServices(defaultSearchServices());
  }

  /// v0.1.1 → v0.1.2：服务商 → 渠道，三个用途 → 整理 / 识图两个功能模型，旧联网槽位 → DeepSeek 搜索服务（能转的话）。
  Future<void> _migrateLegacy() async {
    final oldKeys = <String, String>{};
    try {
      for (final x in jsonDecode(prefs.getString('providers') ?? '[]') as List) {
        final id = '${(x as Map)['id']}';
        oldKeys[id] = await _readSecure('key_$id');
      }
    } catch (_) {}
    final r = migrateV011(
      providersJson: prefs.getString('providers'),
      oldKeys: oldKeys,
      useGeneral: prefs.getString('use_general'),
      useVision: prefs.getString('use_vision'),
      useWeb: prefs.getString('use_web'),
      webCfg: prefs.getString('web_cfg'),
      reasoningJson: prefs.getString('llm_reasoning'),
      services: defaultSearchServices(),
    );
    for (final e in r.channelKeys.entries) {
      await _writeSecure('channel_key_${e.key}', e.value);
    }
    for (final e in r.searchKeys.entries) {
      await _writeSecure('search_key_${e.key}', e.value);
    }
    await _saveChannelsConfig(r.channels, {});
    await saveSearchServices(r.services);
    for (final e in r.features.entries) {
      await prefs.setString('feature_${e.key}', jsonEncode(e.value.toJson()));
    }
    if (r.thinking.isNotEmpty) await prefs.setString('feature_thinking', jsonEncode(r.thinking));
    await prefs.setBool('rec_web', r.recWeb);
    if (r.notice != null) await prefs.setString('migration_notice', r.notice!);
    // 旧字段保留不删（和 Proma 迁移一样），方便回退；旧 Key 也保留在原位置
  }

  // ---------- 渠道 ----------

  (List<Channel>, Set<String>) _channelsConfig() {
    try {
      final j = jsonDecode(prefs.getString('channels') ?? '{}');
      final m = j is Map ? j : const {};
      return (
        [
          for (final c in (m['channels'] as List?) ?? const [])
            if (c is Map) Channel.fromJson(c),
        ],
        {for (final x in (m['appliedPresetModelUpdates'] as List?) ?? const []) '$x'},
      );
    } catch (_) {
      return ([], {});
    }
  }

  Future<void> _saveChannelsConfig(List<Channel> l, Set<String> applied) => prefs.setString(
    'channels',
    jsonEncode({
      'version': 1,
      'appliedPresetModelUpdates': applied.toList(),
      'channels': [for (final c in l) c.toJson()],
    }),
  );

  List<Channel> get channels => _channelsConfig().$1;

  Future<void> saveChannels(List<Channel> l) => _saveChannelsConfig(l, _channelsConfig().$2);

  Channel? channelById(String? id) {
    for (final c in channels) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// 新增或更新（按 id）。
  Future<void> upsertChannel(Channel c) {
    final l = channels;
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    final i = l.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      l[i] = c;
    } else {
      l.add(c);
    }
    return saveChannels(l);
  }

  /// 删除渠道；选了它的功能清空（Proma：默认模型所在渠道被删就清掉）。
  Future<void> removeChannel(String id) async {
    await saveChannels(channels.where((c) => c.id != id).toList());
    await setChannelKey(id, '');
    for (final u in LlmUse.values) {
      if (featureModel(u)?.channelId == id) await setFeatureModel(u, null);
    }
  }

  String channelKey(String id) => _channelKeys[id] ?? '';

  Future<void> setChannelKey(String id, String key) async {
    _channelKeys[id] = key.trim();
    await _writeSecure('channel_key_$id', key.trim());
  }

  /// 已启用的官方 DeepSeek 渠道的 Key（官方 DeepSeek 搜索服务没单独填 Key 时复用）。
  String officialDeepSeekChannelKey() {
    for (final c in channels) {
      if (!c.enabled || c.provider != 'deepseek' || !isOfficialDeepSeekUrl(c.baseUrl)) continue;
      final k = channelKey(c.id);
      if (k.isNotEmpty) return k;
    }
    return '';
  }

  // ---------- 搜索服务 ----------

  List<SearchServiceStored> get searchServices {
    try {
      return [
        for (final x in jsonDecode(prefs.getString('search_services') ?? '[]') as List)
          if (x is Map) SearchServiceStored.fromJson(x),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSearchServices(List<SearchServiceStored> l) => prefs.setString('search_services', jsonEncode([for (final s in l) s.toJson()]));

  String searchKey(String id) => _searchKeys[id] ?? '';

  Future<void> setSearchKey(String id, String key) async {
    _searchKeys[id] = key.trim();
    await _writeSecure('search_key_$id', key.trim());
  }

  Future<void> removeSearchService(String id) async {
    await saveSearchServices(searchServices.where((s) => s.id != id).toList());
    await setSearchKey(id, '');
  }

  String newSearchServiceId(String kind) => '$kind-${newId().substring(0, 6)}';

  ResolvedSearchService? resolveSearch(SearchServiceStored s) => resolveService(s, searchKey(s.id), officialDeepSeekChannelKey());

  /// 参与搜索的服务（已启用且配置完整），按顺序。
  List<ResolvedSearchService> resolveSearchChain() => [
    for (final s in searchServices)
      if (s.enabled) ?resolveSearch(s),
  ];

  List<DeepSeekFetchEndpoint> deepseekFetchChain() => [
    for (final s in searchServices)
      if (s.enabled && s.kind == 'deepseek')
        if (resolveSearch(s) case final r?) DeepSeekFetchEndpoint(id: r.id, key: r.key, baseUrl: r.baseUrl, label: r.label),
  ];

  /// 联网工具执行上下文；搜索 / 抓取每发一次 HTTP 请求记一次「联网」调用。
  WebToolsContext webContext(http.Client client) =>
      WebToolsContext(resolveSearchChain(), deepseekFetchChain(), WebHttp(client, onRequest: () => bumpCall('search')));

  // ---------- 功能模型 ----------

  ModelRef? featureModel(LlmUse u) {
    try {
      return ModelRef.fromJson(jsonDecode(prefs.getString('feature_${u.name}') ?? 'null'));
    } catch (_) {
      return null;
    }
  }

  Future<void> setFeatureModel(LlmUse u, ModelRef? r) =>
      r == null ? prefs.remove('feature_${u.name}') : prefs.setString('feature_${u.name}', jsonEncode(r.toJson()));

  Map<String, dynamic> _thinkingMap() {
    try {
      return (jsonDecode(prefs.getString('feature_thinking') ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  /// 功能的思考档位；没设过时用模型声明的默认档位，再没有就关闭（和 Proma Chat 一样默认不思考）。
  String featureThinking(LlmUse u) {
    final v = _thinkingMap()[u.name];
    if (v is String && v.isNotEmpty) return v;
    final t = client(u);
    return t?.modelInfo.thinking?.defaultLevel ?? 'off';
  }

  Future<void> setFeatureThinking(LlmUse u, String? level) {
    final m = _thinkingMap();
    if (level == null) {
      m.remove(u.name);
    } else {
      m[u.name] = level;
    }
    return prefs.setString('feature_thinking', jsonEncode(m));
  }

  /// 每日推荐时让模型联网（Proma Chat 的地球开关）。
  bool get recWeb => prefs.getBool('rec_web') ?? true;
  set recWeb(bool v) => prefs.setBool('rec_web', v);

  /// 升级时的一次性提示（显示后清掉）。
  String? get migrationNotice => prefs.getString('migration_notice');
  Future<void> clearMigrationNotice() => prefs.remove('migration_notice');

  /// 功能可用时返回渠道 + 模型 + Key；否则返回 null，并在 [why] 里写原因。
  /// （Proma assertEnabledModelForChannel：渠道存在且已启用、模型已启用）
  FeatureTarget? client(LlmUse u, {List<String>? why}) {
    final r = featureModel(u);
    final ch = channelById(r?.channelId);
    if (r == null || ch == null) {
      why?.add('还没给「${llmUseNames[u]}」选模型，请到「我的 → AI 模型」设置');
      return null;
    }
    if (!ch.enabled) {
      why?.add('渠道「${ch.name}」未启用，请到「我的 → AI 模型」打开');
      return null;
    }
    final m = ch.model(r.modelId);
    if (m == null || !m.enabled) {
      why?.add('模型「${r.modelId}」未在渠道「${ch.name}」中启用，请到「我的 → AI 模型」检查');
      return null;
    }
    final key = channelKey(ch.id);
    if (key.isEmpty) {
      why?.add('${ch.name} 还没有填写 API Key，请到「我的 → AI 模型」填写');
      return null;
    }
    return FeatureTarget(ch, m, key);
  }

  /// 识图功能选的模型能不能看图（模型上的「能看图」标记）。
  bool modelCanSee(LlmUse u) => client(u)?.modelInfo.vision ?? false;

  String choiceLabel(LlmUse u) {
    final r = featureModel(u);
    final ch = channelById(r?.channelId);
    if (r == null || ch == null) return '未设置';
    return '${ch.name} · ${ch.model(r.modelId)?.name ?? r.modelId}';
  }

  // ---------- 调用次数（按天、按用途；只在本机计数） ----------

  Map<String, dynamic> _callMap() {
    try {
      return (jsonDecode(prefs.getString('ai_calls') ?? '{}') as Map).cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  /// 记一次请求。[use]：general / vision / search / test（旧版还有 web）。
  /// 前台和后台是两个 isolate，各有各的缓存，所以先 reload 再写。
  Future<void> bumpCall(String use) async {
    try {
      await prefs.reload();
    } catch (_) {}
    final m = _callMap();
    final day = Clock.today();
    final d = ((m[day] as Map?) ?? {}).cast<String, dynamic>();
    d[use] = ((d[use] as num?) ?? 0).toInt() + 1;
    m[day] = d;
    final keep = m.keys.toList()..sort();
    while (keep.length > 14) {
      m.remove(keep.removeAt(0));
    }
    await prefs.setString('ai_calls', jsonEncode(m));
  }

  /// 某天各用途的调用次数。
  Map<String, int> callsOn(String day) {
    final d = _callMap()[day];
    if (d is! Map) return {};
    return {for (final e in d.entries) '${e.key}': (e.value as num).toInt()};
  }

  int callsTotal(String day) => callsOn(day).values.fold(0, (a, b) => a + b);

  /// 最近 [days] 天（含今天）的总次数。
  int callsRecent(int days) {
    final today = Clock.today();
    var n = 0;
    for (var i = 0; i < days; i++) {
      n += callsTotal(Clock.addDays(today, -i));
    }
    return n;
  }

  // ---------- 时间与提醒 ----------

  int get dayStartHour => prefs.getInt('day_start_hour') ?? 0;
  set dayStartHour(int h) {
    prefs.setInt('day_start_hour', h);
    Clock.dayStartHour = h;
  }

  /// 每天完成多少算达标（0.5–1.0）。
  double get threshold => prefs.getDouble('threshold') ?? 0.8;
  set threshold(double v) => prefs.setDouble('threshold', v);

  String? get firstWeek => prefs.getString('first_week');
  set firstWeek(String? w) => w == null ? prefs.remove('first_week') : prefs.setString('first_week', w);

  /// 第一次使用的那天（统计从这天算起）。
  String? get firstDay => prefs.getString('first_day');
  set firstDay(String? d) => d == null ? prefs.remove('first_day') : prefs.setString('first_day', d);

  int get settleHour => prefs.getInt('settle_hour') ?? 18;
  int get settleNotifyHour => prefs.getInt('settle_notify_hour') ?? 20;
  set settleNotifyHour(int h) => prefs.setInt('settle_notify_hour', h);

  bool get recEnabled => prefs.getBool('rec_enabled') ?? true;
  set recEnabled(bool v) => prefs.setBool('rec_enabled', v);
  int get recHour => prefs.getInt('rec_hour') ?? 7;
  int get recMinute => prefs.getInt('rec_minute') ?? 0;
  void setRecTime(int h, int m) {
    prefs.setInt('rec_hour', h);
    prefs.setInt('rec_minute', m);
  }

  int get recCount => prefs.getInt('rec_count') ?? 3;
  set recCount(int v) => prefs.setInt('rec_count', v);

  String get lastRecDay => prefs.getString('last_rec_day') ?? '';
  String get lastRecStatus => prefs.getString('last_rec_status') ?? '';
  Future<void> setRecRun(String day, String status, {bool done = true}) async {
    if (done) await prefs.setString('last_rec_day', day);
    await prefs.setString('last_rec_status', status);
  }

  bool get eveningRemind => prefs.getBool('evening_remind') ?? true;
  set eveningRemind(bool v) => prefs.setBool('evening_remind', v);
  int get eveningHour => prefs.getInt('evening_hour') ?? 21;
  set eveningHour(int v) => prefs.setInt('evening_hour', v);

  bool get usageNotify => prefs.getBool('usage_notify') ?? true;
  set usageNotify(bool v) => prefs.setBool('usage_notify', v);

  bool get onboardingDone => prefs.getBool('onboarding_done') ?? false;
  set onboardingDone(bool v) => prefs.setBool('onboarding_done', v);

  List<String> get domains => prefs.getStringList('domains') ?? const ['Python', '英语', '数学', '物理', '机器学习', '阅读', '其他'];
  set domains(List<String> l) => prefs.setStringList('domains', l);

  // ---------- 正在进行的计时（应用被杀也不丢） ----------

  Map<String, dynamic>? get runningTimer {
    final s = prefs.getString('running_timer');
    if (s == null) return null;
    try {
      return (jsonDecode(s) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> setRunningTimer(Map<String, dynamic>? v) async =>
      v == null ? await prefs.remove('running_timer') : await prefs.setString('running_timer', jsonEncode(v));

  // ---------- 备份 ----------

  static const backupKeys = [
    'channels',
    'search_services',
    'feature_general',
    'feature_vision',
    'feature_thinking',
    'rec_web',
    'day_start_hour',
    'threshold',
    'first_week',
    'first_day',
    'settle_notify_hour',
    'rec_enabled',
    'rec_hour',
    'rec_minute',
    'rec_count',
    'evening_remind',
    'evening_hour',
    'usage_notify',
    'onboarding_done',
    'domains',
  ];

  Map<String, Object?> dump({bool withKeys = false}) => {
    for (final k in backupKeys)
      if (prefs.get(k) != null) k: prefs.get(k),
    if (withKeys)
      '_api_keys': {
        for (final e in _channelKeys.entries)
          if (e.value.isNotEmpty) 'channel:${e.key}': e.value,
        for (final e in _searchKeys.entries)
          if (e.value.isNotEmpty) 'search:${e.key}': e.value,
      },
  };

  /// v0.1.1 及以前的备份里的 AI 字段（恢复时再走一遍迁移）。
  static const legacyBackupKeys = ['providers', 'use_web', 'use_general', 'use_vision', 'web_mode', 'web_cfg', 'llm_reasoning'];

  Future<void> _put(String k, Object? v) async {
    if (v is bool) {
      await prefs.setBool(k, v);
    } else if (v is int) {
      await prefs.setInt(k, v);
    } else if (v is double) {
      await prefs.setDouble(k, v);
    } else if (v is String) {
      await prefs.setString(k, v);
    } else if (v is List) {
      await prefs.setStringList(k, [for (final x in v) '$x']);
    }
  }

  Future<void> restore(Map<String, dynamic> m) async {
    for (final k in backupKeys) {
      final v = m[k];
      if (v != null) await _put(k, v);
    }
    final keys = m['_api_keys'] is Map ? (m['_api_keys'] as Map) : const {};
    final legacy = m['channels'] == null && m['providers'] != null;
    if (legacy) {
      for (final k in legacyBackupKeys) {
        if (m[k] != null) await _put(k, m[k]);
      }
      for (final e in keys.entries) {
        if (!'${e.key}'.contains(':')) await _writeSecure('key_${e.key}', '${e.value}');
      }
      await _migrateLegacy();
      await _ensureChannelDefaults();
    }
    for (final e in keys.entries) {
      final k = '${e.key}';
      if (k.startsWith('channel:')) await setChannelKey(k.substring(8), '${e.value}');
      if (k.startsWith('search:')) await setSearchKey(k.substring(7), '${e.value}');
    }
    for (final c in channels) {
      _channelKeys[c.id] = await _readSecure('channel_key_${c.id}');
    }
    for (final s in searchServices) {
      _searchKeys[s.id] = await _readSecure('search_key_${s.id}');
    }
    Clock.dayStartHour = dayStartHour;
  }
}

/// 两个功能：整理词条与点评（含每日推荐）、识图。
enum LlmUse { general, vision }

const llmUseNames = {LlmUse.general: '整理词条与点评', LlmUse.vision: '识图'};

const llmUseHints = {LlmUse.general: '每日推荐（可联网）、AI 帮我填、周结算点评。', LlmUse.vision: '识别截图里的数据（睡眠、运动、训练软件成绩、屏幕时间等），只能选标了「能看图」的模型。'};

/// 功能实际要用的渠道 + 模型 + Key。
class FeatureTarget {
  final Channel channel;
  final ChannelModel modelInfo;
  final String apiKey;
  const FeatureTarget(this.channel, this.modelInfo, this.apiKey);
  String get model => modelInfo.id;
}
