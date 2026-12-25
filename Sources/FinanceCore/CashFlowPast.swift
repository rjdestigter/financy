import Foundation

// Cash flow's past: what's recorded in one account or in all of them together, kept to a category, a payee or money in or
// out. A pure read of the data. The forecast (`ledgerAhead`) takes no filter.

/// What Cash flow's past is kept to. Filters combine: a row has to fit every one that's on.
public struct LedgerFilter: Hashable, Sendable {
    public enum Direction: String, Hashable, Sendable, CaseIterable { case both, moneyIn, moneyOut }

    public var category: ItemList.CategoryFilter
    /// Each word typed has to be in the payee, whatever the capitals or accents.
    public var payee: String
    public var direction: Direction

    public init(category: ItemList.CategoryFilter = .all, payee: String = "", direction: Direction = .both) {
        self.category = category; self.payee = payee; self.direction = direction
    }

    /// Whether rows could be left out. A category that's been deleted, or a blank payee, leaves none out.
    public func isOn(in data: AppData) -> Bool {
        category.current(in: data) != .all || !payeeWords.isEmpty || direction != .both
    }

    var payeeWords: [String] { TransactionSearch.fold(payee).split(whereSeparator: \.isWhitespace).map(String.init) }
}

extension CashFlowLedger {
    /// The recorded rows Cash flow shows, and how many earlier ones there are to go back to.
    public struct Past: Sendable {
        /// From the first day asked for through today, oldest first.
        public var rows: [Row]
        /// Earlier ones that fit the same choices, and the first day of them.
        public var older: Int
        public var oldest: Day?
    }

    /// What of a transaction fits a filter: all of it, or the lines under the category.
    struct Part {
        var amount: Cents
        var lines: [LineItem]
        var unassigned: Cents
        var isWhole: Bool
        /// Moved between accounts, so neither money in nor out.
        var isMove: Bool
    }

    /// Tells what fits a filter, with what it needs from the data looked up once.
    struct Sieve {
        private let isOn: Bool
        private let direction: LedgerFilter.Direction
        private let words: [String]
        private let category: ItemList.CategoryFilter
        private let under: Set<UUID>
        private let known: Set<UUID>
        private let scope: BudgetScope

        init(_ filter: LedgerFilter, _ data: AppData) {
            isOn = filter.isOn(in: data)
            direction = filter.direction
            words = filter.payeeWords
            category = filter.category.current(in: data)
            if case .only(let id) = category { under = CategoryTrend.categories(under: id, in: data) } else { under = [] }
            known = Set(data.categories.map(\.id))
            scope = BudgetScope(data)
        }

        /// Nil when the transaction doesn't fit. With a filter on, a transfer the budget counts as spending (a mortgage
        /// payment) is money out, as on Where it went; with none, a month leaves every recorded transfer out.
        /// In or out goes by the part that fits: a receipt with money back overall can still have spending under a category.
        func part(_ t: Transaction) -> Part? {
            let whole = Part(amount: t.amount, lines: t.lines ?? [], unassigned: t.isSplit ? t.unassigned : 0, isWhole: true,
                             isMove: t.isTransfer)
            guard isOn else { return whole }
            let isMove = t.isTransfer && scope.parts(t).isEmpty
            if !words.isEmpty {
                let payee = TransactionSearch.fold(t.payee)
                guard words.allSatisfy(payee.contains) else { return nil }
            }
            guard category != .all else {
                var all = whole
                all.isMove = isMove
                return goesRightWay(all) ? all : nil
            }
            let all = t.allocations
            let fitting = all.filter { isUnderCategory($0.categoryID, isTransfer: t.isTransfer) }
            guard fitting.contains(where: { $0.amount != 0 || t.amount == 0 }) else { return nil }
            // Worked out one at a time: in one expression, Xcode 26's compiler gives up on them.
            let amount: Cents = fitting.reduce(0) { $0 + $1.amount }
            let withoutLine: Cents = fitting.filter { $0.line == nil }.reduce(0) { $0 + $1.amount }
            let part = Part(amount: amount, lines: fitting.compactMap(\.line), unassigned: t.isSplit ? withoutLine : 0,
                            isWhole: fitting.count == all.count, isMove: isMove)
            return goesRightWay(part) ? part : nil
        }

        private func goesRightWay(_ part: Part) -> Bool {
            switch direction {
            case .both: true
            case .moneyIn: part.amount > 0 && !part.isMove
            case .moneyOut: part.amount < 0 && !part.isMove
            }
        }

        private func isUnderCategory(_ id: UUID?, isTransfer: Bool) -> Bool {
            switch category {
            case .all: true
            case .only: id.map(under.contains) ?? false
            // A transfer needs no category.
            case .noCategory: !isTransfer && !(id.map(known.contains) ?? false)
            }
        }
    }
}

extension AppData {
    /// What's recorded in these accounts from `start` through `today`. With more than one account, a transfer between two
    /// of them is one row, on the side the money left when both sides fit.
    public func ledgerPast(in accounts: AccountFilter, from start: Day, through today: Day, showTransfers: Bool = true,
                           filter: LedgerFilter = LedgerFilter()) -> CashFlowLedger.Past {
        let sieve = CashFlowLedger.Sieve(filter, self)
        let recorded = transactions.filter { $0.date <= today && accounts.includes($0.accountID) }
        var kept: [(t: Transaction, part: CashFlowLedger.Part)] = []
        for t in recorded where showTransfers || !t.isTransfer {
            if let part = sieve.part(t) { kept.append((t, part)) }
        }
        var sides: [UUID: Transaction] = [:]
        if showTransfers, !accounts.isOneAccount {
            sides = transferSides(recorded.filter(\.isTransfer))
            let fitting = Set(kept.map(\.t.id))
            kept.removeAll { x in
                guard let other = sides[x.t.id], fitting.contains(other.id) else { return false }
                // Across the first day shown, the side after it is the one in the list.
                if (x.t.date < start) != (other.date < start) { return x.t.date < start }
                return (x.t.amount, x.t.id.uuidString) > (other.amount, other.id.uuidString)
            }
        }
        let older = kept.filter { $0.t.date < start }
        let rows = kept.filter { $0.t.date >= start }.sorted { $0.t.date < $1.t.date }
            .map { ledgerRow($0.t, $0.part, otherSide: sides[$0.t.id]) }
        return CashFlowLedger.Past(rows: rows, older: older.count, oldest: older.map(\.t.date).min())
    }

    /// The first day anything is recorded in these accounts.
    public func firstRecorded(in accounts: AccountFilter) -> Day? {
        transactions.lazy.filter { accounts.includes($0.accountID) }.map(\.date).min()
    }

    /// The categories a filter on these accounts' past can usefully offer, in tree order (`categoriesHolding`).
    public func ledgerCategories(in accounts: AccountFilter, keeping: ItemList.CategoryFilter = .all) -> [Category] {
        var filed: [UUID: Int] = [:]
        for t in transactions where accounts.includes(t.accountID) {
            if !t.isSplit { if let id = t.categoryID { filed[id, default: 0] += 1 }; continue }
            for a in t.allocations { if let id = a.categoryID { filed[id, default: 0] += 1 } }
        }
        return categoriesHolding(filed, keeping: keeping)
    }

    /// Each transfer's other side: the one it was typed in with, then the one in the account its scheduled item moves
    /// money to, then the one `RegularItems.pairs` finds among the rest. One whose other side is known but isn't among
    /// these has none, rather than a stranger's.
    func transferSides(_ transfers: [Transaction]) -> [UUID: Transaction] {
        let byID = Dictionary(transfers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var sides: [UUID: Transaction] = [:]
        for both in Dictionary(grouping: transfers.filter { $0.pairID != nil }, by: \.pairID).values where both.count == 2 {
            sides[both[0].id] = both[1]
            sides[both[1].id] = both[0]
        }
        func pair(_ some: [Transaction]) {
            for (id, other) in RegularItems.pairs(some.filter { sides[$0.id] == nil }) { sides[id] = byID[other] }
        }
        let typedIn = Dictionary(transactions.compactMap { t in t.pairID.map { ($0, 1) } }, uniquingKeysWith: +)
        let loose = transfers.filter { t in t.pairID.map { typedIn[$0, default: 0] < 2 } ?? true }
        let here = Set(accounts.map(\.id))
        let goesTo = Dictionary(rules.compactMap { r in r.toAccountID.flatMap { here.contains($0) ? (r.id, $0) : nil } },
                                uniquingKeysWith: { a, _ in a })
        let leaving = Dictionary(grouping: loose.filter { $0.amount < 0 }) { $0.ruleID.flatMap { goesTo[$0] } }
        for (to, out) in leaving.sorted(by: { ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "") }) {
            if let to { pair(out + loose.filter { $0.accountID == to && $0.amount > 0 }) }
        }
        pair((leaving[nil] ?? []) + loose.filter { $0.amount > 0 })
        return sides
    }

    /// A recorded transaction's row, or the row for the part of it that fits.
    func ledgerRow(_ t: Transaction, _ part: CashFlowLedger.Part, otherSide: Transaction? = nil) -> CashFlowLedger.Row {
        let moved = "Transfer" + (account(otherSide?.accountID).map { " \(t.amount > 0 ? "from" : "to") \($0.name)" } ?? "")
        let cat = t.isTransfer ? moved : t.isSplit ? splitSummary(t) : category(t.categoryID)?.name
        return CashFlowLedger.Row(
            id: t.id.uuidString, date: t.date, name: t.payee,
            detail: [part.isWhole ? nil : "Part of \(Money.format(abs(t.amount)))",
                     t.isManual ? CashFlowLedger.addedInFinancy : nil, cat ?? (t.needsReview ? "Needs a category" : nil),
                     t.ruleID != nil ? "Matched to a scheduled item" : nil, t.foreignAmount,
                     t.memo.isEmpty || !t.isManual ? nil : t.memo].compactMap { $0 }.joined(separator: " · "),
            amount: part.amount, balance: t.bankBalance, status: t.needsReview ? .needsCategory : .cleared,
            categoryID: t.categoryID, isTransfer: part.isMove, transactionID: t.id,
            warnDetail: t.needsReview && cat == nil, isManual: t.isManual, lines: part.lines, unassigned: part.unassigned,
            accountID: t.accountID, otherAccountID: otherSide?.accountID, otherAmount: otherSide?.amount,
            partOf: part.isWhole ? nil : t.amount)
    }
}
