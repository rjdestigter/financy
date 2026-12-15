package io.github.rjdestigter.financy.file

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import java.io.FileNotFoundException
import java.io.IOException

/** A file picked with the Storage Access Framework, such as one in Google Drive. */
class SafDocument(private val resolver: ContentResolver, val uri: Uri, override val name: String) : DataDocument {
    override fun read(): ByteArray? =
        try {
            resolver.openInputStream(uri)?.use { it.readBytes() }
        } catch (e: FileNotFoundException) {
            null
        }

    override fun write(bytes: ByteArray) = write(resolver, uri, bytes)

    companion object {
        /** The name the file's provider shows for it. */
        fun displayName(resolver: ContentResolver, uri: Uri): String =
            fileNameOnly(
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                    if (c.moveToFirst()) c.getString(0) else null
                } ?: uri.lastPathSegment ?: "",
            )

        /** Puts `bytes` in the document at `uri`, cutting off what was there. */
        fun write(resolver: ContentResolver, uri: Uri, bytes: ByteArray) {
            val out = resolver.openOutputStream(uri, "wt") ?: throw IOException("Couldn't write to the file.")
            out.use { it.write(bytes) }
        }
    }
}
