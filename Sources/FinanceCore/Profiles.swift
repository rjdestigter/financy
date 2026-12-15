import Foundation

// Profiles: separate sets of finances (yours, a demo to show people, someone else's), each with its own data file,
// documents, assistant socket and Wealthsimple sign-in. Your own stays where it always was
// (~/Library/Application Support/Finances); the others are in Profiles/<id>/ inside it. profiles.json lists them
// and says which one the app opens.

public struct Profile: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Made up by the app to show people; it can be made again with today's dates.
    public var isDemo: Bool?
    /// The folder its data file is kept in, when the person picked one (a synced folder a phone can open it from).
    /// Nil: the profile's own folder on this Mac.
    public var fileFolder: String?

    public init(id: String, name: String, isDemo: Bool? = nil, fileFolder: String? = nil) {
        self.id = id; self.name = name; self.isDemo = isDemo; self.fileFolder = fileFolder
    }

    public static let defaultID = "default"
    public var isDefault: Bool { id == Profile.defaultID }
    public var demo: Bool { isDemo ?? false }
}

public struct ProfileList: Codable, Hashable, Sendable {
    public var current: String
    public var profiles: [Profile]
    public init(current: String = Profile.defaultID, profiles: [Profile] = []) { self.current = current; self.profiles = profiles }
}

public struct ProfileStore: Sendable {
    /// The Finances folder in Application Support.
    public let root: URL

    public init(root: URL) { self.root = root }
    /// The Finances folder, or for a test copy the folder FINANCES_PROFILES names, so it has profiles of its own.
    public static let standard = ProfileStore(root: ProcessInfo.processInfo.environment["FINANCES_PROFILES"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Finances", isDirectory: true))

    var listURL: URL { root.appendingPathComponent("profiles.json") }

    /// The list, always with your own profile first.
    public func load() -> ProfileList {
        var list = (try? JSONDecoder().decode(ProfileList.self, from: Data(contentsOf: listURL))) ?? ProfileList()
        if !list.profiles.contains(where: \.isDefault) { list.profiles.insert(Profile(id: Profile.defaultID, name: "Personal"), at: 0) }
        if !list.profiles.contains(where: { $0.id == list.current }) { list.current = Profile.defaultID }
        return list
    }

    public func save(_ list: ProfileList) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(list).write(to: listURL, options: .atomic)
    }

    public var current: Profile {
        let list = load()
        return list.profiles.first { $0.id == list.current } ?? list.profiles[0]
    }

    public func folder(_ id: String) -> URL {
        id == Profile.defaultID ? root : root.appendingPathComponent("Profiles", isDirectory: true).appendingPathComponent(id, isDirectory: true)
    }
    /// The profile's data file: in the folder picked for it, if there is one (`ProfileStore+FileFolder`).
    public func dataURL(_ id: String) -> URL {
        chosenFolder(id)?.appendingPathComponent(ProfileStore.fileName) ?? localDataURL(id)
    }
    /// Where the data file is when it's kept on this Mac. Its documents, Inbox and assistant socket are always beside it.
    public func localDataURL(_ id: String) -> URL { folder(id).appendingPathComponent(ProfileStore.fileName) }
    public static let fileName = "finances.json"

    /// The Keychain item for a profile's Wealthsimple session; your own keeps the name it always had.
    public static func keychainAccount(_ id: String) -> String { id == Profile.defaultID ? "session" : "session-\(id)" }

    /// A folder-safe id from the name, not used by another profile.
    public func newID(for name: String) -> String {
        let base = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { s, c in if !(c == "-" && (s.isEmpty || s.last == "-")) { s.append(c) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let stem = String((base.isEmpty || base == Profile.defaultID ? "profile" : base).prefix(40))
        let used = Set(load().profiles.map(\.id))
        var id = stem, n = 2
        while used.contains(id) || FileManager.default.fileExists(atPath: folder(id).path) { id = "\(stem)-\(n)"; n += 1 }
        return id
    }

    /// Adds a profile with this data and returns it. It doesn't become the current one.
    @discardableResult
    public func create(name: String, data: AppData, isDemo: Bool = false) throws -> Profile {
        let p = Profile(id: newID(for: name), name: name.trimmingCharacters(in: .whitespacesAndNewlines), isDemo: isDemo ? true : nil)
        try DataFile(url: dataURL(p.id)).save(data)
        var list = load()
        list.profiles.append(p)
        try save(list)
        return p
    }

    public func setCurrent(_ id: String) throws {
        var list = load()
        guard list.profiles.contains(where: { $0.id == id }) else { return }
        list.current = id
        try save(list)
    }

    public func rename(_ id: String, to name: String) throws {
        var list = load()
        guard let i = list.profiles.firstIndex(where: { $0.id == id }) else { return }
        list.profiles[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        try save(list)
    }

    /// Takes a profile off the list and moves its folder to the Trash. Your own profile can't be removed. Off the Mac
    /// Foundation has no Trash, so the folder is deleted: an interface there should offer its own Trash first.
    public func remove(_ id: String) throws {
        guard id != Profile.defaultID else { return }
        var list = load()
        list.profiles.removeAll { $0.id == id }
        if list.current == id { list.current = Profile.defaultID }
        try save(list)
        let dir = folder(id)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        #if canImport(Darwin)
        try FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        #else
        try FileManager.default.removeItem(at: dir)
        #endif
    }
}

public enum Seed {
    /// A fresh start for a new profile: a chequing account and the usual categories, nothing of yours.
    public static func blank(today: Day) -> AppData {
        func cat(_ n: String, _ g: String, irregular: Bool = false, income: Bool = false) -> Category {
            Category(name: n, group: g, isIrregular: irregular, isIncome: income)
        }
        let cats: [Category] = [
            cat("Mortgage", "Mortgage"), cat("Rent", "Home"), cat("Home", "Home"),
            cat("Groceries", "Food"), cat("Takeout", "Food"),
            cat("Utilities", "Utilities"), cat("Transportation", "Transportation"),
            cat("Health & wellness", "Health"), cat("Subscriptions", "Subscriptions"),
            cat("Gifts & donations", "Gifts & donations"), cat("Bank fees", "Fees"),
            cat("Travel", "Irregular", irregular: true), cat("Car", "Irregular", irregular: true),
            cat("Salary", "Income", income: true), cat("Other income", "Income", income: true)
        ]
        let chequing = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: today)
        var data = AppData(accounts: [chequing], categories: cats)
        data.version = 1
        data.migrate()
        return data
    }
}
