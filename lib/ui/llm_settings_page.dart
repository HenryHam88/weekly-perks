import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/conn_test.dart';
import '../services/llm.dart';
import '../services/providers.dart';
import '../core/time.dart';
import '../services/settings.dart';
import '../state.dart';
import 'conn_test_row.dart';
import 'glass.dart';
import 'theme.dart';

/// 「我的 → AI 模型」。页面结构、文案和交互照搬闪卡刷题：
/// 添加服务商（预设 / 自定义名称）、点名字改名、接口地址、API 密钥、拉取模型、手动添加、管理模型（昵称 / 测试 / 删除）、
/// 给每个功能选模型 + 思考强度。联网这一块在闪卡刷题的基础上放开：任何服务商的任何模型都能当联网模型。
class LlmSettingsPage extends StatefulWidget {
  const LlmSettingsPage({super.key});
  @override
  State<LlmSettingsPage> createState() => _LlmSettingsPageState();
}

class _LlmSettingsPageState extends State<LlmSettingsPage> {
  final fetching = <String>{};

  void _refresh() {
    if (mounted) setState(() {});
    context.read<AppState>().touch();
  }

  @override
  Widget build(BuildContext context) {
    final st = context.read<AppState>().settings;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 模型')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            '先添加服务商、填写密钥，再点「拉取模型」（拉不出来就点「手动添加」，模型名随便填）。然后给整理词条、识图、联网各选一个模型。接口都是 OpenAI 兼容格式。',
            style: TextStyle(color: M.sub, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 16),
          ...[
            for (final p in st.providers) ...[
              _providerCard(st, p),
              const SizedBox(height: 12),
            ],
          ],
          GlassButton(
            label: '添加服务商',
            icon: Icons.add_rounded,
            expand: true,
            onTap: () => _addProvider(st),
          ),
          const SizedBox(height: 22),
          _useRow(st, LlmUse.general, '整理词条与点评', '把资料整理成词条、「AI 帮我填」、周结算点评。'),
          const SizedBox(height: 16),
          _useRow(
            st,
            LlmUse.vision,
            '识图',
            '识别截图里的数据。要选能看图的模型；名字猜不出来的，在「管理模型」里给它打开「能看图」。',
          ),
          const SizedBox(height: 16),
          _webGroup(st),
          const SizedBox(height: 22),
          _usageCard(st),
        ],
      ),
    );
  }

  // ---------------- 服务商卡片 ----------------

  Widget _providerCard(Settings st, LlmProvider p) {
    final preset = ProviderPreset.of(p.kind);
    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _renameProvider(st, p),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            p.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.edit_outlined, size: 16, color: M.sub),
                      ],
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: '删除服务商',
                onPressed: () async {
                  if (!await confirm(
                    context,
                    '删除这个服务商？',
                    '密钥会一起从本机去掉。正在用它的功能会变成「还没选模型」。',
                    danger: true,
                    ok: '删除',
                  )) {
                    return;
                  }
                  await st.removeProvider(p.id);
                  _refresh();
                },
                icon: const Icon(Icons.delete_outline_rounded, color: M.sub),
              ),
            ],
          ),
          if (p.kind == 'custom' ||
              p.baseUrl != preset.baseUrl ||
              preset.baseUrl.isEmpty)
            settingsTextField('接口地址', p.baseUrl, (v) async {
              p.baseUrl = v.trim();
              if (p.kind == 'custom') {
                p.kind = ModelCatalog.kindOfUrl(p.baseUrl);
              }
              await st.upsertProvider(p);
            }, hint: preset.baseUrl.isEmpty ? 'https://…/v1' : preset.baseUrl)
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                p.baseUrl,
                style: const TextStyle(color: M.sub, fontSize: 12),
              ),
            ),
          KeyField(
            label: preset.keyOptional ? 'API 密钥（可留空）' : 'API 密钥',
            load: () => st.providerKey(p.id),
            save: (v) => st.setProviderKey(p.id, v),
            hint: preset.keyOptional ? '本地服务通常不用填' : 'sk-...',
          ),
          if (preset.keyUrl.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => launchUrl(
                  Uri.parse(preset.keyUrl),
                  mode: LaunchMode.externalApplication,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 2,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.open_in_new_rounded,
                        size: 14,
                        color: M.sageDark,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          '获取密钥 · ${Uri.parse(preset.keyUrl).host}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: M.sageDark,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: fetching.contains(p.id) ? '正在拉取…' : '拉取模型',
                  icon: Icons.cloud_download_outlined,
                  expand: true,
                  onTap: fetching.contains(p.id) ? null : () => _fetch(st, p),
                ),
              ),
              const SizedBox(width: 8),
              GlassButton(
                label: '手动添加',
                icon: Icons.edit_outlined,
                onTap: () => _manualAdd(st, p),
              ),
            ],
          ),
          if (p.models.isNotEmpty) ...[
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _manageModels(st, p),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已有 ${p.models.length} 个模型',
                        style: const TextStyle(color: M.sub, fontSize: 12),
                      ),
                    ),
                    const Text(
                      '管理模型',
                      style: TextStyle(
                        color: M.sageDark,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: M.sageDark,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ---------------- 每个功能用哪个模型 ----------------

  Widget _useRow(Settings st, LlmUse use, String title, String intro) {
    final c = st.choice(use);
    final p = st.providerById(c.providerId);
    final has = !c.empty && p != null;
    final label = has ? st.modelLabel(p.id, c.modelId!) : '还没选模型';
    final spec = has ? Reasoning.of(p.kind, c.modelId!) : null;
    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            intro,
            style: const TextStyle(color: M.sub, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 10),
          Glass(
            radius: 14,
            tint: C.bg,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            onTap: () async {
              final r = await showModelPicker(context, st, title: '选择模型');
              if (r == null) return;
              await st.setChoice(
                use,
                ModelChoice(providerId: r.providerId, modelId: r.modelId),
              );
              _refresh();
            },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (has)
                        Text(
                          p.name,
                          style: const TextStyle(color: M.sub, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: M.sub),
              ],
            ),
          ),
          if (use == LlmUse.vision && has && !p.canSee(c.modelId!))
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                '这个模型的名字看起来不是能看图的模型，截图识别会改为手动填写。如果它能看图，在「管理模型」里打开「能看图」。',
                style: TextStyle(fontSize: 12, color: C.roseDark, height: 1.5),
              ),
            ),
          if (has && spec != null) ...[
            const SizedBox(height: 10),
            const Text('思考强度', style: TextStyle(color: M.sub, fontSize: 12)),
            const SizedBox(height: 4),
            const Text(
              '默认关闭（更快、更省额度）。需要更仔细时再调高。',
              style: TextStyle(color: M.sub, fontSize: 11),
            ),
            const SizedBox(height: 6),
            _reasoningChips(st, use, p, c.modelId!, spec),
          ],
        ],
      ),
    );
  }

  Widget _reasoningChips(
    Settings st,
    LlmUse use,
    LlmProvider p,
    String model,
    ReasoningSpec spec,
  ) {
    final current = st.reasoningFor(use, p, model);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final l in spec.levels)
          Glass(
            radius: 14,
            tint: current == l.id ? M.sage : null,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            onTap: () async {
              await st.setReasoning(use, p.id, model, l.id);
              _refresh();
            },
            child: Text(
              l.label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: current == l.id ? Colors.white : M.text,
              ),
            ),
          ),
      ],
    );
  }

  // ---------------- 联网 ----------------

  Widget _webGroup(Settings st) {
    final c = st.choice(LlmUse.web);
    final p = st.providerById(c.providerId);
    final has = !c.empty && p != null;
    final wc = st.webConfig;
    final resolved = st.resolvedWebMethod();
    final problem = st.webProblemNow();
    final spec = has ? Reasoning.of(p.kind, c.modelId!) : null;
    Widget mode(WebMode m, String title, String sub) {
      final sel = wc.mode == m;
      return Expanded(
        child: Glass(
          radius: 14,
          tint: sel ? M.sage : null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          onTap: () async {
            await st.setWebConfig(wc.copyWith(mode: m));
            _refresh();
          },
          child: Column(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: sel ? Colors.white : M.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: TextStyle(
                  fontSize: 11,
                  color: sel ? Colors.white : M.sub,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('联网搜索', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text(
            '每日推荐会先用这个模型上网查方法和研究，再交给「整理词条」的模型。联网模型和整理模型选同一个时，两步合成一次请求，更省额度。不选联网模型就只用模型自身知识。',
            style: TextStyle(color: M.sub, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 10),
          Glass(
            radius: 14,
            tint: C.bg,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            onTap: () async {
              final r = await showModelPicker(
                context,
                st,
                title: '选择联网模型',
                allowNone: true,
              );
              if (r == null) return;
              await st.setChoice(
                LlmUse.web,
                r.none
                    ? const ModelChoice()
                    : ModelChoice(providerId: r.providerId, modelId: r.modelId),
              );
              _refresh();
            },
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        has ? st.modelLabel(p.id, c.modelId!) : '还没选联网模型',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (has)
                        Text(
                          p.name,
                          style: const TextStyle(color: M.sub, fontSize: 12),
                        ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, color: M.sub),
              ],
            ),
          ),
          if (has) ...[
            const SizedBox(height: 14),
            const Text('联网方式', style: TextStyle(color: M.sub, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in WebMethod.values)
                  Glass(
                    radius: 14,
                    tint: wc.method == m ? M.sage : null,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    onTap: () async {
                      await st.setWebConfig(wc.copyWith(method: m));
                      _refresh();
                    },
                    child: Text(
                      webMethodNames[m]!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: wc.method == m ? Colors.white : M.text,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              webMethodHints[wc.method]!,
              style: const TextStyle(color: M.sub, fontSize: 12, height: 1.5),
            ),
            if (wc.method == WebMethod.auto)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '这个模型现在会用：${webMethodNames[resolved]}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: M.sageDark,
                  ),
                ),
              ),
            if (wc.method == WebMethod.param)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextFormField(
                  initialValue: wc.extra,
                  minLines: 2,
                  maxLines: 5,
                  onChanged: (v) =>
                      st.setWebConfig(st.webConfig.copyWith(extra: v)),
                  onTapOutside: (_) => _refresh(),
                  decoration: const InputDecoration(
                    labelText: '额外请求参数（JSON 对象）',
                    hintText: '{"enable_search": true}',
                  ),
                ),
              ),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  problem,
                  style: const TextStyle(
                    fontSize: 12,
                    color: C.roseDark,
                    height: 1.5,
                  ),
                ),
              ),
            if (resolved == WebMethod.deepseek) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  mode(WebMode.normal, '联网搜索', '更快、更省'),
                  const SizedBox(width: 10),
                  mode(WebMode.deep, '深度搜索', '更准，较慢'),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                '搜索和读网页本身不收费，搜到的内容按模型 Token 计费。深度搜索会开启思考。',
                style: TextStyle(color: M.sub, fontSize: 12, height: 1.5),
              ),
            ],
            if (spec != null && resolved != WebMethod.deepseek) ...[
              const SizedBox(height: 12),
              const Text('思考强度', style: TextStyle(color: M.sub, fontSize: 12)),
              const SizedBox(height: 6),
              _reasoningChips(st, LlmUse.web, p, c.modelId!, spec),
            ],
            if (problem == null && resolved != WebMethod.none) ...[
              const SizedBox(height: 12),
              ConnTestRow(label: '测试联网（会真的搜一次，花一点额度）', run: () => _testWeb(st)),
            ],
          ],
        ],
      ),
    );
  }

  Future<TestResult> _testWeb(Settings st) async {
    final why = <String>[];
    final cl = st.client(LlmUse.web, why: why);
    if (cl == null) return TestResult.fail(why.first);
    try {
      final r = await cl.chat(
        [
          {'role': 'user', 'content': '联网搜索一下：今天是几月几号？只回答日期，一句话。'},
        ],
        web: st.webMode,
        maxTokens: 300,
        temperature: 0,
        timeout: const Duration(seconds: 90),
      );
      final t = r.content.trim().replaceAll(RegExp(r'\s+'), ' ');
      return TestResult.ok(
        '可以用。回答：${t.length > 40 ? '${t.substring(0, 40)}…' : t}${r.sources.isEmpty ? '' : '（带 ${r.sources.length} 个来源）'}',
      );
    } catch (e) {
      return TestResult.fail('$e');
    }
  }

  // ---------------- 调用次数 ----------------

  Widget _usageCard(Settings st) {
    final today = st.callsOn(Clock.today());
    const names = {
      'web': '联网',
      'general': '整理/点评',
      'vision': '识图',
      'test': '测试',
    };
    final total = today.values.fold(0, (a, b) => a + b);
    final detail = [
      for (final e in names.entries)
        if ((today[e.key] ?? 0) > 0) '${e.value} ${today[e.key]}',
    ].join(' · ');
    return Glass(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('调用次数', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            '今天 $total 次${detail.isEmpty ? '' : '（$detail）'} · 最近 7 天 ${st.callsRecent(7)} 次',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          const Text(
            '只统计本应用发出的对话请求，每发一次算一次（Kimi 联网每来回一轮算一次）。本应用不会自动重试失败的请求：每日推荐每天最多自动跑一次，识图、AI 帮我填、点评只在你点按钮时才发。',
            style: TextStyle(color: M.sub, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }

  // ---------------- 添加 / 改名 / 拉取 / 手动添加 / 管理 ----------------

  Future<void> _addProvider(Settings st) async {
    final preset = await showGlassSheet<ProviderPreset>(
      context,
      (ctx, sc) => ListView(
        controller: sc,
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
        children: [
          const Text(
            '添加服务商',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          const Text(
            '点一下就会填好接口地址，然后只要填写密钥、拉取模型。',
            style: TextStyle(color: M.sub, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 12),
          for (final p in ProviderPreset.all)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Glass(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                onTap: () => Navigator.pop(ctx, p),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p.name,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (p.baseUrl.isNotEmpty)
                      Text(
                        p.baseUrl,
                        style: const TextStyle(color: M.sub, fontSize: 12),
                      ),
                    if (p.kind == 'xai')
                      const Text(
                        'Grok 4.7 / 4.3 · OpenAI 兼容接口',
                        style: TextStyle(color: M.sub, fontSize: 12),
                      ),
                    if (p.kind == 'custom')
                      const Text(
                        '自己填写接口地址（中转站、公司接口都行）',
                        style: TextStyle(color: M.sub, fontSize: 12),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
      initial: 0.7,
    );
    if (preset == null) return;
    String? name;
    if (preset.kind == 'custom') {
      if (!mounted) return;
      name = await showGlassSheet<String>(
        context,
        (ctx, sc) => _ProviderNameSheet(controller: sc),
        initial: 0.5,
      );
      if (!mounted || name == null) return;
    }
    await st.addPreset(preset, name: name);
    _refresh();
  }

  Future<void> _renameProvider(Settings st, LlmProvider p) async {
    final name = await showGlassSheet<String>(
      context,
      (ctx, sc) =>
          _ProviderNameSheet(controller: sc, initial: p.name, creating: false),
      initial: 0.5,
    );
    if (!mounted || name == null) return;
    await st.renameProvider(p.id, name);
    _refresh();
  }

  Future<void> _fetch(Settings st, LlmProvider p) async {
    setState(() => fetching.add(p.id));
    try {
      final list = await ModelCatalog.fetch(
        p.baseUrl,
        await st.providerKey(p.id),
      );
      p.applyFetched(list);
      await st.upsertProvider(p);
      if (mounted) toast(context, '已拉取 ${list.length} 个模型');
      _refresh();
    } catch (e) {
      if (mounted) toast(context, '$e');
    } finally {
      fetching.remove(p.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _manualAdd(Settings st, LlmProvider p) async {
    final r = await showGlassSheet<ModelEditResult>(
      context,
      (ctx, sc) => ModelEditSheet(st: st, provider: p, controller: sc),
      initial: 0.75,
    );
    if (r == null || r.id.isEmpty) return;
    await _applyEdit(st, p, r);
  }

  Future<void> _applyEdit(Settings st, LlmProvider p, ModelEditResult r) async {
    if (r.delete) {
      await st.removeModel(p.id, r.id);
    } else {
      final fresh = st.providerById(p.id) ?? p;
      if (!fresh.models.contains(r.id)) fresh.models.add(r.id);
      fresh.setModelName(r.id, r.name);
      if (r.vision) {
        fresh.visionModels.add(r.id);
      } else {
        fresh.visionModels.remove(r.id);
      }
      await st.upsertProvider(fresh);
      p.models = fresh.models;
      p.modelNames = fresh.modelNames;
      p.visionModels = fresh.visionModels;
    }
    _refresh();
  }

  /// 这个服务商的全部模型：点一个可以改名、测试、删除。
  Future<void> _manageModels(Settings st, LlmProvider p) async {
    await showGlassSheet<void>(
      context,
      (ctx, sc) => _ModelListSheet(
        st: st,
        providerId: p.id,
        controller: sc,
        onEdit: (m) async {
          final cur = st.providerById(p.id) ?? p;
          final r = await showGlassSheet<ModelEditResult>(
            ctx,
            (c2, sc2) => ModelEditSheet(
              st: st,
              provider: cur,
              modelId: m,
              controller: sc2,
            ),
            initial: 0.75,
          );
          if (r != null && r.id.isNotEmpty) await _applyEdit(st, p, r);
        },
        onAdd: () async {
          final cur = st.providerById(p.id) ?? p;
          final r = await showGlassSheet<ModelEditResult>(
            ctx,
            (c2, sc2) => ModelEditSheet(st: st, provider: cur, controller: sc2),
            initial: 0.75,
          );
          if (r != null && r.id.isNotEmpty) await _applyEdit(st, p, r);
        },
      ),
      initial: 0.7,
    );
    _refresh();
  }
}

/// 添加 / 编辑模型的结果。
class ModelEditResult {
  final String id;
  final String name;
  final bool vision;
  final bool delete;
  const ModelEditResult(
    this.id,
    this.name, {
    this.vision = false,
    this.delete = false,
  });
}

/// 「测试」按钮实际做的事，测试时可以换成假的。
typedef LlmTester = Future<TestResult> Function({
  required String baseUrl,
  required String apiKey,
  required String model,
  bool keyOptional,
});

/// 添加或编辑一个模型：模型 ID（随便填）、昵称、能不能看图，还能点「测试」试一下能不能用。
class ModelEditSheet extends StatefulWidget {
  final Settings st;
  final LlmProvider provider;
  final String? modelId; // 为空表示新添加
  final ScrollController? controller;
  final LlmTester? tester;
  const ModelEditSheet({
    super.key,
    required this.st,
    required this.provider,
    this.modelId,
    this.controller,
    this.tester,
  });
  @override
  State<ModelEditSheet> createState() => _ModelEditSheetState();
}

class _ModelEditSheetState extends State<ModelEditSheet> {
  late final idC = TextEditingController(text: widget.modelId ?? '');
  late final nameC = TextEditingController(
    text: widget.modelId == null
        ? ''
        : (widget.provider.modelNames[widget.modelId!] ?? ''),
  );
  late bool vision =
      widget.modelId != null &&
      widget.provider.visionModels.contains(widget.modelId);
  late final changed = Listenable.merge([idC]);
  bool get editing => widget.modelId != null;

  @override
  void dispose() {
    idC.dispose();
    nameC.dispose();
    super.dispose();
  }

  Future<TestResult> _test() async {
    final p = widget.provider;
    final run = widget.tester ?? ConnTest.llm;
    await widget.st.bumpCall('test');
    return run(
      baseUrl: p.baseUrl,
      apiKey: await widget.st.providerKey(p.id),
      model: idC.text,
      keyOptional: ProviderPreset.of(p.kind).keyOptional,
    );
  }

  @override
  Widget build(BuildContext context) {
    final auto = ModelCatalog.canSeeImages(idC.text);
    return ListView(
      controller: widget.controller,
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        30 + MediaQuery.of(context).viewInsets.bottom,
      ),
      children: [
        Text(
          editing ? '编辑模型' : '手动添加模型',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          editing
              ? '${widget.provider.name} 的模型。起个昵称后，选模型的地方会显示这个名字。'
              : '有的服务商不支持拉取列表，填一个模型 ID 即可（任意名字都行）。昵称可以不填，不填就显示模型 ID。',
          style: const TextStyle(color: M.sub, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 12),
        if (editing)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Glass(
              radius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const Text(
                    '模型 ID',
                    style: TextStyle(color: M.sub, fontSize: 13),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      widget.modelId!,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: idC,
              autofocus: true,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: '模型 ID',
                hintText: '例如 deepseek-flash',
              ),
            ),
          ),
        TextField(
          controller: nameC,
          decoration: const InputDecoration(
            labelText: '昵称（可不填）',
            hintText: '例如 我的 DeepSeek',
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: vision || auto,
          onChanged: auto ? null : (v) => setState(() => vision = v),
          title: const Text('能看图'),
          subtitle: Text(
            auto ? '按名字判断，这个模型能看图' : '识图功能只会用能看图的模型。名字猜不出来的，自己打开。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
        const SizedBox(height: 6),
        ConnTestRow(run: _test, reset: changed),
        const SizedBox(height: 16),
        GlassButton(
          label: editing ? '保存' : '添加',
          icon: Icons.check_rounded,
          tint: M.sage,
          expand: true,
          onTap: () {
            final id = idC.text.trim();
            if (id.isEmpty) {
              toast(context, '先填写模型 ID');
              return;
            }
            Navigator.pop(
              context,
              ModelEditResult(id, nameC.text.trim(), vision: vision && !auto),
            );
          },
        ),
        if (editing) ...[
          const SizedBox(height: 10),
          GlassButton(
            label: '删除这个模型',
            icon: Icons.delete_outline_rounded,
            expand: true,
            onTap: () => Navigator.pop(
              context,
              ModelEditResult(widget.modelId!, '', delete: true),
            ),
          ),
        ],
      ],
    );
  }
}

/// 一个服务商的全部模型。
class _ModelListSheet extends StatefulWidget {
  final Settings st;
  final String providerId;
  final ScrollController controller;
  final Future<void> Function(String modelId) onEdit;
  final Future<void> Function() onAdd;
  const _ModelListSheet({
    required this.st,
    required this.providerId,
    required this.controller,
    required this.onEdit,
    required this.onAdd,
  });
  @override
  State<_ModelListSheet> createState() => _ModelListSheetState();
}

class _ModelListSheetState extends State<_ModelListSheet> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final p = widget.st.providerById(widget.providerId);
    if (p == null) return const SizedBox();
    final key = q.trim().toLowerCase();
    final list = [
      for (final m in p.models)
        if (key.isEmpty ||
            m.toLowerCase().contains(key) ||
            p.labelOf(m).toLowerCase().contains(key))
          m,
    ];
    return ListView(
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
      children: [
        Text(
          '${p.name} 的模型',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        const Text(
          '点一个模型可以起名字、测试能不能用，或者删掉。',
          style: TextStyle(color: M.sub, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 12),
        if (p.models.length > 8)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              onChanged: (v) => setState(() => q = v),
              decoration: const InputDecoration(
                hintText: '搜索模型',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
        for (final m in list)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Glass(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              onTap: () async {
                await widget.onEdit(m);
                if (mounted) setState(() {});
              },
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          p.labelOf(m),
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        if (p.labelOf(m) != m)
                          Text(
                            m,
                            style: const TextStyle(color: M.sub, fontSize: 12),
                          ),
                      ],
                    ),
                  ),
                  if (p.canSee(m))
                    const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(Icons.image_outlined, size: 16, color: M.sub),
                    ),
                  const Icon(Icons.chevron_right_rounded, color: M.sub),
                ],
              ),
            ),
          ),
        if (list.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('没有找到。', style: TextStyle(color: M.sub)),
          ),
        const SizedBox(height: 4),
        GlassButton(
          label: '添加模型',
          icon: Icons.add_rounded,
          expand: true,
          onTap: () async {
            await widget.onAdd();
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}

class ModelPick {
  final bool none;
  final String? providerId;
  final String? modelId;
  const ModelPick({this.none = false, this.providerId, this.modelId});
}

/// 选一个已拉取（或手动添加）的模型。按服务商分组，模型多了可以搜索。任何服务商的任何模型都能选。
Future<ModelPick?> showModelPicker(
  BuildContext context,
  Settings st, {
  String title = '选择模型',
  bool allowNone = false,
}) {
  final groups = <LlmProvider, List<String>>{
    for (final p in st.providers)
      if (p.models.isNotEmpty) p: [...p.models],
  };
  return showGlassSheet<ModelPick>(
    context,
    (ctx, sc) => _PickerBody(
      controller: sc,
      title: title,
      groups: groups,
      allowNone: allowNone,
    ),
    initial: 0.65,
  );
}

class _PickerBody extends StatefulWidget {
  final ScrollController controller;
  final String title;
  final Map<LlmProvider, List<String>> groups;
  final bool allowNone;
  const _PickerBody({
    required this.controller,
    required this.title,
    required this.groups,
    required this.allowNone,
  });
  @override
  State<_PickerBody> createState() => _PickerBodyState();
}

class _PickerBodyState extends State<_PickerBody> {
  String q = '';
  @override
  Widget build(BuildContext context) {
    final key = q.trim().toLowerCase();
    final total = widget.groups.values.fold(0, (a, b) => a + b.length);
    return ListView(
      controller: widget.controller,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 30),
      children: [
        Text(
          widget.title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          widget.groups.isEmpty
              ? '请先在上面的服务商里拉取或手动添加模型。'
              : '只显示已经拉取或手动添加过的模型。想用别的模型，先去服务商卡片里「手动添加」。',
          style: const TextStyle(color: M.sub, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 12),
        if (total > 8)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              onChanged: (v) => setState(() => q = v),
              decoration: const InputDecoration(
                hintText: '搜索模型',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
        if (widget.allowNone)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Glass(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              onTap: () => Navigator.pop(context, const ModelPick(none: true)),
              child: const Text(
                '不联网（只用模型自身知识）',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        for (final e in widget.groups.entries) ...[
          if (e.value.any(
            (m) =>
                key.isEmpty ||
                m.toLowerCase().contains(key) ||
                e.key.labelOf(m).toLowerCase().contains(key),
          ))
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
              child: Text(
                e.key.name,
                style: const TextStyle(
                  color: M.sub,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          for (final m in e.value)
            if (key.isEmpty ||
                m.toLowerCase().contains(key) ||
                e.key.labelOf(m).toLowerCase().contains(key))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Glass(
                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                  onTap: () => Navigator.pop(
                    context,
                    ModelPick(providerId: e.key.id, modelId: m),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.key.labelOf(m),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (e.key.labelOf(m) != m)
                        Text(
                          m,
                          style: const TextStyle(color: M.sub, fontSize: 12),
                        ),
                    ],
                  ),
                ),
              ),
        ],
      ],
    );
  }
}

/// 添加自定义服务商，或给已有服务商改名。
class _ProviderNameSheet extends StatefulWidget {
  final ScrollController? controller;
  final String? initial;
  final bool creating;
  const _ProviderNameSheet({
    this.controller,
    this.initial,
    this.creating = true,
  });
  @override
  State<_ProviderNameSheet> createState() => _ProviderNameSheetState();
}

class _ProviderNameSheetState extends State<_ProviderNameSheet> {
  late final nameC = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    nameC.dispose();
    super.dispose();
  }

  void _save() {
    final n = nameC.text.trim();
    if (n.isEmpty) {
      toast(context, '先填写名称');
      return;
    }
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      controller: widget.controller,
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        30 + MediaQuery.of(context).viewInsets.bottom,
      ),
      children: [
        Text(
          widget.creating ? '给服务商起个名字' : '服务商名称',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Text(
          widget.creating
              ? '添加后点卡片上的名字还能再改。接口地址在添加后再填。'
              : '这个名字会出现在选模型的列表里，只是给你看的。',
          style: const TextStyle(color: M.sub, fontSize: 13, height: 1.5),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: nameC,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _save(),
          decoration: const InputDecoration(
            labelText: '名称',
            hintText: '例如 火山引擎、公司接口',
          ),
        ),
        const SizedBox(height: 16),
        GlassButton(
          label: widget.creating ? '添加' : '保存',
          icon: Icons.check_rounded,
          tint: M.sage,
          expand: true,
          onTap: _save,
        ),
      ],
    );
  }
}
