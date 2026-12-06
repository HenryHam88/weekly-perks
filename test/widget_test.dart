import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:weekly_perks/core/db.dart';
import 'package:weekly_perks/core/time.dart';
import 'package:weekly_perks/main.dart';
import 'package:weekly_perks/services/repo.dart';
import 'package:weekly_perks/services/settings.dart';
import 'package:weekly_perks/state.dart';
import 'package:weekly_perks/services/ai/channels.dart';
import 'package:weekly_perks/ui/ai/channel_form_page.dart';
import 'package:weekly_perks/ui/ai/web_search_settings_page.dart';
import 'package:weekly_perks/ui/ai_settings_page.dart';
import 'package:weekly_perks/ui/import_page.dart';
import 'package:weekly_perks/ui/perk_editor_page.dart';
import 'package:weekly_perks/ui/settle_page.dart';
import 'package:weekly_perks/ui/timer_page.dart';

/// 冒烟测试：每个主要页面都能渲染（没有布局异常）。
void main() {
  sqfliteFfiInit();

  Future<AppState> boot(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    late AppState st;
    await t.runAsync(() async {
      await databaseFactoryFfi.deleteDatabase(inMemoryDatabasePath);
      final s = await Settings.load();
      final repo = Repo(await Db.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi), s);
      await repo.init();
      final health = repo.libraryPerks.firstWhere((p) => p.name == '健康');
      final focus = repo.libraryPerks.firstWhere((p) => p.name == '专注');
      await repo.makePermanent(health, fromWeek: Clock.thisWeek());
      await repo.setWeekPerk(Clock.thisWeek(), focus.id);
      st = AppState(repo);
      await st.refresh();
    });
    return st;
  }

  Future<void> show(WidgetTester t, AppState st, Widget w) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.75;
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: st,
        child: MaterialApp(home: w),
      ),
    );
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('首页与四个标签', (t) async {
    final st = await boot(t);
    await show(t, st, const Shell());
    expect(find.textContaining('本周词条：专注'), findsOneWidget);
    await t.scrollUntilVisible(find.text('健康'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('健康'), findsOneWidget);
    for (final tab in ['词条库', '记录', '我的', '首页']) {
      await t.tap(find.text(tab).last);
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('结算页、编辑页、计时页、截图页', (t) async {
    final st = await boot(t);
    final focus = st.repo.perkById(st.repo.plan(Clock.thisWeek()).perkId)!;
    await show(t, st, SettlePage(week: Clock.thisWeek()));
    expect(find.textContaining('要把「专注」永久装备吗'), findsOneWidget);
    await show(t, st, PerkEditorPage(perk: focus));
    expect(find.text('带着问题专注'), findsOneWidget);
    final timer = focus.items.firstWhere((i) => i.needQuestion);
    await show(t, st, TimerPage(perkId: focus.id, itemId: timer.id));
    expect(find.text('这次要回答的问题是？'), findsOneWidget);
    await t.tap(find.text('开始'));
    await t.pump();
    expect(find.textContaining('先写下这次要回答的问题'), findsOneWidget);
    await show(t, st, const ImportPage());
    expect(find.textContaining('改为手动填写'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('AI 模型页：模型配置、渠道表单（思考声明）、联网搜索列表与各类编辑页', (t) async {
    final st = await boot(t);
    await show(t, st, const AiSettingsPage());
    expect(find.text('模型配置'), findsOneWidget);
    expect(find.text('DeepSeek'), findsOneWidget);
    expect(find.text('整理词条与点评'), findsOneWidget);
    await show(t, st, const ChannelFormPage());
    expect(find.text('添加模型配置'), findsOneWidget);
    final ds = st.settings.channels.single;
    await show(t, st, ChannelFormPage(key: const ValueKey('edit'), channel: ds));
    expect(find.text('编辑模型配置'), findsOneWidget);
    expect(find.text('已启用模型'), findsOneWidget);
    await t.drag(find.byType(ListView), const Offset(0, -500));
    await t.pump();
    await t.tap(find.textContaining('自动 · ').first);
    await t.pump();
    expect(find.text('控制方式'), findsOneWidget);
    await t.drag(find.byType(ListView), const Offset(0, -300));
    await t.pump();
    await t.tap(find.text('档位').first);
    await t.pump();
    expect(find.text('可用档位'), findsOneWidget);
    await show(t, st, const WebSearchSettingsPage());
    expect(find.text('搜索服务'), findsOneWidget);
    expect(find.textContaining('当前没有可用的搜索服务'), findsOneWidget);
    for (final k in ['deepseek', 'bocha', 'google', 'searxng', 'custom', 'model']) {
      await show(t, st, SearchServiceEditorPage(key: ValueKey(k), kind: k));
      expect(find.textContaining('添加：'), findsOneWidget, reason: k);
    }
    expect(t.takeException(), isNull);
    expect(providerOptions, contains('deepseek'));
  });
}
