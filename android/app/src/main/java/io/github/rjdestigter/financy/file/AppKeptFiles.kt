package io.github.rjdestigter.financy.file

import java.io.File

/** `KeptFiles` in the app's own folder: copies in `copies/`, and one backup per file name in `backups/`. */
class AppKeptFiles(private val dir: File) : KeptFiles {
    override fun keepCopy(name: String, bytes: ByteArray): KeptCopy {
        val copies = File(dir, "copies").apply { mkdirs() }
        val base = name.substringBeforeLast('.', name)
        val file = generateSequence(1) { it + 1 }
            .map { n -> File(copies, if (n == 1) name else "$base $n.json") }
            .first { !it.exists() }
        file.writeBytes(bytes)
        return KeptCopy(name, file.path)
    }

    override fun keepBackup(fileName: String, bytes: ByteArray) {
        val backups = File(dir, "backups").apply { mkdirs() }
        val base = fileName.substringBeforeLast('.', fileName)
        File(backups, "$base.backup.json").writeBytes(bytes)
    }
}
