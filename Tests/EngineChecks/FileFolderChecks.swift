import Foundation
import FinanceCore

/// A household's file kept in a folder the person picks: moved there and back without losing anything, never saved
/// over a file that's there, and a folder that's gone said, not made again.
struct FileFolderChecks {
    let fm = FileManager.default
    let when = Date(timeIntervalSince1970: 1_797_000_000)

    func temp(_ name: String) -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("finances-folder-\(name)-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// A profile store with your own profile's file saved twice, so it has a backup.
    func household() -> (ProfileStore, Data, Data) {
        let store = ProfileStore(root: temp("root"))
        let file = DataFile(url: store.dataURL(Profile.defaultID))
        var data = Seed.blank(today: Day(2026, 12, 5))
        try! file.save(data)
        let first = try! Data(contentsOf: file.url)
        data.accounts[0].balance = 123_45
        try! file.save(data)
        return (store, try! Data(contentsOf: file.url), first)
    }

    func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }

    func refusal(_ run: () throws -> Any) -> FileFolderRefusal? {
        do { _ = try run(); return nil } catch { return error as? FileFolderRefusal }
    }

    /// Moved to a folder: the same bytes there with its backup, the profile points at it (also when read afresh, as
    /// after a quit), and the file on the Mac is renamed with a note. Moved back: the same again the other way.
    func moveAndBack() {
        let (store, saved, backup) = household()
        let id = Profile.defaultID, local = store.localDataURL(id)
        let drive = temp("drive")
        let moved = try! store.moveFile(id, to: drive, at: when)
        let there = drive.appendingPathComponent("finances.json")
        expect(moved.file == there && bytes(there) == saved && moved.problem == nil, "\(moved)")
        expect(bytes(drive.appendingPathComponent("finances.backup.json")) == backup, "backup copied")
        expect(ProfileStore(root: store.root).dataURL(id).standardizedFileURL == there.standardizedFileURL, "reopened")
        expect(!fm.fileExists(atPath: local.path) && moved.keptAs?.lastPathComponent == "finances (before move).json")
        expect(bytes(store.folder(id).appendingPathComponent("finances (before move).json")) == saved)
        expect(bytes(store.folder(id).appendingPathComponent("finances.backup (before move).json")) == backup)
        let note = String(decoding: bytes(store.folder(id).appendingPathComponent(ProfileStore.noteName)) ?? Data(), as: UTF8.self)
        expect(note.contains(there.path), note)
        // Opened from there, it saves there; nothing new appears on the Mac.
        let file = ProfileStore(root: store.root).dataFile(id)
        var data = try! file.load()
        data.accounts[0].balance = 200_00
        try! file.save(data)
        expect(!fm.fileExists(atPath: local.path) && (try? DataFile(url: there).load())?.accounts[0].balance == 200_00)
        let changed = bytes(there)!

        let back = try! store.moveBack(id, at: when)
        expect(back.file == local && bytes(local) == changed && store.chosenFolder(id) == nil, "\(back)")
        expect(store.dataURL(id) == local && !fm.fileExists(atPath: there.path), "the phone's copy is renamed")
        expect(bytes(drive.appendingPathComponent("finances (moved back to Mac).json")) == changed)
        expect(fm.fileExists(atPath: drive.appendingPathComponent(ProfileStore.noteName).path))
        // And there again: the earlier copy left on the Mac is kept, the new one numbered.
        let again = try! store.moveFile(id, to: drive, at: when)
        expect(again.keptAs?.lastPathComponent == "finances (before move 2).json" && bytes(there) == changed, "\(again)")
        expect(store.copiesLeftOnMac(id).count == 2)
        for u in [store.root, drive] { try? fm.removeItem(at: u) }
    }

    /// A folder with a data file in it: the move is refused and both files stay as they were. Opening that file
    /// instead keeps the Mac's as a renamed copy; one that can't be read, or is from a newer Financy, isn't opened.
    func fileAlreadyThere() {
        let (store, saved, _) = household()
        let id = Profile.defaultID, local = store.localDataURL(id)
        let drive = temp("drive")
        let there = drive.appendingPathComponent("finances.json")
        let theirs = try! DataFile.encode(Demo.make(today: Day(2026, 12, 5)))
        try! theirs.write(to: there)
        expect(refusal { try store.moveFile(id, to: drive) } == .fileAlreadyThere(there))
        expect(bytes(there) == theirs && bytes(local) == saved && store.chosenFolder(id) == nil, "nothing changed")

        // Only a backup there: refused too, so this household's backup isn't parted from its file; nothing is left behind.
        let lone = temp("lone")
        let loneBackup = lone.appendingPathComponent("finances.backup.json")
        try! theirs.write(to: loneBackup)
        expect(refusal { try store.moveFile(id, to: lone) } == .backupAlreadyThere(loneBackup))
        expect(bytes(loneBackup) == theirs && !fm.fileExists(atPath: lone.appendingPathComponent("finances.json").path))
        expect(bytes(local) == saved && store.chosenFolder(id) == nil, "nothing changed")
        try? fm.removeItem(at: lone)
        // A backup that can't be read: refused before anything is made, so the household keeps it beside its file.
        let backup = store.folder(id).appendingPathComponent("finances.backup.json")
        try! fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: backup.path)
        // Run as root (Linux CI) the file still reads, and there's nothing to check.
        if bytes(backup) == nil {
            let empty = temp("empty")
            expect(refusal { try store.moveFile(id, to: empty) } == .backupUnreadable(backup))
            expect((try? fm.contentsOfDirectory(atPath: empty.path))?.isEmpty == true && store.chosenFolder(id) == nil)
            try? fm.removeItem(at: empty)
        }
        try! fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)

        let elsewhere = temp("broken")
        try! Data("{ not a data file".utf8).write(to: elsewhere.appendingPathComponent("finances.json"))
        if case .unreadable = refusal({ try store.useFile(id, in: elsewhere) }) {} else { expect(false, "an unreadable file opened") }
        let newer = temp("newer")
        try! Data(#"{"version": 999}"#.utf8).write(to: newer.appendingPathComponent("finances.json"))
        expect(refusal { try store.useFile(id, in: newer) } == .unreadable(.newer(version: 999)))
        expect(bytes(local) == saved && store.chosenFolder(id) == nil, "nothing changed")

        let used = try! store.useFile(id, in: drive, at: when)
        expect(used.file == there && bytes(there) == theirs && store.dataURL(id).standardizedFileURL == there.standardizedFileURL)
        expect(!fm.fileExists(atPath: local.path) && used.keptAs.flatMap(bytes) == saved, "\(used)")
        for u in [store.root, drive, elsewhere, newer] { try? fm.removeItem(at: u) }
    }

    /// The folder where the file already is, the profile's own, another profile's, or one that isn't there: refused.
    func refusedFolders() {
        let (store, _, _) = household()
        let id = Profile.defaultID
        let other = try! store.create(name: "Other", data: Seed.blank(today: Day(2026, 12, 5)))
        let shared = temp("shared")
        _ = try! store.moveFile(other.id, to: shared)
        expect(refusal { try store.moveFile(id, to: shared) } == .usedByAnother(name: "Other"))
        expect(refusal { try store.moveFile(id, to: store.folder(other.id)) } == .usedByAnother(name: "Other"))
        let inside = store.folder(other.id).appendingPathComponent("Sync", isDirectory: true)
        try! fm.createDirectory(at: inside, withIntermediateDirectories: true)
        expect(refusal { try store.moveFile(id, to: inside) } == .usedByAnother(name: "Other"), "inside another profile's folder")
        expect(refusal { try store.moveFile(id, to: store.folder(id)) } == .sameFolder)
        expect(refusal { try store.moveBack(id) } == .alreadyOnMac)
        let gone = store.root.appendingPathComponent("not-there", isDirectory: true)
        expect(refusal { try store.moveFile(id, to: gone) } == .folderMissing(gone) && !fm.fileExists(atPath: gone.path))
        let drive = temp("drive")
        _ = try! store.moveFile(id, to: drive)
        expect(refusal { try store.moveFile(id, to: drive) } == .sameFolder)
        expect(refusal { try store.moveFile(id, to: store.folder(id)) } == .ownFolder)
        for u in [store.root, shared, drive] { try? fm.removeItem(at: u) }
    }

    /// A picked folder that's gone at launch (renamed, or Drive not running): reading says so by name, saving is
    /// refused, and neither the folder nor a file is made in its place. The copy left on the Mac can be taken up again.
    func missingFolderAtLaunch() {
        let (store, saved, _) = household()
        let id = Profile.defaultID
        let drive = temp("drive")
        _ = try! store.moveFile(id, to: drive)
        let offline = drive.deletingLastPathComponent().appendingPathComponent(drive.lastPathComponent + "-offline")
        try! fm.moveItem(at: drive, to: offline)
        let file = ProfileStore(root: store.root).dataFile(id)
        do { _ = try file.load(); expect(false, "read a file that isn't there") } catch {
            expect(error as? DataFileRefusal == .folderMissing(folder: drive.path), "\(error)")
        }
        expect((try? file.save(Seed.blank(today: Day(2026, 12, 5)))) == nil, "saved")
        let fresh = DataFile(url: drive.appendingPathComponent("finances.json"), folderMustExist: true)
        expect((try? fresh.save(Seed.blank(today: Day(2026, 12, 5)))) == nil, "saved by a new DataFile")
        expect(!fm.fileExists(atPath: drive.path) && !fm.fileExists(atPath: store.localDataURL(id).path), "nothing made")
        expect(refusal { try store.moveBack(id) } == .folderMissing(drive))

        let copies = store.copiesLeftOnMac(id)
        expect(copies.map(\.lastPathComponent) == ["finances (before move).json"], "\(copies)")
        let used = try! store.useCopyLeftOnMac(id, copy: copies[0])
        expect(used.file == store.localDataURL(id) && bytes(used.file) == saved && store.chosenFolder(id) == nil)
        expect(bytes(copies[0]) == saved, "the copy is left as it is")
        for u in [store.root, offline] { try? fm.removeItem(at: u) }
    }
}

extension FileFolderChecks: CheckList {
    static var checks: [Check] {
        [
            ("moveAndBack", { FileFolderChecks().moveAndBack() }),
            ("fileAlreadyThere", { FileFolderChecks().fileAlreadyThere() }),
            ("refusedFolders", { FileFolderChecks().refusedFolders() }),
            ("missingFolderAtLaunch", { FileFolderChecks().missingFolderAtLaunch() }),
        ]
    }
}
