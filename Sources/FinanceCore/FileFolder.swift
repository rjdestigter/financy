import Foundation

// Keeping a household's data file in a folder the person picks, like Google Drive, so a phone can open the same file.
// Only the file and its backup go there; the documents, the Inbox and the assistant's socket stay in the profile's own
// folder on this Mac. Nothing is deleted: a move copies the file, reads the copy back, points the profile at it, and
// only then renames the file it came from, with a note beside it saying where the household's file is now.

/// Why a household's file wasn't moved. Nothing was changed.
public enum FileFolderRefusal: Error, Equatable, Sendable, LocalizedError {
    /// The folder already has a data file. It's never saved over: the person can open that one or pick another folder.
    case fileAlreadyThere(URL)
    /// Another profile keeps its file in that folder.
    case usedByAnother(name: String)
    /// The file is already kept there.
    case sameFolder
    /// The profile's own folder on this Mac: "Keep it on this Mac" is the way back there.
    case ownFolder
    case folderMissing(URL)
    case noFile(URL)
    /// The copy didn't read back the same as the file, so it was taken away again.
    case copyDidNotMatch(URL)
    case unreadable(DataFileRefusal)
    /// Already kept on this Mac.
    case alreadyOnMac
    /// The folder has a backup file but no data file: it isn't saved over, and this household's backup isn't parted
    /// from its file.
    case backupAlreadyThere(URL)
    /// The file's backup is there but couldn't be read: moving without it would part the household from it.
    case backupUnreadable(URL)
    /// The file was saved somewhere else (a phone, say) while it was being copied: the copies were taken away.
    case changedWhileMoving(URL)

    public var errorDescription: String? {
        switch self {
        case .fileAlreadyThere(let u): "There's already a Financy file in \(u.deletingLastPathComponent().path)."
        case .usedByAnother(let name): "“\(name)” already keeps its file in that folder. Pick another one."
        case .sameFolder: "This household's file is already kept in that folder."
        case .ownFolder: "That's where Financy keeps this household's file on this Mac. Use “Keep it on this Mac again”."
        case .folderMissing(let u): "Financy can't find the folder \(u.path)."
        case .noFile(let u): "There's no Financy file at \(u.path)."
        case .copyDidNotMatch(let u):
            "The copy in \(u.deletingLastPathComponent().path) didn't read back the same, so it was taken away and nothing moved."
        case .unreadable(let r): r.errorDescription
        case .alreadyOnMac: "This household's file is already kept on this Mac."
        case .backupAlreadyThere(let u):
            "There's already a \(u.lastPathComponent) in \(u.deletingLastPathComponent().path). Financy won't save over it: move it "
                + "away or pick another folder."
        case .backupUnreadable(let u): "Financy couldn't read \(u.path), so nothing moved."
        case .changedWhileMoving(let u):
            "\(u.lastPathComponent) was changed somewhere else while Financy was copying it, so nothing moved. Try again."
        }
    }
}

/// What a move did.
public struct FileMove: Equatable, Sendable {
    /// Where the household's file is now.
    public let file: URL
    /// The file it was read from before, renamed so nothing opens it by mistake. Nil when there was none.
    public let keptAs: URL?
    /// Said when the old file couldn't be renamed or its note written. The move itself is done.
    public let problem: String?
}

extension ProfileStore {
    /// What the file a move leaves behind is called (with " 2", " 3"… for a name that's taken).
    static let beforeMove = "before move"
    static let movedBack = "moved back to Mac"
    /// The note left beside it.
    public static let noteName = "Where your data went.txt"
    static let freeNameAttempts = 1000

    /// The folder picked for this profile's file; nil when it's kept on this Mac.
    public func chosenFolder(_ id: String) -> URL? {
        load().profiles.first { $0.id == id }?.fileFolder.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// The profile's data file, which refuses a picked folder that's gone rather than making it again.
    public func dataFile(_ id: String) -> DataFile { DataFile(url: dataURL(id), folderMustExist: chosenFolder(id) != nil) }

    /// Copies the profile's file (and its backup) into `folder`, reads the copy back, keeps the profile's file there
    /// from now on, and renames the file it came from. Refused, with nothing changed, when the folder has a data file.
    public func moveFile(_ id: String, to folder: URL, at date: Date = Date()) throws -> FileMove {
        try check(folder, for: id)
        let from = dataURL(id), to = folder.appendingPathComponent(ProfileStore.fileName)
        if FileManager.default.fileExists(atPath: to.path) { throw FileFolderRefusal.fileAlreadyThere(to) }
        let copied = try copyChecked(from, to: to)
        try point(id, at: folder, undoing: copied)
        return leave(from, for: to, name: ProfileStore.beforeMove, note: ProfileStore.movedNote(to: to, at: date))
    }

    /// Keeps the profile's file in `folder` from now on, using the data file already there; the one it used before is
    /// renamed, as after a move. Refused when that file can't be read or another profile keeps its file there.
    public func useFile(_ id: String, in folder: URL, at date: Date = Date()) throws -> FileMove {
        try check(folder, for: id)
        let from = dataURL(id), to = folder.appendingPathComponent(ProfileStore.fileName)
        guard let bytes = try? Data(contentsOf: to) else { throw FileFolderRefusal.noFile(to) }
        do { _ = try DataFile.decode(bytes) } catch { throw FileFolderRefusal.unreadable(error) }
        try point(id, at: folder, undoing: Copied(from: from, source: nil, made: []))
        return leave(from, for: to, name: ProfileStore.beforeMove, note: ProfileStore.movedNote(to: to, at: date))
    }

    /// Copies the profile's file back into its own folder on this Mac, reads it back, keeps it there from now on, and
    /// renames the file in the picked folder so a phone doesn't go on changing a file this Mac no longer reads.
    public func moveBack(_ id: String, at date: Date = Date()) throws -> FileMove {
        guard let folder = chosenFolder(id) else { throw FileFolderRefusal.alreadyOnMac }
        guard FileManager.default.isFolder(folder) else { throw FileFolderRefusal.folderMissing(folder) }
        let from = dataURL(id), to = localDataURL(id)
        if FileManager.default.fileExists(atPath: to.path) { throw FileFolderRefusal.fileAlreadyThere(to) }
        let copied = try copyChecked(from, to: to)
        try point(id, at: nil, undoing: copied)
        return leave(from, for: to, name: ProfileStore.movedBack, note: ProfileStore.movedBackNote(to: to, at: date))
    }

    /// The files earlier moves left in the profile's own folder on this Mac, newest first.
    public func copiesLeftOnMac(_ id: String) -> [URL] {
        let fm = FileManager.default
        let stem = URL(fileURLWithPath: ProfileStore.fileName).deletingPathExtension().lastPathComponent + " (" + ProfileStore.beforeMove
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let all = (try? fm.contentsOfDirectory(at: folder(id), includingPropertiesForKeys: keys)) ?? []
        func modified(_ u: URL) -> Date { (try? u.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast }
        return all.filter { $0.lastPathComponent.hasPrefix(stem) && $0.pathExtension == "json" }.sorted { modified($0) > modified($1) }
    }

    /// For a picked folder that's gone: keeps the profile's file on this Mac again, starting from `copy`, one of
    /// `copiesLeftOnMac`. The copy itself is left as it is.
    public func useCopyLeftOnMac(_ id: String, copy: URL) throws -> FileMove {
        let to = localDataURL(id)
        if FileManager.default.fileExists(atPath: to.path) { throw FileFolderRefusal.fileAlreadyThere(to) }
        try point(id, at: nil, undoing: try copyChecked(copy, to: to, withBackup: false))
        return FileMove(file: to, keptAs: nil, problem: nil)
    }

    // MARK: Steps

    /// Refuses a folder that isn't there, is where the file already is, is the profile's own, or another profile's.
    func check(_ folder: URL, for id: String) throws {
        let fm = FileManager.default
        guard fm.isFolder(folder) else { throw FileFolderRefusal.folderMissing(folder) }
        let here = ProfileStore.key(folder)
        if here == ProfileStore.key(dataURL(id).deletingLastPathComponent()) { throw FileFolderRefusal.sameFolder }
        if here == ProfileStore.key(self.folder(id)) { throw FileFolderRefusal.ownFolder }
        for p in load().profiles where p.id != id {
            let theirs = [dataURL(p.id).deletingLastPathComponent(), self.folder(p.id)].map(ProfileStore.key)
            // Inside another removable profile's own folder too: deleting that profile would take this file with it.
            let inside = !p.isDefault && here.hasPrefix(ProfileStore.key(self.folder(p.id)) + "/")
            if theirs.contains(here) || inside { throw FileFolderRefusal.usedByAnother(name: p.name) }
        }
    }

    static func key(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    /// What a copy made, to check its source again before the move counts and to take away only those files if not.
    struct Copied {
        let from: URL
        /// The source's bytes as copied; nil when nothing was copied.
        let source: Data?
        let made: [URL]

        func takeAway() { for u in made { try? FileManager.default.removeItem(at: u) } }
    }

    /// Copies `from` to `to` (a new file, never over one) and its backup beside it, and reads both back: when either
    /// doesn't match, or a backup file is there already, the copies made are taken away again and it throws.
    func copyChecked(_ from: URL, to: URL, withBackup: Bool = true) throws -> Copied {
        let fm = FileManager.default
        guard let bytes = try? Data(contentsOf: from) else { throw FileFolderRefusal.noFile(from) }
        do { _ = try DataFile.decode(bytes) } catch { throw FileFolderRefusal.unreadable(error) }
        let backupTo = DataFile(url: to).backupURL
        if withBackup, fm.fileExists(atPath: backupTo.path) { throw FileFolderRefusal.backupAlreadyThere(backupTo) }
        let backup = DataFile(url: from).backupURL
        let saved: Data? = withBackup && fm.fileExists(atPath: backup.path) ? try? Data(contentsOf: backup) : nil
        if withBackup, fm.fileExists(atPath: backup.path), saved == nil { throw FileFolderRefusal.backupUnreadable(backup) }
        try ProfileStore.make(to, bytes)
        guard let saved else { return Copied(from: from, source: bytes, made: [to]) }
        do { try ProfileStore.make(backupTo, saved) } catch {
            try? fm.removeItem(at: to)
            throw error
        }
        return Copied(from: from, source: bytes, made: [to, backupTo])
    }

    /// Makes `url` from `bytes` where there's no file, and reads it back; one that doesn't match is taken away again.
    static func make(_ url: URL, _ bytes: Data) throws {
        guard try DataFile(url: url).makeFile(bytes) else { throw FileFolderRefusal.fileAlreadyThere(url) }
        guard (try? Data(contentsOf: url)) == bytes else {
            try? FileManager.default.removeItem(at: url)
            throw FileFolderRefusal.copyDidNotMatch(url)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Saves the profile's folder (nil: its own on this Mac), once the file copied is still as it was when copied. If
    /// it isn't, or the save fails, the files the copy made are taken away.
    func point(_ id: String, at folder: URL?, undoing copied: Copied) throws {
        if let source = copied.source, (try? Data(contentsOf: copied.from)) != source {
            copied.takeAway()
            throw FileFolderRefusal.changedWhileMoving(copied.from)
        }
        var list = load()
        guard let i = list.profiles.firstIndex(where: { $0.id == id }) else {
            copied.takeAway()
            throw FileFolderRefusal.noFile(localDataURL(id))
        }
        list.profiles[i].fileFolder = folder?.standardizedFileURL.path
        do { try save(list) } catch {
            copied.takeAway()
            throw error
        }
    }

    /// Renames the file a move came from, and its backup, so nothing opens it as the household's file, and writes
    /// `note` beside it. Done after the move, so a problem here is only said.
    func leave(_ from: URL, for file: URL, name: String, note: String) -> FileMove {
        let fm = FileManager.default
        let dir = from.deletingLastPathComponent()
        guard fm.fileExists(atPath: from.path) else { return FileMove(file: file, keptAs: nil, problem: nil) }
        var problem: String?
        var keptAs: URL?
        do {
            let renamed = try ProfileStore.rename(from, to: name)
            keptAs = renamed
            let backup = DataFile(url: from).backupURL
            if fm.fileExists(atPath: backup.path) { _ = try ProfileStore.rename(backup, to: name) }
            try Data((note + "\n\nThe copy from just before is kept here as “\(renamed.lastPathComponent)”. Financy doesn't open "
                      + "it or change it.\n").utf8).write(to: dir.appendingPathComponent(ProfileStore.noteName), options: .atomic)
        } catch {
            problem = "Financy couldn't rename the old file in \(dir.path): \(error.localizedDescription)"
        }
        return FileMove(file: file, keptAs: keptAs, problem: problem)
    }

    /// Moves `url` to "<name> (<reason>).json", numbered when that's taken; never over another file.
    static func rename(_ url: URL, to reason: String) throws -> URL {
        let fm = FileManager.default
        let stem = url.deletingPathExtension().lastPathComponent
        for n in 1...freeNameAttempts {
            let next = url.deletingLastPathComponent().appendingPathComponent("\(stem) (\(reason)\(n > 1 ? " \(n)" : "")).json")
            if fm.fileExists(atPath: next.path) { continue }
            do { try fm.moveItem(at: url, to: next); return next } catch {
                if fm.fileExists(atPath: next.path) { continue }
                throw error
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    static func movedNote(to file: URL, at date: Date) -> String {
        "Financy keeps this household's file in another folder since \(longDate(date)):\n\(file.path)"
    }

    static func movedBackNote(to file: URL, at date: Date) -> String {
        "Financy keeps this household's file on the Mac again since \(longDate(date)):\n\(file.path)\n\n"
            + "A phone that opened the file here needs to be given the file again."
    }

    static func longDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .long
        f.timeStyle = .short
        return f.string(from: date)
    }
}

extension FileManager {
    func isFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }
}
