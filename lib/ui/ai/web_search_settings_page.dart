// 「联网搜索」设置：照搬 Proma（安卓本地版）WebSearchSettings.tsx 与 web-tools/ipc.ts。
// 搜索服务列表有顺序：从上到下依次尝试，失败 / 限流 / 没结果时自动换下一个；每个服务单独开关。
// 编辑页「检测」真实搜一次（当前填写的内容无需先保存）；SearXNG / 联网模型可「拉取」。Key 存在系统安全存储。
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../services/ai/search/search.dart';
import '../../services/settings.dart';
import '../../state.dart';
import '../theme.dart';
import 'widgets.dart';

class _Meta {
  final String desc;
  final String? keyLabel, keyHint, urlHint;
  final bool needKey, url;
  const _Meta(this.desc, {this.keyLabel, this.keyHint, this.needKey = false, this.url = false, this.urlHint});
}

const _meta = {
  'deepseek': _Meta(
    '约 5 元 / 千次。可用官方接口或兼容的中转站；官方接口在未单独填 Key 时会复用官方 DeepSeek 模型渠道的 Key。中转站必须填写它自己的 Key。',
    keyLabel: 'DeepSeek API Key',
    keyHint: 'platform.deepseek.com 或你的中转站获取',
    needKey: true,
    url: true,
    urlHint: 'https://api.deepseek.com/v1',
  ),
  'bocha': _Meta('国内结果好，新用户有免费额度。', keyLabel: '博查 API Key', keyHint: 'open.bochaai.com 获取', needKey: true),
  'tavily': _Meta('面向 AI 的搜索，海外。', keyLabel: 'Tavily API Key', keyHint: 'tavily.com 获取', needKey: true),
  'brave': _Meta('独立索引，隐私友好，有免费档。', keyLabel: 'Brave API Key', keyHint: 'brave.com/search/api 获取（X-Subscription-Token）', needKey: true),
  'exa': _Meta('语义搜索，结果带正文片段。', keyLabel: 'Exa API Key', keyHint: 'exa.ai 获取', needKey: true),
  'serper': _Meta('Google 搜索结果的 API，按次计费，有免费额度。', keyLabel: 'Serper API Key', keyHint: 'serper.dev 获取', needKey: true),
  'jina': _Meta('s.jina.ai，有免费额度。', keyLabel: 'Jina API Key', keyHint: 'jina.ai 获取', needKey: true),
  'google': _Meta(
    'Programmable Search Engine：需要 API Key 和搜索引擎 ID（cx）。每天 100 次免费。',
    keyLabel: 'Google API Key',
    keyHint: 'console.cloud.google.com 启用 Custom Search API 获取',
    needKey: true,
  ),
  'searxng': _Meta(
    '自己部署的 SearXNG，需开启 JSON 格式（settings.yml 的 search.formats 含 json）。Key 可选。',
    keyLabel: 'Key / Token（可选）',
    url: true,
    urlHint: '例如 https://searx.example.com',
  ),
  'custom': _Meta('任意 HTTP 搜索 API：自己填地址、Key 放哪里、结果字段怎么对应。', keyLabel: 'API Key', url: true, urlHint: '例如 https://api.example.com/v1/search'),
  'model': _Meta(
    'OpenAI 兼容的联网模型（Perplexity sonar、通义千问 enable_search 等）：搜索时把问题发给模型，用它的回答和引用来源当作结果。',
    keyLabel: 'API Key',
    url: true,
    urlHint: '例如 https://api.perplexity.ai',
  ),
};

const _orderAdd = ['brave', 'exa', 'serper', 'jina', 'google', 'searxng', 'custom', 'model', 'deepseek', 'bocha', 'tavily'];

bool looksOfficialDeepSeekBase(String u) {
  if (u.trim().isEmpty) return true;
  final h = Uri.tryParse(u.trim())?.host.toLowerCase() ?? '';
  return h.isNotEmpty && h.endsWith('deepseek.com');
}

String _sec(int? ms) => ms == null ? '' : (ms < 1000 ? '$ms 毫秒' : '${(ms / 100).round() / 10} 秒');

/// 列表行的状态文字（ListView：复用模型渠道 Key / 已配置 / 中转站未填 Key / 配置不完整 / 未填 Key）。
String serviceStatusText(Settings st, SearchServiceStored s) {
  final hasKey = st.searchKey(s.id).isNotEmpty;
  final keyFromChannel = s.kind == 'deepseek' && !hasKey && isOfficialDeepSeekToolsBase(s.baseUrl) && st.officialDeepSeekChannelKey().isNotEmpty;
  if (st.resolveSearch(s) != null) return keyFromChannel ? '复用模型渠道 Key' : '已配置';
  if (s.kind == 'deepseek' && (s.baseUrl ?? '').isNotEmpty && !looksOfficialDeepSeekBase(s.baseUrl!) && !hasKey) return '中转站未填 Key';
  if (hasKey || s.kind == 'searxng' || s.kind == 'custom' || s.kind == 'model') return '配置不完整';
  return '未填 Key';
}

class WebSearchSettingsPage extends StatefulWidget {
  const WebSearchSettingsPage({super.key});
  @override
  State<WebSearchSettingsPage> createState() => _WebSearchSettingsPageState();
}

class _WebSearchSettingsPageState extends State<WebSearchSettingsPage> {
  Settings get st => context.read<AppState>().settings;

  Future<void> _move(int i, int dir) async {
    final l = st.searchServices;
    final j = i + dir;
    if (j < 0 || j >= l.length) return;
    final t = l[i];
    l[i] = l[j];
    l[j] = t;
    await st.saveSearchServices(l);
    setState(() {});
  }

  Future<void> _toggle(SearchServiceStored s, bool v) async {
    await st.saveSearchServices([
      for (final x in st.searchServices)
        if (x.id == s.id) (x..enabled = v) else x,
    ]);
    setState(() {});
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().settings;
    final list = s.searchServices;
    final chain = s.resolveSearchChain();
    final chainText = chain.map((c) => c.label).join(' → ');
    return Scaffold(
      appBar: AppBar(title: const Text('联网搜索')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const AiSection('联网搜索', description: '在「每日推荐」打开联网后，模型可以搜索网页并读取网页内容（模型自己决定何时调用 WebSearch / WebFetch）。'),
          const SettingsCard(
            children: [
              ListTile(
                leading: Icon(Icons.public, color: C.greyBlue),
                title: Text('自带联网的渠道'),
                subtitle: Text(
                  '官方 DeepSeek 渠道使用 DeepSeek 自带的联网搜索与链接阅读；阿里百炼（通义千问）渠道使用百炼联网搜索，都不需要下方的搜索服务。其它模型使用下方的搜索服务。',
                  style: TextStyle(fontSize: 12, height: 1.45),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          AiSection(
            '搜索服务',
            description: '从上到下依次尝试；某个服务失败、被限流或没有结果时自动换下一个。用开关停用，用箭头调整顺序。',
            action: OutlinedButton.icon(onPressed: () => _open(const _PickerPage()), icon: const Icon(Icons.add, size: 16), label: const Text('添加')),
          ),
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                child: chainText.isNotEmpty
                    ? Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(
                              text: '当前搜索顺序：',
                              style: TextStyle(color: C.sub),
                            ),
                            TextSpan(
                              text: chainText,
                              style: const TextStyle(color: C.text),
                            ),
                          ],
                        ),
                        style: const TextStyle(fontSize: 12),
                      )
                    : const Text('当前没有可用的搜索服务：联网时只能读取网页链接。请填写 Key 并启用至少一个服务。', style: TextStyle(fontSize: 12, color: Color(0xFFB7791F))),
              ),
              const Divider(height: 1),
              for (var i = 0; i < list.length; i++) _row(s, list, i),
            ],
          ),
          const SizedBox(height: 24),
          const AiSection(
            '网页读取',
            description: 'WebFetch 在手机上直接抓取网页正文，不另外收费；需要 JS 渲染或抓取失败的网页，有已启用的 DeepSeek 搜索服务时会改用它的抓取接口（官方或中转站；多个时按顺序尝试）。出于安全考虑，不会抓取本机或局域网地址。',
          ),
        ],
      ),
    );
  }

  Widget _row(Settings s, List<SearchServiceStored> list, int i) {
    final x = list[i];
    final ready = s.resolveSearch(x) != null;
    final label = serviceLabel(x);
    final kindLabel = searchKindLabels[x.kind]!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 2, 8, 2),
      child: Row(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 26,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: '上移',
                  onPressed: i == 0 ? null : () => _move(i, -1),
                  icon: const Icon(Icons.keyboard_arrow_up, size: 20),
                ),
              ),
              SizedBox(
                height: 26,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: '下移',
                  onPressed: i == list.length - 1 ? null : () => _move(i, 1),
                  icon: const Icon(Icons.keyboard_arrow_down, size: 20),
                ),
              ),
            ],
          ),
          Expanded(
            child: InkWell(
              onTap: () => _open(SearchServiceEditorPage(existing: x)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 18,
                      child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: C.sub)),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: x.enabled ? C.text : C.sub),
                          ),
                          const SizedBox(height: 2),
                          Text.rich(
                            TextSpan(
                              children: [
                                if (label != kindLabel)
                                  TextSpan(
                                    text: '$kindLabel · ',
                                    style: const TextStyle(color: C.sub),
                                  ),
                                TextSpan(
                                  text: serviceStatusText(s, x),
                                  style: TextStyle(color: ready ? C.sageDark : const Color(0xFFB7791F)),
                                ),
                              ],
                            ),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 18, color: C.sub),
                  ],
                ),
              ),
            ),
          ),
          Switch(value: x.enabled, onChanged: (v) => _toggle(x, v)),
        ],
      ),
    );
  }
}

class _PickerPage extends StatelessWidget {
  const _PickerPage();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('添加搜索服务')),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        SettingsCard(
          children: [
            for (final k in _orderAdd)
              ListTile(
                title: Text(searchKindLabels[k]!, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(_meta[k]!.desc, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => SearchServiceEditorPage(kind: k))),
              ),
          ],
        ),
      ],
    ),
  );
}

/// 编辑页（新增时 [kind]，编辑时 [existing]）。
class SearchServiceEditorPage extends StatefulWidget {
  final SearchServiceStored? existing;
  final String? kind;
  const SearchServiceEditorPage({super.key, this.existing, this.kind});
  @override
  State<SearchServiceEditorPage> createState() => _SearchServiceEditorPageState();
}

class _SearchServiceEditorPageState extends State<SearchServiceEditorPage> {
  late final SearchServiceStored? base = widget.existing;
  late final String kind = base?.kind ?? widget.kind!;
  late final _Meta m = _meta[kind]!;
  late final nameC = TextEditingController(text: base?.name == searchKindLabels[kind] ? '' : (base?.name ?? ''));
  late final urlC = TextEditingController(text: base?.baseUrl ?? '');
  late final cxC = TextEditingController(text: base?.cx ?? '');
  final keyC = TextEditingController();
  late List<String> engines = [...?base?.engines];
  late List<String> categories = [...?base?.categories];
  late CustomApiConfig custom = base?.custom?.copy() ?? CustomApiConfig();
  late final headersC = TextEditingController(text: custom.headers.map((h) => '${h.$1}: ${h.$2}').join('\n'));
  late final bodyC = TextEditingController(text: custom.bodyTemplate ?? '');
  late final modelC = TextEditingController(text: base?.model?.modelId ?? '');
  late final extraC = TextEditingController(text: base?.model?.extraBody ?? '');
  late SearchAvailable available = base?.available ?? const SearchAvailable();
  late bool hasKey = base != null && context.read<AppState>().settings.searchKey(base!.id).isNotEmpty;
  String? busy; // save / test / pull / delete
  ServiceTestResult? test;
  (bool, String)? pullMsg;
  bool confirmDelete = false;
  bool showKey = false;

  Settings get st => context.read<AppState>().settings;

  @override
  void dispose() {
    for (final c in [nameC, urlC, cxC, keyC, headersC, bodyC, modelC, extraC]) {
      c.dispose();
    }
    super.dispose();
  }

  void _upd(VoidCallback f) => setState(() {
    f();
    test = null;
  });

  List<(String, String)> _textToHeaders(String t) => [
    for (final l in t.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty))
      if (l.indexOf(':') > 0) (l.substring(0, l.indexOf(':')).trim(), l.substring(l.indexOf(':') + 1).trim()),
  ];

  /// 草稿 → 存储格式（ipc.ts applyDraft）。
  SearchServiceStored _draft({String? id}) {
    final n = nameC.text.trim();
    final u = urlC.text.trim();
    String? baseUrl;
    if (m.url && u.isNotEmpty) {
      if (kind == 'deepseek') {
        try {
          baseUrl = normalizeDeepSeekBase(u);
        } catch (_) {
          baseUrl = u;
        }
      } else {
        baseUrl = u.replaceAll(RegExp(r'/+$'), '');
        if (baseUrl.isEmpty) baseUrl = null;
      }
    } else if (!m.url) {
      baseUrl = base?.baseUrl;
    }
    return SearchServiceStored(
      id: id ?? base?.id ?? 'draft',
      kind: kind,
      name: n.isEmpty ? null : n,
      enabled: base?.enabled ?? true,
      baseUrl: baseUrl,
      cx: kind == 'google' ? (cxC.text.trim().isEmpty ? null : cxC.text.trim()) : base?.cx,
      engines: kind == 'searxng' ? engines.where((e) => e.isNotEmpty).toList() : base?.engines,
      categories: kind == 'searxng' ? categories.where((e) => e.isNotEmpty).toList() : base?.categories,
      available: available,
      custom: kind == 'custom'
          ? (custom.copy()
              ..headers = _textToHeaders(headersC.text)
              ..bodyTemplate = bodyC.text)
          : base?.custom,
      model: kind == 'model' ? ModelSearchConfig(modelC.text.trim(), extraC.text.trim().isEmpty ? null : extraC.text.trim()) : base?.model,
    );
  }

  /// 检测 / 拉取用的 Key：填了新 Key 用新的，否则沿用已保存的。
  String get _effectiveKey => keyC.text.trim().isNotEmpty ? keyC.text.trim() : (base == null ? '' : st.searchKey(base!.id));

  bool get _keyFromChannel =>
      kind == 'deepseek' &&
      !hasKey &&
      isOfficialDeepSeekToolsBase(urlC.text.trim().isEmpty ? null : urlC.text.trim()) &&
      st.officialDeepSeekChannelKey().isNotEmpty;

  Future<void> _save() async {
    final d = _draft();
    final err = validateSearchDraft(d);
    if (err != null) {
      toast(context, err);
      return;
    }
    setState(() => busy = 'save');
    final l = st.searchServices;
    final i = base == null ? -1 : l.indexWhere((x) => x.id == base!.id);
    String id;
    if (i >= 0) {
      id = base!.id;
      l[i] = d..id = id;
    } else {
      id = st.newSearchServiceId(kind);
      l.add(
        d
          ..id = id
          ..enabled = true,
      );
    }
    await st.saveSearchServices(l);
    if (keyC.text.trim().isNotEmpty) await st.setSearchKey(id, keyC.text.trim());
    if (!mounted) return;
    context.read<AppState>().touch();
    toast(context, '已保存');
    Navigator.pop(context);
  }

  Future<void> _clearKey() async {
    if (base == null) return;
    await st.setSearchKey(base!.id, '');
    if (!mounted) return;
    setState(() => hasKey = false);
    toast(context, '已清除 Key');
  }

  Future<void> _remove() async {
    if (base == null) return;
    setState(() => busy = 'delete');
    await st.removeSearchService(base!.id);
    if (!mounted) return;
    context.read<AppState>().touch();
    toast(context, '已删除');
    Navigator.pop(context);
  }

  Future<void> _runTest() async {
    setState(() {
      busy = 'test';
      test = null;
    });
    final d = _draft();
    final err = validateSearchDraft(d);
    ServiceTestResult r;
    if (err != null) {
      r = ServiceTestResult(ok: false, code: 'bad_request', reason: '配置不完整', error: err);
    } else {
      final svc = resolveService(d..enabled = true, _effectiveKey, st.officialDeepSeekChannelKey());
      if (svc == null) {
        final needRelayKey = kind == 'deepseek' && !isOfficialDeepSeekToolsBase(d.baseUrl);
        r = ServiceTestResult(
          ok: false,
          code: 'not_configured',
          reason: '配置不完整',
          error: needRelayKey ? '填写了中转站地址后，必须使用该中转站自己的 Key，不能复用官方 DeepSeek 渠道的 Key' : '还没有填写这个搜索服务必需的 Key / 地址',
        );
      } else {
        final client = http.Client();
        try {
          r = await testSearchService(WebHttp(client, onRequest: () => st.bumpCall('test')), svc);
        } catch (e) {
          r = ServiceTestResult(ok: false, error: '$e');
        } finally {
          client.close();
        }
      }
    }
    if (mounted) {
      setState(() {
        test = r;
        busy = null;
      });
    }
  }

  Future<void> _runPull() async {
    setState(() {
      busy = 'pull';
      pullMsg = null;
    });
    final d = _draft();
    final client = http.Client();
    try {
      final h = WebHttp(client, onRequest: () => st.bumpCall('test'));
      if ((d.baseUrl ?? '').isEmpty) throw const WebToolError('请先填写接口地址', 'not_configured');
      SearchAvailable got;
      if (kind == 'model') {
        got = SearchAvailable(models: await pullModelList(h, d.baseUrl!, _effectiveKey));
      } else {
        final x = await pullSearxngConfig(h, d.baseUrl!, _effectiveKey);
        got = SearchAvailable(engines: x.engines, categories: x.categories);
      }
      final merged = SearchAvailable(
        engines: got.engines ?? available.engines,
        categories: got.categories ?? available.categories,
        models: got.models ?? available.models,
      );
      // 已保存的服务：结果缓存在服务上
      if (base != null) {
        await st.saveSearchServices([
          for (final x in st.searchServices)
            if (x.id == base!.id) (x..available = merged) else x,
        ]);
      }
      final n = got.models?.length ?? got.engines?.length ?? 0;
      if (mounted) {
        setState(() {
          available = merged;
          pullMsg = (true, kind == 'model' ? '拉取到 $n 个模型' : '拉取到 $n 个引擎、${got.categories?.length ?? 0} 个分类');
        });
      }
    } catch (e) {
      if (mounted) setState(() => pullMsg = (false, e is WebToolError ? e.message : '$e'));
    } finally {
      client.close();
      if (mounted) setState(() => busy = null);
    }
  }

  Widget _field(TextEditingController c, String label, {String? hint, String? desc, int maxLines = 1, bool obscure = false, Widget? suffix}) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
    child: TextField(
      controller: c,
      maxLines: obscure ? 1 : maxLines,
      minLines: 1,
      obscureText: obscure,
      onChanged: (_) => _upd(() {}),
      style: maxLines > 1 ? const TextStyle(fontFamily: 'monospace', fontSize: 13) : null,
      decoration: InputDecoration(labelText: label, hintText: hint, helperText: desc, helperMaxLines: 4, suffixIcon: suffix),
    ),
  );

  Widget _chips(String title, List<(String, bool)> items, List<String> picked, ValueChanged<String> onToggle, {bool single = false, String? hint}) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$title${!single && picked.isNotEmpty ? '（已选 ${picked.length}）' : ''}', style: const TextStyle(fontSize: 12, color: C.sub)),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 200),
          child: SingleChildScrollView(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (id, dim) in items)
                  FilterChip(
                    label: Text(id, style: TextStyle(fontSize: 12, color: dim && !picked.contains(id) ? C.sub.withValues(alpha: 0.6) : null)),
                    selected: picked.contains(id),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => onToggle(id),
                  ),
              ],
            ),
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(hint, style: const TextStyle(fontSize: 11, color: C.sub)),
          ),
      ],
    ),
  );

  Widget _pullRow(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
    child: Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          onPressed: busy != null || urlC.text.trim().isEmpty ? null : _runPull,
          icon: busy == 'pull'
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.download_outlined, size: 16),
          label: Text(label),
        ),
        if (pullMsg != null) ResultLine(pullMsg!.$1, pullMsg!.$2),
      ],
    ),
  );

  List<String> _toggleIn(List<String> arr, String v) => arr.contains(v) ? arr.where((x) => x != v).toList() : [...arr, v];

  @override
  Widget build(BuildContext context) {
    final label = searchKindLabels[kind]!;
    final relay = kind == 'deepseek' && !looksOfficialDeepSeekBase(urlC.text);
    final showKeyField = m.needKey || kind == 'searxng' || kind == 'model' || (kind == 'custom' && custom.keyIn != 'none');
    final models = available.models ?? const <String>[];
    final engs = available.engines ?? const <SearxngEngine>[];
    final cats = available.categories ?? const <String>[];
    return Scaffold(
      appBar: AppBar(title: Text(base != null ? '编辑：${nameC.text.trim().isEmpty ? label : nameC.text.trim()}' : '添加：$label')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          AiSection(label, description: m.desc),
          SettingsCard(
            children: [
              _field(nameC, '名称（可选）', hint: label, desc: '多个同类服务时用来区分。'),
              if (m.url)
                _field(
                  urlC,
                  kind == 'searxng' ? '站点地址' : '接口地址',
                  hint: m.urlHint,
                  desc: switch (kind) {
                    'deepseek' => '用中转站时填它的地址，如 https://xxx.com/v1，搜索和网页抓取都会走这里。留空则使用官方接口。',
                    'model' => '到 /v1 为止即可（会自动拼上 /chat/completions；也可直接粘贴完整地址）。',
                    'custom' => '完整的搜索接口地址（不含查询参数；可带固定参数）。',
                    _ => null,
                  },
                ),
              if (kind == 'google') _field(cxC, '搜索引擎 ID（cx）', hint: '例如 0123456789abcdef0', desc: 'programmablesearchengine.google.com 创建搜索引擎后获得。'),
              if (showKeyField)
                _field(
                  keyC,
                  '${m.keyLabel ?? 'API Key'}${hasKey ? '（已保存）' : ''}',
                  obscure: !showKey,
                  hint: hasKey
                      ? '已保存，输入新 Key 可替换'
                      : relay
                      ? '中转站需填写它自己的 Key'
                      : _keyFromChannel
                      ? '留空：复用官方 DeepSeek 渠道的 Key'
                      : '粘贴 Key',
                  desc: relay ? '填写了中转地址后必须用该中转站的 Key，不会使用官方 DeepSeek 渠道的 Key。' : m.keyHint,
                  suffix: IconButton(
                    icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    onPressed: () => setState(() => showKey = !showKey),
                  ),
                ),
              if (hasKey)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 14, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(onPressed: _clearKey, child: const Text('清除已保存的 Key')),
                  ),
                ),
            ],
          ),
          if (kind == 'searxng') ...[
            const SizedBox(height: 20),
            const AiSection('引擎与分类', description: '点「拉取」从站点读取可用的引擎与分类，勾选要使用的；都不勾选时使用站点默认。'),
            SettingsCard(
              children: [
                _pullRow('拉取'),
                if (cats.isNotEmpty) _chips('分类', [for (final c in cats) (c, false)], categories, (id) => _upd(() => categories = _toggleIn(categories, id))),
                if (engs.isNotEmpty)
                  _chips(
                    '引擎',
                    [for (final e in engs) (e.name, !e.enabled)],
                    engines,
                    (id) => _upd(() => engines = _toggleIn(engines, id)),
                    hint: '灰色的是站点里已停用的引擎',
                  ),
                if ((engines.isNotEmpty || categories.isNotEmpty) && engs.isEmpty && cats.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Text('已选：${[...categories, ...engines].join('、')}（点「拉取」可重新选择）', style: const TextStyle(fontSize: 12, color: C.sub)),
                  ),
              ],
            ),
          ],
          if (kind == 'model') ...[
            const SizedBox(height: 20),
            const AiSection('模型', description: '点「拉取」读取 /models 模型列表后选择，也可以直接填写模型名。'),
            SettingsCard(
              children: [
                _field(modelC, '模型', hint: '例如 sonar / qwen-plus'),
                _pullRow('拉取模型'),
                if (models.isNotEmpty) _chips('可选模型', [for (final x in models) (x, false)], [modelC.text], (id) => _upd(() => modelC.text = id), single: true),
                _field(extraC, '额外请求参数（JSON，可选）', hint: '{"enable_search": true}', desc: '合并进请求体。通义千问：{"enable_search":true}；Perplexity 不需要。', maxLines: 4),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 0, 14, 6),
                  child: Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () => _upd(() {
                          urlC.text = 'https://api.perplexity.ai';
                          modelC.text = 'sonar';
                          extraC.text = '';
                        }),
                        child: const Text('填入 Perplexity'),
                      ),
                      TextButton(
                        onPressed: () => _upd(() {
                          urlC.text = 'https://dashscope.aliyuncs.com/compatible-mode/v1';
                          modelC.text = 'qwen-plus';
                          extraC.text = '{"enable_search":true,"search_options":{"forced_search":true}}';
                        }),
                        child: const Text('填入通义千问'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
          if (kind == 'custom') ..._customSections(),
          const SizedBox(height: 20),
          const AiSection('检测', description: '用「Proma AI」真实搜索一次，当前填写的内容无需先保存。自定义接口会在下方显示解析出的结果预览。'),
          SettingsCard(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy != null ? null : _runTest,
                      icon: busy == 'test'
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.bolt, size: 16),
                      label: const Text('检测'),
                    ),
                    if (test != null) _TestPanel(test!),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: busy != null ? null : _save,
                  child: busy == 'save'
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(base != null ? '保存' : '添加'),
                ),
              ),
              if (base != null) ...[
                const SizedBox(width: 8),
                confirmDelete
                    ? FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: C.roseDark, minimumSize: const Size(0, 44)),
                        onPressed: busy != null ? null : _remove,
                        child: const Text('确认删除'),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
                        onPressed: busy != null ? null : () => setState(() => confirmDelete = true),
                        child: const Icon(Icons.delete_outline, size: 18),
                      ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _customSections() => [
    const SizedBox(height: 20),
    const AiSection('请求', description: '查询词用 {query}，数量用 {count}，Key 用 {key}（只能出现在请求头值里）。'),
    SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
          child: Row(
            children: [
              const Expanded(child: Text('请求方式', style: TextStyle(fontSize: 14))),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'GET', label: Text('GET')),
                  ButtonSegment(value: 'POST', label: Text('POST')),
                ],
                selected: {custom.method},
                onSelectionChanged: (v) => _upd(() => custom.method = v.first),
              ),
            ],
          ),
        ),
        if (custom.method == 'GET') ...[
          _inline('查询词参数名', custom.queryParam ?? '', 'q', (v) => custom.queryParam = v),
          _inline('数量参数名（可选）', custom.countParam ?? '', '例如 count / num', (v) => custom.countParam = v),
        ] else
          _field(bodyC, '请求体模板（JSON）', hint: '{"q":"{query}","num":{count}}', desc: '{query} 放在引号里（会自动转义），{count} 是数字不加引号。', maxLines: 5),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
          child: DropdownButtonFormField<String>(
            initialValue: custom.keyIn,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Key 放在'),
            items: const [
              DropdownMenuItem(value: 'bearer', child: Text('请求头 Authorization: Bearer')),
              DropdownMenuItem(value: 'header', child: Text('自定义请求头')),
              DropdownMenuItem(value: 'query', child: Text('查询参数')),
              DropdownMenuItem(value: 'none', child: Text('不需要 Key')),
            ],
            onChanged: (v) => _upd(() => custom.keyIn = v ?? 'bearer'),
          ),
        ),
        if (custom.keyIn == 'header' || custom.keyIn == 'query')
          _inline(
            custom.keyIn == 'header' ? '请求头名称' : '参数名',
            custom.keyName ?? '',
            custom.keyIn == 'header' ? 'X-API-KEY' : 'api_key',
            (v) => custom.keyName = v,
          ),
        _field(headersC, '额外请求头（可选）', hint: 'Name: value\nX-Source: weekly-perks', desc: '每行一个，格式「名称: 值」。', maxLines: 4),
      ],
    ),
    const SizedBox(height: 20),
    const AiSection('结果映射', description: '用 JSON 路径指出返回内容里各字段的位置，如 data.items[0].title。根本身是数组时「结果数组」填 \$。字段可用 | 写备选，如 snippet|description。'),
    SettingsCard(
      children: [
        _inline('结果数组', custom.map['results'] ?? '', 'results', (v) => custom.map['results'] = v),
        _inline('标题', custom.map['title'] ?? '', 'title', (v) => custom.map['title'] = v),
        _inline('网址', custom.map['url'] ?? '', 'url', (v) => custom.map['url'] = v),
        _inline('摘要（可选）', custom.map['snippet'] ?? '', 'snippet', (v) => custom.map['snippet'] = v),
        _inline('正文片段（可选）', custom.map['content'] ?? '', 'content', (v) => custom.map['content'] = v),
      ],
    ),
  ];

  Widget _inline(String label, String value, String hint, ValueChanged<String> set) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
    child: TextFormField(
      key: ValueKey('custom-$label-${custom.keyIn}-${custom.method}'),
      initialValue: value,
      onChanged: (v) => _upd(() => set(v)),
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );
}

class _TestPanel extends StatelessWidget {
  final ServiceTestResult r;
  const _TestPanel(this.r);

  Widget _part(String label, ServiceTestPart p) {
    if (p.ok) {
      final detail = label == '抓取'
          ? '可用${p.ms != null ? '，用时 ${_sec(p.ms)}' : ''}${p.title != null ? '；标题：${_cut(p.title!, 40)}' : ''}${p.sample != null ? ' — ${p.sample}' : ''}'
          : '可用：${p.count ?? ''} 条结果${p.ms != null ? '，用时 ${_sec(p.ms)}' : ''}${p.sample != null ? '；第一条：${_cut(p.sample!, 40)}' : ''}';
      return ResultLine(true, '$label$detail');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ResultLine(false, '$label${p.reason != null ? '（${p.reason}）' : ''}：${p.error ?? ''}'),
        if (p.code != null && testReasonTips[p.code] != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 2),
            child: Text('${testReasonTips[p.code]}${p.ms != null ? ' · 用时 ${_sec(p.ms)}' : ''}', style: const TextStyle(fontSize: 11, color: C.sub)),
          ),
      ],
    );
  }

  static String _cut(String s, int n) => s.length > n ? s.substring(0, n) : s;

  Widget _preview() => Container(
    margin: const EdgeInsets.only(top: 6),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(color: C.bg.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('解析预览', style: TextStyle(fontSize: 11, color: C.sub)),
        for (final x in r.results!.take(3))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  x.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                Text(
                  x.url.isEmpty ? '（无网址，模型回答）' : x.url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: C.sageDark),
                ),
                if (x.snippet.isNotEmpty)
                  Text(
                    x.snippet,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: C.sub),
                  ),
              ],
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    if (r.search != null || r.fetch != null) {
      if (r.search != null) children.add(_part('搜索', r.search!));
      if (r.fetch != null) children.add(_part('抓取', r.fetch!));
      if (r.ok && (r.results?.isNotEmpty ?? false)) children.add(_preview());
    } else if (r.ok) {
      children.add(ResultLine(true, '可用：${r.count} 条结果，用时 ${_sec(r.ms)}${r.sample != null ? '；第一条：${_cut(r.sample!, 40)}' : ''}'));
      if (r.results?.isNotEmpty ?? false) children.add(_preview());
    } else {
      children.add(ResultLine(false, '${r.reason != null ? '${r.reason}：' : ''}${r.error ?? ''}'));
      if (r.code != null && testReasonTips[r.code] != null) {
        children.add(
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 2),
            child: Text('${testReasonTips[r.code]}${r.ms != null ? ' · 用时 ${_sec(r.ms)}' : ''}', style: const TextStyle(fontSize: 11, color: C.sub)),
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [for (final c in children) Padding(padding: const EdgeInsets.only(bottom: 4), child: c)],
      ),
    );
  }
}
