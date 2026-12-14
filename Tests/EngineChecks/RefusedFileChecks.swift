import FinanceCore
import Foundation

/// A data file the app can't read, or one a newer Financy wrote, is never saved over (`DataFile`, `RefusedFiles`).
/// Every file here is in a scratch folder of its own.
struct RefusedFileChecks {
    let today = Day(2026, 12, 7)

    func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("refused-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    func backup(_ url: URL) -> URL { url.deletingPathExtension().appendingPathExtension("backup.json") }
    func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    /// A household with one change made to it, as the app would save after each one.
    func changed(_ n: Int) -> AppData {
        var d = base
        d.accounts.append(Account(id: UUID(uuidString: "00000000-0000-0000-0000-\(String(format: "%012d", n))")!, name: "Change \(n)",
                                  kind: .chequing, balance: 100 * n, balanceDate: today))
        return d
    }
    let base: AppData

    init() { base = Seed.blank(today: today) }

    /// Opens the file the way the app does and makes `changes` changes, each saved. Returns the refusal, if any.
    @discardableResult
    func openAndChange(_ url: URL, changes: Int) -> DataFileRefusal? {
        let file = DataFile(url: url)
        var refusal: DataFileRefusal?
        do { _ = try file.load() } catch { refusal = error as? DataFileRefusal }
        for n in 1...changes { try? file.save(changed(n)) }
        return refusal
    }

    /// A damaged file isn't written, however many changes follow, by this `DataFile` or another one for the same
    /// file, and the backup it had is still there as it was.
    func damagedIsNeverWritten() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        let damaged = Data("{\"version\": 3, \"accounts\": [ {\"name\": ".utf8)
        let kept = Data("{\"an\": \"older copy\"}".utf8)
        try damaged.write(to: url)
        try kept.write(to: backup(url))

        let refusal = openAndChange(url, changes: 5)
        if case .unreadable? = refusal {} else { expect(false, "refused as \(String(describing: refusal))") }
        // Any other way to the same file: Export a Copy or Save a Copy pointed at it, a profile switch's save.
        let other = DataFile(url: URL(fileURLWithPath: dir.path + "/./finances.json"))
        expect(!other.canSave, "another DataFile for the same file may save")
        do { try other.save(changed(9)); expect(false, "the save went through") }
        catch { expect(error as? DataFileRefusal == .notSaved, "threw \(error)") }
        expect(bytes(url) == damaged, "the damaged file was written")
        expect(bytes(backup(url)) == kept, "its backup was replaced")
    }

    /// The backup of a refused file isn't saved to either, and a readable file whose backup is a refused file isn't
    /// saved, as that would delete it.
    func backupsAreKeptToo() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        // A damaged file opened somehow (Open a Data File as a Profile…): its backup isn't a place to save a copy.
        let damaged = dir.appendingPathComponent("other.json")
        let kept = Data("{\"an\": \"older copy\"}".utf8)
        try Data("not json".utf8).write(to: damaged)
        try kept.write(to: backup(damaged))
        openAndChange(damaged, changes: 1)
        try? DataFile(url: backup(damaged)).save(changed(1))
        expect(bytes(backup(damaged)) == kept, "a copy was saved over the refused file's backup")

        // A readable file, and a refused one where its backup goes: saving it would replace that file.
        let url = dir.appendingPathComponent("finances.json")
        try DataFile(url: url).save(changed(0))
        let newer = Data("{\"version\": 99}".utf8)
        try newer.write(to: backup(url))
        expect((try? DataFile(url: backup(url)).load()) == nil, "the newer backup was read")
        let file = DataFile(url: url)
        expect(!file.canSave, "the file whose backup is refused may save")
        try? file.save(changed(1))
        expect(bytes(backup(url)) == newer, "saving the readable file replaced the refused backup")
    }

    /// A file a newer Financy wrote is refused by name, none of it read, and is left byte for byte as it was.
    func newerIsRefusedByName() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        // Readable by this version, but for its number: read in part, it would lose `somethingNew` on the next save.
        var fromNewer = String(decoding: try JSONEncoder().encode(changed(0)), as: UTF8.self)
        fromNewer = fromNewer.replacingOccurrences(of: "\"version\":\(AppData.currentVersion)", with: "\"version\":99,\"somethingNew\":[1,2]")
        expect(fromNewer.contains("\"version\":99"), "the made-up newer file has no version 99")
        let original = Data(fromNewer.utf8)
        try original.write(to: url)

        let refusal = openAndChange(url, changes: 3)
        expect(refusal == .newer(version: 99), "refused as \(String(describing: refusal))")
        expect(refusal?.localizedDescription.contains("newer Financy") == true && refusal?.localizedDescription.contains("Update") == true,
               refusal?.localizedDescription ?? "no words")
        expect(bytes(url) == original, "the newer file was written")
        expect(!FileManager.default.fileExists(atPath: backup(url).path), "a backup was made from it")
    }

    /// A file this version reads still saves, and the copy before each save is its backup, as before.
    func readableStillSaves() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("finances.json")
        let file = DataFile(url: url)
        try file.save(changed(0))
        let first = bytes(url)
        expect(try file.load() == changed(0) && file.canSave, "the file didn't read back")
        try file.save(changed(1))
        expect(bytes(backup(url)) == first, "the backup isn't the copy before the save")
        expect(try file.load().accounts.last?.name == "Change 1", "the change wasn't saved")
        try file.save(changed(2))
        expect(try DataFile(url: backup(url)).load().accounts.last?.name == "Change 1", "the backup wasn't moved on")
    }

    /// No file yet isn't a refusal: the app makes one.
    func missingIsMade() throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do { _ = try file.load(); expect(false, "read a file that isn't there") }
        catch { expect(!(error is DataFileRefusal), "refused a missing file: \(error)") }
        expect(file.canSave, "a missing file can't be made")
        try file.save(changed(0))
        expect(try file.load() == changed(0), "the new file didn't read back")
    }
}

extension RefusedFileChecks: CheckList {
    static var checks: [Check] {
        [
            ("damagedIsNeverWritten", { try RefusedFileChecks().damagedIsNeverWritten() }),
            ("backupsAreKeptToo", { try RefusedFileChecks().backupsAreKeptToo() }),
            ("newerIsRefusedByName", { try RefusedFileChecks().newerIsRefusedByName() }),
            ("readableStillSaves", { try RefusedFileChecks().readableStillSaves() }),
            ("missingIsMade", { try RefusedFileChecks().missingIsMade() }),
        ]
    }
}
