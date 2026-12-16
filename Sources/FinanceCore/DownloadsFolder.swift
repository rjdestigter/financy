import Foundation

// Bank files saved to the Downloads folder, imported on their own while `Settings.importFromDownloads` is on. Only
// the folder's top level is looked at, only a file that matches an account is imported, and the file itself is
// never moved, renamed or deleted: a matching file goes in as if it were dropped on the window, with the banner.

/// The folder watched, and the statement files at its top level.
public struct DownloadsFolder: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// The kinds of bank file looked at. Anything else, a download still in progress among them, is never read.
    public static let extensions: Set<String> = ["ofx", "qfx", "csv"]
    /// Bigger files are left alone unread: years of a bank's statements stay well under this.
    public static let largestFile = 10 * 1024 * 1024
    /// Names the test copy's folder: a test copy watches only this, never the real Downloads.
    public static let testVariable = "FINANCES_DOWNLOADS"

    /// The folder to watch: none while the setting is off. A test copy (`testCopy`) watches only the folder its
    /// environment names, and none without one; the app itself watches `downloads`.
    public static func watched(_ settings: Settings, testCopy: Bool, environment: [String: String], downloads: URL?) -> DownloadsFolder? {
        guard settings.importFromDownloads == true else { return nil }
        if testCopy {
            guard let path = environment[testVariable], !path.isEmpty else { return nil }
            return DownloadsFolder(url: URL(fileURLWithPath: path, isDirectory: true))
        }
        return downloads.map(DownloadsFolder.init(url:))
    }

    /// One file as it is now: a file saved again, or still being written, is seen as another.
    public struct Seen: Hashable, Sendable {
        public var url: URL
        public var modified: Date
        public var size: Int

        public init(url: URL, modified: Date, size: Int) { self.url = url; self.modified = modified; self.size = size }

        /// The file as it is now, in words that can be kept between launches.
        public var key: String { "\(url.path)|\(Int(modified.timeIntervalSince1970))|\(size)" }
    }

    /// The bank files at the top level, oldest first. Hidden files, folders and files too big to read are left out.
    /// Nil when the folder can't be read.
    public func files() -> [Seen]? {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let list = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants])
        else { return nil }
        return list.compactMap { u -> Seen? in
            guard DownloadsFolder.extensions.contains(u.pathExtension.lowercased()),
                  let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                  let size = v.fileSize, size <= DownloadsFolder.largestFile else { return nil }
            return Seen(url: u, modified: v.contentModificationDate ?? .distantPast, size: size)
        }
        .sorted { ($0.modified, $0.url.path) < ($1.modified, $1.url.path) }
    }
}

/// What the watch has seen from one look at the folder to the next. A file is ready once it has stayed as it is for
/// `settle` seconds, so one still being saved isn't read half-written, and it's taken once: it comes back only when
/// saved again. At most `perLook` files are taken at a time, so a full folder is read a few files a look. A file
/// whose import was undone (`undone`, by `Seen.key`) is never taken again as it is.
public struct DownloadsWatch: Sendable {
    /// How long a file must stay unchanged before it's read, however often the folder is looked at.
    public static let settle: TimeInterval = 4
    /// The most files read in one look; the rest wait for the next.
    public static let perLook = 3
    private var firstSeen: [DownloadsFolder.Seen: Date] = [:]
    private var taken: Set<DownloadsFolder.Seen> = []
    /// Files whose import was undone, kept between launches by the app. Files no longer in the folder as they were
    /// are dropped from it.
    public private(set) var undone: Set<String>

    public init(undone: Set<String> = []) { self.undone = undone }

    /// Files that matched but whose rows were all here already: copies of a statement, undone along with it.
    private var copies: Set<DownloadsFolder.Seen> = []

    /// Marks a file that matched an account but added nothing, its rows being here already.
    public mutating func alreadyHere(_ file: DownloadsFolder.Seen) { copies.insert(file) }

    /// Marks these files' import undone, with every copy of what's here, so none is taken again unless saved again.
    public mutating func undo(_ files: [DownloadsFolder.Seen]) { undone.formUnion((files + copies).map(\.key)) }

    /// The files of this look, at `now`, that are ready, and marks them taken.
    public mutating func ready(_ files: [DownloadsFolder.Seen], now: Date) -> [DownloadsFolder.Seen] {
        let here = Set(files)
        // Files gone from the folder, or saved again, are forgotten as they were.
        firstSeen = firstSeen.filter { here.contains($0.key) }
        taken.formIntersection(here)
        copies.formIntersection(here)
        undone.formIntersection(files.map(\.key))
        for f in files where firstSeen[f] == nil { firstSeen[f] = now }
        let out = files.filter { f in
            !taken.contains(f) && !undone.contains(f.key) && now.timeIntervalSince(firstSeen[f] ?? now) >= DownloadsWatch.settle
        }.prefix(DownloadsWatch.perLook)
        taken.formUnion(out)
        return Array(out)
    }
}

public extension AppData {
    /// The accounts a bank file's rows all go to, when every row goes to one that's here already: by the account
    /// number the file gives (an import key) or the layout an account keeps. Nil for any other file, which isn't read
    /// further, and for a file without an account of its own, which a drop on the window would place by guessing.
    func downloadMatch(_ text: String) -> Set<UUID>? {
        guard let read = try? BankFormats.read(text, accounts: accounts), !read.rows.isEmpty,
              read.format != BankFormats.accountColumnFormat || BankFormats.everyRowRead(CSV.parse(text)) else { return nil }
        let rows = read.rows
        let owners = Importer.owners(of: rows, among: accounts)
        var ids = Set<UUID>()
        for row in rows {
            guard row.accountID != nil || row.accountText != BankFormats.headerlessUnnamed,
                  let id = row.accountID ?? owners[row.accountText], account(id) != nil else { return nil }
            ids.insert(id)
        }
        return ids
    }

    /// Imports a bank file from the Downloads folder as a drop on the window would, when it matches (`downloadMatch`),
    /// and returns what it did. All or nothing: a file that doesn't match, would make or fill an account, asks a
    /// question, brings neither new rows nor a later balance, or reaches another account changes nothing and gives nil.
    mutating func importFromDownloads(_ text: String, fileName: String, today: Day) -> StatementImport? {
        guard let matched = downloadMatch(text) else { return nil }
        var copy = self
        guard let taken = try? copy.importStatement(text, fileName: fileName, today: today),
              taken.made.isEmpty, taken.outcome.unknownAccounts.isEmpty,
              taken.outcome.record.added > 0 || !taken.outcome.laterBalances.isEmpty,
              copy.accounts.map(\.id) == accounts.map(\.id),
              Set(taken.outcome.record.accountIDs ?? []).isSubset(of: matched) else { return nil }
        self = copy
        return taken
    }
}
