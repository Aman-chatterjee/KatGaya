package com.example.expense_tracker

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The on-device language model (channel "katgaya/model"). Everything runs on
 * one background thread; the model file never leaves the phone and the app
 * has no INTERNET permission.
 *
 * The model ships inside the APK (assets/models/paisa.gguf). The engine
 * needs a real file, so on first use it's copied to the app's private
 * storage (files/models/paisa.gguf), and again after an update that changes
 * it or after app data is cleared.
 */
class LocalModel(private val context: Context) : MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "katgaya-model") }
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var loaded = false
    @Volatile private var prefix: String? = null

    private external fun nativeLoad(path: String, threads: Int): Boolean
    private external fun nativeSetPrefix(prefix: String): Boolean
    private external fun nativeComplete(suffix: String, maxTokens: Int, stopAtJson: Boolean): ByteArray?
    private external fun nativeFree()
    private external fun nativeInfo(): String

    private val privateFile get() = File(context.filesDir, "models/paisa.gguf")

    /** Size of the model in the APK, or -1 if this build has none. */
    private fun bundledSize(): Long = try {
        context.assets.openFd(ASSET).use { it.length }
    } catch (t: Throwable) {
        -1L
    }

    /**
     * The model file to load: the private copy, unpacked from the APK first
     * if it's missing or differs from the bundled one. Also cleans up a copy
     * left in shared storage by the old copy-over-USB setup.
     */
    private fun modelFile(): File? {
        File(context.getExternalFilesDir(null), "models/paisa.gguf").takeIf { it.exists() }?.delete()
        val dest = privateFile
        val size = bundledSize()
        if (size <= 0) return dest.takeIf { it.isFile && it.length() > 0 }
        if (dest.isFile && dest.length() == size) return dest
        dest.parentFile?.mkdirs()
        val tmp = File(dest.parentFile, "paisa.gguf.part")
        return try {
            val t0 = System.nanoTime()
            context.assets.open(ASSET).use { input ->
                tmp.outputStream().use { input.copyTo(it, 1 shl 20) }
            }
            if (tmp.length() != size || !tmp.renameTo(dest)) {
                tmp.delete()
                null
            } else {
                Log.i("KatGayaModel", "model unpacked in ${(System.nanoTime() - t0) / 1_000_000} ms")
                dest
            }
        } catch (t: Throwable) {
            Log.e("KatGayaModel", "could not unpack model", t)
            tmp.delete()
            null
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> {
                val size = bundledSize().takeIf { it > 0 }
                    ?: privateFile.takeIf { it.isFile }?.length() ?: 0L
                result.success(mapOf(
                    "present" to (size > 0),
                    "sizeBytes" to size,
                    "loaded" to loaded,
                    "expectedPath" to privateFile.absolutePath,
                ))
            }
            "load" -> {
                val p = call.argument<String>("prefix") ?: ""
                val threads = call.argument<Int>("threads") ?: 4
                run(result) {
                    if (!ensureLib()) return@run mapOf("ok" to false, "error" to "engine missing")
                    val f = modelFile() ?: return@run mapOf("ok" to false, "error" to "no model file")
                    val t0 = System.nanoTime()
                    if (!loaded) {
                        loaded = nativeLoad(f.absolutePath, threads)
                        if (!loaded) return@run mapOf("ok" to false, "error" to "could not load model")
                    }
                    val t1 = System.nanoTime()
                    if (prefix != p) {
                        if (!nativeSetPrefix(p)) return@run mapOf("ok" to false, "error" to "prefix failed")
                        prefix = p
                    }
                    val t2 = System.nanoTime()
                    mapOf("ok" to true, "loadMs" to (t1 - t0) / 1_000_000, "prefixMs" to (t2 - t1) / 1_000_000)
                }
            }
            "complete" -> {
                val suffix = call.argument<String>("suffix") ?: ""
                val max = call.argument<Int>("maxTokens") ?: 200
                val json = call.argument<Boolean>("stopAtJson") ?: true
                run(result) {
                    if (!loaded) return@run mapOf("ok" to false, "error" to "not loaded")
                    val t0 = System.nanoTime()
                    val out = nativeComplete(suffix, max, json)
                        ?: return@run mapOf("ok" to false, "error" to "generation failed")
                    mapOf("ok" to true, "text" to String(out, Charsets.UTF_8),
                        "ms" to (System.nanoTime() - t0) / 1_000_000)
                }
            }
            "unload" -> run(result) {
                if (loaded) nativeFree()
                loaded = false
                prefix = null
                mapOf("ok" to true)
            }
            "info" -> run(result) { mapOf("ok" to ensureLib(), "text" to if (libReady) nativeInfo() else "") }
            else -> result.notImplemented()
        }
    }

    private fun run(result: MethodChannel.Result, block: () -> Map<String, Any?>) {
        worker.execute {
            val r = try {
                block()
            } catch (t: Throwable) {
                Log.e("KatGayaModel", "model call failed", t)
                mapOf("ok" to false, "error" to (t.message ?: t.javaClass.simpleName))
            }
            main.post { result.success(r) }
        }
    }

    companion object {
        private const val ASSET = "models/paisa.gguf"
        @Volatile private var libReady = false

        private fun ensureLib(): Boolean {
            if (libReady) return true
            return try {
                System.loadLibrary("katgaya_llm")
                libReady = true
                true
            } catch (t: UnsatisfiedLinkError) {
                Log.e("KatGayaModel", "native library missing", t)
                false
            }
        }
    }
}
