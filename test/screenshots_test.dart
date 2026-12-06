// 生成 README 截图（不是常规测试）：
//   SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens
// 需要一个完整的中文字体：环境变量 CJK_FONT 指向 NotoSansSC.ttf；EMOJI_FONT 可选。
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:weekly_perks/core/db.dart';
import 'package:weekly_perks/core/models.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/main.dart';
import 'package:weekly_perks/services/repo.dart';
import 'package:weekly_perks/services/settings.dart';
import 'package:weekly_perks/state.dart';
import 'package:weekly_perks/ui/charts.dart';
import 'package:weekly_perks/ui/import_page.dart';
import 'package:weekly_perks/ui/library_page.dart';
import 'package:weekly_perks/ui/records_page.dart';
import 'package:weekly_perks/ui/settle_page.dart';
import 'package:weekly_perks/ui/theme.dart';
import 'package:weekly_perks/ui/timer_page.dart';

Future<void> _font(String family, String path) async {
  if (!File(path).existsSync()) return;
  final l = FontLoader(family)..addFont(Future.value(ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer)));
  await l.load();
}

void main() {
  sqfliteFfiInit();
  final env = Platform.environment;
  final skip = env['SCREENSHOTS'] != '1';

  setUpAll(() async {
    await _font('NotoSansSC', env['CJK_FONT'] ?? '/workspace/ai-flashcards/test/fonts/NotoSansSC.ttf');
    await _font('Emoji', env['EMOJI_FONT'] ?? '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
    await _font('MaterialIcons', '${env['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  });

  // 周四晚上 21:30：这周已经过了三天半。
  final now = DateTime(2026, 12, 3, 21, 30);
  late AppState st;
  late Perk health, focus;

  Future<void> seed(WidgetTester t) async {
    Clock.now = () => now;
    chartFont = 'NotoSansSC';
    Repo.debugUsagePermission = true;
    SharedPreferences.setMockInitialValues({});
    await t.runAsync(() async {
      await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
      final s = await Settings.load();
      s.firstWeek = '2026-11-30';
      s.firstDay = '2026-11-30';
      s.onboardingDone = true;
      final repo = Repo(await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi), s);
      await repo.init();
      health = repo.libraryPerks.firstWhere((p) => p.name == '健康');
      focus = repo.libraryPerks.firstWhere((p) => p.name == '专注');
      await repo.makePermanent(health, fromWeek: '2026-11-30');
      await repo.setWeekPerk('2026-11-30', focus.id);
      // App 分组
      final chat = AppGroup(name: '通讯', packages: ['com.tencent.mm', 'com.tencent.mobileqq']);
      final video = AppGroup(name: '短视频', packages: ['com.ss.android.ugc.aweme', 'tv.danmaku.bili']);
      await repo.db.saveGroup(chat);
      await repo.db.saveGroup(video);
      for (final it in focus.items) {
        if (it.title.startsWith('通讯')) it.cfg['groupId'] = chat.id;
        if (it.title.startsWith('短视频')) it.cfg['groupId'] = video.id;
        if (it.title.startsWith('游戏')) it.cfg['packages'] = ['com.miHoYo.Yuanshen'];
      }
      await repo.db.savePerk(focus);
      await repo.reload();
      Item hi(Perk p, String prefix) => p.items.firstWhere((i) => i.title.startsWith(prefix));
      final days = ['2026-11-30', '2026-12-01', '2026-12-02', '2026-12-03'];
      final sleep = [23 * 60 + 40.0, 22 * 60 + 55.0, 23 * 60 + 10.0, null];
      final wake = [7 * 60 + 20.0, 6 * 60 + 50.0, 6 * 60 + 45.0, 6 * 60 + 40.0];
      final cardio = [25.0, 0.0, 30.0, 20.0];
      final focusMin = [150.0, 195.0, 205.0, 0.0];
      for (var i = 0; i < days.length; i++) {
        final d = days[i];
        if (sleep[i] != null) await repo.addValue(health, hi(health, '入睡'), d, sleep[i]!);
        await repo.addValue(health, hi(health, '起床'), d, wake[i]);
        if (cardio[i] > 0) await repo.addValue(health, hi(health, '有氧'), d, cardio[i]);
        if (i != 1) await repo.addValue(health, hi(health, '饮食'), d, 1);
        await repo.addValue(health, hi(health, '体重'), d, 68.4 - i * 0.2);
        if (i < 3) await repo.addValue(focus, hi(focus, '只做'), d, 1);
        await repo.db.saveUsage(d, {
          'com.tencent.mm': [42.0, 28.0, 25.0, 18.0][i],
          'com.tencent.mobileqq': 3,
          'com.ss.android.ugc.aweme': [12.0, 0.0, 0.0, 0.0][i],
          'tv.danmaku.bili': 0,
        });
        // 专注 / 精力会话
        var start = DateTime(2026, 11, 30 + i, 9);
        var left = focusMin[i];
        var n = 0;
        while (left > 0) {
          final m = left > 80 ? 60 + n * 7.0 : left;
          final s = Session(
            itemId: hi(focus, '带着').id,
            perkId: focus.id,
            date: d,
            startMs: start.millisecondsSinceEpoch,
            endMs: start.add(Duration(minutes: m.round())).millisecondsSinceEpoch,
            question: ['线性回归的梯度下降为什么要归一化特征？', '用 numpy 手写 softmax 并检查数值稳定性', '读完 CS229 第 3 讲，能推导出 logistic 回归的损失', '英语：一篇 IELTS 阅读精读'][(i + n) % 4],
            domain: ['机器学习', 'Python', '机器学习', '英语'][(i + n) % 4],
            answer: n == 0 ? '量纲不同会让等高线变成狭长椭圆，步长只能按最陡的方向取' : '',
            status: ['solved', 'partial', 'solved', 'unsolved'][(i + n) % 4],
          );
          await repo.db.saveSession(s, minutes: s.minutes);
          start = start.add(Duration(minutes: m.round() + 40));
          left -= m;
          n++;
        }
      }
      await repo.db.saveRec(Rec(date: '2026-12-03', web: true, spec: {
        'name': '费曼输出',
        'icon': '🗣️',
        'goal': '学完就用自己的话讲一遍，讲不出来的地方就是没懂',
        'reason': '你这周专注会话里有 3 个问题标成「部分解决」，用讲解检验理解比再读一遍更有效。',
        'items': [
          {'type': 'number', 'title': '讲解次数', 'unit': '次', 'target_op': 'gte', 'target': 1},
          {'type': 'timer', 'title': '讲解录音时长', 'target_op': 'gte', 'target': 10},
        ],
        'sources': [
          {'title': 'The Feynman Technique', 'url': 'https://fs.blog/feynman-technique/'},
        ],
      }));
      await repo.db.saveRec(Rec(date: '2026-12-03', spec: {
        'name': '数学推导',
        'icon': '📐',
        'goal': '每天手推一个 ML 里的公式，不看答案',
        'reason': '你在学机器学习，推导能力是物理/数学背景的优势，值得每天练一点。',
        'items': [
          {'type': 'check', 'title': '手推一个公式'},
          {'type': 'timer', 'title': '推导用时', 'target_op': 'gte', 'target': 30},
        ],
      }));
      st = AppState(repo);
      await st.refresh();
    });
  }

  Future<void> shoot(WidgetTester t, Widget home, String name, {Future<void> Function()? after}) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    addTearDown(t.view.reset);
    await t.pumpWidget(ChangeNotifierProvider.value(
      value: st,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(fontFamily: 'NotoSansSC', fontFamilyFallback: const ['Emoji']),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: home,
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 100));
    }
    if (after != null) await after();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../docs/screenshots/$name.png'));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  testWidgets('1 首页', skip: skip, (t) async {
    await seed(t);
    await shoot(t, const Shell(), '1_home');
  });

  testWidgets('2 首页下半', skip: skip, (t) async {
    await seed(t);
    await shoot(t, const Shell(), '2_home_permanent', after: () async {
      await t.tap(find.text('全部展开'));
      await settle(t);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -700));
      await settle(t);
    });
  });

  testWidgets('3 计时', skip: skip, (t) async {
    await seed(t);
    final it = focus.items.firstWhere((i) => i.needQuestion);
    await shoot(t, TimerPage(perkId: focus.id, itemId: it.id), '3_timer');
  });

  testWidgets('4 截图识别', skip: skip, (t) async {
    await seed(t);
    final h = st.repo.perkById(health.id)!;
    Item hi(String prefix) => h.items.firstWhere((i) => i.title.startsWith(prefix));
    await shoot(
        t,
        ImportPage(debugRecognized: {
          'date': '2026-12-03',
          'items': [
            {'item_id': hi('入睡').id, 'value': '23:52', 'unit': '', 'confidence': 0.9, 'source_text': '入睡 23:52'},
            {'item_id': hi('起床').id, 'value': '06:40', 'unit': '', 'confidence': 0.92, 'source_text': '醒来 06:40'},
            {'item_id': hi('有氧').id, 'value': '0.5', 'unit': '小时', 'confidence': 0.7, 'source_text': '户外跑步 0.5h'},
          ],
          'unmatched': [
            {'label': '深睡', 'value': '1小时48分', 'unit': '', 'confidence': 0.85, 'source_text': '深睡 1小时48分'},
          ],
        }),
        '4_import');
  });

  testWidgets('5 词条库与 AI 推荐', skip: skip, (t) async {
    await seed(t);
    await shoot(t, const LibraryPage(initialTab: 1), '5_recs');
  });

  testWidgets('6 精力', skip: skip, (t) async {
    await seed(t);
    await shoot(t, const RecordsPage(), '6_energy', after: () async {
      await t.tap(find.text('精力'));
      await settle(t);
    });
  });

  testWidgets('7 结算', skip: skip, (t) async {
    await seed(t);
    await shoot(t, const SettlePage(week: '2026-11-30'), '7_settle');
  });
}
