package com.example.expense_tracker

import android.Manifest
import android.app.Activity
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Phone notifications for reminders (renewals, bills, maturities, budgets).
 *
 * The encrypted database can't be read while the app is locked, so the app
 * works the reminders out each time it's unlocked and hands them here. Their
 * text is kept encrypted with an Android Keystore key; Android's alarm only
 * carries the reminder's number. Nothing leaves the phone.
 */
object ReminderStore {
    private const val KEY_ALIAS = "katgaya_reminders"
    private const val FILE = "reminders.bin"
    const val CHANNEL = "reminders"
    private val lock = Any()

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    private fun file(c: Context) = File(c.noBackupFilesDir, FILE)

    fun save(c: Context, list: JSONArray) = synchronized(lock) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val ct = cipher.doFinal(list.toString().toByteArray(Charsets.UTF_8))
        file(c).writeText(Base64.encodeToString(cipher.iv + ct, Base64.NO_WRAP))
    }

    fun load(c: Context): JSONArray = synchronized(lock) {
        val f = file(c)
        if (!f.exists()) return JSONArray()
        try {
            val raw = Base64.decode(f.readText(), Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12))
            JSONArray(String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
        } catch (_: Exception) {
            JSONArray()
        }
    }

    private fun alarmIntent(c: Context, id: Int) = PendingIntent.getBroadcast(
        c, id,
        Intent(c, ReminderReceiver::class.java).setAction("katgaya.REMINDER").putExtra("id", id),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    /** Replaces every scheduled reminder with [list]. */
    fun schedule(c: Context, list: JSONArray) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val old = load(c)
        for (i in 0 until old.length()) am.cancel(alarmIntent(c, old.getJSONObject(i).getInt("id")))
        save(c, list)
        arm(c, list)
    }

    /** Sets Android alarms for [list]; ones already due show now. */
    fun arm(c: Context, list: JSONArray) {
        val am = c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val now = System.currentTimeMillis()
        for (i in 0 until list.length()) {
            val o = list.getJSONObject(i)
            val at = o.getLong("at")
            if (at <= now) {
                if (now - at < 24 * 3600_000L) show(c, o)
                continue
            }
            // Not to the minute (no special permission needed); Android may
            // move it a little to save battery.
            am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarmIntent(c, o.getInt("id")))
        }
    }

    fun ensureChannel(c: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = c.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Reminders", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    description = "Renewals, bills, maturities and budget alerts"
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
                },
            )
        }
    }

    fun show(c: Context, o: JSONObject) {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(c, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        ensureChannel(c)
        val open = PendingIntent.getActivity(
            c, 0,
            Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        // On the lock screen: no amounts or names.
        val public = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle("KatGaya reminder")
            .setContentText("Unlock to see it")
            .build()
        val n = NotificationCompat.Builder(c, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_reminder)
            .setContentTitle(o.optString("title"))
            .setContentText(o.optString("body"))
            .setStyle(NotificationCompat.BigTextStyle().bigText(o.optString("body")))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(c).notify(o.getInt("id"), n)
        } catch (_: SecurityException) {
            // Permission taken away meanwhile.
        }
    }
}

/** An alarm went off: show that reminder. */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        val id = intent.getIntExtra("id", -1)
        val list = ReminderStore.load(c)
        for (i in 0 until list.length()) {
            val o = list.getJSONObject(i)
            if (o.getInt("id") == id) ReminderStore.show(c, o)
        }
    }
}

/** Alarms are forgotten when the phone restarts: set them again. */
class ReminderBootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != "android.intent.action.MY_PACKAGE_REPLACED"
        ) return
        ReminderStore.arm(c, ReminderStore.load(c))
    }
}

/** The app's side: permission, scheduling, showing one now. */
class Reminders(private val activity: Activity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null

    private fun granted() = Build.VERSION.SDK_INT < 33 ||
        ContextCompat.checkSelfPermission(activity, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> result.success(
                    mapOf(
                        "granted" to (granted() && NotificationManagerCompat.from(activity).areNotificationsEnabled()),
                        "asked" to activity.getSharedPreferences("katgaya_reminders", Context.MODE_PRIVATE)
                            .getBoolean("asked", false),
                    ),
                )
                "request" -> {
                    if (granted() || Build.VERSION.SDK_INT < 33) {
                        result.success(granted()); return
                    }
                    activity.getSharedPreferences("katgaya_reminders", Context.MODE_PRIVATE).edit()
                        .putBoolean("asked", true).apply()
                    pending = result
                    ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST)
                }
                "schedule" -> {
                    ReminderStore.schedule(activity, JSONArray(call.arguments as String))
                    result.success(null)
                }
                "showNow" -> {
                    ReminderStore.show(activity, JSONObject(call.arguments as String))
                    result.success(null)
                }
                "openSettings" -> {
                    val i = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                    } else {
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            .setData(android.net.Uri.parse("package:${activity.packageName}"))
                    }
                    activity.startActivity(i)
                    result.success(null)
                }
                "launchApp" -> {
                    val pkg = call.arguments as String
                    val i = activity.packageManager.getLaunchIntentForPackage(pkg)
                    if (i == null) {
                        result.success(false)
                    } else {
                        activity.startActivity(i); result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("reminders", e.message, null)
        }
    }

    fun onPermissionResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST) return
        pending?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        pending = null
    }

    companion object {
        const val REQUEST = 43
    }
}
