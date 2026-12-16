import Foundation

// Where it went by payee: the same money out as the categories, one row for each payee. Payees are named the way the
// app names them elsewhere, so two bank spellings of one shop land in one row.

extension AppData {
    /// The name a transaction's payee is counted under: the name it was given (by hand or by a rule on import), else
    /// the name a payee rule gives its bank words now, else the bank's words without their codes (`RegularItems`).
    /// When an older import's bank words are unknown, its payee may be a given name, so only a joined code comes off.
    public func spendingPayee(of t: Transaction) -> String {
        if t.isManual { return Self.payeeOrNone(t.payee) }
        guard let words = bankWords(of: t) else {
            return Self.payeeOrNone(RegularItems.tokens(t.payee).kept.joined(separator: " "), else: t.payee)
        }
        if PayeeRule.wholeText(words) != PayeeRule.wholeText(t.payee) { return Self.payeeOrNone(t.payee) }
        if let name = payeeRules.first(where: { $0.matches(words, accountID: t.accountID) })?.renameTo { return Self.payeeOrNone(name) }
        return Self.payeeOrNone(RegularItems.itemName(t.payee), else: t.payee)
    }

    /// What a payee row is called when a transaction has no payee.
    public static let noPayee = "No payee"

    /// The name, or `fallback` when cleaning it left no letters ("1800FLOWERS"), or `noPayee` when there's neither.
    private static func payeeOrNone(_ name: String, else fallback: String? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(where: \.isLetter) { return trimmed }
        let other = fallback?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !other.isEmpty ? other : trimmed.isEmpty ? noPayee : trimmed
    }

    /// The key payee rows are grouped by: the name, ignoring case and spacing.
    public static func payeeKey(_ name: String) -> String { PayeeRule.wholeText(name) }
}

/// Names payees as `spendingPayee` does, once for each payee, bank text and account: most charges repeat one.
struct PayeeNamer {
    private struct Key: Hashable {
        var accountID: UUID, isManual: Bool, payee: String, memo: String, bankDescription: String?
    }

    let data: AppData
    private var known: [Key: String] = [:]

    init(_ data: AppData) { self.data = data }

    mutating func name(_ t: Transaction) -> String {
        let key = Key(accountID: t.accountID, isManual: t.isManual, payee: t.payee, memo: t.memo, bankDescription: t.bankDescription)
        if let name = known[key] { return name }
        let name = data.spendingPayee(of: t)
        known[key] = name
        return name
    }
}

extension WhereItWent {
    /// One row for each payee on one side, for this period and the one it's set against, largest first. Each row adds up
    /// the same parts the category rows do, so the rows add up to Money out (or in).
    public func payees(_ data: AppData, moneyIn: Bool) -> [Row] {
        let income = Self.incomeIDs(data)
        let sign: Cents = moneyIn ? 1 : -1
        var names: [String: (name: String, date: Day)] = [:]
        var namer = PayeeNamer(data)
        func sums(_ p: SpendingPeriod) -> [String: Cents] {
            var s: [String: Cents] = [:]
            for (t, parts) in Self.counted(data, p, accounts) {
                let side = parts.filter { Self.isMoneyIn($0.categoryID, $0.amount, income: income) == moneyIn }
                guard side.contains(where: { $0.amount != 0 }) else { continue }
                let name = namer.name(t), key = AppData.payeeKey(name)
                s[key, default: 0] += sign * side.reduce(0) { $0 + $1.amount }
                // The newest spelling names the row.
                if names[key].map({ t.date > $0.date }) ?? true { names[key] = (name, t.date) }
            }
            return s
        }
        let now = sums(period), then = compared.map(sums)
        let keys = Set(now.keys).union(then.map { Array($0.keys) } ?? [])
        return keys.map { key in
            Row(id: "payee|\(key)", name: names[key]?.name ?? key, categoryIDs: [], amount: now[key] ?? 0,
                compared: then.map { $0[key] ?? 0 }, children: [], payeeKey: key)
        }
        .sorted(by: Self.largestFirst)
    }
}
