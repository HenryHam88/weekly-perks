import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../core/models.dart';
import '../core/recognize.dart';
import '../core/time.dart';
import '../core/values.dart';
import '../services/ai.dart';
import '../services/backup.dart';
import '../services/providers.dart';
import '../state.dart';
import 'inputs.dart';
import 'llm_settings_page.dart';
import 'theme.dart';

/// 打开截图识别。[source]：gallery / camera / null（只用 [paths]）。
Future<void> openImport(
  BuildContext context, {
  List<String>? perkIds,
  String? source,
  List<String> paths = const [],
}) async {
  final st = context.read<AppState>();
  await Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) =>
          ImportPage(perkIds: perkIds, source: source, paths: paths),
    ),
  );
  await st.refresh();
}

class _Img {
  final String path;
  Uint8List? jpeg;
  String sha1 = '';
  ImageRec? dup;
  String status = 'pending'; // pending / working / done / failed
  String error = '';
  String raw = '';
  _Img(this.path);
}

class ImportPage extends StatefulWidget {
  final List<String>? perkIds;
  final String? source;
  final List<String> paths;

  /// 测试 / 截图用：直接给一个模型返回结果。
  final Map<String, dynamic>? debugRecognized;
  const ImportPage({
    super.key,
    this.perkIds,
    this.source,
    this.paths = const [],
    this.debugRecognized,
  });
  @override
  State<ImportPage> createState() => _ImportPageState();
}

class _ImportPageState extends State<ImportPage> {
  final images = <_Img>[];
  final rows = <RecogRow>[];
  final unmatched = <RecogRow>[];
  String date = Clock.today();
  bool dateFromImage = false;
  bool busy = false;
  bool recognized = false;
  String? noVision;

  AppState get st => context.read<AppState>();

  /// 可以匹配的项目：这一天装备的词条（App 使用项目是自动统计的，不参与）。
  Map<String, (Perk, Item)> itemsFor(String day) {
    final out = <String, (Perk, Item)>{};
    for (final pk in st.repo.perksOn(day)) {
      if (widget.perkIds != null && !widget.perkIds!.contains(pk.id)) continue;
      for (final it in pk.itemsOn(day)) {
        if (it.type == ItemType.usage) continue;
        out[it.id] = (pk, it);
      }
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final why = <String>[];
      final c = st.settings.client(LlmUse.vision, why: why);
      if (c == null) {
        noVision = why.first;
      } else if (!st.settings.modelCanSee(LlmUse.vision)) {
        noVision = '识图模型「${c.model}」不认识图片（如果它其实能看图，在「AI 模型 → 管理模型」里给它打开「能看图」）';
      }
      setState(() {});
      if (widget.debugRecognized != null) {
        final r = parseRecognition(
          widget.debugRecognized!,
          itemsFor(date),
          today: Clock.today(),
        );
        dateFromImage = r.dateFromImage;
        date = r.date;
        rows.addAll(r.rows);
        unmatched.addAll(r.unmatched);
        recognized = true;
        await _checkConflicts();
        if (mounted) setState(() {});
        return;
      }
      if (widget.paths.isNotEmpty) {
        await _addPaths(widget.paths);
        if (noVision == null) await _recognize();
      } else if (widget.source != null) {
        await _pick(widget.source!);
      }
    });
  }

  Future<void> _pick(String source) async {
    final picker = ImagePicker();
    try {
      if (source == 'camera') {
        final x = await picker.pickImage(source: ImageSource.camera);
        if (x != null) await _addPaths([x.path]);
      } else {
        final xs = await picker.pickMultiImage();
        await _addPaths([for (final x in xs) x.path]);
      }
    } catch (e) {
      if (mounted) toast(context, '打开相册/相机失败：$e');
    }
  }

  Future<void> _addPaths(List<String> paths) async {
    for (final path in paths) {
      final im = _Img(path);
      try {
        final bytes = await File(path).readAsBytes();
        im.sha1 = sha1.convert(bytes).toString();
        im.dup = await st.repo.db.imageBySha(im.sha1);
        im.jpeg = await prepareImage(bytes);
        if (im.jpeg == null) {
          im.status = 'failed';
          im.error = '不是图片';
        }
      } catch (e) {
        im.status = 'failed';
        im.error = '读取失败：$e';
      }
      images.add(im);
    }
    if (mounted) setState(() {});
  }

  Future<void> _recognize() async {
    if (busy) return;
    setState(() => busy = true);
    final items = itemsFor(date);
    for (var i = 0; i < images.length; i++) {
      final im = images[i];
      if (im.jpeg == null || im.status == 'done') continue;
      if (items.isEmpty) {
        im.status = 'failed';
        im.error = '这一天没有装备可以填的项目';
        continue;
      }
      setState(() => im.status = 'working');
      try {
        final j = await st.ai.recognize(im.jpeg!, items);
        im.raw = jsonEncode(j);
        final r = parseRecognition(
          j,
          items,
          today: Clock.today(),
          imageIndex: i,
        );
        if (r.dateFromImage && !dateFromImage) {
          dateFromImage = true;
          date = r.date;
        }
        rows.addAll(r.rows);
        unmatched.addAll(r.unmatched);
        im.status = 'done';
        if (r.rows.isEmpty && r.unmatched.isEmpty) im.error = '没有识别到数据';
      } catch (e) {
        im.status = 'failed';
        im.error = '$e';
      }
      if (mounted) setState(() {});
    }
    for (final r in [...rows, ...unmatched]) {
      r.date = dateFromImage ? r.date : date;
    }
    await _checkConflicts();
    recognized = true;
    if (mounted) setState(() => busy = false);
  }

  /// 已有记录 / 多张图之间的重复。
  Future<void> _checkConflicts() async {
    final cache = <String, List<Entry>>{};
    final seen = <String, int>{};
    for (final r in rows) {
      final it = r.item;
      if (it == null) continue;
      final es = cache[r.date] ??= await st.repo.db.entriesOn(r.date);
      final mine = es.where((e) => e.itemId == it.id).toList();
      r.existing = mine.isEmpty
          ? ''
          : mine.map((e) => showValue(it, e.value)).join('、');
      final key = '${it.id}|${r.date}';
      final dupIn = seen[key];
      seen[key] = r.imageIndex;
      if (mine.isEmpty && dupIn == null) {
        r.action = 'keep';
      } else if (it.singleValue || it.effectiveAgg == Agg.last) {
        r.action = 'overwrite';
        if (dupIn != null) {
          r.existing = '图 ${dupIn + 1} 里也有这一项';
          r.action = 'skip';
        }
      } else {
        r.action = 'keep';
        if (dupIn != null) r.existing = '图 ${dupIn + 1} 里也有这一项（相加可能重复计算）';
      }
    }
  }

  Future<void> _setDate(String d) async {
    date = d;
    for (final r in [...rows, ...unmatched]) {
      r.date = d;
    }
    await _checkConflicts();
    setState(() {});
  }

  Future<void> _save() async {
    final chosen = rows
        .where(
          (r) =>
              r.selected &&
              r.value != null &&
              r.item != null &&
              r.action != 'skip',
        )
        .toList();
    if (chosen.isEmpty) {
      toast(context, '没有勾选要保存的数据');
      return;
    }
    setState(() => busy = true);
    // 1. 保存用到的图片
    final dir = await Backup.imagesDir();
    final imageIds = <int, String>{};
    for (final idx in {for (final r in chosen) r.imageIndex}) {
      if (idx < 0 || idx >= images.length) continue;
      final im = images[idx];
      if (im.jpeg == null) continue;
      final rec = ImageRec(path: '', sha1: im.sha1, result: im.raw);
      final f = File(p.join(dir.path, '${rec.id}.jpg'));
      await f.writeAsBytes(im.jpeg!);
      rec.path = f.path;
      await st.repo.db.saveImage(rec);
      imageIds[idx] = rec.id;
    }
    // 2. 写记录
    for (final r in chosen) {
      final it = r.item!;
      if (r.action == 'overwrite') await st.repo.db.clearItemDay(it.id, r.date);
      await st.repo.addValue(
        r.perk!,
        it,
        r.date,
        r.value!,
        source: 'image',
        note: r.sourceText,
        imageId: imageIds[r.imageIndex],
      );
    }
    if (!mounted) return;
    toast(context, '已保存 ${chosen.length} 条记录');
    Navigator.pop(context);
  }

  /// 手动加一行（没有识图模型、识别失败、或漏识别时）。
  Future<void> _manualRow({RecogRow? from}) async {
    final items = itemsFor(date);
    if (items.isEmpty) {
      toast(context, '这一天没有装备可以填的项目');
      return;
    }
    final pick = await showModalBottomSheet<(Perk, Item)>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                from == null
                    ? '填到哪一项？'
                    : '「${from.label} ${from.rawValue}${from.unit}」记到哪一项？',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            for (final e in items.values)
              ListTile(
                leading: Icon(typeIcon(e.$2.type), color: C.greyBlue),
                title: Text(e.$2.title),
                subtitle: Text(e.$1.name),
                onTap: () => Navigator.pop(c, e),
              ),
          ],
        ),
      ),
    );
    if (pick == null || !mounted) return;
    final (pk, it) = pick;
    double? v;
    String? err;
    if (from != null) {
      (v, err) = valueFor(it, from.rawValue, unit: from.unit);
    }
    if (v == null) {
      if (it.type == ItemType.check) {
        v = 1;
      } else {
        final r = await askValue(context, it, allowTimer: false);
        v = r?.value;
        err = null;
      }
    }
    if (v == null) return;
    setState(() {
      rows.add(
        RecogRow(
          perk: pk,
          item: it,
          label: '${pk.name} · ${it.title}',
          rawValue: from?.rawValue ?? showValue(it, v),
          unit: from?.unit ?? '',
          confidence: 1,
          sourceText: from?.sourceText ?? '手动填写',
          imageIndex: from?.imageIndex ?? (images.isEmpty ? -1 : 0),
          value: v,
          error: err,
          date: date,
        ),
      );
      if (from != null) unmatched.remove(from);
    });
    await _checkConflicts();
    setState(() {});
  }

  /// 未匹配的值 → 新建项目。
  Future<void> _createItem(RecogRow r) async {
    final perks = st.repo
        .perksOn(date)
        .where((x) => widget.perkIds == null || widget.perkIds!.contains(x.id))
        .toList();
    if (perks.isEmpty) return;
    final pk = perks.length == 1
        ? perks.first
        : await showModalBottomSheet<Perk>(
            context: context,
            builder: (c) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      '新项目加到哪个词条？',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  for (final x in perks)
                    ListTile(
                      leading: Text(
                        x.icon,
                        style: const TextStyle(fontSize: 20),
                      ),
                      title: Text(x.name),
                      onTap: () => Navigator.pop(c, x),
                    ),
                ],
              ),
            ),
          );
    if (pk == null || !mounted) return;
    final type = guessType(r.rawValue, r.unit);
    final unit = type == ItemType.number ? r.unit : '';
    final title = await askText(
      context,
      '新建项目（${itemTypeNames[type]}）',
      initial: r.label.isEmpty ? r.sourceText : r.label,
      hint: '项目名称',
    );
    if (title == null || title.isEmpty) return;
    final it = Item(
      perkId: pk.id,
      sort: pk.items.length,
      type: type,
      title: title,
      unit: unit,
      agg: type == ItemType.number ? Agg.last : null,
    );
    pk.items.add(it);
    await st.repo.db.savePerk(pk);
    await st.repo.reload();
    final (v, err) = valueFor(it, r.rawValue, unit: r.unit);
    setState(() {
      unmatched.remove(r);
      rows.add(
        RecogRow(
          perk: pk,
          item: it,
          label: '${pk.name} · ${it.title}',
          rawValue: r.rawValue,
          unit: r.unit,
          confidence: r.confidence,
          sourceText: r.sourceText,
          imageIndex: r.imageIndex,
          value: v,
          error: err,
          selected: v != null,
          date: r.date,
        ),
      );
    });
    if (mounted) {
      toast(context, '已在「${pk.name}」新建项目「$title」，只记录、不设达标条件（可在编辑词条里改）');
    }
  }

  @override
  Widget build(BuildContext context) {
    final working = images.where((i) => i.status == 'working').length;
    final pendingImgs = images
        .where((i) => i.status == 'pending' && i.jpeg != null)
        .length;
    return Scaffold(
      appBar: AppBar(title: const Text('截图识别')),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Row(
            children: [
              if (pendingImgs > 0 && noVision == null)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : _recognize,
                    icon: const Icon(Icons.auto_awesome),
                    label: Text('识别 $pendingImgs 张'),
                  ),
                ),
              if (rows.isNotEmpty) ...[
                if (pendingImgs > 0 && noVision == null)
                  const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: Text(
                      '保存 ${rows.where((r) => r.selected && r.action != 'skip' && r.value != null).length} 条',
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (noVision != null)
            Box(
              color: const Color(0xFFFBF3E4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$noVision，改为手动填写（图片照样附在记录上）。',
                    style: const TextStyle(color: C.text),
                  ),
                  TextButton(
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const LlmSettingsPage(),
                        ),
                      );
                      if (!mounted) return;
                      final c = st.settings.client(LlmUse.vision);
                      setState(
                        () => noVision = c == null
                            ? noVision
                            : (st.settings.modelCanSee(LlmUse.vision)
                                  ? null
                                  : '识图模型「${c.model}」不认识图片'),
                      );
                    },
                    child: const Text('去设置识图模型'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            height: 96,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < images.length; i++) _imgTile(i),
                _addTile(),
              ],
            ),
          ),
          for (final im in images.where((x) => x.dup != null))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '图 ${images.indexOf(im) + 1} 在 ${DateTime.fromMillisecondsSinceEpoch(im.dup!.createdAt).toString().substring(0, 16)} 已经导入过，确认不要重复保存',
                style: const TextStyle(fontSize: 12, color: C.roseDark),
              ),
            ),
          for (final im in images.where((x) => x.error.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '图 ${images.indexOf(im) + 1}：${im.error}',
                      style: const TextStyle(fontSize: 12, color: C.roseDark),
                    ),
                  ),
                  if (im.status == 'failed' &&
                      im.jpeg != null &&
                      noVision == null)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () {
                              im.status = 'pending';
                              im.error = '';
                              _recognize();
                            },
                      child: const Text('重试'),
                    ),
                ],
              ),
            ),
          if (working > 0)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Text('正在识别…每张图最多 90 秒'),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Box(
            child: Row(
              children: [
                const Icon(Icons.event, color: C.sageDark),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '记到 ${dayLabel(date)}${dateFromImage ? '（从截图识别）' : (recognized ? '（截图上没看到日期，默认今天）' : '')}',
                  ),
                ),
                TextButton(
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: parseYmd(date),
                      firstDate: DateTime(2020),
                      lastDate: parseYmd(Clock.today()),
                    );
                    if (d != null) await _setDate(ymd(d));
                  },
                  child: const Text('改日期'),
                ),
              ],
            ),
          ),
          if (rows.isNotEmpty) ...[
            const SectionTitle('识别结果（确认后保存）'),
            for (final r in rows) _row(r),
          ],
          if (unmatched.isNotEmpty) ...[
            const SectionTitle('没对上项目的数据'),
            for (final r in unmatched) _unmatchedRow(r),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () => _manualRow(),
            icon: const Icon(Icons.edit_note),
            label: const Text('手动添加一行'),
          ),
          const SizedBox(height: 8),
          const Text(
            '置信度低于 70% 的行标黄；数值不合法的标红、默认不勾选。同一项目当天已有记录时可以选覆盖、都保留或跳过。',
            style: TextStyle(fontSize: 12, color: C.sub),
          ),
        ],
      ),
    );
  }

  Widget _imgTile(int i) {
    final im = images[i];
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Stack(
        children: [
          ImgThumb(im.path, size: 88),
          Positioned(
            left: 4,
            top: 4,
            child: CircleAvatar(
              radius: 10,
              backgroundColor: Colors.black54,
              child: Text(
                '${i + 1}',
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
            ),
          ),
          if (im.status == 'working')
            const Positioned.fill(
              child: Center(child: CircularProgressIndicator()),
            ),
          if (im.status == 'done')
            const Positioned(
              right: 4,
              bottom: 4,
              child: Icon(Icons.check_circle, color: C.sageDark),
            ),
          if (im.status == 'failed')
            const Positioned(
              right: 4,
              bottom: 4,
              child: Icon(Icons.error, color: C.roseDark),
            ),
          if (!busy && im.status != 'done')
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                onTap: () => setState(() => images.removeAt(i)),
                child: const CircleAvatar(
                  radius: 10,
                  backgroundColor: Colors.black54,
                  child: Icon(Icons.close, size: 12, color: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _addTile() => InkWell(
    onTap: busy
        ? null
        : () async {
            final s = await showModalBottomSheet<String>(
              context: context,
              builder: (c) => SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.photo_library_outlined),
                      title: const Text('从相册选'),
                      onTap: () => Navigator.pop(c, 'gallery'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.photo_camera_outlined),
                      title: const Text('拍照'),
                      onTap: () => Navigator.pop(c, 'camera'),
                    ),
                  ],
                ),
              ),
            );
            if (s != null) await _pick(s);
          },
    child: Container(
      width: 88,
      height: 88,
      decoration: BoxDecoration(
        border: Border.all(color: C.line, width: 2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add_photo_alternate_outlined, color: C.sub),
          Text('加图片', style: TextStyle(fontSize: 12, color: C.sub)),
        ],
      ),
    ),
  );

  Widget _row(RecogRow r) {
    final it = r.item!;
    final bad = r.value == null || r.error != null;
    final color = bad
        ? const Color(0xFFF8E9E9)
        : (r.lowConfidence ? const Color(0xFFFBF3E0) : Colors.white);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Box(
        color: color,
        padding: const EdgeInsets.fromLTRB(4, 6, 10, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Checkbox(
                  value: r.selected,
                  onChanged: (b) => setState(() => r.selected = b == true),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        [
                          if (r.imageIndex >= 0 && images.length > 1)
                            '图 ${r.imageIndex + 1}',
                          if (r.sourceText.isNotEmpty) '原文：${r.sourceText}',
                          if (r.confidence < 1)
                            '置信度 ${(r.confidence * 100).round()}%',
                          if (r.date != date) '日期 ${r.date}',
                        ].join(' · '),
                        style: const TextStyle(fontSize: 11, color: C.sub),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () async {
                    double? v;
                    if (it.type == ItemType.check) {
                      v = (r.value ?? 0) >= 1 ? 0 : 1;
                    } else {
                      v = (await askValue(
                        context,
                        it,
                        current: r.value,
                        allowTimer: false,
                      ))?.value;
                    }
                    if (v != null) {
                      setState(() {
                        r.value = v;
                        r.error = null;
                        r.selected = true;
                      });
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Row(
                      children: [
                        Text(
                          r.value == null
                              ? '（${r.rawValue}）'
                              : showValue(it, r.value),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Icon(Icons.edit, size: 14, color: C.sub),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (r.error != null)
              Padding(
                padding: const EdgeInsets.only(left: 48),
                child: Text(
                  r.error!,
                  style: const TextStyle(fontSize: 12, color: C.roseDark),
                ),
              ),
            if (r.existing.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 48, top: 4),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  children: [
                    Text(
                      '已有：${r.existing}',
                      style: const TextStyle(fontSize: 12, color: C.text),
                    ),
                    for (final a in [
                      ('overwrite', '覆盖'),
                      ('keep', it.effectiveAgg == Agg.sum ? '合并（相加）' : '都保留'),
                      ('skip', '跳过'),
                    ])
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(a.$2, style: const TextStyle(fontSize: 12)),
                        selected: r.action == a.$1,
                        onSelected: (_) => setState(() => r.action = a.$1),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _unmatchedRow(RecogRow r) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Box(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${r.label.isEmpty ? '（未命名）' : r.label}：${r.rawValue}${r.unit.isEmpty ? '' : ' ${r.unit}'}',
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
                if (r.sourceText.isNotEmpty)
                  Text(
                    '原文：${r.sourceText}',
                    style: const TextStyle(fontSize: 11, color: C.sub),
                  ),
              ],
            ),
          ),
          PopupMenuButton<String>(
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Text('处理 ▾', style: TextStyle(color: C.sageDark)),
            ),
            onSelected: (v) {
              if (v == 'ignore') setState(() => unmatched.remove(r));
              if (v == 'map') _manualRow(from: r);
              if (v == 'new') _createItem(r);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'map', child: Text('记到已有项目')),
              PopupMenuItem(value: 'new', child: Text('新建项目')),
              PopupMenuItem(value: 'ignore', child: Text('忽略')),
            ],
          ),
        ],
      ),
    ),
  );
}
