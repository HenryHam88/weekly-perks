import 'dart:async';

import 'package:flutter/services.dart';

/// 一个已安装的应用。
class InstalledApp {
  final String package;
  final String label;
  final Uint8List? icon;
  const InstalledApp(this.package, this.label, this.icon);
}

/// Android 原生功能（使用时长、应用列表、系统分享）。非 Android 平台上全部返回空。
class PerkNative {
  static const _ch = MethodChannel('perk_native');
  static final _shared = StreamController<void>.broadcast();
  static bool _init = false;

  /// 有新的分享图片到达时触发；收到后调用 [takeSharedImages] 取走。
  static Stream<void> get onShared {
    if (!_init) {
      _init = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'shared') _shared.add(null);
      });
    }
    return _shared.stream;
  }

  static Future<bool> hasUsagePermission() async {
    try {
      return await _ch.invokeMethod<bool>('hasUsagePermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openUsageSettings() async {
    try {
      await _ch.invokeMethod('openUsageSettings');
    } catch (_) {}
  }

  static Future<bool> openBatterySettings() async {
    try {
      return await _ch.invokeMethod<bool>('openBatterySettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// [start, end) 内各应用的前台毫秒数。没有权限时返回空表。
  static Future<Map<String, int>> usage(DateTime start, DateTime end) async {
    try {
      final r = await _ch.invokeMapMethod<String, dynamic>(
          'usage', {'start': start.millisecondsSinceEpoch, 'end': end.millisecondsSinceEpoch});
      return {for (final e in (r ?? const {}).entries) e.key: (e.value as num).toInt()};
    } catch (_) {
      return {};
    }
  }

  static Future<List<InstalledApp>> listApps({bool icons = true}) async {
    try {
      final r = await _ch.invokeListMethod<Map>('listApps', {'icons': icons});
      return [
        for (final m in r ?? const <Map>[])
          InstalledApp('${m['package']}', '${m['label']}', m['icon'] is Uint8List ? m['icon'] as Uint8List : null)
      ];
    } catch (_) {
      return [];
    }
  }

  /// 取走系统分享进来的图片（已复制到应用缓存的文件路径）。
  static Future<List<String>> takeSharedImages() async {
    try {
      return [...?await _ch.invokeListMethod<String>('takeSharedImages')];
    } catch (_) {
      return [];
    }
  }
}
