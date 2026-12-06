import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/models.dart' show newId;
import '../core/time.dart';
import 'llm.dart';
import 'providers.dart';

/// 设置：普通项存 SharedPreferences，API 密钥存系统安全存储。
class Settings {
  final SharedPreferences prefs;
  final FlutterSecureStorage secure;
  Settings(this.prefs, this.secure);

  static Future<Settings> load() async {
    final s = Settings(
      await SharedPreferences.getInstance(),
      const FlutterSecureStorage(),
    );
    await s._init();
    return s;
  }

  final Map<String, String> _keys = {};

  Future<void> _init() async {
    if (!prefs.containsKey('providers')) {
      // 默认添加 DeepSeek（还没有密钥），三个用途都先指向 deepseek-flash
      final p = LlmProvider(
        id: 'deepseek',
        kind: 'deepseek',
        name: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com',
        models: [...ProviderPreset.of('deepseek').defaultModels],
      );
      await saveProviders([p]);
      for (final u in LlmUse.values) {
        await setChoice(
          u,
          const ModelChoice(providerId: 'deepseek', modelId: 'deepseek-flash'),
        );
      }
    }
    for (final p in providers) {
      try {
        _keys[p.id] = await secure.read(key: 'key_${p.id}') ?? '';
      } catch (_) {
        _keys[p.id] = '';
      }
    }
    Clock.dayStartHour = dayStartHour;
  }

  // ---------- 服务商与模型 ----------

  List<LlmProvider> get providers {
    try {
      return [
        for (final x
            in jsonDecode(prefs.getString('providers') ?? '[]') as List)
          LlmProvider.fromJson((x as Map).cast<String, dynamic>()),
      ];
    } catch (_) {
      return [];
    }
  }

  Future<void> saveProviders(List<LlmProvider> l) =>
      prefs.setString('providers', jsonEncode([for (final p in l) p.toJson()]));

  LlmProvider? providerById(String? id) {
    for (final p in providers) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// 新增或更新一个服务商（按 id）。
  Future<void> upsertProvider(LlmProvider p) {
    final l = providers;
    final i = l.indexWhere((x) => x.id == p.id);
    if (i >= 0) {
      l[i] = p;
    } else {
      l.add(p);
    }
    return saveProviders(l);
  }

  /// 按预设添加服务商；[name] 给自定义服务商起名。
  Future<LlmProvider> addPreset(
    ProviderPreset preset, {
    String? name,
    String? baseUrl,
  }) async {
    final l = providers;
    var id = preset.kind;
    while (l.any((x) => x.id == id)) {
      id = '${preset.kind}_${newId().substring(0, 4)}';
    }
    final n = (name ?? '').trim();
    final p = LlmProvider(
      id: id,
      kind: preset.kind,
      name: n.isEmpty ? preset.name : n,
      baseUrl: (baseUrl ?? preset.baseUrl).trim(),
      models: [...preset.defaultModels],
    );
    l.add(p);
    await saveProviders(l);
    _keys.putIfAbsent(id, () => '');
    return p;
  }

  Future<void> renameProvider(String id, String name) async {
    final p = providerById(id);
    final n = name.trim();
    if (p == null || n.isEmpty) return;
    p.name = n;
    await upsertProvider(p);
  }

  /// 删一个模型；正在用它的功能改成「没选」。
  Future<void> removeModel(String providerId, String modelId) async {
    final p = providerById(providerId);
    if (p == null) return;
    p.removeModel(modelId);
    await upsertProvider(p);
    for (final u in LlmUse.values) {
      final c = choice(u);
      if (c.providerId == providerId && c.modelId == modelId) {
        await setChoice(u, const ModelChoice());
      }
    }
  }

  /// 异步读密钥（闪卡刷题的页面代码用）。
  Future<String> providerKey(String id) async => keyOf(id);
  Future<void> setProviderKey(String id, String key) => setKey(id, key);

  String keyOf(String providerId) => _keys[providerId] ?? '';

  Future<void> setKey(String providerId, String key) async {
    _keys[providerId] = key.trim();
    try {
      if (key.trim().isEmpty) {
        await secure.delete(key: 'key_$providerId');
      } else {
        await secure.write(key: 'key_$providerId', value: key.trim());
      }
    } catch (_) {}
  }

  Future<void> removeProvider(String id) async {
    await saveProviders(providers.where((p) => p.id != id).toList());
    await setKey(id, '');
    for (final u in LlmUse.values) {
      if (choice(u).providerId == id) await setChoice(u, const ModelChoice());
    }
  }

  ModelChoice choice(LlmUse u) {
    try {
      return ModelChoice.fromJson(
        (jsonDecode(prefs.getString('use_${u.name}') ?? '{}') as Map)
            .cast<String, dynamic>(),
      );
    } catch (_) {
      return const ModelChoice();
    }
  }

  Future<void> setChoice(LlmUse u, ModelChoice c) =>
      prefs.setString('use_${u.name}', jsonEncode(c.toJson()));

  // ---------- 联网设置 ----------

  WebConfig get webConfig {
    try {
      final raw = prefs.getString('web_cfg');
      if (raw != null) {
        return WebConfig.fromJson(
          (jsonDecode(raw) as Map).cast<String, dynamic>(),
        );
      }
    } catch (_) {}
    // 旧版只有 web_mode
    return WebConfig(
      mode: prefs.getString('web_mode') == 'deep'
          ? WebMode.deep
          : WebMode.normal,
    );
  }

  Future<void> setWebConfig(WebConfig c) =>
      prefs.setString('web_cfg', jsonEncode(c.toJson()));

  WebMode get webMode => webConfig.mode;

  /// 联网模型现在会怎么联网（解析后的方式）；没选模型时是 none。
  WebMethod resolvedWebMethod() {
    final c = choice(LlmUse.web);
    final p = providerById(c.providerId);
    if (c.empty || p == null) return WebMethod.none;
    return resolveWebMethod(webConfig, kind: p.kind, model: c.modelId!);
  }

  /// 联网设置有问题时的说明（没问题返回 null）。
  String? webProblemNow() {
    final c = choice(LlmUse.web);
    final p = providerById(c.providerId);
    if (c.empty || p == null) return null;
    return webProblem(webConfig, kind: p.kind, model: c.modelId!);
  }

  // ---------- 思考强度 ----------

  String _reasonKey(LlmUse use, String providerId, String model) =>
      '${use.name}|$providerId|$model';

  Map<String, dynamic> _reasonMap() {
    try {
      return (jsonDecode(prefs.getString('llm_reasoning') ?? '{}') as Map)
          .cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  /// 用户给这个功能 + 模型选的思考档位（没选过返回 null）。
  String? reasoningStored(LlmUse use, String providerId, String model) =>
      _reasonMap()[_reasonKey(use, providerId, model)] as String?;

  Future<void> setReasoning(
    LlmUse use,
    String providerId,
    String model,
    String? level,
  ) {
    final j = _reasonMap();
    final k = _reasonKey(use, providerId, model);
    if (level == null || level.isEmpty) {
      j.remove(k);
    } else {
      j[k] = level;
    }
    return prefs.setString('llm_reasoning', jsonEncode(j));
  }

  /// 实际生效的档位：用户选过就用选的；没选过时，能关思考的模型默认关（省额度、快），不能关的用接口默认值。
  String? reasoningFor(LlmUse use, LlmProvider p, String model) {
    final spec = Reasoning.of(p.kind, model);
    if (spec == null) return null;
    final stored = reasoningStored(use, p.id, model);
    if (stored != null && spec.levels.any((l) => l.id == stored)) return stored;
    return spec.levels.any((l) => l.id == 'none') ? 'none' : spec.defaultId;
  }

  // ---------- 调用次数（按天、按用途；只在本机计数） ----------

  Map<String, dynamic> _callMap() {
    try {
      return (jsonDecode(prefs.getString('ai_calls') ?? '{}') as Map)
          .cast<String, dynamic>();
    } catch (_) {
      return {};
    }
  }

  /// 记一次对话请求。[use]：web / general / vision / test。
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

  /// 某个用途的客户端；没选模型或没密钥时返回 null（[why] 里写原因）。
  LlmClient? client(LlmUse u, {List<String>? why}) {
    final c = choice(u);
    final p = providerById(c.providerId);
    if (c.empty || p == null) {
      why?.add('还没给「${llmUseNames[u]}」选模型，请到「我的 → AI 模型」设置');
      return null;
    }
    final key = keyOf(p.id);
    if (key.isEmpty && !ProviderPreset.of(p.kind).keyOptional) {
      why?.add('${p.name} 还没有填写 API 密钥，请到「我的 → AI 模型」填写');
      return null;
    }
    final wc = webConfig;
    return LlmClient(
      baseUrl: p.baseUrl,
      apiKey: key,
      model: c.modelId!,
      kind: p.kind,
      reasoning: reasoningFor(u, p, c.modelId!),
      webMethod: u == LlmUse.web
          ? resolveWebMethod(wc, kind: p.kind, model: c.modelId!)
          : WebMethod.none,
      webExtra: wc.extraMap ?? const {},
      onRequest: () => bumpCall(u.name),
    );
  }

  /// 这个用途选的模型能不能看图（按名字猜，或者用户在模型上标了「能看图」）。
  bool modelCanSee(LlmUse u) {
    final c = choice(u);
    final p = providerById(c.providerId);
    if (c.empty || p == null) return false;
    return p.canSee(c.modelId!);
  }

  /// 界面上显示的模型名（有昵称显示昵称）。
  String modelLabel(String? providerId, String model) =>
      providerById(providerId)?.labelOf(model) ?? model;

  String choiceLabel(LlmUse u) {
    final c = choice(u);
    final p = providerById(c.providerId);
    if (c.empty || p == null) return '未设置';
    return '${p.name} · ${p.labelOf(c.modelId!)}';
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
  set firstWeek(String? w) =>
      w == null ? prefs.remove('first_week') : prefs.setString('first_week', w);

  /// 第一次使用的那天（统计从这天算起）。
  String? get firstDay => prefs.getString('first_day');
  set firstDay(String? d) =>
      d == null ? prefs.remove('first_day') : prefs.setString('first_day', d);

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

  List<String> get domains =>
      prefs.getStringList('domains') ??
      const ['Python', '英语', '数学', '物理', '机器学习', '阅读', '其他'];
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

  Future<void> setRunningTimer(Map<String, dynamic>? v) async => v == null
      ? await prefs.remove('running_timer')
      : await prefs.setString('running_timer', jsonEncode(v));

  // ---------- 备份 ----------

  static const backupKeys = [
    'providers',
    'use_web',
    'use_general',
    'use_vision',
    'web_mode',
    'web_cfg',
    'llm_reasoning',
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
        for (final e in _keys.entries)
          if (e.value.isNotEmpty) e.key: e.value,
      },
  };

  Future<void> restore(Map<String, dynamic> m) async {
    for (final k in backupKeys) {
      final v = m[k];
      if (v == null) continue;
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
    final keys = m['_api_keys'];
    if (keys is Map) {
      for (final e in keys.entries) {
        await setKey('${e.key}', '${e.value}');
      }
    }
    for (final p in providers) {
      _keys.putIfAbsent(p.id, () => '');
    }
    Clock.dayStartHour = dayStartHour;
  }
}
