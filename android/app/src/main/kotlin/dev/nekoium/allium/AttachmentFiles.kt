package dev.nekoium.allium

import android.content.ClipData
import android.content.ComponentName
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File
import java.io.InputStream
import java.io.OutputStream

internal const val MAX_FILE_BYTES = 20 * 1024 * 1024

private const val MAX_LAN_BYTES = 128 * 1024 * 1024

internal fun InputStream.copyAttachmentTo(output: OutputStream, limit: Int = MAX_FILE_BYTES) {
    val buffer = ByteArray(64 * 1024)
    var total = 0
    while (true) {
        val count = read(buffer)
        if (count < 0) break
        total += count
        require(total <= limit) { "File exceeds ${limit / 1024 / 1024} MiB" }
        output.write(buffer, 0, count)
    }
}

internal class AttachmentFiles(private val activity: MainActivity) {
    private val resolver get() = activity.contentResolver
    private val temp get() = File(activity.cacheDir, "allium-transfers").apply { mkdirs() }
    private val shareCache get() = File(activity.cacheDir, "allium-share").apply { mkdirs() }

    fun purgeTemporaryFiles() {
        val cutoff = System.currentTimeMillis() - 24 * 60 * 60 * 1000
        for (directory in listOf(temp, shareCache)) {
            directory.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
        }
    }

    fun stage(uri: Uri, limit: Int = MAX_FILE_BYTES): File {
        require(uri.scheme == "content") { "File provider unavailable" }
        val file = File.createTempFile("transfer-", ".tmp", temp)
        try {
            resolver.openInputStream(uri)!!.use { input ->
                file.outputStream().use { input.copyAttachmentTo(it, limit) }
            }
            return file
        } catch (error: Throwable) {
            file.delete()
            throw error
        }
    }

    fun prepare(uri: Uri): Map<String, Any> {
        require(uri.scheme == "content") { "File provider unavailable" }
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: "Allium-file"
        val image = resolver.getType(uri)?.startsWith("image/") == true
        val staged = stage(uri, if (image) MAX_FILE_BYTES else MAX_LAN_BYTES)
        return mapOf("path" to staged.absolutePath, "name" to name, "image" to image)
    }

    fun storedFile(path: String): File {
        val file = File(path).canonicalFile
        val root = File(activity.filesDir, "Allium").canonicalFile
        require(file.parentFile?.parentFile == root && file.parentFile?.name in listOf("images", "files"))
        val limit = if (file.parentFile?.name == "files") MAX_LAN_BYTES else MAX_FILE_BYTES
        require(file.isFile && file.length() <= limit) { "File unavailable" }
        return file
    }

    private fun fileName(name: String): String {
        require(name.isNotEmpty() && name != "." && name != ".." && !name.contains('/') && !name.contains('\\'))
        return name
    }

    private fun mime(name: String) = MimeTypeMap.getSingleton()
        .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"

    fun share(args: Map<*, *>) {
        val text = args["text"] as? String
        val send = Intent(Intent.ACTION_SEND)
        if (text != null && text.length <= 100_000) {
            send.type = "text/plain"
            send.putExtra(Intent.EXTRA_TEXT, text)
        } else {
            val file = if (text == null) storedFile(args["path"] as String) else
                File.createTempFile("text-", ".txt", shareCache).apply { writeText(text) }
            val name = if (text == null) fileName(args["name"] as String) else "Allium.txt"
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.share", file, name)
            send.type = mime(name)
            send.putExtra(Intent.EXTRA_STREAM, uri)
            send.clipData = ClipData.newUri(resolver, name, uri)
            send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        val chooser = Intent.createChooser(send, null).putExtra(
            Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(activity, MainActivity::class.java)),
        )
        activity.startActivity(chooser)
    }

    fun download(path: String, displayName: String): String {
        val file = storedFile(path)
        val name = fileName(displayName)
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mime(name))
            put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: error("Cannot create download")
        try {
            resolver.openOutputStream(uri)!!.use { output -> file.inputStream().use { it.copyAttachmentTo(output, MAX_LAN_BYTES) } }
            check(resolver.update(uri, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null) == 1)
            return resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) "${Environment.DIRECTORY_DOWNLOADS}/${it.getString(0)}" else null
            } ?: Environment.DIRECTORY_DOWNLOADS
        } catch (error: Throwable) {
            resolver.delete(uri, null, null)
            throw error
        }
    }
}
