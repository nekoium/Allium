package dev.nekoium.allium

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.Manifest
import android.os.Build
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.nekoium.allium/files")
            .setMethodCallHandler { call, result ->
                if (call.method == "deviceName") {
                    result.success(Build.MODEL)
                } else if (call.method == "initNotifications") {
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.createNotificationChannel(NotificationChannel("cards", "Allium", NotificationManager.IMPORTANCE_DEFAULT))
                    result.success(null)
                } else if (call.method == "requestNotifications") {
                    if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9528)
                    result.success(null)
                } else if (call.method == "notify") {
                    val pending = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java).apply {
                        flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val notification = Notification.Builder(this, "cards").setContentTitle("Allium")
                        .setSmallIcon(R.drawable.ic_notification).setContentIntent(pending).setAutoCancel(true)
                        .setVisibility(Notification.VISIBILITY_PRIVATE).build()
                    getSystemService(NotificationManager::class.java).notify(1, notification)
                    result.success(null)
                } else if (call.method == "chooseFolder") {
                    if (folderResult != null) { result.error("busy", "Folder picker is open", null); return@setMethodCallHandler }
                    folderResult = result
                    startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                            Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                    }, 9527)
                } else {
                    io.execute {
                        try {
                            val args = call.arguments as Map<*, *>
                            val value: Any? = when (call.method) {
                                "download" -> {
                                    val file = File(args["path"] as String).canonicalFile
                                    require(file.path.startsWith(filesDir.parentFile!!.canonicalPath + File.separator))
                                    val name = args["name"] as String
                                    require(!name.contains('/') && !name.contains('\\'))
                                    val extension = name.substringAfterLast('.').lowercase()
                                    val mime = when (extension) {
                                        "png" -> "image/png"; "jpg" -> "image/jpeg"
                                        "webp" -> "image/webp"; "gif" -> "image/gif"
                                        else -> throw IllegalArgumentException("Unsupported image")
                                    }
                                    val values = ContentValues().apply {
                                        put(MediaStore.Downloads.DISPLAY_NAME, name)
                                        put(MediaStore.Downloads.MIME_TYPE, mime)
                                        put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                                        put(MediaStore.Downloads.IS_PENDING, 1)
                                    }
                                    val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                                        ?: error("Cannot create download")
                                    try {
                                        contentResolver.openOutputStream(uri)!!.use { output -> file.inputStream().use { it.copyTo(output) } }
                                        contentResolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null)
                                    } catch (error: Throwable) { contentResolver.delete(uri, null, null); throw error }
                                    null
                                }
                                "list" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val dir = resolve(tree, args["path"] as String, true)!!
                                    children(tree, DocumentsContract.getDocumentId(dir)).keys.toList()
                                }
                                "read" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val uri = resolve(tree, args["path"] as String, false)
                                    uri?.let { contentResolver.openInputStream(it)!!.use { stream ->
                                        val bytes = stream.readNBytes(32 * 1024 * 1024 + 1)
                                        require(bytes.size <= 32 * 1024 * 1024) { "File too large" }; bytes
                                    } }
                                }
                                "write" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val path = args["path"] as String
                                    val bytes = args["bytes"] as ByteArray
                                    require(bytes.size <= 32 * 1024 * 1024)
                                    val parts = safeParts(path)
                                    val parentPath = parts.dropLast(1).joinToString("/")
                                    val parent = resolve(tree, parentPath, true)!!
                                    val existing = resolve(tree, path, false)
                                    if (existing != null) {
                                        val same = contentResolver.openInputStream(existing)!!.use { input ->
                                            input.readNBytes(bytes.size + 1).contentEquals(bytes)
                                        }
                                        if (!same) contentResolver.openOutputStream(existing, "wt")!!.use { it.write(bytes) }
                                    } else {
                                        val mime = if (path.endsWith(".json")) "application/json" else "application/octet-stream"
                                        val uri = DocumentsContract.createDocument(contentResolver, parent, mime, parts.last())!!
                                        contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes) }
                                    }
                                    null
                                }
                                else -> throw IllegalArgumentException("Unknown method")
                            }
                            main.post { result.success(value) }
                        } catch (error: Throwable) { main.post { result.error("files", error.message, null) } }
                    }
                }
            }
    }

    private fun safeParts(path: String): List<String> {
        val parts = if (path.isEmpty()) emptyList() else path.split('/')
        require(parts.all { it.isNotEmpty() && it != "." && it != ".." && !it.contains('\\') })
        return parts
    }
    private fun children(tree: Uri, id: String): Map<String, Pair<String, String>> {
        val output = mutableMapOf<String, Pair<String, String>>()
        val childUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        contentResolver.query(childUri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) output[cursor.getString(1)] = Pair(cursor.getString(0), cursor.getString(2))
        }
        return output
    }
    private fun resolve(tree: Uri, path: String, create: Boolean): Uri? {
        require(tree.scheme == "content")
        var id = DocumentsContract.getTreeDocumentId(tree)
        val parts = safeParts(path)
        var uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
        for ((index, part) in parts.withIndex()) {
            val found = children(tree, id)[part]
            if (found == null) {
                if (!create) return null
                val directory = index < parts.lastIndex || !part.contains('.')
                uri = DocumentsContract.createDocument(contentResolver, uri,
                    if (directory) DocumentsContract.Document.MIME_TYPE_DIR else "application/json", part)!!
                id = DocumentsContract.getDocumentId(uri)
            } else {
                id = found.first
                uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
            }
        }
        return uri
    }
    @Deprecated("Activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 9527) {
            val result = folderResult; folderResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                try {
                    contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                    result?.success(uri.toString())
                } catch (error: Throwable) { result?.error("folder", error.message, null) }
            } else result?.success(null)
        }
    }
}
