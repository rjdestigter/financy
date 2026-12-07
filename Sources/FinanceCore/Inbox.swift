import Foundation

// The inbox: a folder next to the data file (Inbox) that the app imports from while it's open. Connectors from
// before the app answered Claude directly put receipts and bills there, and Claude can keep running one of those
// until it's restarted, so the app still reads it. Anything else dropped there (a statement, a receipt or bill
// file) is imported the same way. Each file is moved to Inbox/Done or Inbox/Failed with a note of what happened
// beside it (`name.txt`).

public struct Inbox: Sendable {
    public let url: URL
    public var done: URL { url.appendingPathComponent("Done", isDirectory: true) }
    public var failed: URL { url.appendingPathComponent("Failed", isDirectory: true) }

    public init(dataFile: URL) {
        url = dataFile.deletingLastPathComponent().appendingPathComponent("Inbox", isDirectory: true)
    }

    public static let extensions: Set<String> = ["json", "csv"]

    /// Files waiting to be imported, oldest first. Hidden files (one still being written) are skipped.
    public func pending() -> [URL] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey]
        let list = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return list.filter { u in
            (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && Inbox.extensions.contains(u.pathExtension.lowercased())
        }
        .sorted { modified($0) < modified($1) }
    }

    func modified(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }

    /// Moves an imported file out of the inbox, with a note of what happened beside it. False if it couldn't be
    /// moved (it's left where it is).
    @discardableResult
    public func finish(_ file: URL, ok: Bool, note: String) -> Bool {
        let fm = FileManager.default
        let dir = ok ? done : failed
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var target = dir.appendingPathComponent(file.lastPathComponent)
        if fm.fileExists(atPath: target.path) {
            let stamp = Int(Date().timeIntervalSince1970)
            target = dir.appendingPathComponent("\(file.deletingPathExtension().lastPathComponent)-\(stamp).\(file.pathExtension)")
        }
        guard (try? fm.moveItem(at: file, to: target)) != nil else { return false }
        try? Data(note.utf8).write(to: target.appendingPathExtension("txt"))
        return true
    }
}
