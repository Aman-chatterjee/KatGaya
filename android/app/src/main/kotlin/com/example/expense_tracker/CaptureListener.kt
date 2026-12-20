package com.example.expense_tracker

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONObject

/**
 * Reads notifications, but only from the apps the user picked in KatGaya,
 * and only ones that look like money (mention ₹/Rs/INR and a number).
 * Matching ones are queued encrypted in [CaptureStore]; nothing else is
 * kept. Works offline; nothing is sent anywhere.
 */
class CaptureListener : NotificationListenerService() {
    private val money = Regex("(?i)(₹|\\brs\\.?|\\binr\\b)\\s*[0-9]")

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        try {
            if (sbn.packageName == packageName) return
            val picked = CapturePrefs.pickedApps(this)
            if (sbn.packageName !in picked) return
            val extras = sbn.notification.extras
            val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
            val text = extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
                ?: extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()
                ?: ""
            val all = "$title $text"
            if (!money.containsMatchIn(all)) return
            CaptureStore.add(
                this,
                JSONObject()
                    .put("package", sbn.packageName)
                    .put("title", title)
                    .put("text", text)
                    .put("time", sbn.postTime),
            )
            Capture.notifyChanged()
        } catch (_: Exception) {
            // Never crash the listener over one odd notification.
        }
    }
}
