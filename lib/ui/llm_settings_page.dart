import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../services/llm.dart';
import '../services/providers.dart';
import '../state.dart';
import 'theme.dart';

/// 「我的 → AI 模型」：添加服务商、拉取模型、测试连接，给三个用途各选模型。（照闪卡刷题）
class LlmSettingsPage extends StatefulWidget {
  const LlmSettingsPage({super.key});
  @override
  State<LlmSettingsPage> createState() => _LlmSettingsPageState();
}

class _LlmSettingsPageState extends State<LlmSettingsPage> {
  final busy = <String>{};
  final testResult = <String, String>{};

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final s = st.settings;
    final providers = s.providers;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 模型')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('先添加服务商、填写密钥，再点「拉取模型」。然后给联网搜索、整理词条与点评、识图各选一个模型。所有接口都是 OpenAI 兼容格式，密钥存在手机的安全存储里。',
            style: TextStyle(fontSize: 13, color: C.sub, height: 1.5)),
        const SizedBox(height: 12),
        for (final p in providers) Padding(padding: const EdgeInsets.only(bottom: 12), child: _providerCard(p)),
        OutlinedButton.icon(onPressed: _addProvider, icon: const Icon(Icons.add), label: const Text('添加服务商')),
        const SectionTitle('每个功能用哪个模型'),
        for (final u in LlmUse.values) _useRow(u),
      ]),
    );
  }

  Widget _providerCard(LlmProvider p) {
    final st = context.read<AppState>();
    final s = st.settings;
    final preset = ProviderPreset.of(p.kind);
    final key = s.keyOf(p.id);
    return Box(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(p.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
          if (preset.keyUrl.isNotEmpty)
            TextButton(onPressed: () => launchUrl(Uri.parse(preset.keyUrl), mode: LaunchMode.externalApplication), child: const Text('申请密钥')),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: C.sub),
            onPressed: () async {
              if (!await confirm(context, '删除 ${p.name}？', '密钥也会一起删除。', danger: true, ok: '删除')) return;
              await s.removeProvider(p.id);
              st.touch();
            },
          ),
        ]),
        TextFormField(
          initialValue: p.baseUrl,
          decoration: const InputDecoration(labelText: '接口地址'),
          onChanged: (v) {
            final l = s.providers;
            l.firstWhere((x) => x.id == p.id).baseUrl = v.trim();
            s.saveProviders(l);
          },
        ),
        const SizedBox(height: 8),
        _KeyField(
          initial: key,
          hint: preset.keyOptional ? 'API 密钥（可不填）' : 'API 密钥',
          onSaved: (v) async {
            await s.setKey(p.id, v);
            st.touch();
          },
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          for (final m in p.models)
            InputChip(
              label: Text(p.labelOf(m), style: const TextStyle(fontSize: 12)),
              avatar: ModelCatalog.canSeeImages(m) ? const Icon(Icons.image_outlined, size: 14) : null,
              onDeleted: () {
                final l = s.providers;
                l.firstWhere((x) => x.id == p.id).removeModel(m);
                s.saveProviders(l);
                st.touch();
              },
            ),
          ActionChip(
            avatar: const Icon(Icons.add, size: 16),
            label: const Text('手动添加'),
            onPressed: () async {
              final ctl = TextEditingController();
              final v = await showDialog<String>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('添加模型'),
                  content: TextField(controller: ctl, autofocus: true, decoration: const InputDecoration(hintText: '模型 ID，比如 qwen-vl-max')),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c, ctl.text.trim()), child: const Text('添加'))],
                ),
              );
              if (v == null || v.isEmpty) return;
              final l = s.providers;
              final x = l.firstWhere((x) => x.id == p.id);
              if (!x.models.contains(v)) x.models.add(v);
              await s.saveProviders(l);
              st.touch();
            },
          ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          TextButton.icon(
            onPressed: busy.contains('fetch${p.id}')
                ? null
                : () async {
                    setState(() => busy.add('fetch${p.id}'));
                    try {
                      final list = await ModelCatalog.fetch(p.baseUrl, s.keyOf(p.id));
                      final l = s.providers;
                      l.firstWhere((x) => x.id == p.id).applyFetched(list);
                      await s.saveProviders(l);
                      if (mounted) toast(context, '拉取到 ${list.length} 个模型');
                    } catch (e) {
                      if (mounted) toast(context, '$e');
                    }
                    setState(() => busy.remove('fetch${p.id}'));
                    st.touch();
                  },
            icon: const Icon(Icons.download_outlined, size: 18),
            label: const Text('拉取模型'),
          ),
          TextButton.icon(
            onPressed: busy.contains('test${p.id}') || p.models.isEmpty
                ? null
                : () async {
                    final model = s.choice(LlmUse.general).providerId == p.id ? s.choice(LlmUse.general).modelId! : p.models.first;
                    setState(() {
                      busy.add('test${p.id}');
                      testResult[p.id] = '正在测试 $model…';
                    });
                    try {
                      final r = await LlmClient(baseUrl: p.baseUrl, apiKey: s.keyOf(p.id), model: model, kind: p.kind).ping();
                      testResult[p.id] = '✓ 连接成功（$model 回复：${r.length > 20 ? r.substring(0, 20) : r}）';
                    } catch (e) {
                      testResult[p.id] = '✗ $e';
                    }
                    if (mounted) setState(() => busy.remove('test${p.id}'));
                  },
            icon: const Icon(Icons.wifi_tethering, size: 18),
            label: const Text('测试连接'),
          ),
        ]),
        if (testResult[p.id] != null)
          Text(testResult[p.id]!, style: TextStyle(fontSize: 12, color: testResult[p.id]!.startsWith('✓') ? C.sageDark : (testResult[p.id]!.startsWith('✗') ? C.roseDark : C.sub))),
      ]),
    );
  }

  Widget _useRow(LlmUse u) {
    final st = context.read<AppState>();
    final s = st.settings;
    final c = s.choice(u);
    final options = <(LlmProvider, String)>[
      for (final p in s.providers)
        for (final m in p.models) (p, m)
    ];
    final value = options.indexWhere((o) => o.$1.id == c.providerId && o.$2 == c.modelId);
    final client = s.client(u);
    String? warn;
    if (u == LlmUse.vision && client != null && !client.canSeeImages) warn = '这个模型看不了图，截图识别会改为手动填写';
    if (u == LlmUse.web && client != null && !client.canWeb) warn = '只有 DeepSeek 的 deepseek-flash 能用联网工具；这个模型只用自身知识，推荐会标「未联网」';
    if (client == null && !c.empty) warn = '还没填写密钥';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Box(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(llmUseNames[u]!, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(llmUseHints[u]!, style: const TextStyle(fontSize: 12, color: C.sub)),
          const SizedBox(height: 8),
          DropdownButtonFormField<int>(
            initialValue: value < 0 ? null : value,
            isExpanded: true,
            hint: const Text('选择模型'),
            items: [
              for (var i = 0; i < options.length; i++)
                DropdownMenuItem(value: i, child: Text('${options[i].$1.name} · ${options[i].$1.labelOf(options[i].$2)}', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (i) async {
              if (i == null) return;
              await s.setChoice(u, ModelChoice(providerId: options[i].$1.id, modelId: options[i].$2));
              st.touch();
            },
          ),
          if (u == LlmUse.web && client?.canWeb == true)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SegmentedButton<WebMode>(
                segments: const [ButtonSegment(value: WebMode.normal, label: Text('联网搜索')), ButtonSegment(value: WebMode.deep, label: Text('深度搜索'))],
                selected: {s.webMode},
                onSelectionChanged: (v) {
                  s.webMode = v.first;
                  st.touch();
                },
              ),
            ),
          if (warn != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(warn, style: const TextStyle(fontSize: 12, color: C.roseDark))),
        ]),
      ),
    );
  }

  Future<void> _addProvider() async {
    final st = context.read<AppState>();
    final s = st.settings;
    final preset = await showModalBottomSheet<ProviderPreset>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.all(16), child: Text('添加服务商', style: TextStyle(fontWeight: FontWeight.w600))),
          for (final p in ProviderPreset.all) ListTile(title: Text(p.name), subtitle: Text(p.baseUrl.isEmpty ? '自己填接口地址' : p.baseUrl), onTap: () => Navigator.pop(c, p)),
        ]),
      ),
    );
    if (preset == null) return;
    final l = s.providers;
    var id = preset.kind;
    while (l.any((x) => x.id == id)) {
      id = '${preset.kind}_${newId().substring(0, 4)}';
    }
    l.add(LlmProvider(id: id, kind: preset.kind, name: preset.name, baseUrl: preset.baseUrl, models: [...preset.defaultModels]));
    await s.saveProviders(l);
    st.touch();
  }
}

class _KeyField extends StatefulWidget {
  final String initial;
  final String hint;
  final Future<void> Function(String) onSaved;
  const _KeyField({required this.initial, required this.hint, required this.onSaved});
  @override
  State<_KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends State<_KeyField> {
  late final ctl = TextEditingController(text: widget.initial);
  bool show = false;
  bool dirty = false;
  @override
  Widget build(BuildContext context) => TextField(
        controller: ctl,
        obscureText: !show,
        decoration: InputDecoration(
          labelText: widget.hint,
          suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(icon: Icon(show ? Icons.visibility_off : Icons.visibility, size: 18), onPressed: () => setState(() => show = !show)),
            if (dirty)
              IconButton(
                icon: const Icon(Icons.check, color: C.sageDark),
                onPressed: () async {
                  await widget.onSaved(ctl.text);
                  setState(() => dirty = false);
                  if (context.mounted) toast(context, '密钥已保存');
                },
              ),
          ]),
        ),
        onChanged: (_) => setState(() => dirty = true),
        onSubmitted: (v) async {
          await widget.onSaved(v);
          setState(() => dirty = false);
        },
      );
}
