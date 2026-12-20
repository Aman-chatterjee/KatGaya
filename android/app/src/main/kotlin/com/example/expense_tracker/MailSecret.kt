package com.example.expense_tracker

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The Gmail app password, encrypted with its own Android Keystore key and
 * kept outside the database (so a debug copy of the database never holds
 * it). Dart can save, use or delete it; nothing shows it again.
 */
class MailSecret(private val context: Context) : MethodChannel.MethodCallHandler {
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

    /** One file per Gmail account, named by a hash of its address. */
    private fun file(name: String?): File {
        if (name.isNullOrEmpty()) return File(context.noBackupFilesDir, FILE)
        val hash = java.security.MessageDigest.getInstance("SHA-256")
            .digest(name.lowercase().toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }.take(24)
        return File(context.noBackupFilesDir, "mail_$hash.bin")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "save" -> synchronized(lock) {
                    val text = call.argument<String>("value") ?: ""
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.ENCRYPT_MODE, key())
                    val ct = cipher.doFinal(text.toByteArray(Charsets.UTF_8))
                    file(call.argument("name")).writeText(Base64.encodeToString(cipher.iv + ct, Base64.NO_WRAP))
                    result.success(true)
                }
                "load" -> synchronized(lock) {
                    val f = file(call.argument("name"))
                    if (!f.exists()) return result.success(null)
                    val raw = Base64.decode(f.readText(), Base64.NO_WRAP)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12))
                    result.success(String(cipher.doFinal(raw, 12, raw.size - 12), Charsets.UTF_8))
                }
                "has" -> result.success(file(call.argument("name")).exists())
                "delete" -> synchronized(lock) {
                    file(call.argument("name")).delete()
                    result.success(true)
                }
                // The one password from before accounts had names: now it's this one's.
                "adopt" -> synchronized(lock) {
                    val old = file(null)
                    val named = file(call.argument("name"))
                    if (old.exists() && !named.exists()) old.renameTo(named) else old.delete()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("secret", e.javaClass.simpleName, null)
        }
    }

    private companion object {
        const val KEY_ALIAS = "katgaya_mail"
        const val FILE = "mail.bin"
    }
}
