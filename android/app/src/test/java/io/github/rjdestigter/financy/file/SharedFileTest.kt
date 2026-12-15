package io.github.rjdestigter.financy.file

import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import java.time.LocalDateTime
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The save rule: the Mac's `DataFile.save`, on a document provider. Made-up file contents only. */
class SharedFileTest {
    /** A document provider holding one file, which "somewhere else" can change or remove. */
    private class FakeDocument(var bytes: ByteArray?, override val name: String = "finances.json") : DataDocument {
        var writes = 0
        override fun read(): ByteArray? = bytes?.copyOf()
        override fun write(bytes: ByteArray) {
            writes += 1
            this.bytes = bytes.copyOf()
        }
    }

    private class FakeKept : KeptFiles {
        val copies = mutableMapOf<String, ByteArray>()
        val backups = mutableListOf<ByteArray>()
        override fun keepCopy(name: String, bytes: ByteArray): KeptCopy {
            copies[name] = bytes.copyOf()
            return KeptCopy(name, "kept/$name")
        }
        override fun keepBackup(fileName: String, bytes: ByteArray) {
            backups += bytes.copyOf()
        }
    }

    private val at = LocalDateTime.of(2026, 12, 7, 9, 5)
    private val first = """{"version":5,"note":"first"}""".encodeToByteArray()
    private val mine = """{"version":5,"note":"mine"}""".encodeToByteArray()
    private val theirs = """{"version":5,"note":"theirs"}""".encodeToByteArray()

    @Test
    fun savesOverTheFileItRead() {
        val doc = FakeDocument(first)
        val result = SharedFile.open(doc, FakeKept()).save(mine, at)
        assertEquals(SaveResult.Saved, result)
        assertArrayEquals(mine, doc.bytes)
    }

    @Test
    fun savesAgainOverWhatItWrote() {
        val doc = FakeDocument(first)
        val file = SharedFile.open(doc, FakeKept())
        file.save(mine, at)
        assertEquals(SaveResult.Saved, file.save(theirs, at))
        assertArrayEquals(theirs, doc.bytes)
        assertEquals(2, doc.writes)
    }

    @Test
    fun keepsACopyWhenTheFileChangedElsewhere() {
        val doc = FakeDocument(first)
        val kept = FakeKept()
        val file = SharedFile.open(doc, kept)
        doc.bytes = theirs
        val result = file.save(mine, at)
        assertEquals(SaveResult.ChangedElsewhere(KeptCopy("finances (copy 2026-12-07 09.05).json",
            "kept/finances (copy 2026-12-07 09.05).json")), result)
        assertArrayEquals(theirs, doc.bytes)
        assertEquals(0, doc.writes)
        assertArrayEquals(mine, kept.copies.values.single())
        assertTrue(kept.backups.isEmpty())
    }

    @Test
    fun keepsRefusingUntilTheFileIsOpenedAgain() {
        val doc = FakeDocument(first)
        val file = SharedFile.open(doc, FakeKept())
        doc.bytes = theirs
        file.save(mine, at)
        assertTrue(file.save(mine, at.plusMinutes(1)) is SaveResult.ChangedElsewhere)
        assertEquals(SaveResult.Saved, SharedFile.open(doc, FakeKept()).save(mine, at))
    }

    @Test
    fun keepsACopyWhenTheFileIsGone() {
        val doc = FakeDocument(first)
        val file = SharedFile.open(doc, FakeKept())
        doc.bytes = null
        assertTrue(file.save(mine, at) is SaveResult.ChangedElsewhere)
        assertNull(doc.bytes)
    }

    @Test
    fun sameBytesWrittenElsewhereIsNoChange() {
        val doc = FakeDocument(first)
        val file = SharedFile.open(doc, FakeKept())
        doc.bytes = first.copyOf()
        assertEquals(SaveResult.Saved, file.save(mine, at))
    }

    @Test
    fun anEmptyFileIsComparedLikeAnyOther() {
        val doc = FakeDocument(ByteArray(0))
        val file = SharedFile.open(doc, FakeKept())
        doc.bytes = theirs
        assertTrue(file.save(mine, at) is SaveResult.ChangedElsewhere)
    }

    @Test
    fun keepsTheFileBeforeEachSave() {
        val doc = FakeDocument(first)
        val kept = FakeKept()
        val file = SharedFile.open(doc, kept)
        file.save(mine, at)
        file.save(theirs, at)
        assertEquals(listOf(first.toList(), mine.toList()), kept.backups.map { it.toList() })
    }

    @Test(expected = FileNotFoundException::class)
    fun aFileThatIsntThereDoesntOpen() {
        SharedFile.open(FakeDocument(null), FakeKept())
    }

    @Test
    fun namesTheCopyAsTheMacDoes() {
        assertEquals("finances (copy 2026-12-07 09.05).json", SharedFile.copyName("finances.json", at))
        assertEquals("Household (copy 2027-01-31 23.59).json",
            SharedFile.copyName("Household", LocalDateTime.of(2027, 1, 31, 23, 59)))
        assertEquals("our.money (copy 2028-02-29 00.00).json",
            SharedFile.copyName("our.money.json", LocalDateTime.of(2028, 2, 29, 0, 0)))
    }

    @Test
    fun keptCopiesNeverReplaceOneAnother() {
        val dir: File = Files.createTempDirectory("kept").toFile()
        try {
            val kept = AppKeptFiles(dir)
            val one = kept.keepCopy("finances (copy 2026-12-07 09.05).json", mine)
            val two = kept.keepCopy("finances (copy 2026-12-07 09.05).json", theirs)
            assertTrue(one.path != two.path)
            assertArrayEquals(mine, File(one.path).readBytes())
            assertArrayEquals(theirs, File(two.path).readBytes())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun keptCopiesWaitOldestFirstUntilSaved() {
        val dir: File = Files.createTempDirectory("kept").toFile()
        try {
            val kept = AppKeptFiles(dir)
            val one = kept.keepCopy("finances (copy 2026-12-07 09.05).json", mine)
            File(one.path).setLastModified(1_000)
            val two = kept.keepCopy("finances (copy 2026-12-07 09.06).json", theirs)
            File(two.path).setLastModified(2_000)
            assertEquals(listOf(one, two), kept.waiting())
            File(one.path).delete()
            assertEquals(listOf(two), kept.waiting())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun aNameWithFoldersIsKeptInsideTheAppsFolder() {
        val dir: File = Files.createTempDirectory("kept").toFile()
        try {
            val kept = AppKeptFiles(dir)
            val copy = kept.keepCopy("../../escape (copy 2026-12-07 09.05).json", mine)
            assertEquals(File(dir, "copies").canonicalPath, File(copy.path).parentFile!!.canonicalPath)
            assertEquals("escape (copy 2026-12-07 09.05).json", copy.name)
            kept.keepBackup("..\\..\\finances.json", first)
            assertTrue(File(dir, "backups/finances.backup.json").exists())
            assertEquals("finances.json", fileNameOnly(".."))
            assertEquals("finances.json", fileNameOnly("a/"))
        } finally {
            dir.deleteRecursively()
        }
    }
}
