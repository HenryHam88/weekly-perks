package io.github.henryham88.perk_native

import android.app.Activity
import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

/**
 * 每周一词条的原生功能。只读统计，不拦截任何应用。
 */
class PerkNativePlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware, PluginRegistry.NewIntentListener {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null
    private val pending = mutableListOf<String>()
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        context = b.applicationContext
        channel = MethodChannel(b.binaryMessenger, "perk_native")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasUsagePermission" -> result.success(hasUsagePermission())
            "openUsageSettings" -> {
                val i = Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    i.data = Uri.parse("package:" + context.packageName)
                    context.startActivity(i)
                } catch (e: Exception) {
                    context.startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
                result.success(true)
            }
            "openBatterySettings" -> {
                try {
                    context.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(true)
                } catch (e: Exception) {
                    result.success(false)
                }
            }
            "usage" -> {
                val start = (call.argument<Number>("start") ?: 0).toLong()
                val end = (call.argument<Number>("end") ?: System.currentTimeMillis()).toLong()
                io.execute {
                    try {
                        val r = usage(start, end)
                        main.post { result.success(r) }
                    } catch (e: Exception) {
                        main.post { result.error("usage", e.message, null) }
                    }
                }
            }
            "listApps" -> {
                val icons = call.argument<Boolean>("icons") ?: true
                io.execute {
                    try {
                        val r = listApps(icons)
                        main.post { result.success(r) }
                    } catch (e: Exception) {
                        main.post { result.error("apps", e.message, null) }
                    }
                }
            }
            "takeSharedImages" -> {
                val out = ArrayList(pending)
                pending.clear()
                result.success(out)
            }
            else -> result.notImplemented()
        }
    }

    private fun hasUsagePermission(): Boolean {
        val ops = context.getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= 29) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), context.packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** 按前台事件（RESUMED / PAUSED）配对计算每个应用在 [start, end) 内的前台毫秒数。 */
    private fun usage(start: Long, end: Long): Map<String, Long> {
        val out = HashMap<String, Long>()
        if (!hasUsagePermission()) return out
        val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        // 往前多查 3 小时，找到跨越 start 时已在前台的应用
        val events = usm.queryEvents(start - 3 * 3600_000L, end)
        val resumed = HashMap<String, Long>() // 包名 -> 进入前台时刻
        val ev = UsageEvents.Event()
        var current: String? = null
        while (events.hasNextEvent()) {
            events.getNextEvent(ev)
            val pkg = ev.packageName ?: continue
            val t = ev.timeStamp
            when (ev.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> {
                    // 新应用进入前台：之前前台的应用视为结束
                    current?.let { prev -> if (prev != pkg) close(resumed, out, prev, t, start, end) }
                    if (!resumed.containsKey(pkg)) resumed[pkg] = t
                    current = pkg
                }
                UsageEvents.Event.ACTIVITY_PAUSED, UsageEvents.Event.ACTIVITY_STOPPED -> {
                    close(resumed, out, pkg, t, start, end)
                    if (current == pkg) current = null
                }
                UsageEvents.Event.SCREEN_NON_INTERACTIVE, UsageEvents.Event.DEVICE_SHUTDOWN -> {
                    for (p in resumed.keys.toList()) close(resumed, out, p, t, start, end)
                    current = null
                }
            }
        }
        val now = minOf(end, System.currentTimeMillis())
        for (p in resumed.keys.toList()) close(resumed, out, p, now, start, end)
        out.remove(context.packageName)
        return out
    }

    private fun close(resumed: HashMap<String, Long>, out: HashMap<String, Long>, pkg: String, t: Long, start: Long, end: Long) {
        val s = resumed.remove(pkg) ?: return
        val a = maxOf(s, start)
        val b = minOf(t, end)
        if (b > a) out[pkg] = (out[pkg] ?: 0L) + (b - a)
    }

    private fun listApps(icons: Boolean): List<Map<String, Any>> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        @Suppress("DEPRECATION")
        val list = pm.queryIntentActivities(intent, 0)
        val seen = HashSet<String>()
        val out = ArrayList<Map<String, Any>>()
        for (ri in list) {
            val pkg = ri.activityInfo.packageName
            if (pkg == context.packageName || !seen.add(pkg)) continue
            val m = HashMap<String, Any>()
            m["package"] = pkg
            m["label"] = ri.loadLabel(pm).toString()
            if (icons) {
                try {
                    m["icon"] = iconPng(ri.loadIcon(pm))
                } catch (_: Exception) {
                }
            }
            out.add(m)
        }
        out.sortBy { it["label"] as String }
        return out
    }

    private fun iconPng(d: Drawable): ByteArray {
        val size = 72
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        d.setBounds(0, 0, size, size)
        d.draw(c)
        val bos = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, bos)
        return bos.toByteArray()
    }

    // ---------- 系统分享 ----------

    private fun handleIntent(intent: Intent?): Boolean {
        if (intent == null) return false
        val uris = ArrayList<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> {
                if (intent.type?.startsWith("image/") != true) return false
                @Suppress("DEPRECATION")
                val u = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                if (u != null) uris.add(u)
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                if (intent.type?.startsWith("image/") != true) return false
                @Suppress("DEPRECATION")
                val l = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                if (l != null) uris.addAll(l)
            }
            else -> return false
        }
        if (uris.isEmpty()) return false
        // 防止 Activity 重建时重复处理同一个分享
        intent.action = Intent.ACTION_MAIN
        val paths = copyToCache(uris)
        if (paths.isEmpty()) return false
        pending.addAll(paths)
        channel.invokeMethod("shared", null)
        return true
    }

    private fun copyToCache(uris: List<Uri>): List<String> {
        val dir = File(context.cacheDir, "shared").apply { mkdirs() }
        val out = ArrayList<String>()
        for ((i, u) in uris.withIndex()) {
            try {
                val f = File(dir, "share_${System.currentTimeMillis()}_$i.img")
                context.contentResolver.openInputStream(u)?.use { input -> f.outputStream().use { input.copyTo(it) } }
                if (f.exists() && f.length() > 0) out.add(f.absolutePath)
            } catch (_: Exception) {
            }
        }
        return out
    }

    override fun onNewIntent(intent: Intent): Boolean = handleIntent(intent)

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(this)
        handleIntent(b.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)

    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(this)
        binding = null
        activity = null
    }
}
