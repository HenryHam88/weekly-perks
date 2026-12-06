import 'package:material_ui/material_ui.dart';
import 'package:perk_native/perk_native.dart';
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../state.dart';
import 'app_picker.dart';
import 'inputs.dart';
import 'theme.dart';

/// 使用情况权限 + App 分组。
class UsageSettingsPage extends StatefulWidget {
  const UsageSettingsPage({super.key});
  @override
  State<UsageSettingsPage> createState() => _UsageSettingsPageState();
}

class _UsageSettingsPageState extends State<UsageSettingsPage> with WidgetsBindingObserver {
  final labels = <String, String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _labels());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) context.read<AppState>().refresh(usage: true);
  }

  Future<void> _labels() async {
    final groups = context.read<AppState>().repo.groups;
    for (final g in groups) {
      labels[g.id] = await appLabels(g.packages, max: 4);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final repo = st.repo;
    return Scaffold(
      appBar: AppBar(title: const Text('使用情况与 App 分组')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Box(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(repo.usagePermission ? Icons.check_circle : Icons.lock_outline, color: repo.usagePermission ? C.sageDark : C.roseDark),
              const SizedBox(width: 8),
              Expanded(child: Text(repo.usagePermission ? '已开启「使用情况访问权限」' : '还没开启「使用情况访问权限」', style: const TextStyle(fontWeight: FontWeight.w600))),
              TextButton(onPressed: PerkNative.openUsageSettings, child: Text(repo.usagePermission ? '系统设置' : '去开启')),
            ]),
            const Text('只读取各 App 的使用时长，不拦截、不限制任何 App。数据只存在本机。', style: TextStyle(fontSize: 12, color: C.sub)),
            const Divider(height: 20),
            const Text('提醒会晚？', style: TextStyle(fontWeight: FontWeight.w600)),
            const Text('后台大约每 15 分钟检查一次。国产系统（MIUI、HarmonyOS、ColorOS 等）可能会限制后台，建议把本应用设为「不限制电池使用」/ 允许自启动。打开应用时会立即刷新。',
                style: TextStyle(fontSize: 12, color: C.sub, height: 1.5)),
            TextButton(onPressed: PerkNative.openBatterySettings, child: const Text('打开电池优化设置')),
          ]),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('App 使用提醒'),
          subtitle: const Text('快到/超过上限、晚间还没达到最少时长时通知'),
          value: st.settings.usageNotify,
          onChanged: (b) {
            st.settings.usageNotify = b;
            st.touch();
          },
        ),
        SectionTitle('App 分组（${repo.groups.length}）', trailing: TextButton.icon(onPressed: () => _edit(null), icon: const Icon(Icons.add), label: const Text('新建'))),
        const Text('比如把抖音、快手、小红书放进「短视频」。分组改了，用到它的项目都会跟着变。', style: TextStyle(fontSize: 12, color: C.sub)),
        const SizedBox(height: 8),
        for (final g in repo.groups)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Box(
              onTap: () => _edit(g),
              child: Row(children: [
                const Icon(Icons.folder_outlined, color: C.greyBlue),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(g.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(labels[g.id] ?? '${g.packages.length} 个 App', style: const TextStyle(fontSize: 12, color: C.sub)),
                  ]),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: C.sub),
                  onPressed: () async {
                    if (!await confirm(context, '删除分组「${g.name}」？', '用到它的项目会变成「还没选 App」。', danger: true, ok: '删除')) return;
                    await repo.db.deleteGroup(g.id);
                    await st.refresh();
                  },
                ),
              ]),
            ),
          ),
      ]),
    );
  }

  Future<void> _edit(AppGroup? g) async {
    final st = context.read<AppState>();
    final name = await askText(context, g == null ? '新建分组' : '分组名称', initial: g?.name ?? '', hint: '比如 短视频');
    if (name == null || name.isEmpty || !mounted) return;
    final pkgs = await Navigator.of(context).push<List<String>>(MaterialPageRoute(builder: (_) => AppPickerPage(selected: g?.packages ?? const [], title: name)));
    if (pkgs == null) return;
    final grp = g ?? AppGroup(name: name);
    grp.name = name;
    grp.packages = pkgs;
    await st.repo.db.saveGroup(grp);
    await st.refresh();
    await _labels();
  }
}
