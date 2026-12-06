// 添加 / 编辑模型配置：照搬 Proma ChannelForm.tsx（去掉 OAuth 订阅登录与智谱团队版凭证）。
// 基本信息（供应商类型、名称、Base URL + 预览、API Key + 测试连接、启用此配置）→ 已启用模型（思考声明、能看图）→ 可用模型（从供应商获取、搜索、删除、手动添加）。
// 编辑模式自动保存（600 ms 防抖，提示「已保存」）；第三方 Base URL 需确认风险。
import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models.dart' show newId;
import '../../services/ai/channel_test.dart';
import '../../services/ai/channels.dart';
import '../../services/ai/thinking.dart';
import '../../state.dart';
import '../theme.dart';
import 'model_thinking_editor.dart';
import 'widgets.dart';

const _autoSaveDelay = Duration(milliseconds: 600);

class ChannelFormPage extends StatefulWidget {
  final Channel? channel;
  const ChannelFormPage({super.key, this.channel});
  @override
  State<ChannelFormPage> createState() => _ChannelFormPageState();
}

class _ChannelFormPageState extends State<ChannelFormPage> {
  bool get isEdit => widget.channel != null;
  late String provider = widget.channel?.provider ?? 'anthropic';
  late final nameC = TextEditingController(text: widget.channel?.name ?? '');
  late final urlC = TextEditingController(text: widget.channel?.baseUrl ?? providerDefaultUrls['anthropic']!);
  final keyC = TextEditingController();
  final newIdC = TextEditingController();
  final newNameC = TextEditingController();
  final filterC = TextEditingController();
  final urlFocus = FocusNode();
  late String acknowledged = normalizeBaseUrl(widget.channel?.baseUrl ?? providerDefaultUrls[widget.channel?.provider ?? 'anthropic']!);
  late List<ChannelModel> models = [for (final m in widget.channel?.models ?? const <ChannelModel>[]) m.copy()];
  late bool enabled = widget.channel?.enabled ?? true;
  bool showKey = false;
  String? expandedThinking;
  bool saving = false, testing = false, fetching = false;
  ChannelTestResult? testResult;
  FetchModelsResult? fetchResult;
  bool initialized = false;
  Timer? _autoSave;

  @override
  void initState() {
    super.initState();
    final st = context.read<AppState>().settings;
    if (isEdit) keyC.text = st.channelKey(widget.channel!.id);
    urlFocus.addListener(() {
      if (!urlFocus.hasFocus) _onBaseUrlBlur();
    });
    for (final c in [nameC, urlC, keyC]) {
      c.addListener(_changed);
    }
    // 加载完成后再开始自动保存（避免初始化触发）
    WidgetsBinding.instance.addPostFrameCallback((_) => initialized = true);
  }

  @override
  void dispose() {
    _autoSave?.cancel();
    for (final c in [nameC, urlC, keyC, newIdC, newNameC, filterC]) {
      c.dispose();
    }
    urlFocus.dispose();
    super.dispose();
  }

  String get name => nameC.text;
  String get baseUrl => urlC.text;
  String get apiKey => keyC.text.trim();
  bool get hasRequiredSecret => apiKey.isNotEmpty;
  bool get requiresRisk => isThirdPartyBaseUrl(provider, baseUrl) && normalizeBaseUrl(baseUrl) != acknowledged;

  void _changed() {
    if (mounted) setState(() {});
    _scheduleAutoSave();
  }

  void _scheduleAutoSave() {
    if (!isEdit || !initialized || requiresRisk) return;
    _autoSave?.cancel();
    _autoSave = Timer(_autoSaveDelay, _doAutoSave);
  }

  Channel _build({String? id}) => Channel(
    id: id ?? widget.channel?.id ?? newId(),
    name: name.trim(),
    provider: provider,
    baseUrl: baseUrl.trim(),
    models: [for (final m in models) m.copy()],
    enabled: enabled,
    createdAt: widget.channel?.createdAt,
  );

  Future<void> _doAutoSave() async {
    if (!isEdit || !mounted) return;
    final app = context.read<AppState>();
    try {
      await app.settings.upsertChannel(_build());
      // 编辑模式：Key 留空则不更新
      if (apiKey.isNotEmpty) await app.settings.setChannelKey(widget.channel!.id, apiKey);
      app.touch();
      if (mounted) toast(context, '已保存');
    } catch (_) {
      if (mounted) toast(context, '自动保存失败，请检查后手动重试');
    }
  }

  void _setModels(List<ChannelModel> l) {
    setState(() => models = l);
    _scheduleAutoSave();
  }

  // 切换供应商时自动更新 Base URL 与名称，并为支持的渠道自动添加预设模型
  void _onProviderChange(String p) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed == providerLabel(provider)) nameC.text = providerLabel(p);
    setState(() {
      provider = p;
      urlC.text = providerDefaultUrls[p] ?? '';
      acknowledged = normalizeBaseUrl(providerDefaultUrls[p] ?? '');
      testResult = null;
      fetchResult = null;
      if (models.isEmpty) models = providerChangePresetModels(p);
    });
    _scheduleAutoSave();
  }

  Future<bool> _confirmRisk() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('确认使用第三方中转站？'),
        content: const SingleChildScrollView(
          child: Text(
            '该地址并非当前供应商的官方默认 Base URL。中转站可能存在篡改对话内容和模型响应，存在中间人攻击、凭据泄露与隐私风险。\n\n'
            '其协议适配也可能导致上下文窗口、工具调用、多模态或流式内容显示异常。请仅使用你信赖的服务，并先用非敏感内容测试。\n\n'
            '每周一词条仅在你的手机上运行：配置、记录等数据均存储在你的设备上，本应用不会额外构成数据风险。',
            style: TextStyle(height: 1.5),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('知晓并愿意承担风险')),
        ],
      ),
    );
    if (ok == true) {
      setState(() => acknowledged = normalizeBaseUrl(baseUrl));
      _scheduleAutoSave();
      return true;
    }
    return false;
  }

  void _onBaseUrlBlur() {
    if (requiresRisk) _confirmRisk();
  }

  Future<void> _test() async {
    if (requiresRisk && !await _confirmRisk()) return;
    if (!hasRequiredSecret || baseUrl.trim().isEmpty || !mounted) return;
    setState(() {
      testing = true;
      testResult = null;
    });
    final st = context.read<AppState>().settings;
    final client = http.Client();
    try {
      final r = await testChannelDirect(
        client,
        provider: provider,
        baseUrl: baseUrl,
        apiKey: apiKey,
        modelId: resolveDirectTestModelId(provider, models),
        onRequest: () => st.bumpCall('test'),
      );
      if (mounted) setState(() => testResult = r);
    } catch (_) {
      if (mounted) setState(() => testResult = const ChannelTestResult(false, '测试请求失败'));
    } finally {
      client.close();
      if (mounted) setState(() => testing = false);
    }
  }

  Future<void> _fetch() async {
    if (requiresRisk && !await _confirmRisk()) return;
    if (!hasRequiredSecret || baseUrl.trim().isEmpty || !mounted) return;
    setState(() {
      fetching = true;
      fetchResult = null;
    });
    final st = context.read<AppState>().settings;
    final client = http.Client();
    try {
      final r = await fetchModels(client, provider: provider, baseUrl: baseUrl, apiKey: apiKey, onRequest: () => st.bumpCall('test'));
      if (!mounted) return;
      setState(() => fetchResult = r);
      // 拉取失败时保留现有列表
      if (r.success) _setModels(mergeFetchedModels(models, r.models));
    } catch (_) {
      if (mounted) setState(() => fetchResult = const FetchModelsResult(false, '拉取模型请求失败', []));
    } finally {
      client.close();
      if (mounted) setState(() => fetching = false);
    }
  }

  void _addModel() {
    final m = manualModel(models, newIdC.text, newNameC.text);
    if (m == null) {
      if (newIdC.text.trim().isNotEmpty) toast(context, '模型「${newIdC.text.trim()}」已在列表里');
      return;
    }
    newIdC.clear();
    newNameC.clear();
    _setModels([...models, m]);
  }

  void _toggleModel(String id) => _setModels([
    for (final m in models)
      if (m.id == id) (m.copy()..enabled = !m.enabled) else m,
  ]);

  Future<void> _create() async {
    if (models.isEmpty) {
      toast(context, '尚未配置模型，建议先从供应商获取或手动添加');
      return;
    }
    await _saveNew();
  }

  Future<bool> _saveNew() async {
    if (requiresRisk && !await _confirmRisk()) return false;
    if (name.trim().isEmpty || !hasRequiredSecret || !mounted) return false;
    setState(() => saving = true);
    final app = context.read<AppState>();
    try {
      final c = _build(id: newId());
      await app.settings.upsertChannel(c);
      await app.settings.setChannelKey(c.id, apiKey);
      app.touch();
      if (mounted) {
        toast(context, '渠道创建成功');
        Navigator.pop(context, true);
      }
      return true;
    } catch (_) {
      if (mounted) toast(context, '渠道创建失败，请检查配置后重试');
      return false;
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  bool get isDirty => !isEdit && (name.trim().isNotEmpty || apiKey.isNotEmpty || models.isNotEmpty);

  Future<void> _back() async {
    if (isEdit) {
      // 立即落盘还没到点的自动保存
      if (_autoSave?.isActive ?? false) {
        _autoSave!.cancel();
        await _doAutoSave();
      }
      if (mounted) Navigator.pop(context, true);
      return;
    }
    if (!isDirty) {
      Navigator.pop(context, false);
      return;
    }
    final r = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('放弃未保存的更改？'),
        content: Text(models.isEmpty ? '当前尚未配置模型，建议先配置模型再保存。' : '您填写的内容尚未保存，确定要放弃编辑吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, 'discard'), child: const Text('放弃编辑')),
          FilledButton(onPressed: name.trim().isEmpty || !hasRequiredSecret ? null : () => Navigator.pop(c, 'save'), child: const Text('保存并关闭')),
        ],
      ),
    );
    if (!mounted) return;
    if (r == 'discard') Navigator.pop(context, false);
    if (r == 'save') await _saveNew();
  }

  @override
  Widget build(BuildContext context) {
    final enabledModels = models.where((m) => m.enabled).toList();
    final disabled = models.where((m) => !m.enabled).toList();
    final kw = filterC.text.trim().toLowerCase();
    final available = kw.isEmpty ? disabled : disabled.where((m) => m.id.toLowerCase().contains(kw) || m.name.toLowerCase().contains(kw)).toList();
    final options = [...providerOptions, if (!providerOptions.contains(provider)) provider];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(isEdit ? '编辑模型配置' : '添加模型配置'),
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: _back),
          actions: [
            if (!isEdit)
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(
                  onPressed: saving || name.trim().isEmpty || !hasRequiredSecret ? null : _create,
                  child: saving ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('创建'),
                ),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            const AiSection('基本信息'),
            SettingsCard(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                  child: DropdownButtonFormField<String>(
                    initialValue: provider,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '供应商类型'),
                    items: [
                      for (final p in options)
                        DropdownMenuItem(
                          value: p,
                          child: Text(providerLabel(p), overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => v == null ? null : _onProviderChange(v),
                  ),
                ),
                if (provider == 'custom')
                  const Padding(
                    padding: EdgeInsets.fromLTRB(14, 6, 14, 0),
                    child: Text(
                      '用于 OpenAI Chat Completions 的自定义请求地址，会按原样发送请求。若服务提供 Anthropic Messages 端点，请选择「Anthropic 兼容格式」。',
                      style: TextStyle(fontSize: 12, color: C.sub, height: 1.4),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                  child: TextField(
                    controller: nameC,
                    decoration: const InputDecoration(labelText: '供应商名称', hintText: '例如: My Anthropic'),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                  child: TextField(
                    controller: urlC,
                    focusNode: urlFocus,
                    keyboardType: TextInputType.url,
                    onSubmitted: (_) => _onBaseUrlBlur(),
                    decoration: InputDecoration(
                      labelText: urlInputLabel(provider),
                      hintText: urlInputPlaceholder(provider),
                      helperText: baseUrl.trim().isEmpty ? null : '预览：${buildPreviewUrl(baseUrl, provider)}',
                      helperMaxLines: 3,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text('API Key', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                      ),
                      OutlinedButton.icon(
                        onPressed: testing || !hasRequiredSecret || baseUrl.trim().isEmpty ? null : _test,
                        icon: testing
                            ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.bolt, size: 16),
                        label: const Text('测试连接', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
                  child: TextField(
                    controller: keyC,
                    obscureText: !showKey,
                    decoration: InputDecoration(
                      hintText: isEdit ? '留空则不更新' : '输入 API Key',
                      suffixIcon: IconButton(
                        icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        onPressed: () => setState(() => showKey = !showKey),
                      ),
                    ),
                  ),
                ),
                if (testResult != null) Padding(padding: const EdgeInsets.fromLTRB(14, 6, 14, 0), child: ResultLine(testResult!.success, testResult!.message)),
                SwitchListTile(
                  title: const Text('启用此配置'),
                  subtitle: const Text('关闭后该配置的模型不会在选择列表中出现', style: TextStyle(fontSize: 12)),
                  value: enabled,
                  onChanged: (v) {
                    setState(() => enabled = v);
                    _scheduleAutoSave();
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            AiSection('已启用模型', description: enabledModels.isEmpty ? null : '${enabledModels.length} 个模型'),
            SettingsCard(
              children: [
                if (enabledModels.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text('还没有启用任何模型，从下方可用模型中选择', style: TextStyle(color: C.sub, fontSize: 13)),
                    ),
                  ),
                for (final m in enabledModels) _enabledRow(m),
              ],
            ),
            const SizedBox(height: 20),
            AiSection(
              '可用模型',
              action: OutlinedButton.icon(
                onPressed: fetching || !hasRequiredSecret || baseUrl.trim().isEmpty ? null : _fetch,
                icon: fetching
                    ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.download_outlined, size: 16),
                label: const Text('从供应商获取', style: TextStyle(fontSize: 12)),
              ),
            ),
            if (fetchResult != null) Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 6), child: ResultLine(fetchResult!.success, fetchResult!.message)),
            SettingsCard(
              children: [
                if (disabled.length > 5)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                    child: TextField(
                      controller: filterC,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: '搜索可用模型...', isDense: true),
                    ),
                  ),
                if (disabled.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
                    child: Text(
                      kw.isEmpty ? '${disabled.length} 个可用模型' : '${available.length} / ${disabled.length} 个可用模型',
                      style: const TextStyle(fontSize: 12, color: C.sub),
                    ),
                  ),
                for (final m in available)
                  InkWell(
                    onTap: () => _toggleModel(m.id),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
                      child: Row(
                        children: [
                          const Icon(Icons.add, size: 16, color: C.sub),
                          const SizedBox(width: 8),
                          Expanded(child: _modelName(m)),
                          IconButton(
                            tooltip: '删除',
                            icon: const Icon(Icons.close, size: 16, color: C.sub),
                            onPressed: () => _setModels(models.where((x) => x.id != m.id).toList()),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (kw.isNotEmpty && available.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text('未找到匹配的模型', style: TextStyle(color: C.sub, fontSize: 13)),
                    ),
                  ),
                if (kw.isEmpty && disabled.isEmpty && models.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Text('所有模型已启用', style: TextStyle(color: C.sub, fontSize: 13)),
                    ),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: newIdC,
                          onChanged: (_) => setState(() {}),
                          onSubmitted: (_) => _addModel(),
                          decoration: const InputDecoration(hintText: '模型 ID（如 deepseek-v4-flash）', isDense: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: newNameC,
                          onSubmitted: (_) => _addModel(),
                          decoration: const InputDecoration(hintText: '显示名称（可选）', isDense: true),
                        ),
                      ),
                      IconButton(onPressed: newIdC.text.trim().isEmpty ? null : _addModel, icon: const Icon(Icons.add)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _modelName(ChannelModel m) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: m.name,
          style: const TextStyle(fontSize: 14, color: C.text),
        ),
        if (m.name != m.id)
          TextSpan(
            text: ' (${m.id})',
            style: const TextStyle(fontSize: 13, color: C.sub),
          ),
      ],
    ),
  );

  Widget _enabledRow(ChannelModel m) {
    final manualThinking = m.thinking != null && (m.thinking!.mode != 'auto' || manualThinkingEncoding(m.thinking) != null);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle, size: 16, color: C.sageDark),
              const SizedBox(width: 8),
              Expanded(child: _modelName(m)),
              IconButton(
                tooltip: '取消启用',
                icon: const Icon(Icons.close, size: 16, color: C.sub),
                onPressed: () => _toggleModel(m.id),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              ActionChip(
                avatar: Icon(Icons.psychology_outlined, size: 14, color: manualThinking ? C.sageDark : C.sub),
                label: Text(summarizeModelThinking(provider, m.id, m.thinking), style: TextStyle(fontSize: 11, color: manualThinking ? C.sageDark : C.sub)),
                tooltip: '思考深度设置',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => expandedThinking = expandedThinking == m.id ? null : m.id),
              ),
              // 本 App 扩展：识图功能只能选标了「能看图」的模型
              FilterChip(
                avatar: Icon(Icons.image_outlined, size: 14, color: m.vision ? C.sageDark : C.sub),
                label: Text('能看图', style: TextStyle(fontSize: 11, color: m.vision ? C.sageDark : C.sub)),
                selected: m.vision,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                onSelected: (v) => _setModels([
                  for (final x in models)
                    if (x.id == m.id) (x.copy()..vision = v) else x,
                ]),
              ),
            ],
          ),
          if (expandedThinking == m.id)
            ModelThinkingEditor(
              provider: provider,
              modelId: m.id,
              config: m.thinking,
              onChange: (cfg) => _setModels([
                for (final x in models)
                  if (x.id == m.id) (x.copy()..thinking = cfg) else x,
              ]),
            ),
        ],
      ),
    );
  }
}
