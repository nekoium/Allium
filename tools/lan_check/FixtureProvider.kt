// Injected only into the disposable Android fixture, never into Allium.
package dev.nekoium.allium

import android.database.MatrixCursor
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract.Document
import android.provider.DocumentsProvider
import java.io.File

class FixtureProvider : DocumentsProvider() {
    private lateinit var root: File
    override fun onCreate(): Boolean {
        root = File(requireNotNull(context).filesDir, "fixture-docs").canonicalFile.apply { mkdirs() }
        return true
    }
    private fun resolve(id: String): File {
        require(id == "root" || id.startsWith("root/"))
        val file = if (id == "root") root else File(root, id.drop(5)).canonicalFile
        require(file == root || file.path.startsWith(root.path + File.separator))
        return file
    }
    private fun id(file: File) = if (file == root) "root" else "root/" + file.relativeTo(root).path
    private fun rows(projection: Array<out String>?, files: List<File>): MatrixCursor {
        val columns = projection ?: arrayOf(Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE)
        return MatrixCursor(columns).apply {
            for (file in files) {
                val row = newRow()
                for (column in columns) row.add(when (column) {
                    Document.COLUMN_DOCUMENT_ID -> id(file)
                    Document.COLUMN_DISPLAY_NAME -> file.name
                    Document.COLUMN_MIME_TYPE -> if (file.isDirectory) Document.MIME_TYPE_DIR else "application/octet-stream"
                    Document.COLUMN_LAST_MODIFIED -> file.lastModified()
                    Document.COLUMN_SIZE -> file.length()
                    else -> null
                })
            }
        }
    }
    override fun queryRoots(projection: Array<out String>?) = MatrixCursor(arrayOf("root_id"))
    override fun queryDocument(documentId: String, projection: Array<out String>?) = rows(projection, listOf(resolve(documentId)))
    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?) =
        rows(projection, resolve(parentDocumentId).listFiles().orEmpty().toList())
    override fun isChildDocument(parentDocumentId: String, documentId: String) =
        resolve(documentId).path.startsWith(resolve(parentDocumentId).path + File.separator)
    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?) =
        ParcelFileDescriptor.open(resolve(documentId), ParcelFileDescriptor.parseMode(mode))
    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String {
        require(displayName !in setOf(".", "..") && '/' !in displayName)
        val file = File(resolve(parentDocumentId),displayName)
        check(if (mimeType == Document.MIME_TYPE_DIR) file.mkdir() else file.createNewFile())
        return id(file)
    }
    override fun deleteDocument(documentId: String) {
        val file = resolve(documentId)
        check(file.isFile && file.delete())
    }
}
