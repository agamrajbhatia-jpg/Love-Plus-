package com.agam.loveplus

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BACKGROUND_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "manufacturer" -> result.success(Build.MANUFACTURER ?: "")
                    "isIgnoringBatteryOptimizations" -> result.success(isIgnoringBatteryOptimizations())
                    "installedWidgetCount" -> result.success(installedWidgetCount())
                    "openAppDetails" -> result.success(openAppDetails())
                    "openAutoStart" -> result.success(openAutoStart())
                    else -> result.notImplemented()
                }
            }
    }

    // Reading this needs no permission. Some phones (OnePlus, Oppo, Xiaomi...)
    // have their own extra background switch that this does not reflect.
    private fun isIgnoringBatteryOptimizations(): Boolean {
        return try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        } catch (e: Exception) {
            false
        }
    }

    private fun installedWidgetCount(): Int {
        return try {
            val manager = AppWidgetManager.getInstance(this)
            listOf(StatusWidgetProvider::class.java, ScribbleWidgetProvider::class.java).sumOf {
                manager.getAppWidgetIds(ComponentName(this, it))?.size ?: 0
            }
        } catch (e: Exception) {
            0
        }
    }

    /** Love Plus's own App info page, where Battery / background settings live. */
    private fun openAppDetails(): Boolean {
        return tryStart(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.parse("package:$packageName"))
        )
    }

    /**
     * The phone maker's auto-start / background manager, where one exists.
     * Falls back to Love Plus's App info page.
     */
    private fun openAutoStart(): Boolean {
        val candidates = listOf(
            // Xiaomi / Redmi / POCO
            ComponentName("com.miui.securitycenter", "com.miui.permcenter.autostart.AutoStartManagementActivity"),
            // Oppo / Realme / OnePlus (ColorOS based)
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.coloros.safecenter", "com.coloros.safecenter.startupapp.StartupAppListActivity"),
            ComponentName("com.oplus.safecenter", "com.oplus.safecenter.permission.startup.StartupAppListActivity"),
            ComponentName("com.oppo.safe", "com.oppo.safe.permission.startup.StartupAppListActivity"),
            // Vivo / iQOO
            ComponentName("com.vivo.permissionmanager", "com.vivo.permissionmanager.activity.BgStartUpManagerActivity"),
            ComponentName("com.iqoo.secure", "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"),
        )
        for (component in candidates) {
            if (tryStart(Intent().setComponent(component))) return true
        }
        return openAppDetails()
    }

    private fun tryStart(intent: Intent): Boolean {
        return try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (e: Exception) {
            false
        }
    }

    companion object {
        private const val BACKGROUND_CHANNEL = "com.agam.loveplus/background"
    }
}
