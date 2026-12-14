import Foundation

/// Whose a bank file's rows are. A file that names its account is left to the import keys. One that doesn't may be
/// more of an account that's already here or another account at the same bank, and nothing in it says which, so
/// it's compared with the accounts it could be.
public struct StatementPlacement: Sendable {
    /// What the file was read as: "OFX", "CSV", "Bank CSV without headings" and so on.
    public var format = ""
    /// The file's rows, given to `alongside` when they're more of it. Not to be imported while there are `doubts`.
    public var rows: [ParsedRow] = []
    /// The rows as the file's reader gave them (`BankFormats.readOrGuess`), before any account was settled: an
    /// unnamed file is imported from these, with the reader's stand-in name for its account.
    public var asRead: [ParsedRow] = []
    /// The layout worked out for the file, to keep with an account made from it.
    public var layout: CSVMapping?
    /// What couldn't be settled from the file. Nothing is imported from it while there are any, but `apart` and
    /// `alongside` still hold: it can be added to that account instead.
    public var doubts: Set<CSVMapping.Doubt> = []
    /// With a guessed layout of one column of amounts: whether its balance falls as positive amounts come in.
    public var balanceOpposite: Bool?
    /// The file has no headings and no account in it. An account made from it is one of `unnamed` for the next file.
    public var isUnnamed = false
    /// Set when the file could be more of an account that's already here: whether it's an account of its own.
    public var apart: Bool?
    /// The account it's more of, or would be if it weren't apart.
    public var alongside: UUID?
    /// The accounts whose kept layout reads it, when it was compared with them: those it could be more of.
    public var couldBe: [UUID] = []
    /// More than one of them is as likely as `alongside`: nothing in the file tells them apart.
    public var tied = false

    /// An account the file could be more of, and the file's rows as that account's.
    private typealias Fit = (account: Account, rows: [ParsedRow])

    /// Where the rows of the file with this text go, among the accounts in `data`.
    /// - Parameters:
    ///   - unnamed: the accounts made from files with no headings and no account in them.
    ///   - apart: what the person said, when they have: true for an account of its own, false for more of `alongside`.
    public static func of(_ text: String, in data: AppData, unnamed: Set<UUID>, apart: Bool? = nil) throws -> StatementPlacement {
        var place = StatementPlacement()
        // Accounts made earlier whose kept layout reads this file, when it names no account of its own. It
        // may be more of one of them, or another account at the same bank: nothing in it says.
        var fits: [Fit] = try data.accounts.compactMap { account in
            guard let kept = account.csvMapping, kept.account == nil, let own = try kept.rows(from: text), !own.isEmpty else { return nil }
            return (account, assigned(own, to: account))
        }
        var read: StatementRead?
        do { read = try BankFormats.readOrGuess(text, accounts: data.accounts) } catch ImportError.severalAccounts where !fits.isEmpty {}
        let byKeptLayout = read.map { r in r.layout == nil && fits.contains { $0.account.id == r.rows.first?.accountID } } ?? true
        // A download with no headings and no account in it, or an empty one, is the same question: left to the
        // reader's stand-in name, two accounts' files would run together as one.
        let bare = read.flatMap(unnamedRows)
        if let bare {
            place.isUnnamed = true
            fits = data.accounts.filter { unnamed.contains($0.id) }.map { ($0, assigned(bare, to: $0)) }
        }

        place.format = read?.format ?? "CSV"
        place.asRead = read?.rows ?? []
        if byKeptLayout || bare != nil, !fits.isEmpty {
            place.couldBe = fits.map(\.account.id)
            let scored = fits.map { (fit: $0, like: likeness($0, alone: fits.count == 1, in: data)) }
            let best = scored.reduce(scored[0]) { $1.like > $0.like ? $1 : $0 }
            let isApart = apart ?? (best.like == 0)
            place.tied = scored.filter { $0.like == best.like }.count > 1
            place.apart = isApart
            place.alongside = best.fit.account.id
            if !isApart {
                place.rows = best.fit.rows
            } else if let bare {
                place.rows = bare
            } else {
                // Its own account is read by its own layout: a card laid out like a chequing account has
                // its amounts the other way round. When that can't be worked out for certain the file isn't
                // read as another account's would be; it's refused, and can still be added to that one.
                guard let guess = CSVMapping.guess(text), let own = try guess.mapping.rows(from: text), !own.isEmpty else {
                    place.doubts = [.columns]
                    return place
                }
                place.doubts = guess.doubts
                place.rows = own
                place.layout = guess.mapping
                place.balanceOpposite = guess.balanceOpposite
            }
        } else if let bare {
            place.rows = bare
        } else if let read {
            guard !read.rows.isEmpty else { throw ImportError.empty }
            place.doubts = read.doubts
            place.rows = read.rows
            place.layout = read.layout
            place.balanceOpposite = read.balanceOpposite
        } else {
            throw ImportError.unrecognized("")
        }
        return place
    }

    private static func assigned(_ rows: [ParsedRow], to account: Account) -> [ParsedRow] {
        rows.map { var row = $0; row.accountID = account.id; return row }
    }

    /// The rows of a file with no headings and no account in it, without the reader's stand-in name for one. Nil
    /// for any other file.
    private static func unnamedRows(_ read: StatementRead) -> [ParsedRow]? {
        guard read.format == BankFormats.headerlessFormat, !read.rows.isEmpty, read.rows.allSatisfy({ row in
            row.accountID == nil && row.accountText == BankFormats.headerlessUnnamed
        }) else { return nil }
        return read.rows.map { var row = $0; row.accountText = ""; return row }
    }

    /// How many days after an account's last row a file can start and still be expected to carry on its balance.
    /// One that starts later may be the same account with a stretch not downloaded in between.
    public static let carriesOnWithin = 7

    /// How much says the file is more of this account: one that already has some of its rows, or whose balance it
    /// carries on from. With neither, a file covering the same days as the account is another account, and that's
    /// 0. So is one starting just after it whose balance doesn't carry on. `alone`: it's the only account it could be.
    private static func likeness(_ fit: Fit, alone: Bool, in data: AppData) -> Int {
        let already = data.alreadyHas(fit.rows, in: fit.account.id)
        if already > 0 { return 2 + already }
        guard let last = data.importedDays(fit.account.id)?.last,
              let oldest = fit.rows.min(by: { ($0.date, -$0.index) < ($1.date, -$1.index) }) else { return 0 }
        if oldest.date >= last, let balance = oldest.balance {
            if balance - oldest.amount == fit.account.balance { return 2 }
            if fit.account.balanceDate <= oldest.date, last.days(until: oldest.date) <= carriesOnWithin { return 0 }
        }
        // No days in common, and nothing else it could be: taken as another stretch of the same
        // account, whichever of the two files was read first.
        return alone && data.sharesNoDays(fit.rows, with: fit.account.id) ? 1 : 0
    }
}
