package dev.nekoium.allium

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.Manifest
import android.os.Build
import android.content.Context
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var filesChannel: MethodChannel? = null

    // A foreground service must retain the existing Dart sync isolate after task dismissal.
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get("allium")

    override fun shouldDestroyEngineWithHost() = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getStringExtra("allium_action") != null) {
            filesChannel?.invokeMethod("activated", intent.getStringExtra("allium_action"))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FlutterEngineCache.getInstance().put("allium", flutterEngine)
        filesChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.nekoium.allium/files")
        filesChannel!!.setMethodCallHandler { call, result ->
                if (call.method == "backgroundSync") {
                    val enabled = call.arguments == true
                    val service = Intent(this, BackgroundSyncService::class.java)
                    if (!enabled) {
                        stopService(service)
                        result.success(false)
                    } else if (BackgroundSyncService.running) {
                        result.success(true)
                    } else {
                        try {
                            startForegroundService(service)
                            result.success(true)
                        } catch (_: IllegalStateException) {
                            // Android restricts background starts/time budgets; retry on resume.
                            result.success(false)
                        } catch (_: SecurityException) {
                            result.success(false)
                        }
                    }
                } else if (call.method == "deviceName") {
                    result.success(Build.MODEL)
                } else if (call.method == "initNotifications") {
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.createNotificationChannel(NotificationChannel("cards", "Allium", NotificationManager.IMPORTANCE_DEFAULT).apply {
                        lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    })
                    manager.createNotificationChannel(NotificationChannel("pairing", "Allium pairing", NotificationManager.IMPORTANCE_DEFAULT).apply {
                        lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                    })
                    // An Activity/engine restart cannot retain an in-memory pairing session.
                    manager.cancel(2)
                    result.success(null)
                    intent.getStringExtra("allium_action")?.let { filesChannel?.invokeMethod("activated", it) }
                } else if (call.method == "requestNotifications") {
                    if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 9528)
                    result.success(null)
                } else if (call.method == "notify" || call.method == "notifyPairing") {
                    val manager = getSystemService(NotificationManager::class.java)
                    if (!manager.areNotificationsEnabled() || (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED)) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val args = call.arguments as? Map<*, *>
                    val pairing = call.method == "notifyPairing"
                    val channel = if (pairing) "pairing" else "cards"
                    val title = (args?.get("title") as? String ?: "Allium").take(63)
                    val body = (args?.get("body") as? String ?: "Card received").take(255)
                    val pending = PendingIntent.getActivity(this, if (pairing) 2 else 1,
                        Intent(this, MainActivity::class.java).apply {
                            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                            putExtra("allium_action", if (pairing) "pairing" else "open")
                        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val publicVersion = Notification.Builder(this, channel).setContentTitle("Allium")
                        .setContentText(if (pairing) "Pairing request" else "Card received")
                        .setSmallIcon(R.drawable.ic_notification).build()
                    val builder = Notification.Builder(this, channel).setContentTitle(title).setContentText(body)
                        .setStyle(Notification.BigTextStyle().bigText(body))
                        .setSmallIcon(R.drawable.ic_notification).setContentIntent(pending).setAutoCancel(true)
                        .setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE).setPublicVersion(publicVersion)
                    if (pairing) {
                        builder.setTimeoutAfter(120_000)
                        try { manager.notify(2, builder.build()) } catch (_: SecurityException) { /* Permission changed. */ }
                        result.success(null)
                    } else {
                        val imagePath = args?.get("imagePath") as? String
                        io.execute {
                            val bitmap = try {
                                val root = File(filesDir, "Allium/images").canonicalFile
                                val image = imagePath?.let { File(it).canonicalFile }
                                if (image != null && image.path.startsWith(root.path + File.separator) &&
                                    image.isFile && image.length() <= 20 * 1024 * 1024) {
                                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                                    BitmapFactory.decodeFile(image.path, bounds)
                                    var sample = 1
                                    while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 512) sample *= 2
                                    BitmapFactory.decodeFile(image.path, BitmapFactory.Options().apply { inSampleSize = sample })
                                } else null
                            } catch (_: Exception) { null }
                            if (bitmap != null) builder.setStyle(Notification.BigPictureStyle().bigPicture(bitmap).setSummaryText(body))
                            main.post {
                                try { manager.notify(1, builder.build()) } catch (_: SecurityException) { /* Permission changed. */ }
                                finally { bitmap?.recycle() }
                                result.success(null)
                            }
                        }
                    }
                } else if (call.method == "clearPairingNotification") {
                    getSystemService(NotificationManager::class.java).cancel(2)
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
                                "delete" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val path = args["path"] as String
                                    require(path.startsWith("cards/") && path.endsWith(".json"))
                                    resolve(tree, path, false)?.let { DocumentsContract.deleteDocument(contentResolver, it) }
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
