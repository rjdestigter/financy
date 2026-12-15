import Foundation

/// Why the app didn't read its data file, or didn't save to it.
public enum DataFileRefusal: Error, Equatable, Sendable, LocalizedError {
    /// The file couldn't be read: damaged, edited by hand, or not a Financy data file.
    case unreadable(detail: String)
    /// A newer Financy saved it, in a version this one doesn't know.
    case newer(version: Int)
    /// A save to a file the app couldn't read when it opened it. Nothing was written.
    case notSaved
    /// The folder picked for the file isn't there: moved, renamed, or the app that syncs it isn't running. Nothing is
    /// made in its place.
    case folderMissing(folder: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let detail):
            "Financy couldn't read this data file. It may be damaged, or edited by hand. (\(detail))"
        case .newer(let v):
            "This data file was made by a newer Financy (file version \(v); this one reads up to \(AppData.currentVersion)). Update the app to open it."
        case .notSaved:
            "Not saved: Financy couldn't read this data file when it opened it, so it doesn't change the file or its backup."
        case .folderMissing(let folder):
            "Financy can't find the folder this household's file is kept in: \(folder). It may have been moved or "
                + "renamed, or the app that syncs it, like Google Drive, isn't running."
        }
    }
}

/// The data files this run of the app couldn't read. `DataFile` saves to none of them, by whichever way the save
/// comes (the app's own changes, the Inbox, an assistant, the Wealthsimple sync, Undo, a profile switch, a copy
/// saved over the file), so neither the file nor its backup is replaced. Kept in memory only: opening the app again
/// reads the file afresh.
final class RefusedFiles: @unchecked Sendable {
    static let shared = RefusedFiles()
    private let lock = NSLock()
    private var paths: Set<String> = []

    private func key(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    func refuse(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        paths.insert(key(url))
    }

    func isRefused(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return paths.contains(key(url))
    }
}
