package com.example.expense_tracker

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_STRONG
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.security.KeyStore
import java.security.SecureRandom
import java.util.concurrent.Executors
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec
import kotlin.math.min

/**
 * Guards the 256-bit key that encrypts KatGaya's database.
 *
 * The database key is never stored in the clear. Two wrapped copies are kept:
 *  - PIN copy: AES-GCM under a key derived from the PIN (PBKDF2-HMAC-SHA256),
 *    then wrapped again by a non-exportable Android Keystore key.
 *  - Fingerprint copy (optional): AES-GCM under a Keystore key that can only be
 *    used right after a strong biometric check, and that Android destroys when
 *    a new fingerprint is enrolled.
 *
 * Wrong PINs are counted here, and after [FREE_TRIES] each further wrong PIN
 * adds a doubling wait (30 s, 60 s, 2 min ... up to 1 hour). Data is never wiped.
 */
class KeyVault(private val activity: FragmentActivity) : MethodChannel.MethodCallHandler {

    private companion object {
        const val PREFS = "katgaya_vault"
        const val PIN_BLOB = "pin_blob"
        const val BIO_BLOB = "bio_blob"
        const val PIN_LENGTH = "pin_length"

        /** PINs set before lengths were stored were 6 digits long. */
        const val LEGACY_PIN_LENGTH = 6
        const val FAILS = "fail_count"
        const val LOCK_UNTIL = "lock_until"
        const val WRAP_ALIAS = "katgaya_wrap"
        const val BIO_ALIAS = "katgaya_bio"
        const val PBKDF2_ITERATIONS = 310_000
        const val FREE_TRIES = 5
        const val BASE_LOCK_MS = 30_000L
        const val MAX_LOCK_MS = 3_600_000L
        const val GCM_IV = 12
        const val GCM_TAG_BITS = 128
    }

    private val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    private val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    private val random = SecureRandom()
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "setupPin" -> inBackground(result) { setupPin(call.argument<String>("pin")!!) }
            "unlockWithPin" -> inBackground(result) { unlockWithPin(call.argument<String>("pin")!!) }
            "changePin" -> inBackground(result) {
                changePin(call.argument<String>("oldPin")!!, call.argument<String>("newPin")!!)
            }
            // The key for a backup file: from the PIN, the file's own salt and
            // its iteration count (slow on purpose, to make guessing costly).
            "backupKey" -> inBackground(result) {
                pinKey(call.argument<String>("pin")!!, call.argument<ByteArray>("salt")!!,
                    call.argument<Int>("iterations")!!).encoded.toHex()
            }
            "enableBiometric" -> enableBiometric(call.argument<String>("key")!!, result)
            "unlockWithBiometric" -> unlockWithBiometric(result)
            "disableBiometric" -> {
                disableBiometric()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    // ---- Status -------------------------------------------------------------

    private fun status(): Map<String, Any> = mapOf(
        "isSetUp" to prefs.contains(PIN_BLOB),
        "biometricAvailable" to (BiometricManager.from(activity)
            .canAuthenticate(BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS),
        "biometricEnabled" to prefs.contains(BIO_BLOB),
        "pinLength" to prefs.getInt(PIN_LENGTH, LEGACY_PIN_LENGTH),
        "lockoutMs" to lockoutRemaining(),
    )

    // ---- PIN ----------------------------------------------------------------

    private fun setupPin(pin: String): String {
        val dbKey = ByteArray(32).also(random::nextBytes)
        storePinCopy(pin, dbKey)
        disableBiometric()
        resetFailures()
        return dbKey.toHex()
    }

    private fun unlockWithPin(pin: String): Map<String, Any?> {
        val wait = lockoutRemaining()
        if (wait > 0) return failure(lockoutMs = wait)
        val dbKey = openPinCopy(pin) ?: return registerFailure()
        resetFailures()
        return mapOf("ok" to true, "key" to dbKey.toHex())
    }

    private fun changePin(oldPin: String, newPin: String): Map<String, Any?> {
        val wait = lockoutRemaining()
        if (wait > 0) return failure(lockoutMs = wait)
        val dbKey = openPinCopy(oldPin) ?: return registerFailure()
        storePinCopy(newPin, dbKey)
        resetFailures()
        return mapOf("ok" to true)
    }

    private fun storePinCopy(pin: String, dbKey: ByteArray) {
        val salt = ByteArray(16).also(random::nextBytes)
        val inner = softwareEncrypt(pinKey(pin, salt, PBKDF2_ITERATIONS), dbKey)
        val payload = ByteBuffer.allocate(4 + salt.size + inner.size)
            .putInt(PBKDF2_ITERATIONS).put(salt).put(inner).array()
        val outer = keystoreEncrypt(wrapKey(), payload)
        prefs.edit().putString(PIN_BLOB, outer.toB64()).putInt(PIN_LENGTH, pin.length).commit()
    }

    /** Returns the database key, or null when the PIN is wrong. */
    private fun openPinCopy(pin: String): ByteArray? {
        val outer = prefs.getString(PIN_BLOB, null)?.fromB64()
            ?: throw IllegalStateException("PIN is not set up")
        val payload = gcmDecrypt(wrapKey(), outer)
        val buf = ByteBuffer.wrap(payload)
        val iterations = buf.int
        val salt = ByteArray(16).also { buf.get(it) }
        val inner = ByteArray(buf.remaining()).also { buf.get(it) }
        return try {
            gcmDecrypt(pinKey(pin, salt, iterations), inner)
        } catch (e: AEADBadTagException) {
            null
        }
    }

    private fun pinKey(pin: String, salt: ByteArray, iterations: Int): SecretKey {
        val spec = PBEKeySpec(pin.toCharArray(), salt, iterations, 256)
        try {
            val bytes = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
                .generateSecret(spec).encoded
            return SecretKeySpec(bytes, "AES")
        } finally {
            spec.clearPassword()
        }
    }

    // ---- Wrong-PIN wait -----------------------------------------------------

    private fun lockoutRemaining(): Long =
        (prefs.getLong(LOCK_UNTIL, 0L) - System.currentTimeMillis()).coerceAtLeast(0L)

    private fun registerFailure(): Map<String, Any?> {
        val fails = prefs.getInt(FAILS, 0) + 1
        val editor = prefs.edit().putInt(FAILS, fails)
        var wait = 0L
        if (fails >= FREE_TRIES) {
            val doublings = min(fails - FREE_TRIES, 20)
            wait = min(BASE_LOCK_MS shl doublings, MAX_LOCK_MS)
            editor.putLong(LOCK_UNTIL, System.currentTimeMillis() + wait)
        }
        editor.commit()
        return failure(lockoutMs = wait, attemptsLeft = (FREE_TRIES - fails).coerceAtLeast(0))
    }

    private fun resetFailures() {
        prefs.edit().remove(FAILS).remove(LOCK_UNTIL).commit()
    }

    private fun failure(
        lockoutMs: Long = 0,
        attemptsLeft: Int? = null,
        reason: String = "wrongPin",
        message: String? = null,
    ): Map<String, Any?> = mapOf(
        "ok" to false,
        "reason" to if (lockoutMs > 0 && reason == "wrongPin") "lockedOut" else reason,
        "lockoutMs" to lockoutMs,
        "attemptsLeft" to attemptsLeft,
        "message" to message,
    )

    // ---- Fingerprint --------------------------------------------------------

    private fun enableBiometric(keyHex: String, result: MethodChannel.Result) {
        val cipher = try {
            Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, bioKey()) }
        } catch (e: KeyPermanentlyInvalidatedException) {
            keyStore.deleteEntry(BIO_ALIAS)
            Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, bioKey()) }
        }
        prompt(cipher, "Turn on fingerprint unlock", "Confirm it's you") { ok, code, message ->
            if (ok != null) {
                try {
                    val blob = ok.iv + ok.doFinal(keyHex.fromHex())
                    prefs.edit().putString(BIO_BLOB, blob.toB64()).commit()
                    result.success(mapOf("ok" to true))
                } catch (e: Exception) {
                    result.success(failure(reason = "error", message = e.message))
                }
            } else {
                result.success(failure(reason = cancelReason(code), message = message))
            }
        }
    }

    private fun unlockWithBiometric(result: MethodChannel.Result) {
        val blob = prefs.getString(BIO_BLOB, null)?.fromB64()
        val key = keyStore.getKey(BIO_ALIAS, null) as? SecretKey
        if (blob == null || key == null) {
            disableBiometric()
            result.success(failure(reason = "notEnabled"))
            return
        }
        val cipher = try {
            Cipher.getInstance("AES/GCM/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, blob, 0, GCM_IV))
            }
        } catch (e: KeyPermanentlyInvalidatedException) {
            // A fingerprint was added or removed on the phone: PIN needed again.
            disableBiometric()
            result.success(failure(reason = "invalidated"))
            return
        }
        prompt(cipher, "Unlock KatGaya", "Use your fingerprint") { ok, code, message ->
            if (ok != null) {
                try {
                    val dbKey = ok.doFinal(blob, GCM_IV, blob.size - GCM_IV)
                    resetFailures()
                    result.success(mapOf("ok" to true, "key" to dbKey.toHex()))
                } catch (e: Exception) {
                    result.success(failure(reason = "error", message = e.message))
                }
            } else {
                result.success(failure(reason = cancelReason(code), message = message))
            }
        }
    }

    private fun disableBiometric() {
        prefs.edit().remove(BIO_BLOB).commit()
        if (keyStore.containsAlias(BIO_ALIAS)) keyStore.deleteEntry(BIO_ALIAS)
    }

    private fun cancelReason(code: Int?): String = when (code) {
        BiometricPrompt.ERROR_NEGATIVE_BUTTON,
        BiometricPrompt.ERROR_USER_CANCELED,
        BiometricPrompt.ERROR_CANCELED -> "cancelled"
        BiometricPrompt.ERROR_LOCKOUT,
        BiometricPrompt.ERROR_LOCKOUT_PERMANENT -> "biometricLockout"
        else -> "error"
    }

    private fun prompt(
        cipher: Cipher,
        title: String,
        subtitle: String,
        done: (Cipher?, Int?, String?) -> Unit,
    ) {
        var finished = false
        val callback = object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult) {
                if (finished) return
                finished = true
                done(r.cryptoObject?.cipher, null, null)
            }

            override fun onAuthenticationError(code: Int, message: CharSequence) {
                if (finished) return
                finished = true
                done(null, code, message.toString())
            }
        }
        val info = BiometricPrompt.PromptInfo.Builder()
            .setTitle(title)
            .setSubtitle(subtitle)
            .setNegativeButtonText("Use PIN")
            .setAllowedAuthenticators(BIOMETRIC_STRONG)
            .build()
        BiometricPrompt(activity, ContextCompat.getMainExecutor(activity), callback)
            .authenticate(info, BiometricPrompt.CryptoObject(cipher))
    }

    // ---- Keystore keys and AES-GCM -------------------------------------------

    private fun wrapKey(): SecretKey = keystoreKey(WRAP_ALIAS, requireBiometric = false)

    private fun bioKey(): SecretKey = keystoreKey(BIO_ALIAS, requireBiometric = true)

    private fun keystoreKey(alias: String, requireBiometric: Boolean): SecretKey {
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        val spec = KeyGenParameterSpec.Builder(
            alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
        if (requireBiometric) {
            spec.setUserAuthenticationRequired(true)
            spec.setInvalidatedByBiometricEnrollment(true)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                spec.setUserAuthenticationParameters(0, KeyProperties.AUTH_BIOMETRIC_STRONG)
            }
        }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec.build()) }
            .generateKey()
    }

    /** Keystore picks the IV itself; it is stored in front of the ciphertext. */
    private fun keystoreEncrypt(key: SecretKey, plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key)
        return cipher.iv + cipher.doFinal(plain)
    }

    private fun softwareEncrypt(key: SecretKey, plain: ByteArray): ByteArray {
        val iv = ByteArray(GCM_IV).also(random::nextBytes)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, iv))
        return iv + cipher.doFinal(plain)
    }

    private fun gcmDecrypt(key: SecretKey, blob: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, blob, 0, GCM_IV))
        return cipher.doFinal(blob, GCM_IV, blob.size - GCM_IV)
    }

    // ---- Helpers -------------------------------------------------------------

    private fun inBackground(result: MethodChannel.Result, block: () -> Any?) {
        worker.execute {
            try {
                val value = block()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("vault", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    private fun ByteArray.toHex(): String = joinToString("") { "%02x".format(it) }

    private fun String.fromHex(): ByteArray =
        ByteArray(length / 2) { i -> substring(i * 2, i * 2 + 2).toInt(16).toByte() }

    private fun ByteArray.toB64(): String = Base64.encodeToString(this, Base64.NO_WRAP)

    private fun String.fromB64(): ByteArray = Base64.decode(this, Base64.NO_WRAP)
}
