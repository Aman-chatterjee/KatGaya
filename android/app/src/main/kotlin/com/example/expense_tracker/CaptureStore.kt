package com.example.expense_tracker

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Holds captured notifications until the app is next unlocked.
 *
 * The encrypted database can only be opened after unlocking, so a
 * notification that arrives while the app is locked or closed waits here.
 * Each entry is encrypted with an Android Keystore AES-GCM key (never
 * leaves the secure hardware). The queue is emptied when the app reads it.
 */
object CaptureStore {
    private const val KEY_ALIAS = "katgaya_capture"
    private const val FILE = "capture_queue.bin"
    private const val MAX_ENTRIES = 500

    private val lock = Any()

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    private fun file(context: Context) = File(context.noBackupFilesDir, FILE)

    fun add(context: Context, entry: JSONObject) {
        synchronized(lock) {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key())
            val ct = cipher.doFinal(entry.toString().toByteArray(Charsets.UTF_8))
            val line = Base64.encodeToString(cipher.iv + ct, Base64.NO_WRAP)
            val f = file(context)
            val lines = if (f.exists()) f.readLines().toMutableList() else mutableListOf()
            lines.add(line)
            val kept = if (lines.size > MAX_ENTRIES) lines.takeLast(MAX_ENTRIES) else lines
            f.writeText(kept.joinToString("\n"))
        }
    }

    /** Returns all queued entries and empties the queue. */
    fun drain(context: Context): List<JSONObject> {
        synchronized(lock) {
            val f = file(context)
            if (!f.exists()) return emptyList()
            val out = mutableListOf<JSONObject>()
            val k = key()
            for (line in f.readLines()) {
                if (line.isBlank()) continue
                try {
                    val raw = Base64.decode(line, Base64.NO_WRAP)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.DECRYPT_MODE, k, GCMParameterSpec(128, raw, 0, 12))
                    val pt = cipher.doFinal(raw, 12, raw.size - 12)
                    out.add(JSONObject(String(pt, Charsets.UTF_8)))
                } catch (_: Exception) {
                    // Unreadable entry (e.g. key reset): drop it.
                }
            }
            f.delete()
            return out
        }
    }
}
