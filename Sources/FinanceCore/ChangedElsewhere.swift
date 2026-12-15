import Foundation

/// A save that didn't go to the data file, because the file was changed somewhere else since this app read or wrote
/// it. What was to be saved is in `copy`, a new file beside it; the caller opens the file again to show those changes.
public struct ChangedElsewhere: Error, Equatable, Sendable, LocalizedError {
    public let copy: URL

    public init(copy: URL) { self.copy = copy }

    public var errorDescription: String? {
        "This file was changed somewhere else, so Financy didn't save over it. What you just did is kept in a copy: "
            + "\(copy.lastPathComponent)."
    }

    /// What the app says once it has `opened` those changes, or tried to. A transaction sheet open then was closed
    /// unsaved: it was started on the older data, and saved now it could go over what was changed elsewhere.
    public func notice(opened: Bool = true, closedTransaction: Bool) -> String {
        (opened ? "This file was changed somewhere else, so Financy opened those changes. What you just did here is kept in a "
            + "copy in the same folder: \(copy.lastPathComponent)." : errorDescription ?? "")
            + (closedTransaction ? " The transaction you had open was closed without saving what you typed in it, and that "
                + "isn't in the copy either. Please look it over and make that change again if it's still needed." : "")
    }
}

/// What a `DataFile` last read or wrote, to tell whether the file was changed somewhere else since. Shared by the
/// copies of one `DataFile`; another `DataFile` for the same file starts knowing nothing, and saves as before.
final class LastSeen: @unchecked Sendable {
    enum State: Equatable {
        /// Never read or written by this `DataFile`.
        case unknown
        /// Read when there was no file.
        case absent
        /// The file's bytes. Kept whole rather than hashed: exact, and a data file is a few MB at most.
        case bytes(Data)
    }

    private let lock = NSLock()
    private var state = State.unknown

    var current: State {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    func set(_ new: State) {
        lock.lock(); defer { lock.unlock() }
        state = new
    }
}

extension DataFile {
    /// How many names `keepCopy` tries before giving up: far more than copies made in one minute.
    static let copyNameAttempts = 1000

    /// The name of the copy kept at `date` when the file was changed somewhere else; `attempt` above 1 numbers it, for
    /// a name that's taken. Local time, without characters a shared folder refuses.
    public func copyURL(at date: Date, attempt: Int = 1, calendar: Calendar = .current) -> URL {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let when = String(format: "%04d-%02d-%02d %02d.%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
        let number = attempt > 1 ? " \(attempt)" : ""
        let base = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent().appendingPathComponent("\(base) (copy \(when))\(number).json")
    }

    /// Writes `bytes` to a new file beside the data file, never over a file that's there. Returns where.
    func keepCopy(_ bytes: Data, at date: Date) throws -> URL {
        let fm = FileManager.default
        for attempt in 1...DataFile.copyNameAttempts {
            let copy = copyURL(at: date, attempt: attempt)
            if fm.fileExists(atPath: copy.path) { continue }
            do { try bytes.write(to: copy, options: [.withoutOverwriting]) } catch {
                // Made by someone else since the look: try the next name.
                if fm.fileExists(atPath: copy.path) { continue }
                throw error
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
            return copy
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// Makes the file from `bytes`, whole or not at all, and only where there's none: false when one appeared first.
    func makeFile(_ bytes: Data) throws -> Bool {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let temp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).saving")
        try bytes.write(to: temp, options: [.atomic])
        defer { try? fm.removeItem(at: temp) }
        do { try fm.moveItem(at: temp, to: url) } catch {
            if fm.fileExists(atPath: url.path) { return false }
            throw error
        }
        return true
    }

    /// The file's bytes now, or nil when it isn't there.
    func currentBytes() throws -> Data? {
        guard exists else { return nil }
        return try Data(contentsOf: url)
    }
}
