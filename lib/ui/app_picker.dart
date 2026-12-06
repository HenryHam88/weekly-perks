import 'package:material_ui/material_ui.dart';
import 'package:perk_native/perk_native.dart';

import 'theme.dart';

List<InstalledApp>? _cache;

Future<List<InstalledApp>> installedApps({bool reload = false}) async {
  if (_cache == null || reload) _cache = await PerkNative.listApps();
  return _cache!;
}

/// 多选已安装的 App。
class AppPickerPage extends StatefulWidget {
  final List<String> selected;
  final String title;
  const AppPickerPage({super.key, this.selected = const [], this.title = '选择 App'});
  @override
  State<AppPickerPage> createState() => _AppPickerPageState();
}

class _AppPickerPageState extends State<AppPickerPage> {
  late final sel = {...widget.selected};
  List<InstalledApp>? apps;
  String q = '';

  @override
  void initState() {
    super.initState();
    installedApps().then((a) => setState(() => apps = a));
  }

  @override
  Widget build(BuildContext context) {
    final list = (apps ?? []).where((a) => q.isEmpty || a.label.toLowerCase().contains(q.toLowerCase()) || a.package.contains(q.toLowerCase())).toList()
      ..sort((a, b) => (sel.contains(b.package) ? 1 : 0) - (sel.contains(a.package) ? 1 : 0));
    return Scaffold(
      appBar: AppBar(title: Text('${widget.title}（已选 ${sel.length}）'), actions: [
        TextButton(onPressed: () => Navigator.pop(context, sel.toList()), child: const Text('完成')),
      ]),
      body: apps == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: '搜索 App'), onChanged: (v) => setState(() => q = v.trim())),
              ),
              if (apps!.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Text('没有读到已安装的 App', style: TextStyle(color: C.sub))),
              Expanded(
                child: ListView(children: [
                  for (final a in list)
                    CheckboxListTile(
                      value: sel.contains(a.package),
                      onChanged: (b) => setState(() => b == true ? sel.add(a.package) : sel.remove(a.package)),
                      secondary: a.icon == null ? const Icon(Icons.android) : Image.memory(a.icon!, width: 36, height: 36),
                      title: Text(a.label),
                      subtitle: Text(a.package, style: const TextStyle(fontSize: 11)),
                    ),
                ]),
              ),
            ]),
    );
  }
}

/// 包名 → 显示名。
Future<String> appLabels(List<String> pkgs, {int max = 3}) async {
  if (pkgs.isEmpty) return '';
  final apps = await installedApps();
  final names = [for (final p in pkgs) apps.where((a) => a.package == p).firstOrNull?.label ?? p];
  return names.length > max ? '${names.take(max).join('、')} 等 ${names.length} 个' : names.join('、');
}
