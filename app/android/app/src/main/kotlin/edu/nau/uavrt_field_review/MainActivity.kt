package edu.nau.uavrt_field_review

import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import kotlin.concurrent.thread

/**
 * Reads a folder the person picked through Android's document access (the
 * Storage Access Framework), so a picked folder works on any Android device
 * whether or not "All files access" was granted, in Downloads or on a
 * removable drive.
 *
 * Why it is needed: the picker returns a `content://` tree URI. Read as a
 * plain file path instead, Android 11 and later hide every file another app
 * wrote that is not a picture, video or sound, so a folder of TagTracker's
 * CSV logs looked empty unless "All files access" had been granted first
 * (Michael on the SIYI, 2026-12-18).
 *
 * One call, `copyLogs`: copies the log files (.csv, .json, .tlog) of the
 * picked folder, and of each folder directly inside it, into the app's
 * cache, keeping that one level of folders, and returns where. The Dart side
 * then copies them into the app's flights as it does any other folder
 * (`lib/features/logs/log_sources.dart`).
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "persist") {
                    // The log folder, kept between launches
                    // (lib/features/logs/log_root.dart).
                    try {
                        contentResolver.takePersistableUriPermission(
                            Uri.parse(call.argument<String>("uri")!!),
                            Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("persist_failed", e.toString(), null)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "copyLogs") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val tree = Uri.parse(call.argument<String>("uri")!!)
                thread {
                    try {
                        val path = copyLogs(tree)
                        runOnUiThread { result.success(path) }
                    } catch (e: Exception) {
                        runOnUiThread {
                            result.error("read_failed", e.toString(), null)
                        }
                    }
                }
            }
    }

    private data class Doc(
        val id: String,
        val name: String,
        val isDir: Boolean,
        val size: Long = -1,
        val modified: Long = 0,
    )

    private fun children(tree: Uri, parentId: String): List<Doc> {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parentId)
        val out = mutableListOf<Doc>()
        contentResolver.query(
            uri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
                DocumentsContract.Document.COLUMN_SIZE,
                DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            ),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                out.add(Doc(
                    c.getString(0),
                    c.getString(1) ?: "",
                    c.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR,
                    if (c.isNull(3)) -1 else c.getLong(3),
                    if (c.isNull(4)) 0 else c.getLong(4),
                ))
            }
        } ?: throw IllegalStateException("The folder could not be listed: $tree")
        return out
    }

    private fun isLog(name: String): Boolean {
        val n = name.lowercase()
        return n.endsWith(".csv") || n.endsWith(".json") || n.endsWith(".tlog")
    }

    private fun copyFiles(tree: Uri, docs: List<Doc>, dest: File) {
        dest.mkdirs()
        for (d in docs) {
            if (d.isDir || !isLog(d.name) || d.name.contains('/')) continue
            // Only what is new or changed since the last copy (a growing
            // pulse log, the telemetry log added at disconnect): the copy
            // keeps the original's size and modification time.
            val out = File(dest, d.name)
            if (out.exists() && d.size >= 0 && out.length() == d.size &&
                d.modified > 0 && out.lastModified() == d.modified) continue
            val uri = DocumentsContract.buildDocumentUriUsingTree(tree, d.id)
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { input.copyTo(it) }
            } ?: throw IllegalStateException("Could not open ${d.name}")
            if (d.modified > 0) out.setLastModified(d.modified)
        }
    }

    private fun copyLogs(tree: Uri): String {
        val rootId = DocumentsContract.getTreeDocumentId(tree)
        val rootUri = DocumentsContract.buildDocumentUriUsingTree(tree, rootId)
        var rootName = "Picked folder"
        contentResolver.query(
            rootUri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c -> if (c.moveToFirst()) rootName = c.getString(0) ?: rootName }

        // One cache folder per picked folder, so two folders with the same
        // name (two trips' HERELINK_LOGS) never land in one copy.
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(tree.toString().toByteArray())
            .take(8).joinToString("") { "%02x".format(it) }
        // Kept between calls, so a folder read again copies only what
        // changed.
        val base = File(cacheDir, "picked/$digest")
        val dest = File(base, rootName.replace('/', '_'))

        val top = children(tree, rootId)
        copyFiles(tree, top, dest)
        for (d in top.filter { it.isDir }) {
            copyFiles(tree, children(tree, d.id), File(dest, d.name.replace('/', '_')))
        }
        return dest.absolutePath
    }

    companion object {
        const val CHANNEL = "edu.nau.uavrt_field_review/picked_folder"
    }
}
