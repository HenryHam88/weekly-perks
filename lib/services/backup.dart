import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/db.dart';
import '../core/time.dart';
import 'repo.dart';

/// 备份：zip = data.json（所有表 + 设置）+ images/。默认不含 API 密钥。
class Backup {
  static const format = 'weekly-perks-backup';

  static Future<Directory> imagesDir() async {
    final d = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'images'));
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  static Future<File> export(Repo repo, {bool withKeys = false, bool withImages = true}) async {
    final data = {
      'format': format,
      'schema': Db.version,
      'exportedAt': DateTime.now().toIso8601String(),
      'tables': await repo.db.dumpAll(),
      'settings': repo.settings.dump(withKeys: withKeys),
    };
    final arc = Archive();
    final bytes = utf8.encode(jsonEncode(data));
    arc.addFile(ArchiveFile('data.json', bytes.length, bytes));
    if (withImages) {
      final dir = await imagesDir();
      for (final f in dir.listSync().whereType<File>()) {
        final b = f.readAsBytesSync();
        arc.addFile(ArchiveFile('images/${p.basename(f.path)}', b.length, b));
      }
    }
    final out = File(p.join((await getTemporaryDirectory()).path, 'weekly-perks-backup-${Clock.today().replaceAll('-', '')}.zip'));
    out.writeAsBytesSync(ZipEncoder().encode(arc));
    return out;
  }

  /// 导入：校验后覆盖全部数据。失败抛 [FormatException]。
  static Future<void> import(Repo repo, File zip) async {
    final arc = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    final dataFile = arc.findFile('data.json');
    if (dataFile == null) throw const FormatException('不是每周一词条的备份文件（缺少 data.json）');
    final data = jsonDecode(utf8.decode(dataFile.content as List<int>));
    if (data is! Map || data['format'] != format) throw const FormatException('不是每周一词条的备份文件');
    if ((data['schema'] as num? ?? 0) > Db.version) throw const FormatException('备份来自更新的版本，请先升级应用');
    final dir = await imagesDir();
    final idMap = <String, String>{};
    for (final f in arc.files) {
      if (!f.isFile || !f.name.startsWith('images/')) continue;
      final name = p.basename(f.name);
      final out = File(p.join(dir.path, name));
      out.writeAsBytesSync(f.content as List<int>);
      idMap[name] = out.path;
    }
    final tables = (data['tables'] as Map).cast<String, dynamic>();
    // 图片路径换成本机路径
    final imgs = tables['images'];
    if (imgs is List) {
      for (final r in imgs) {
        if (r is Map) {
          final name = p.basename('${r['path'] ?? ''}');
          if (idMap.containsKey(name)) r['path'] = idMap[name];
        }
      }
    }
    await repo.db.restoreAll(tables);
    if (data['settings'] is Map) await repo.settings.restore((data['settings'] as Map).cast<String, dynamic>());
    await repo.reload();
  }
}
