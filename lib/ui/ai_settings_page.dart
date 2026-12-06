// 「我的 → AI 模型」：结构照搬 Proma 设置里的「模型配置」（ChannelSettings）+「联网搜索」，再加上本 App 的两个功能模型。
// - 模型配置：渠道列表（启用开关、编辑、删除），添加配置 → ChannelFormPage
// - 功能模型：整理词条与点评、识图各选一个已启用渠道里的已启用模型 + 思考档位
// - 联网搜索：每日推荐是否联网（Proma Chat 的地球开关）→ WebSearchSettingsPage（搜索服务链）
// - 调用次数
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/time.dart';
import '../services/ai/channels.dart';
import '../services/ai/thinking.dart';
import '../services/settings.dart';
import '../state.dart';
import 'ai/channel_form_page.dart';
import 'ai/web_search_settings_page.dart';
import 'ai/widgets.dart';
import 'theme.dart';

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});
  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  Settings get st => context.read<AppState>().settings;

  void _refresh() {
    if (mounted) setState(() {});
    context.read<AppState>().touch();
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    _refresh();
  }

  Future<void> _toggle(Channel c) async {
    await st.upsertChannel(c..enabled = !c.enabled);
    _refresh();
  }

  Future<void> _delete(Channel c) async {
    if (!await confirmDialog(context, '确定删除渠道？', '确定删除渠道「${c.name}」？此操作不可恢复。')) return;
    await st.removeChannel(c.id);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>().settings;
    final channels = s.channels;
    final notice = s.migrationNotice;
    return Scaffold(
      appBar: AppBar(title: const Text('AI 模型')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          if (notice != null) ...[
            MigrationNoticeCard(
              notice: notice,
              onDismiss: () async {
                await s.clearMigrationNotice();
                _refresh();
              },
            ),
            const SizedBox(height: 16),
          ],
          AiSection(
            '模型配置',
            description: '管理 AI 供应商连接，配置 API Key 和可用模型。',
            action: OutlinedButton.icon(onPressed: () => _open(const ChannelFormPage()), icon: const Icon(Icons.add, size: 16), label: const Text('添加配置')),
          ),
          SettingsCard(
            children: [
              if (channels.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 36),
                  child: Center(
                    child: Text('还没有配置任何模型，点击上方"添加配置"开始', style: TextStyle(color: C.sub, fontSize: 13)),
                  ),
                ),
              for (final c in channels) _channelRow(s, c),
            ],
          ),
          const SizedBox(height: 24),
          const AiSection('功能模型', description: '每个功能用哪个模型。只能选已启用渠道里已启用的模型。'),
          SettingsCard(children: [_featureRow(s, LlmUse.general), const Divider(height: 1), _featureRow(s, LlmUse.vision)]),
          const SizedBox(height: 24),
          const AiSection('联网'),
          SettingsCard(
            children: [
              SwitchListTile(
                title: const Text('每日推荐时联网'),
                subtitle: Text(
                  '和 Proma 一样：模型自己调用 WebSearch / WebFetch 查资料（官方 DeepSeek、阿里百炼用自带联网）。当前搜索顺序：${_chainText(s)}',
                  style: const TextStyle(fontSize: 12, height: 1.45),
                ),
                value: s.recWeb,
                onChanged: (v) {
                  s.recWeb = v;
                  _refresh();
                },
              ),
              ListTile(
                leading: const Icon(Icons.travel_explore),
                title: const Text('联网搜索'),
                subtitle: const Text('搜索服务（DeepSeek 搜索、博查、Tavily…）、顺序与检测', style: TextStyle(fontSize: 12)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _open(const WebSearchSettingsPage()),
              ),
            ],
          ),
          const SizedBox(height: 24),
          _usageCard(s),
        ],
      ),
    );
  }

  String _chainText(Settings s) {
    final l = s.resolveSearchChain();
    return l.isEmpty ? '没有可用的搜索服务' : l.map((x) => x.label).join(' → ');
  }

  Widget _channelRow(Settings s, Channel c) {
    final n = c.models.where((m) => m.enabled).length;
    final desc = [providerLabel(c.provider), if (n > 0) '$n 个模型已启用'].join(' · ');
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(desc, style: const TextStyle(fontSize: 12)),
      onTap: () => _open(ChannelFormPage(channel: c)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '编辑',
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () => _open(ChannelFormPage(channel: c)),
          ),
          IconButton(tooltip: '删除', icon: const Icon(Icons.delete_outline, size: 18), onPressed: () => _delete(c)),
          Switch(value: c.enabled, onChanged: (_) => _toggle(c)),
        ],
      ),
    );
  }

  Widget _featureRow(Settings s, LlmUse u) {
    final why = <String>[];
    final t = s.client(u, why: why);
    final ref = s.featureModel(u);
    final control = t == null ? null : resolveThinkingControl(provider: t.channel.provider, modelId: t.model, config: t.modelInfo.thinking);
    final level = s.featureThinking(u);
    String? warn = t == null ? why.first : null;
    if (t != null && u == LlmUse.vision && !t.modelInfo.vision) {
      warn = '「${t.modelInfo.name}」没有标「能看图」，识图会改为手动填写（在模型配置里给它打开「能看图」）';
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(llmUseNames[u]!, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
          const SizedBox(height: 2),
          Text(llmUseHints[u]!, style: const TextStyle(fontSize: 12, color: C.sub, height: 1.4)),
          const SizedBox(height: 6),
          InkWell(
            onTap: () => _pickModel(s, u),
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.smart_toy_outlined, size: 18, color: C.sageDark),
                  const SizedBox(width: 8),
                  Expanded(child: Text(ref == null ? '未设置（点这里选择）' : s.choiceLabel(u), style: const TextStyle(fontSize: 14))),
                  const Icon(Icons.unfold_more, size: 18, color: C.sub),
                ],
              ),
            ),
          ),
          if (control != null && isThinkingAdjustable(control))
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('思考', style: TextStyle(fontSize: 12, color: C.sub)),
                for (final l in _levelChoices(control))
                  ChoiceChip(
                    label: Text(_levelLabel(control, l), style: const TextStyle(fontSize: 12)),
                    selected: (normalizeThinkingLevel(control, level, explicit: true) ?? 'off') == l,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) async {
                      await s.setFeatureThinking(u, l);
                      _refresh();
                    },
                  ),
              ],
            )
          else if (control != null && control.kind == 'always')
            const Text('思考：总是思考（模型不支持关闭）', style: TextStyle(fontSize: 12, color: C.sub)),
          if (warn != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(warn, style: const TextStyle(fontSize: 12, color: C.roseDark, height: 1.4)),
            ),
        ],
      ),
    );
  }

  List<String> _levelChoices(ThinkingControl c) {
    if (c.kind == 'levels') return [...c.levels];
    return c.canDisable ? ['off', 'high'] : ['high'];
  }

  String _levelLabel(ThinkingControl c, String l) {
    if (l == 'off') return '不思考';
    if (c.kind == 'levels') return thinkingLevelLabels[l]!;
    if (c.kind == 'budget') {
      final b = normalizeThinkingBudget(c, null);
      return b == null ? '思考' : '思考 ${formatTokens(b)}';
    }
    return '思考';
  }

  Future<void> _pickModel(Settings s, LlmUse u) async {
    final groups = [
      for (final c in s.channels)
        if (c.enabled)
          (
            c,
            [
              for (final m in c.models)
                if (m.enabled) m,
            ],
          ),
    ].where((g) => g.$2.isNotEmpty).toList();
    final cur = s.featureModel(u);
    final r = await showModalBottomSheet<ModelRef>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.sheet,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (ctx, sc) => ListView(
          controller: sc,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Text('选择「${llmUseNames[u]}」模型', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            if (u == LlmUse.vision)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text('只列出标了「能看图」的模型。', style: TextStyle(fontSize: 12, color: C.sub)),
              ),
            const SizedBox(height: 8),
            if (groups.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('还没有可选的模型：先在「模型配置」里启用渠道并启用模型。', style: TextStyle(color: C.sub)),
              ),
            for (final (c, models) in groups) ...[
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Text(
                  c.name,
                  style: const TextStyle(fontSize: 12, color: C.sub, fontWeight: FontWeight.w600),
                ),
              ),
              for (final m in models)
                if (u != LlmUse.vision || m.vision)
                  ListTile(
                    dense: true,
                    title: Text(m.name),
                    subtitle: m.name != m.id ? Text(m.id, style: const TextStyle(fontSize: 11)) : null,
                    trailing: cur?.channelId == c.id && cur?.modelId == m.id ? const Icon(Icons.check, color: C.sageDark) : null,
                    onTap: () => Navigator.pop(ctx, ModelRef(c.id, m.id)),
                  ),
            ],
          ],
        ),
      ),
    );
    if (r == null) return;
    await s.setFeatureModel(u, r);
    // 换模型后思考档位回到该模型的默认（与 Proma 新会话一致）
    await s.setFeatureThinking(u, null);
    _refresh();
  }

  Widget _usageCard(Settings s) {
    final today = s.callsOn(Clock.today());
    const names = {'general': '整理/点评', 'vision': '识图', 'search': '搜索/抓取', 'web': '联网（旧版）', 'test': '测试'};
    final total = today.values.fold(0, (a, b) => a + b);
    final detail = [
      for (final e in names.entries)
        if ((today[e.key] ?? 0) > 0) '${e.value} ${today[e.key]}',
    ].join(' · ');
    return SettingsCard(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('调用次数', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                '今天 $total 次${detail.isEmpty ? '' : '（$detail）'} · 最近 7 天 ${s.callsRecent(7)} 次',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              const Text(
                '只统计本应用发出的请求，每发一次算一次：模型每轮对话（含 Proma 式自动重试的每一次尝试）、搜索服务每次搜索、网页每次抓取。'
                '重试只在还没收到任何内容时进行（408/425/429/5xx、网络错误，最多 4 次、总等待不超过 30 秒）。每日推荐每天最多自动跑一次。',
                style: TextStyle(color: C.sub, fontSize: 12, height: 1.5),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// v0.1.1 → v0.1.2 升级说明（旧联网槽位没法转换时显示，点「知道了」后不再显示）。
class MigrationNoticeCard extends StatelessWidget {
  final String notice;
  final VoidCallback onDismiss;
  const MigrationNoticeCard({super.key, required this.notice, required this.onDismiss});
  @override
  Widget build(BuildContext context) => Material(
    color: C.amber.withValues(alpha: 0.25),
    borderRadius: BorderRadius.circular(16),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('AI 设置已升级', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(notice, style: const TextStyle(fontSize: 13, height: 1.5)),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onDismiss, child: const Text('知道了')),
          ),
        ],
      ),
    ),
  );
}
