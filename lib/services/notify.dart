import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// 本地通知：App 使用提醒、打卡/结算提醒、计时常驻通知。
class Notify {
  static final plugin = FlutterLocalNotificationsPlugin();
  static bool _ready = false;
  static void Function(String? payload)? onTap;

  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      await _init();
    } catch (_) {}
  }

  static Future<void> _init() async {
    await plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) => onTap?.call(r.payload),
    );
  }

  static Future<String?> launchPayload() async {
    try {
      final d = await plugin.getNotificationAppLaunchDetails();
      return d?.didNotificationLaunchApp == true ? d?.notificationResponse?.payload : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _safe(Future<void> Function() f) async {
    try {
      await init();
      await f();
    } catch (_) {}
  }

  static Future<bool> requestPermission() async {
    try {
      final a = plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      return await a?.requestNotificationsPermission() ?? false;
    } catch (_) {
      return false;
    }
  }

  static const _usage = AndroidNotificationDetails('usage', 'App 使用提醒',
      channelDescription: '快到或超过 App 使用上限、或者没达到最少使用时长时提醒', importance: Importance.high, priority: Priority.high);
  static const _remind = AndroidNotificationDetails('remind', '打卡与结算提醒', channelDescription: '晚间未完成提醒、周日结算提醒、AI 推荐');

  static Future<void> usage(int id, String title, String body) async {
    await _safe(() => plugin.show(id: id, title: title, body: body, notificationDetails: const NotificationDetails(android: _usage), payload: 'home'));
  }

  static Future<void> remind(int id, String title, String body, {String payload = 'home'}) async {
    await _safe(() => plugin.show(id: id, title: title, body: body, notificationDetails: const NotificationDetails(android: _remind), payload: payload));
  }

  static const timerId = 7001;

  static Future<void> timerOngoing(String question, int startMs) async {
    await _safe(() => plugin.show(
      id: timerId,
      title: '专注中',
      body: question.isEmpty ? '点这里回到计时' : question,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails('timer', '专注计时',
            channelDescription: '计时进行中的常驻通知',
            importance: Importance.low,
            priority: Priority.low,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            showWhen: true,
            usesChronometer: true,
            when: startMs),
      ),
      payload: 'timer',
    ));
  }

  static Future<void> cancelTimer() async {
    await _safe(() => plugin.cancel(id: timerId));
  }
}
