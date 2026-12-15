package io.github.rjdestigter.financy.file

import java.io.FileNotFoundException
import java.time.LocalDateTime

/** The data file, as the save rule sees it. The app's is a Storage Access Framework document (`SafDocument`). */
interface DataDocument {
    /** The file's name as shown, such as "finances.json". */
    val name: String

    /** The file's bytes now, or null when it isn't there any more. */
    fun read(): ByteArray?

    /** Puts `bytes` in the file, in place of what's there. */
    fun write(bytes: ByteArray)
}

/** Files kept in the app's own storage, never in the shared folder. */
interface KeptFiles {
    /** Keeps `bytes`, a save that didn't go to the file, under `name` until it's saved beside the file. */
    fun keepCopy(name: String, bytes: ByteArray): KeptCopy

    /** Keeps the file as it was before a save, in place of the one kept before. */
    fun keepBackup(fileName: String, bytes: ByteArray)
}

/** A save kept on the phone because the file was changed somewhere else: `name` is what it's called beside the file. */
data class KeptCopy(val name: String, val path: String)

sealed interface SaveResult {
    data object Saved : SaveResult

    /** The file was changed somewhere else since it was read or written here. Nothing was written to it. */
    data class ChangedElsewhere(val copy: KeptCopy) : SaveResult
}

/**
 * A data file opened from a shared folder, saved by the Mac's rule (`DataFile.save`): right before each write the file
 * is read again, and if its bytes aren't the ones last read or written here, it isn't written; what was to be saved is
 * kept as a copy instead. Unlike the Mac, a file that's gone isn't made again: the phone may not make files there.
 */
class SharedFile private constructor(
    val document: DataDocument,
    private val kept: KeptFiles,
    private var lastSeen: ByteArray,
) {
    /** The bytes read when the file was opened. */
    val opened: ByteArray = lastSeen.copyOf()

    @Synchronized
    fun save(bytes: ByteArray, at: LocalDateTime): SaveResult {
        val now = document.read()
        if (now == null || !now.contentEquals(lastSeen)) {
            return SaveResult.ChangedElsewhere(kept.keepCopy(copyName(document.name, at), bytes))
        }
        kept.keepBackup(document.name, now)
        document.write(bytes)
        lastSeen = bytes.copyOf()
        return SaveResult.Saved
    }

    companion object {
        /** Reads the file. Throws `FileNotFoundException` when it isn't there. */
        fun open(document: DataDocument, kept: KeptFiles): SharedFile {
            val bytes = document.read() ?: throw FileNotFoundException("${document.name} isn't there any more.")
            return SharedFile(document, kept, bytes)
        }

        /** The copy's name, as the Mac names one (`DataFile.copyURL`): "finances (copy 2026-12-15 14.02).json". */
        fun copyName(fileName: String, at: LocalDateTime): String {
            val base = fileName.substringBeforeLast('.', fileName)
            val time = "%04d-%02d-%02d %02d.%02d".format(at.year, at.monthValue, at.dayOfMonth, at.hour, at.minute)
            return "$base (copy $time).json"
        }
    }
}
