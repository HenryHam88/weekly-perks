import 'package:material_ui/material_ui.dart';

import 'core/logic.dart';
import 'core/models.dart';
import 'core/time.dart';
import 'services/ai.dart';
import 'services/checks.dart';
import 'services/repo.dart';
import 'services/settings.dart';

/// 界面状态：当前选中的日子、当天的打卡情况。
class AppState extends ChangeNotifier {
  final Repo repo;
  AppState(this.repo);

  Settings get settings => repo.settings;
  late final Ai ai = Ai(repo);

  String day = Clock.today();
  List<PerkDay> views = [];
  bool loading = true;

  bool get isToday => day == Clock.today();

  Future<void> refresh({bool usage = false}) async {
    if (usage) {
      try {
        await runChecks(repo, allowRecs: false);
      } catch (_) {}
    }
    await repo.reload();
    // 跨天：如果之前选的是"今天"，跟着变
    final today = Clock.today();
    if (day.compareTo(today) > 0) day = today;
    views = await repo.dayView(day);
    loading = false;
    notifyListeners();
  }

  Future<void> selectDay(String d) async {
    day = d;
    await refresh();
  }

  double get ratio => overallRatio(views);

  Future<void> addValue(Perk p, Item it, double v, {String note = ''}) async {
    await repo.addValue(p, it, day, v, note: note);
    await refresh();
  }

  Future<void> clearItem(Item it) async {
    await repo.db.clearItemDay(it.id, day);
    await refresh();
  }

  void touch() => notifyListeners();

  /// 底部导航当前页。
  int tab = 0;
  void goTab(int i) {
    tab = i;
    notifyListeners();
  }
}
