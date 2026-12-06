import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:perk_native/perk_native.dart';
import 'package:provider/provider.dart';

import 'core/db.dart';
import 'services/checks.dart';
import 'services/notify.dart';
import 'services/repo.dart';
import 'services/settings.dart';
import 'state.dart';
import 'ui/home_page.dart';
import 'ui/import_page.dart';
import 'ui/library_page.dart';
import 'ui/me_page.dart';
import 'ui/records_page.dart';
import 'ui/settle_page.dart';
import 'ui/theme.dart';
import 'ui/timer_page.dart';

final navKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final settings = await Settings.load();
  final repo = Repo(await Db.open(), settings);
  await repo.init();
  final state = AppState(repo);
  await Notify.init();
  unawaited(registerBackground());
  runApp(ChangeNotifierProvider.value(value: state, child: const App()));
  await state.refresh(usage: true);
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '每周一词条',
        navigatorKey: navKey,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: const [Locale('zh', 'CN')],
        localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
        home: const Shell(),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  StreamSubscription<void>? sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    sub = PerkNative.onShared.listen((_) => _takeShared());
    Notify.onTap = _route;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _takeShared();
      _route(await Notify.launchPayload());
      // 计时进行中（应用被杀后重新打开）：回到计时页
      if (!mounted) return;
      final st = context.read<AppState>();
      final running = st.settings.runningTimer;
      if (running != null && mounted) {
        await navKey.currentState?.push(MaterialPageRoute(builder: (_) => TimerPage(perkId: '${running['perkId']}', itemId: '${running['itemId']}')));
        await st.refresh();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    sub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) context.read<AppState>().refresh(usage: true);
  }

  Future<void> _takeShared() async {
    final paths = await PerkNative.takeSharedImages();
    if (paths.isEmpty || !mounted) return;
    final ctx = navKey.currentContext;
    if (ctx != null && ctx.mounted) await openImport(ctx, paths: paths);
  }

  void _route(String? payload) {
    final st = context.read<AppState>();
    final nav = navKey.currentState;
    if (payload == null || nav == null) return;
    switch (payload) {
      case 'timer':
        final r = st.settings.runningTimer;
        if (r != null) nav.push(MaterialPageRoute(builder: (_) => TimerPage(perkId: '${r['perkId']}', itemId: '${r['itemId']}')));
      case 'settle':
        final p = st.repo.pendingSettlements();
        if (p.isNotEmpty) nav.push(MaterialPageRoute(builder: (_) => SettlePage(week: p.first)));
      case 'recs':
        nav.push(MaterialPageRoute(builder: (_) => const LibraryPage(initialTab: 1)));
      default:
        st.goTab(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = context.watch<AppState>();
    return Scaffold(
      body: IndexedStack(index: st.tab, children: const [HomePage(), LibraryPage(), RecordsPage(), MePage()]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: st.tab,
        onDestinationSelected: st.goTab,
        destinations: const [
          NavigationDestination(icon: Icon(Icons.today_outlined), selectedIcon: Icon(Icons.today), label: '首页'),
          NavigationDestination(icon: Icon(Icons.style_outlined), selectedIcon: Icon(Icons.style), label: '词条库'),
          NavigationDestination(icon: Icon(Icons.insights_outlined), selectedIcon: Icon(Icons.insights), label: '记录'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '我的'),
        ],
      ),
    );
  }
}
