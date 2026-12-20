package com.example.expense_tracker

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by BiometricPrompt.
class MainActivity : FlutterFragmentActivity() {
    private var capture: Capture? = null
    private var reminders: Reminders? = null
    private lateinit var files: StatementFiles

    override fun onCreate(savedInstanceState: Bundle?) {
        applyScreenshots()
        files = StatementFiles(this)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/vault")
            .setMethodCallHandler(KeyVault(this))
        val captureChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/capture")
        capture = Capture(this, captureChannel).also { captureChannel.setMethodCallHandler(it) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/model")
            .setMethodCallHandler(LocalModel(applicationContext))
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/files")
            .setMethodCallHandler(files)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/mailsecret")
            .setMethodCallHandler(MailSecret(applicationContext))
        reminders = Reminders(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/reminders")
            .setMethodCallHandler(reminders)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "katgaya/window")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "screenshotsAllowed" -> result.success(screenshotsAllowed())
                    "allowScreenshots" -> {
                        prefs().edit().putBoolean(SCREENSHOTS, call.arguments == true).apply()
                        applyScreenshots()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Kept outside the encrypted database so it also covers the lock screen.
    private fun prefs() = getSharedPreferences("katgaya_window", MODE_PRIVATE)
    private fun screenshotsAllowed() = prefs().getBoolean(SCREENSHOTS, true)

    /**
     * On (the default, while testing): screenshots are allowed. Off:
     * screenshots and screen recording are blocked, and
     * the app is blank in Recents.
     */
    private fun applyScreenshots() {
        if (screenshotsAllowed()) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.setFlags(
                WindowManager.LayoutParams.FLAG_SECURE,
                WindowManager.LayoutParams.FLAG_SECURE,
            )
        }
    }

    private companion object {
        const val SCREENSHOTS = "allow_screenshots"
    }

    @Deprecated("Needed for ActivityCompat.requestPermissions")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        capture?.onPermissionResult(requestCode, grantResults)
        reminders?.onPermissionResult(requestCode, grantResults)
    }
}
