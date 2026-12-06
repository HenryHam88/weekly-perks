import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/time.dart';
import '../services/backup.dart';
import '../services/notify.dart';
import '../services/settings.dart';
import '../state.dart';
import 'ai_settings_page.dart';
import 'theme.dart';
import 'usage_settings_page.dart';

class MePage extends StatefulWidget {
  const MePage({super.key});
  @override
  State<MePage> createState() => _MePageState();
}

class _MePageState extends State<MePage> {
  String version = '';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((p) => setState(() => version = '${p.version}+${p.buildNumber}'), onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    final s = st.settings;
    String two(int v) => v.toString().padLeft(2, '0');
    return Scaffold(
      appBar: AppBar(title: const Text('我的')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Box(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.auto_awesome_outlined),
                  title: const Text('AI 模型'),
                  subtitle: Text('整理：${s.choiceLabel(LlmUse.general)}\n识图：${s.choiceLabel(LlmUse.vision)}', style: const TextStyle(fontSize: 12)),
                  isThreeLine: true,
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(const AiSettingsPage()),
                ),
                ListTile(
                  leading: const Icon(Icons.phone_android),
                  title: const Text('使用情况与 App 分组'),
                  subtitle: Text(st.repo.usagePermission ? '已授权' : '未授权', style: const TextStyle(fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _push(const UsageSettingsPage()),
                ),
              ],
            ),
          ),
          const SectionTitle('提醒与时间'),
          Box(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              children: [
                ListTile(
                  title: const Text('一天的分界'),
                  subtitle: const Text('熬夜到凌晨还算前一天。周也跟着这个分界'),
                  trailing: DropdownButton<int>(
                    value: s.dayStartHour,
                    items: [for (var h = 0; h <= 5; h++) DropdownMenuItem(value: h, child: Text('$h:00'))],
                    onChanged: (v) async {
                      if (v == null) return;
                      s.dayStartHour = v;
                      st.day = Clock.today();
                      await st.refresh();
                    },
                  ),
                ),
                ListTile(
                  title: Text('每天完成 ${(s.threshold * 100).round()}% 算达标'),
                  subtitle: Slider(
                    value: s.threshold,
                    min: 0.5,
                    max: 1,
                    divisions: 10,
                    label: '${(s.threshold * 100).round()}%',
                    onChanged: (v) {
                      s.threshold = v;
                      st.touch();
                    },
                    onChangeEnd: (_) => st.refresh(),
                  ),
                ),
                ListTile(
                  title: const Text('周日结算提醒'),
                  subtitle: const Text('周日 18:00 起可以结算'),
                  trailing: DropdownButton<int>(
                    value: s.settleNotifyHour,
                    items: [for (var h = 18; h <= 23; h++) DropdownMenuItem(value: h, child: Text('$h:00'))],
                    onChanged: (v) {
                      if (v != null) s.settleNotifyHour = v;
                      st.touch();
                    },
                  ),
                ),
                SwitchListTile(
                  title: const Text('晚间未完成提醒'),
                  subtitle: Text('${s.eveningHour}:00 后完成度低于达标线时提醒一次；「至少」类 App 使用也在这时检查'),
                  value: s.eveningRemind,
                  onChanged: (b) {
                    s.eveningRemind = b;
                    st.touch();
                  },
                ),
                ListTile(
                  title: const Text('晚间提醒时间'),
                  trailing: DropdownButton<int>(
                    value: s.eveningHour,
                    items: [for (var h = 18; h <= 23; h++) DropdownMenuItem(value: h, child: Text('$h:00'))],
                    onChanged: (v) {
                      if (v != null) s.eveningHour = v;
                      st.touch();
                    },
                  ),
                ),
                SwitchListTile(
                  title: const Text('每日 AI 推荐'),
                  subtitle: Text('每天 ${two(s.recHour)}:${two(s.recMinute)} 后自动跑一次，${s.recCount} 条'),
                  value: s.recEnabled,
                  onChanged: (b) {
                    s.recEnabled = b;
                    st.touch();
                  },
                ),
                ListTile(
                  title: const Text('推荐时间与条数'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: () async {
                          final t = await showTimePicker(
                            context: context,
                            initialTime: TimeOfDay(hour: s.recHour, minute: s.recMinute),
                            builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
                          );
                          if (t != null) s.setRecTime(t.hour, t.minute);
                          st.touch();
                        },
                        child: Text('${two(s.recHour)}:${two(s.recMinute)}'),
                      ),
                      DropdownButton<int>(
                        value: s.recCount,
                        items: [for (var n = 1; n <= 5; n++) DropdownMenuItem(value: n, child: Text('$n 条'))],
                        onChanged: (v) {
                          if (v != null) s.recCount = v;
                          st.touch();
                        },
                      ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('通知权限'),
                  subtitle: const Text('Android 13 起需要允许通知才能收到提醒'),
                  trailing: TextButton(
                    onPressed: () async {
                      final ok = await Notify.requestPermission();
                      if (context.mounted) toast(context, ok ? '已允许通知' : '没有允许通知，可以到系统设置里打开');
                    },
                    child: const Text('请求'),
                  ),
                ),
              ],
            ),
          ),
          const SectionTitle('备份与恢复'),
          Box(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(leading: const Icon(Icons.upload_file), title: const Text('导出备份'), subtitle: const Text('zip：数据 + 截图，默认不含 API 密钥'), onTap: _export),
                ListTile(leading: const Icon(Icons.download), title: const Text('从备份恢复'), subtitle: const Text('会覆盖现有数据'), onTap: _import),
              ],
            ),
          ),
          const SectionTitle('关于'),
          Box(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                ListTile(title: const Text('每周一词条'), subtitle: Text('版本 $version · 开源（MIT）· 数据只存在本机')),
                ListTile(
                  leading: const Icon(Icons.code),
                  title: const Text('GitHub'),
                  subtitle: const Text('HenryHam88/weekly-perks'),
                  onTap: () => launchUrl(Uri.parse('https://github.com/HenryHam88/weekly-perks'), mode: LaunchMode.externalApplication),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _push(Widget w) async {
    final st = context.read<AppState>();
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    await st.refresh();
  }

  Future<void> _export() async {
    final st = context.read<AppState>();
    var withKeys = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('导出备份'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('包含所有词条、记录、计时、截图和设置。备份文件不加密，请勿外传。'),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: withKeys,
                onChanged: (b) => set(() => withKeys = b == true),
                title: const Text('包含 API 密钥'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('导出')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final f = await Backup.export(st.repo, withKeys: withKeys);
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: '每周一词条备份'));
    } catch (e) {
      if (mounted) toast(context, '导出失败：$e');
    }
  }

  Future<void> _import() async {
    final st = context.read<AppState>();
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['zip']);
    final path = r.isEmpty ? null : r.first.path;
    if (path == null || !mounted) return;
    if (!await confirm(context, '从备份恢复？', '现有的词条、记录和设置会被备份里的内容覆盖。', danger: true, ok: '恢复')) return;
    try {
      await Backup.import(st.repo, File(path));
      st.day = Clock.today();
      await st.refresh();
      if (mounted) toast(context, '已恢复');
    } catch (e) {
      if (mounted) toast(context, '恢复失败：$e');
    }
  }
}
