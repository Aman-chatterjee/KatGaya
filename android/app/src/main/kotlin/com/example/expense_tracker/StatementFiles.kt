package com.example.expense_tracker

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.contract.ActivityResultContracts
import androidx.fragment.app.FragmentActivity
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Files, all on the phone, through Android's own file screens (no storage
 * permission: the user hands over one file or one folder): picking a bank
 * statement or a backup, the text of a PDF (opened with its password when
 * it has one), saving an export, and the backup folder. Nothing leaves the
 * phone unless the user picks a folder that syncs somewhere.
 */
class StatementFiles(private val activity: FragmentActivity) : MethodChannel.MethodCallHandler {
    private var pending: MethodChannel.Result? = null
    private val worker = Executors.newSingleThreadExecutor()

    // Must be registered before the activity starts.
    private val picker: ActivityResultLauncher<Array<String>> =
        activity.registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> onPicked(uri) }

    private var pendingSave: Pair<ByteArray, MethodChannel.Result>? = null
    private val saver: ActivityResultLauncher<Intent> =
        activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
            onSaveTo(if (r.resultCode == Activity.RESULT_OK) r.data?.data else null)
        }
    private var pendingFolder: MethodChannel.Result? = null
    private val folderPicker: ActivityResultLauncher<Intent> =
        activity.registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { r ->
            onFolder(if (r.resultCode == Activity.RESULT_OK) r.data?.data else null)
        }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // Saves bytes where the user says (Android's "Save to" screen).
            "save" -> {
                if (pendingSave != null) return result.error("busy", "A file is already being saved", null)
                pendingSave = call.argument<ByteArray>("bytes")!! to result
                saver.launch(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = call.argument<String>("mime")!!
                    putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")!!)
                })
            }
            // A folder the app may keep writing to (weekly backups).
            "pickFolder" -> {
                if (pendingFolder != null) return result.error("busy", "A folder is already being picked", null)
                pendingFolder = result
                folderPicker.launch(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                        Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
                })
            }
            "writeInFolder" -> {
                val tree = Uri.parse(call.argument<String>("folder")!!)
                val name = call.argument<String>("name")!!
                val mime = call.argument<String>("mime")!!
                val bytes = call.argument<ByteArray>("bytes")!!
                worker.execute {
                    val out: Map<String, Any?> = try {
                        val parent = DocumentsContract.buildDocumentUriUsingTree(
                            tree, DocumentsContract.getTreeDocumentId(tree))
                        val file = DocumentsContract.createDocument(activity.contentResolver, parent, mime, name)
                            ?: throw IllegalStateException("The folder refused a new file")
                        activity.contentResolver.openOutputStream(file, "w")!!.use { it.write(bytes) }
                        var shown = name
                        activity.contentResolver.query(file, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                            ?.use { c -> if (c.moveToFirst()) shown = c.getString(0) ?: name }
                        mapOf("name" to shown)
                    } catch (e: SecurityException) {
                        mapOf("error" to "gone")
                    } catch (e: Throwable) {
                        mapOf("error" to (e.message ?: e.javaClass.simpleName))
                    }
                    activity.runOnUiThread { result.success(out) }
                }
            }
            "pick" -> {
                if (pending != null) return result.error("busy", "A file is already being picked", null)
                pending = result
                picker.launch(arrayOf(
                    "application/pdf", "text/csv", "text/comma-separated-values", "text/plain",
                    "text/tab-separated-values", "application/vnd.ms-excel",
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
                    "application/octet-stream",
                ))
            }
            "pdfText" -> {
                val bytes = call.argument<ByteArray>("bytes")!!
                val password = call.argument<String>("password") ?: ""
                worker.execute {
                    val out: Map<String, Any?> = try {
                        PDFBoxResourceLoader.init(activity.applicationContext)
                        PDDocument.load(bytes, password).use { doc ->
                            val strip = PDFTextStripper().apply { sortByPosition = true }
                            mapOf("text" to strip.getText(doc), "pages" to doc.numberOfPages)
                        }
                    } catch (e: InvalidPasswordException) {
                        mapOf("error" to "password")
                    } catch (e: Throwable) {
                        mapOf("error" to (e.message ?: e.javaClass.simpleName))
                    }
                    activity.runOnUiThread { result.success(out) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun onSaveTo(uri: Uri?) {
        val (bytes, result) = pendingSave ?: return
        pendingSave = null
        if (uri == null) return result.success(null)
        worker.execute {
            val out: Map<String, Any?> = try {
                activity.contentResolver.openOutputStream(uri, "w")!!.use { it.write(bytes) }
                var name = ""
                activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { c -> if (c.moveToFirst()) name = c.getString(0) ?: "" }
                mapOf("name" to name)
            } catch (e: Throwable) {
                mapOf("error" to (e.message ?: e.javaClass.simpleName))
            }
            activity.runOnUiThread { result.success(out) }
        }
    }

    private fun onFolder(uri: Uri?) {
        val result = pendingFolder ?: return
        pendingFolder = null
        if (uri == null) return result.success(null)
        try {
            activity.contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        } catch (e: Throwable) {
            return result.success(mapOf("error" to (e.message ?: e.javaClass.simpleName)))
        }
        // A readable name: the last part of the folder's path.
        val id = DocumentsContract.getTreeDocumentId(uri)
        val name = id.substringAfterLast(':').ifEmpty { "Phone storage" }
        result.success(mapOf("folder" to uri.toString(), "name" to name))
    }

    private fun onPicked(uri: Uri?) {
        val result = pending ?: return
        pending = null
        if (uri == null) return result.success(null)
        worker.execute {
            val out: Map<String, Any?> = try {
                var name = ""
                activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { c -> if (c.moveToFirst()) name = c.getString(0) ?: "" }
                val bytes = activity.contentResolver.openInputStream(uri)!!.use { it.readBytes() }
                mapOf("name" to name, "bytes" to bytes)
            } catch (e: Throwable) {
                mapOf("error" to (e.message ?: e.javaClass.simpleName))
            }
            activity.runOnUiThread { result.success(out) }
        }
    }
}
