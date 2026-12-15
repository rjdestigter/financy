import Foundation

/// Everything the app knows, saved as one JSON file.
public struct AppData: Codable, Equatable, Sendable {
    /// 2: categories form a tree (`parentID`) instead of a group name.
    /// 3: Mortgage has Interest, Principal and Property tax inside it, and payments are split into them.
    /// 4: a bill whose amount varies says so (`RecurringRule.amountVaries`) instead of being an estimate.
    /// 5: a schedule can repeat every few months (`Recurrence.everyMonths`): quarterly, twice a year.
    public static let currentVersion = 5
    public var version: Int
    public var accounts: [Account]
    public var transactions: [Transaction]
    public var categories: [Category]
    public var rules: [RecurringRule]
    public var payeeRules: [PayeeRule]
    public var mortgage: MortgageConfig?
    public var settings: Settings
    public var imports: [ImportRecord]
    /// Things you buy, for per-item spending and prices.
    public var items: [CatalogItem]? = nil
    /// Receipts read from files: matched to a transaction, or waiting for the statement.
    public var receipts: [StoredReceipt]? = nil
    /// Your job's pay statements and what the pay calculator needs.
    public var payroll: PayrollProfile? = nil
    /// Jobs besides the main one: each with its own deposit item, pay, raises and statements. The main one holds the
    /// year-end figures (other income, RRSP outside payroll, RRSP room).
    public var otherJobs: [PayrollProfile]? = nil
    /// Wealthsimple sync: its accounts as last seen, and what they add to the tax estimate.
    public var wealthsimple: WealthsimpleLink? = nil
    /// Your retirement plan: when you'd stop, CPP and OAS, pensions and the income you'd like.
    public var retirement: RetirementPlan? = nil
    /// Overspending you covered and months you closed on the Budget screen.
    public var budgetBook: BudgetBook? = nil
    /// The last day the app looked for payments to record by itself (`Manual.recordDue`). Nil until an item is set to.
    public var autoRecordedThrough: Day? = nil
    /// What assistants looked at and changed, oldest first (`AssistantActivity`). Nil when there's none, so a file no
    /// assistant has used stays as it was; an older Financy reads the file without it.
    public var assistantActivity: [AssistantActivity]? = nil

    public init(accounts: [Account] = [], transactions: [Transaction] = [], categories: [Category] = [],
                rules: [RecurringRule] = [], payeeRules: [PayeeRule] = [], mortgage: MortgageConfig? = nil,
                settings: Settings = Settings(), imports: [ImportRecord] = []) {
        version = AppData.currentVersion
        self.accounts = accounts; self.transactions = transactions; self.categories = categories
        self.rules = rules; self.payeeRules = payeeRules; self.mortgage = mortgage
        self.settings = settings; self.imports = imports
    }

    public func account(_ id: UUID?) -> Account? { id.flatMap { i in accounts.first { $0.id == i } } }
    public func category(_ id: UUID?) -> Category? { id.flatMap { i in categories.first { $0.id == i } } }
    public func categoryID(named name: String) -> UUID? { categories.first { $0.name == name }?.id }
    /// The category the app files a kind of item under, falling back to its usual name.
    public func categoryID(role: CategoryRole) -> UUID? {
        categories.first { $0.role == role }?.id
            ?? (role.matchesByName ? categories.first { $0.role == nil && $0.name == role.defaultName }?.id : nil)
    }
    public func rule(_ id: UUID?) -> RecurringRule? { id.flatMap { i in rules.first { $0.id == i } } }
}

public struct ImportRecord: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var fileName: String
    public var accountNames: [String]
    public var added: Int
    public var duplicates: Int
    public var matched: Int
    public var needsReview: Int
    public var firstDay: Day?
    public var lastDay: Day?
    public var problem: String?
    /// Entries you typed in that this file's rows replaced.
    public var replacedManual: Int?
    /// Waiting receipts this file's transactions matched.
    public var receiptsMatched: Int? = nil
    /// The accounts the file touched, so a renamed account keeps its history; nil in imports saved before it was kept.
    public var accountIDs: [UUID]? = nil

    /// Whether this import touched `account`: by id when it was recorded, otherwise by the name it had then.
    public func covers(_ account: Account) -> Bool {
        accountIDs.map { $0.contains(account.id) } ?? accountNames.contains(account.name)
    }

    public init(id: UUID = UUID(), date: Date = Date(), fileName: String, accountNames: [String] = [], added: Int = 0,
                duplicates: Int = 0, matched: Int = 0, needsReview: Int = 0, firstDay: Day? = nil, lastDay: Day? = nil,
                problem: String? = nil) {
        self.id = id; self.date = date; self.fileName = fileName; self.accountNames = accountNames; self.added = added
        self.duplicates = duplicates; self.matched = matched; self.needsReview = needsReview
        self.firstDay = firstDay; self.lastDay = lastDay; self.problem = problem
    }
}

/// Reads and writes the data file in Application Support, keeping the previous copy as a backup.
///
/// A file this run of the app couldn't read, or that a newer Financy wrote, is never saved over: `load` throws a
/// `DataFileRefusal` for it, and from then on `save` to that file throws `.notSaved` and leaves the file and its backup
/// as they are, until the app is opened again (`RefusedFiles`). A file that isn't there isn't refused.
///
/// A file changed somewhere else since this `DataFile` read or wrote it is never saved over either: `save` keeps what
/// it was given in a new copy beside it and throws `ChangedElsewhere`, for the caller to open the file again.
public struct DataFile: Sendable {
    public let url: URL
    /// Shared by copies of this value, so the app's saves, made from copies, all know what was last read or written.
    let seen = LastSeen()
    /// For a file in a folder the person picked: a missing folder is refused, never made, so a synced folder that's
    /// offline doesn't get a new, empty file in its place.
    public let folderMustExist: Bool

    public init(url: URL? = nil, folderMustExist: Bool = false) {
        self.folderMustExist = folderMustExist
        if let url { self.url = url; return }
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Finances", isDirectory: true)
        self.url = dir.appendingPathComponent("finances.json")
    }

    public var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    /// The file's data, or a `DataFileRefusal` saying why it wasn't read. A refused file isn't saved over afterwards.
    public func load() throws -> AppData {
        do { return try read() } catch let refusal as DataFileRefusal {
            // Its backup too: it may be all that's left of the file before it was damaged.
            RefusedFiles.shared.refuse(url)
            RefusedFiles.shared.refuse(backupURL)
            throw refusal
        }
    }

    private func read() throws -> AppData {
        try checkFolder()
        let raw: Data
        do { raw = try Data(contentsOf: url) } catch {
            // Nothing there, nothing to keep: the app makes the file.
            guard exists else { seen.set(.absent); throw error }
            throw DataFileRefusal.unreadable(detail: error.localizedDescription)
        }
        seen.set(.bytes(raw))
        return try DataFile.decode(raw)
    }

    /// A data file's bytes read the way the app reads its file, wherever they came from: a `DataFileRefusal` for a
    /// file a newer Financy wrote or one that can't be read.
    public static func decode(_ raw: Data) throws(DataFileRefusal) -> AppData {
        // A newer Financy's file is refused by name, before any of it is read: read in part, it would be saved without
        // the rest.
        if let v = try? JSONDecoder().decode(FileVersion.self, from: raw).version, v > AppData.currentVersion {
            throw DataFileRefusal.newer(version: v)
        }
        do { return try JSONDecoder.dataFile().decode(AppData.self, from: raw) } catch {
            throw DataFileRefusal.unreadable(detail: error.localizedDescription)
        }
    }

    /// The bytes `save` writes for this data.
    public static func encode(_ data: AppData) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(data)
    }

    private struct FileVersion: Decodable { var version: Int }

    /// Throws `.folderMissing` when the file's folder must be there and isn't.
    func checkFolder() throws(DataFileRefusal) {
        let folder = url.deletingLastPathComponent()
        guard folderMustExist, !FileManager.default.isFolder(folder) else { return }
        throw DataFileRefusal.folderMissing(folder: folder.path)
    }

    /// Where `save` keeps the copy before each save.
    public var backupURL: URL { url.deletingPathExtension().appendingPathExtension("backup.json") }

    /// False when this run of the app couldn't read the file, or the file its backup goes to: `save` refuses it, as
    /// saving replaces both.
    public var canSave: Bool { !RefusedFiles.shared.isRefused(url) && !RefusedFiles.shared.isRefused(backupURL) }

    /// True when the file is there and isn't what this `DataFile` last read or wrote: someone else saved it since.
    /// False when it knows nothing of the file yet, or the file isn't there.
    public var changedElsewhere: Bool { (try? currentBytes()).map { changed(to: $0) } ?? false }

    /// Whether `now`, the file's bytes, aren't what this `DataFile` last read or wrote. Nil is no file: not a change.
    func changed(to now: Data?) -> Bool {
        guard let now else { return false }
        switch seen.current {
        case .unknown: return false
        case .absent: return true
        case .bytes(let last): return now != last
        }
    }

    /// Saves `data` over the file, keeping the copy before as the backup unless `keepBackup` (a save that changes only
    /// the assistant history, so the backup stays the version before the last real change). Throws `ChangedElsewhere`,
    /// with the file and its backup left as they are, when the file was changed somewhere else since it was last read or written.
    public func save(_ data: AppData, at date: Date = Date(), keepBackup: Bool = false) throws {
        guard canSave else { throw DataFileRefusal.notSaved }
        let fm = FileManager.default
        try checkFolder()
        if !folderMustExist {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
        }
        let bytes = try DataFile.encode(data)
        // One read decides it: a file that can't be read now isn't saved over, nor is its backup replaced.
        let now = try currentBytes()
        if changed(to: now) { throw ChangedElsewhere(copy: try keepCopy(bytes, at: date)) }
        if now != nil {
            if !keepBackup {
                let backup = backupURL
                try? fm.removeItem(at: backup)
                try? fm.copyItem(at: url, to: backup)
            }
            try bytes.write(to: url, options: [.atomic])
        } else if try !makeFile(bytes) {
            // Made somewhere else between the look and the write.
            throw ChangedElsewhere(copy: try keepCopy(bytes, at: date))
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        seen.set(.bytes(bytes))
    }
}

extension CodingUserInfoKey {
    /// Set on the data file's decoder: a date that doesn't exist reads as it always has (see `Day(from:)`).
    static let rollingDays = CodingUserInfoKey(rawValue: "rollingDays")!
}

extension JSONDecoder {
    /// The decoder for the data file and its copies: dates edited by hand that don't exist still read, so the file opens.
    public static func dataFile() -> JSONDecoder {
        let d = JSONDecoder()
        d.userInfo[.rollingDays] = true
        return d
    }
}
