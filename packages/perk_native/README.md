# perk_native

每周一词条内部使用的 Android 插件（MethodChannel `perk_native`）：

- 读取「使用情况访问权限」、按时间段统计各应用前台时长（UsageStatsManager，只读，不拦截）
- 列出可启动的已安装应用（名称 + 图标）
- 接收系统分享进来的图片（`ACTION_SEND` / `ACTION_SEND_MULTIPLE`）

做成插件是为了让 WorkManager 的后台 Dart 引擎也能调用。
