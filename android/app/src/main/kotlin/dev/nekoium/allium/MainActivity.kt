package dev.nekoium.allium

import android.app.Activity
import android.app.ActivityManager
import android.provider.Settings
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.Manifest
import android.os.Build
import android.content.ClipboardManager
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.DragEvent
import android.view.View
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var folderResult: MethodChannel.Result? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var filesChannel: MethodChannel? = null
    private val attachments = AttachmentFiles(this)
    private var pendingPicker: MethodChannel.Result? = null
    private var cameraPermission: MethodChannel.Result? = null

    companion object {
        private const val CAMERA_REQUEST = 9548
        private val imports = Executors.newFixedThreadPool(2)
        private var importsReady = false // The cached Flutter engine can outlive the Activity.
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        findViewById<View>(android.R.id.content).setOnDragListener { _, event ->
            when (event.action) {
                DragEvent.ACTION_DRAG_STARTED -> event.clipDescription?.hasMimeType("text/uri-list") == true ||
                    event.clipDescription?.hasMimeType("*/*") == true
                DragEvent.ACTION_DROP -> {
                    val uris = contentUris(event.clipData)
                    if (uris.isEmpty()) false else {
                        val permission = requestDragAndDropPermissions(event)
                        importUris(uris) { permission?.release() }
                        true
                    }
                }
                else -> true
            }
        }
        if (importsReady) consumeShare(intent)
    }

    private fun contentUris(clip: ClipData?): List<Uri> =
        (0 until (clip?.itemCount ?: 0)).mapNotNull { clip?.getItemAt(it)?.uri }
            .filter { it.scheme == "content" }

    private fun importUris(uris: List<Uri>, finished: () -> Unit = {}) {
        val unique = uris.distinct()
        var remaining = unique.size // Only mutated on the main thread.
        if (remaining == 0) return finished()
        for (uri in unique) {
            val started = System.currentTimeMillis()
            imports.execute {
                try {
                    val file = attachments.prepare(uri) + ("started" to started)
                    main.post { filesChannel?.invokeMethod("importFiles", listOf(file)) }
                } catch (error: Exception) {
                    main.post { filesChannel?.invokeMethod("importError", fileError(error) ?: "Cannot import file") }
                } finally {
                    main.post { if (--remaining == 0) finished() }
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun consumeShare(share: Intent) {
        val action = share.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        // Avoid importing again if the cached engine is attached to a recreated Activity.
        share.action = null
        try {
            val streams = if (action == Intent.ACTION_SEND) listOfNotNull(share.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
                else share.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            val uris = (streams + contentUris(share.clipData)).filter { it.scheme == "content" }
            if (uris.isNotEmpty()) {
                importUris(uris)
            } else {
                share.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.isNotBlank() }?.let {
                    filesChannel?.invokeMethod("importText", it)
                }
            }
        } catch (error: Exception) {
            filesChannel?.invokeMethod("importError", error.message ?: "Cannot import share")
        }
    }

    // A foreground service must retain the existing Dart sync isolate after task dismissal.
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get("allium")

    override fun shouldDestroyEngineWithHost() = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (importsReady) consumeShare(intent)
        if (intent.getStringExtra("allium_action") != null) {
            filesChannel?.invokeMethod("activated", intent.getStringExtra("allium_action"))
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        if (requestCode != CAMERA_REQUEST) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
            return
        }
        cameraPermission?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
        cameraPermission = null
    }

    override fun onDestroy() {
        // A cached engine may still be waiting when the activity goes away.
        cameraPermission?.success(false)
        cameraPermission = null
        super.onDestroy()
    }

    override fun onStop() {
        if (!BackgroundSyncService.running) FolderPass.invalidate()
        super.onStop()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        IdentityProtection.register(flutterEngine.dartExecutor.binaryMessenger, noBackupFilesDir.absolutePath)
        FlutterEngineCache.getInstance().put("allium", flutterEngine)
        filesChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.nekoium.allium/files")
        filesChannel!!.setMethodCallHandler { call, result ->
                if (call.method == "requestPairingCamera") {
                    if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                        result.success(true)
                    } else if (cameraPermission != null) {
                        result.success(false)
                    } else {
                        cameraPermission = result
                        requestPermissions(arrayOf(Manifest.permission.CAMERA), CAMERA_REQUEST)
                    }
                } else if (call.method == "systemState") {
                    val manager = getSystemService(NotificationManager::class.java)
                    result.success(mapOf(
                        "notifications" to (manager.areNotificationsEnabled() &&
                            manager.getNotificationChannel("cards")?.importance != NotificationManager.IMPORTANCE_NONE),
                        "restricted" to getSystemService(ActivityManager::class.java).isBackgroundRestricted,
                        "syncVisible" to BackgroundSyncService.visible(this),
                        "running" to BackgroundSyncService.running,
                        "sending" to BackgroundSyncService.sending
                    ))
                } else if (call.method == "openSettings" || call.method == "openDownload") {
                    val download = call.method == "openDownload"
                    try {
                        val intent = when {
                            download -> Intent(Intent.ACTION_VIEW).apply {
                                val uri = Uri.parse(call.arguments as String)
                                setDataAndType(uri, contentResolver.getType(uri) ?: "application/octet-stream")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            call.arguments == "notifications" -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (_: Exception) {
                        result.error(if (download) "open" else "settings", null, null)
                    }
                } else if (call.method == "backgroundSend") {
                    if (lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.RESUMED)) {
                        BackgroundSyncService.start(this, result, send = true)
                    } else {
                        result.success(false)
                    }
                } else if (call.method == "backgroundSync") {
                    if (call.arguments == true) {
                        BackgroundSyncService.start(this, result)
                    } else {
                        BackgroundSyncService.stop()
                        result.success(false)
                    }
                } else if (call.method == "folderGeneration") {
                    val visible = lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)
                    result.success(if (visible || BackgroundSyncService.running) FolderPass.generation else null)
                } else if (call.method == "backgroundActivity") {
                    BackgroundSyncService.activity()
                    result.success(null)
                } else if (call.method == "reserveBytes") {
                    result.success(TransferSpace.adjust(filesDir, (call.arguments as Number).toLong()))
                } else if (call.method == "initImports") {
                    importsReady = true
                    io.execute { attachments.purgeTemporaryFiles() }
                    consumeShare(intent)
                    result.success(null)
                } else if (call.method == "pasteFiles") {
                    val uris = contentUris(getSystemService(ClipboardManager::class.java).primaryClip)
                    if (uris.isNotEmpty()) importUris(uris)
                    result.success(uris.isNotEmpty())
                } else if (call.method == "pickFiles") {
                    if (pendingPicker != null) { result.error("busy", "File picker is open", null); return@setMethodCallHandler }
                    try {
                        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            type = "*/*"
                            addCategory(Intent.CATEGORY_OPENABLE)
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        }, 9529)
                        pendingPicker = result
                    } catch (error: Exception) { result.error("files", error.message, null) }
                } else if (call.method == "share") {
                    try {
                        attachments.share(call.arguments as Map<*, *>)
                        result.success(null)
                    } catch (error: Exception) { result.error("share", error.message, null) }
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
                            val pass = FolderPass((args["generation"] as? Number)?.toLong() ?: -1L)
                            if (call.method != "download") pass.checkActive()
                            val value: Any? = when (call.method) {
                                "download" -> attachments.download(args["path"] as String, args["name"] as String)
                                "readAttachment" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val name = attachmentName(args["name"])
                                    resolve(pass, tree, "files/$name", false)?.let {
                                        pass.checkActive()
                                        attachments.stage(it).absolutePath
                                    }
                                }
                                "writeAttachment" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val name = attachmentName(args["name"])
                                    if (resolve(pass, tree, "files/$name", false) == null) {
                                        val source = attachments.storedFile(args["source"] as String)
                                        val parent = resolve(pass, tree, "files", true)!!
                                        pass.checkActive()
                                        val temp = DocumentsContract.createDocument(contentResolver, parent,
                                            "application/octet-stream", "${UUID.randomUUID()}.tmp")!!
                                        try {
                                            contentResolver.openOutputStream(temp, "wt")!!.use { output ->
                                                source.inputStream().use { it.copyAttachmentTo(output) }
                                            }
                                            check(DocumentsContract.renameDocument(contentResolver, temp, name) != null)
                                        } catch (error: Throwable) {
                                            DocumentsContract.deleteDocument(contentResolver, temp)
                                            throw error
                                        }
                                    }
                                    null
                                }
                                "pruneAttachments" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val dir = resolve(pass, tree, "files", true)!!
                                    val retained = (args["retained"] as List<*>).toSet()
                                    val cutoff = System.currentTimeMillis() - 5 * 60 * 1000
                                    val candidates = children(pass, tree, DocumentsContract.getDocumentId(dir))
                                        .asSequence()
                                        .filter { (name, _) -> attachmentPattern.matches(name) && name !in retained }
                                        .map { (_, child) -> DocumentsContract.buildDocumentUriUsingTree(tree, child.first) }
                                    pass.prune(candidates, cutoff, modified = { uri ->
                                        contentResolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_LAST_MODIFIED),
                                            null, null, null)?.use { if (it.moveToFirst()) it.getLong(0) else 0L } ?: 0L
                                    }, delete = { uri -> DocumentsContract.deleteDocument(contentResolver, uri) })
                                    null
                                }
                                "list" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val dir = resolve(pass, tree, args["path"] as String, true)!!
                                    children(pass, tree, DocumentsContract.getDocumentId(dir)).keys.toList()
                                }
                                "read" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val uri = resolve(pass, tree, args["path"] as String, false)
                                    pass.checkActive()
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
                                    val parent = resolve(pass, tree, parentPath, true)!!
                                    val existing = resolve(pass, tree, path, false)
                                    pass.checkActive()
                                    if (existing != null) {
                                        val same = contentResolver.openInputStream(existing)!!.use { input ->
                                            input.readNBytes(bytes.size + 1).contentEquals(bytes)
                                        }
                                        pass.checkActive()
                                        if (!same) contentResolver.openOutputStream(existing, "wt")!!.use { it.write(bytes) }
                                    } else {
                                        val mime = if (path.endsWith(".json")) "application/json" else "application/octet-stream"
                                        val uri = DocumentsContract.createDocument(contentResolver, parent, mime, parts.last())!!
                                        contentResolver.openOutputStream(uri, "wt")!!.use { it.write(bytes) }
                                    }
                                    null
                                }
                                "removeLegacyConfig" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    require(tree.scheme == "content")
                                    // No caller-provided path. Only the regular root document
                                    // inspected by the Dart legacy-schema validator may be removed.
                                    pass.removeLegacy(query = {
                                        children(pass, tree, DocumentsContract.getTreeDocumentId(tree))["config.json"]
                                            ?.takeUnless { it.second == DocumentsContract.Document.MIME_TYPE_DIR }
                                            ?.let { DocumentsContract.buildDocumentUriUsingTree(tree, it.first) }
                                    }, matches = { uri ->
                                        val current = contentResolver.openInputStream(uri)!!.use {
                                            pass.checkActive()
                                            it.readNBytes(32 * 1024 * 1024 + 1)
                                        }
                                        LegacyConfig.matches(current, args["digest"] as ByteArray)
                                    }, delete = { uri ->
                                        check(DocumentsContract.deleteDocument(contentResolver, uri))
                                    })
                                    null
                                }
                                "delete" -> {
                                    val tree = Uri.parse(args["tree"] as String)
                                    val path = args["path"] as String
                                    require(path.startsWith("cards/") && path.endsWith(".json"))
                                    resolve(pass, tree, path, false)?.let {
                                        pass.checkActive()
                                        DocumentsContract.deleteDocument(contentResolver, it)
                                    }
                                    null
                                }
                                else -> throw IllegalArgumentException("Unknown method")
                            }
                            main.post { result.success(value) }
                        } catch (_: java.util.concurrent.CancellationException) {
                            main.post { result.error("folder_cancelled", null, null) }
                        } catch (error: Throwable) { main.post { result.error("files", fileError(error), null) } }
                    }
                }
            }
    }

    private val attachmentPattern = Regex("[0-9a-f]{64}\\.bin")
    private fun attachmentName(value: Any?): String = (value as String).also { require(attachmentPattern.matches(it)) }

    private fun safeParts(path: String): List<String> {
        val parts = if (path.isEmpty()) emptyList() else path.split('/')
        require(parts.all { it.isNotEmpty() && it != "." && it != ".." && !it.contains('\\') })
        return parts
    }
    private fun children(pass: FolderPass, tree: Uri, id: String): Map<String, Pair<String, String>> {
        val output = mutableMapOf<String, Pair<String, String>>()
        val childUri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        pass.checkActive()
        contentResolver.query(childUri, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)?.use { cursor ->
            while (true) {
                pass.checkActive()
                if (!cursor.moveToNext()) break
                output[cursor.getString(1)] = Pair(cursor.getString(0), cursor.getString(2))
            }
        }
        return output
    }
    private fun resolve(pass: FolderPass, tree: Uri, path: String, create: Boolean): Uri? {
        require(tree.scheme == "content")
        var id = DocumentsContract.getTreeDocumentId(tree)
        val parts = safeParts(path)
        var uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
        for ((index, part) in parts.withIndex()) {
            val found = children(pass, tree, id)[part]
            if (found == null) {
                if (!create) return null
                val directory = index < parts.lastIndex || !part.contains('.')
                pass.checkActive()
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
        if (requestCode == 9529) {
            val result = pendingPicker; pendingPicker = null
            if (resultCode == Activity.RESULT_OK && data != null) {
                importUris(listOfNotNull(data.data) + contentUris(data.clipData)) { result?.success(null) }
            } else result?.success(null)
        } else if (requestCode == 9527) {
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
