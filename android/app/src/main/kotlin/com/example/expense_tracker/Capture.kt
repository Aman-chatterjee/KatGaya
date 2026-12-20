package com.example.expense_tracker

import android.Manifest
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.app.ActivityManager
import android.provider.Settings
import android.provider.Telephony
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** App names the user picked for notification capture (not sensitive). */
object CapturePrefs {
    private const val PREFS = "katgaya_capture"
    private const val PICKED = "picked_apps"

    fun pickedApps(context: Context): Set<String> =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getStringSet(PICKED, emptySet()) ?: emptySet()

    fun setPickedApps(context: Context, apps: Collection<String>) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putStringSet(PICKED, apps.toSet()).apply()
    }
}

/**
 * Channel "katgaya/capture": SMS inbox reading, notification access, the app
 * picker and the captured-notification queue. Messages are only read, never
 * sent or changed, and nothing leaves the phone.
 */
class Capture(private val activity: Activity, private val channel: MethodChannel) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val SMS_REQUEST = 4101
        private var live: Capture? = null

        /** Tells the open app that something new arrived. */
        fun notifyChanged() {
            val c = live ?: return
            Handler(Looper.getMainLooper()).post {
                try {
                    c.channel.invokeMethod("changed", null)
                } catch (_: Exception) {
                }
            }
        }
    }

    private var pendingSms: MethodChannel.Result? = null
    private var observer: ContentObserver? = null

    init {
        live = this
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> result.success(status())
                "requestSms" -> requestSms(result)
                "readSms" -> result.success(
                    readSms(
                        afterId = (call.argument<Number>("afterId") ?: 0).toLong(),
                        sinceMs = (call.argument<Number>("sinceMs") ?: 0).toLong(),
                        limit = call.argument<Int>("limit") ?: 2000,
                    ),
                )
                "requestBatteryFree" -> {
                    requestBatteryFree(); result.success(null)
                }
                "openNotificationAccess" -> {
                    openNotificationAccess(); result.success(null)
                }
                "openAppInfo" -> {
                    activity.startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            .setData(Uri.parse("package:${activity.packageName}")),
                    )
                    result.success(null)
                }
                "installedApps" -> result.success(installedApps())
                "setPickedApps" -> {
                    CapturePrefs.setPickedApps(activity, call.argument<List<String>>("apps") ?: emptyList())
                    result.success(null)
                }
                "drainNotifications" -> result.success(
                    CaptureStore.drain(activity).map { o ->
                        mapOf(
                            "package" to o.optString("package"),
                            "title" to o.optString("title"),
                            "text" to o.optString("text"),
                            "time" to o.optLong("time"),
                        )
                    },
                )
                "watch" -> {
                    watchSms(call.argument<Boolean>("on") ?: false); result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("capture", e.message, null)
        }
    }

    private fun smsGranted() = ContextCompat.checkSelfPermission(
        activity, Manifest.permission.READ_SMS,
    ) == PackageManager.PERMISSION_GRANTED

    private fun notificationAccess(): Boolean {
        val flat = Settings.Secure.getString(
            activity.contentResolver, "enabled_notification_listeners",
        ) ?: return false
        val me = ComponentName(activity, CaptureListener::class.java).flattenToString()
        return flat.split(":").any { it == me }
    }

    private fun status() = mapOf(
        "smsGranted" to smsGranted(),
        // Asked before and refused "don't ask again" (or blocked by
        // restricted settings): the user must allow it in App info.
        "smsBlocked" to (!smsGranted() &&
            !ActivityCompat.shouldShowRequestPermissionRationale(activity, Manifest.permission.READ_SMS) &&
            activity.getSharedPreferences("katgaya_capture", Context.MODE_PRIVATE)
                .getBoolean("sms_asked", false)),
        "notificationAccess" to notificationAccess(),
        // Android may stop the notification reader to save battery.
        "batteryFree" to batteryFree(),
        "backgroundRestricted" to backgroundRestricted(),
        "pickedApps" to CapturePrefs.pickedApps(activity).toList(),
        "sdk" to Build.VERSION.SDK_INT,
    )

    private fun requestSms(result: MethodChannel.Result) {
        if (smsGranted()) {
            result.success(true); return
        }
        pendingSms?.success(false)
        pendingSms = result
        activity.getSharedPreferences("katgaya_capture", Context.MODE_PRIVATE).edit()
            .putBoolean("sms_asked", true).apply()
        ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.READ_SMS), SMS_REQUEST)
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != SMS_REQUEST) return
        val ok = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingSms?.success(ok)
        pendingSms = null
    }

    /**
     * Inbox SMS from business senders (like "VM-HDFCBK"), oldest first.
     * Messages from phone numbers (personal chats) are skipped here and
     * never reach the app.
     */
    private fun readSms(afterId: Long, sinceMs: Long, limit: Int): List<Map<String, Any>> {
        if (!smsGranted()) return emptyList()
        val out = mutableListOf<Map<String, Any>>()
        val cursor = activity.contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
            "${Telephony.Sms._ID} > ? AND ${Telephony.Sms.DATE} >= ?",
            arrayOf(afterId.toString(), sinceMs.toString()),
            "${Telephony.Sms._ID} ASC",
        ) ?: return out
        cursor.use {
            while (it.moveToNext() && out.size < limit) {
                val address = it.getString(1) ?: continue
                val digits = address.replace(Regex("[\\s+\\-()]"), "")
                if (digits.isEmpty() || digits.all { ch -> ch.isDigit() }) continue
                out.add(
                    mapOf(
                        "id" to it.getLong(0),
                        "address" to address,
                        "body" to (it.getString(2) ?: ""),
                        "date" to it.getLong(3),
                    ),
                )
            }
        }
        return out
    }

    /** While the app is open, new SMS trigger a capture right away. */
    private fun watchSms(on: Boolean) {
        val resolver = activity.contentResolver
        observer?.let { resolver.unregisterContentObserver(it) }
        observer = null
        if (!on || !smsGranted()) return
        val o = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean) = notifyChanged()
        }
        resolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, o)
        observer = o
    }

    /** True when Android's battery optimisation leaves KatGaya alone. */
    private fun batteryFree(): Boolean {
        val pm = activity.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(activity.packageName)
    }

    /** "Restricted" in App battery usage: background work is blocked. */
    private fun backgroundRestricted(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return am.isBackgroundRestricted
    }

    /**
     * Asks Android's own "Let app always run in background?" question. If
     * the app is set to Restricted, that question can't lift it, so App info
     * opens instead, where battery usage is set.
     */
    private fun requestBatteryFree() {
        val appInfo = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
            .setData(Uri.parse("package:${activity.packageName}"))
        if (backgroundRestricted() || batteryFree()) {
            activity.startActivity(appInfo); return
        }
        try {
            activity.startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)
                    .setData(Uri.parse("package:${activity.packageName}")),
            )
        } catch (_: Exception) {
            try {
                activity.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Exception) {
                activity.startActivity(appInfo)
            }
        }
    }

    private fun openNotificationAccess() {
        val component = ComponentName(activity, CaptureListener::class.java)
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME, component.flattenToString())
        } else {
            Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)
        }
        try {
            activity.startActivity(intent)
        } catch (_: Exception) {
            activity.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
        }
    }

    /** Apps with a launcher icon, for the "which apps" picker. Local only. */
    private fun installedApps(): List<Map<String, String>> {
        val pm = activity.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        return pm.queryIntentActivities(intent, 0)
            .map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
            .filter { it.first != activity.packageName }
            .distinctBy { it.first }
            .sortedBy { it.second.lowercase() }
            .map { mapOf("package" to it.first, "label" to it.second) }
    }
}
