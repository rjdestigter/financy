package io.github.rjdestigter.financy.file

import java.io.File

/**
 * `KeptFiles` in the app's own folder: copies in `copies/`, each waiting there until it's saved beside the file, and one
 * backup per file name in `backups/`.
 */
class AppKeptFiles(private val dir: File) : KeptFiles {
    private val copies = File(dir, "copies")

    override fun keepCopy(name: String, bytes: ByteArray): KeptCopy {
        copies.mkdirs()
        val safe = fileNameOnly(name)
        val base = safe.substringBeforeLast('.', safe)
        val file = generateSequence(1) { it + 1 }
            .map { n -> File(copies, if (n == 1) safe else "$base $n.json") }
            .first { !it.exists() }
        file.writeBytes(bytes)
        return KeptCopy(file.name, file.path)
    }

    override fun keepBackup(fileName: String, bytes: ByteArray) {
        val backups = File(dir, "backups").apply { mkdirs() }
        val safe = fileNameOnly(fileName)
        File(backups, "${safe.substringBeforeLast('.', safe)}.backup.json").writeBytes(bytes)
    }

    /** The copies still waiting, oldest first. */
    fun waiting(): List<KeptCopy> =
        (copies.listFiles()?.filter { it.isFile } ?: emptyList())
            .sortedWith(compareBy({ it.lastModified() }, { it.name }))
            .map { KeptCopy(it.name, it.path) }
}

/** `name` without any folder in it, so a name a provider gives can't point outside the folder it's kept in. */
fun fileNameOnly(name: String): String {
    val last = name.substringAfterLast('/').substringAfterLast('\\').trim()
    return if (last.isEmpty() || last == "." || last == "..") "finances.json" else last
}
