import Foundation
import FinanceCore

/// Which of a file's rows replaces an entry you typed in or marked paid (#181): the nearest-dated row of the same
/// account and amount across the whole file, not the first one reached. Made-up households only.
struct NearestRowChecks {
    let s = SettlementChecks()

    /// Chequing with $3,000 as of 6 Dec 2026, Prairie Mutual $140 on the 12th (business day after) under Home.
    func prairieMutual() -> (data: AppData, rule: UUID, home: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 300_000, balanceDate: Day(2026, 12, 6), importKey: "cheq-0")
        let home = FinanceCore.Category(name: "Home", group: "Home")
        let r = RecurringRule(name: "Prairie Mutual", direction: .expense, amount: .fixed(14_000),
                              schedule: Schedule(.monthly(.day(12)), shift: .after, start: Day(2026, 1, 1)), accountID: c.id,
                              categoryID: home.id, matchText: ["prairie mutual"])
        return (AppData(accounts: [c], categories: [home], rules: [r]), r.id, home.id)
    }

    /// The issue's first example: marked paid on Mon 14 Dec for the 12 Dec payment, then a file with an e-transfer
    /// of the same amount on 8 Dec. The 14 Dec insurance row replaces it; the e-transfer comes in to look at.
    func earlierRowLeavesMarkedPaid() {
        let today = Day(2026, 12, 14), due = Day(2026, 12, 12)
        var (d, rule, home) = prairieMutual()
        s.markPaid(s.forecast(d, today).items.first { $0.name == "Prairie Mutual" && $0.nominal == due }, &d, today: today)
        expect(d.transactions.count == 1 && d.transactions[0].date == today && d.transactions[0].fulfills == due,
               "\(s.seen(d.transactions))")
        let out = s.importRows([s.row(Day(2026, 12, 8), "E-TRANSFER SAM", -14_000, index: 1),
                                s.row(today, "PRAIRIE MUTUAL INS", -14_000, index: 0)], &d, today: today.adding(days: 1))
        expect(out.replacedManual == 1 && d.transactions.count == 2 && d.transactions.allSatisfy { !$0.isManual },
               "\(s.seen(d.transactions))")
        guard let ins = d.transactions.first(where: { $0.payee == "PRAIRIE MUTUAL INS" }),
              let sam = d.transactions.first(where: { $0.payee == "E-TRANSFER SAM" }) else { return expect(false, "both rows in") }
        expect(ins.date == today && ins.categoryID == home && ins.ruleID == rule && ins.fulfills == due && !ins.needsReview,
               s.seen(ins))
        expect(sam.date == Day(2026, 12, 8) && sam.categoryID == nil && sam.ruleID == nil && sam.fulfills == nil && sam.needsReview,
               s.seen(sam))
        // The 12th is paid once: the forecast doesn't ask for it again.
        expect(!s.forecast(d, today.adding(days: 1)).items.contains { $0.name == "Prairie Mutual" && $0.nominal == due })
    }

    /// Two Prairie Mutual rows, on 11 and 14 Dec, with the 14th's marked paid: the 14 Dec row takes the 12 Dec
    /// payment over, and the 11 Dec row can't match it first. One transaction stands for the 12th.
    func pairedRowKeepsItsPayment() {
        let today = Day(2026, 12, 14), due = Day(2026, 12, 12)
        var (d, rule, _) = prairieMutual()
        s.markPaid(s.forecast(d, today).items.first { $0.name == "Prairie Mutual" && $0.nominal == due }, &d, today: today)
        s.importRows([s.row(Day(2026, 12, 11), "PRAIRIE MUTUAL INS", -14_000, index: 1),
                      s.row(today, "PRAIRIE MUTUAL INS", -14_000, index: 0)], &d, today: today.adding(days: 1))
        let holders = d.transactions.filter { $0.ruleID == rule && $0.fulfills == due }
        expect(d.transactions.count == 2 && holders.count == 1 && holders.first?.date == today && holders.first?.isManual == false,
               "\(s.seen(d.transactions))")
    }

    /// The mortgage payment marked paid on 1 Dec, then rows 3 days either side: the one the mortgage's match text
    /// names (4 Dec) replaces it, not the earlier e-transfer.
    func mortgageTextWinsATie() {
        let due = Day(2026, 12, 1)
        var (d, _, _, cfg) = s.mortgage()
        s.markPaid(s.forecast(d, due).items.first { $0.source == .mortgagePayment && $0.nominal == due }, &d, today: due)
        let out = s.importRows([s.row(Day(2026, 11, 28), "E-TRANSFER", -160_000, index: 1),
                                s.row(Day(2026, 12, 4), "TRANSFER OUT TO LOAN", -160_000, index: 0)], &d, today: Day(2026, 12, 5))
        let mine = d.transactions.filter { $0.ruleID == cfg.paymentRuleID && $0.fulfills == due }
        expect(out.replacedManual == 1 && mine.count == 1 && mine.first?.date == Day(2026, 12, 4) && mine.first?.isManual == false,
               "\(s.seen(d.transactions))")
    }

    /// The issue's second example: $64.20 at the farmers market on 9 Dec under Groceries, with a memo and a receipt.
    /// A $64.20 hardware store row on 3 Dec doesn't take them from the 9 Dec farmers market row.
    func earlierRowLeavesTypedIn() {
        let today = Day(2026, 12, 9)
        var d = SettlementChecks().internet().data
        let groceries = FinanceCore.Category(name: "Groceries", group: "Food")
        d.categories = [groceries]
        let cheq = d.accounts[0].id
        let typed = s.record(.init(kind: .spending, accountID: cheq, amount: 6_420, date: today, payee: "Farmers market",
                                   categoryID: groceries.id, memo: "squash and eggs"), &d)
        let receipt = Receipt(store: "Farmers market", date: today, lines: [ReceiptLine(text: "PRODUCE", amount: 64.20)], total: 64.20)
        d.receipts = [StoredReceipt(receipt: receipt, fileName: "market.json", added: SettlementChecks.at, transactionID: typed)]
        let out = s.importRows([s.row(Day(2026, 12, 3), "CORNER HARDWARE", -6_420, index: 1),
                                s.row(today, "FARMERS MARKET", -6_420, index: 0)], &d, today: today.adding(days: 1))
        expect(out.replacedManual == 1 && d.transactions.count == 2, "\(s.seen(d.transactions))")
        guard let market = d.transactions.first(where: { $0.payee == "FARMERS MARKET" }),
              let hardware = d.transactions.first(where: { $0.payee == "CORNER HARDWARE" }) else { return expect(false, "both rows in") }
        expect(market.categoryID == groceries.id && market.memo == "squash and eggs" && !market.needsReview, s.seen(market))
        expect(hardware.categoryID == nil && hardware.memo.isEmpty && hardware.needsReview, s.seen(hardware))
        expect(d.receipts?.first?.transactionID == market.id, "the receipt moves to the farmers market row")
    }

    /// Two rows as far from the entry, one before and one after: the one naming the entry's payee wins. With neither
    /// naming it, the earlier one does, as before. Eight days off, neither.
    func namedRowWinsATie() {
        let day = Day(2026, 12, 9)
        for (later, wins) in [("FARMERS MARKET", Day(2026, 12, 12)), ("CORNER HARDWARE", Day(2026, 12, 6))] {
            var d = SettlementChecks().internet().data
            s.typeIn(&d, d.accounts[0].id, -6_420, on: day, "Farmers market", memo: "typed")
            s.importRows([s.row(Day(2026, 12, 6), "GAS BAR", -6_420, index: 1), s.row(Day(2026, 12, 12), later, -6_420, index: 0)],
                         &d, today: Day(2026, 12, 13))
            let took = d.transactions.filter { $0.memo == "typed" }
            expect(took.count == 1 && took[0].date == wins && !took[0].isManual, "\(later): \(s.seen(took))")
        }
        var d = SettlementChecks().internet().data
        s.typeIn(&d, d.accounts[0].id, -6_420, on: day, "Farmers market")
        let far = day.adding(days: Importer.typedInWithin + 1)
        let out = s.importRows([s.row(far, "FARMERS MARKET", -6_420)], &d, today: far)
        expect(out.replacedManual == 0 && d.transactions.count == 2, "\(s.seen(d.transactions))")
        // An empty file replaces nothing.
        let before = d.transactions
        expect(s.importRows([], &d, today: far).replacedManual == 0 && d.transactions == before, "\(s.seen(d.transactions))")
    }

    /// Invariant over seeded random files with repeated amounts, money out and in, each imported in shuffled orders: every typed-in
    /// entry is replaced by at most one row, within `typedInWithin` days; no nearer row is left over or held by an entry
    /// farther from it; the dates each entry pairs with don't depend on the file's order; no row is lost; money adds up.
    func shuffledFilesPairNearest() {
        var rng = SettlementChecks.SplitMix64(state: 181)
        let amounts: [Cents] = [-1_000, -2_000, 1_000], payees = ["Bakery", "Garage"]
        let first = Day(2026, 11, 1)
        for trial in 0..<200 {
            var base = SettlementChecks().internet().data
            base.rules = []
            let cheq = base.accounts[0].id
            for e in 0..<Int.random(in: 1...6, using: &rng) {
                s.typeIn(&base, cheq, amounts.randomElement(using: &rng)!, on: first.adding(days: Int.random(in: 0...29, using: &rng)),
                         payees.randomElement(using: &rng)!, memo: "typed \(e)")
            }
            let words = ["BAKERY", "GARAGE", "ROW"]
            let rows = (0..<Int.random(in: 1...8, using: &rng)).map { k in
                s.row(first.adding(days: Int.random(in: 0...29, using: &rng)), "\(words.randomElement(using: &rng)!) \(k)",
                      amounts.randomElement(using: &rng)!, index: k)
            }
            let typed = base.transactions
            var pairedDates: [String: Day]?
            for order in 0..<4 {
                var d = base
                // Numbered in their new order, as a bank's file would be, so same-day rows really swap places.
                let file = (order == 0 ? rows : rows.shuffled(using: &rng)).enumerated().map { k, r in
                    var r = r
                    r.index = k
                    return r
                }
                let out = s.importRows(file, &d, today: first.adding(days: 30))
                let what = "trial \(trial) order \(order)"
                // No row is lost: each comes in once, and money adds up.
                let fromFile = d.transactions.filter { !$0.isManual }
                expect(fromFile.map { "\($0.date) \($0.payee) \($0.amount)" }.sorted()
                       == rows.map { "\($0.date) \($0.description) \($0.amount)" }.sorted(), what)
                let left = d.transactions.filter(\.isManual)
                expect(left.count + (out.replacedManual ?? 0) == typed.count && d.transactions.count == left.count + rows.count, what)
                expect(d.transactions.reduce(0) { $0 + $1.amount }
                       == left.reduce(0) { $0 + $1.amount } + rows.reduce(0) { $0 + $1.amount }, what)
                // Each entry: replaced by at most one row, of its amount and within the window.
                var pairs: [(entry: Transaction, row: Transaction)] = []
                for e in typed {
                    let by = fromFile.filter { $0.memo == e.memo }
                    let gone = !left.contains { $0.id == e.id }
                    expect(by.count <= 1 && gone == (by.count == 1), "\(what): \(e.memo) \(s.seen(by))")
                    if let r = by.first {
                        expect(r.amount == e.amount && abs(e.date.days(until: r.date)) <= Importer.typedInWithin, "\(what): \(s.seen(r))")
                        pairs.append((e, r))
                    }
                }
                // Nearest: no row of the amount nearer to an entry than its own is free or held by an entry farther away.
                func gap(_ a: Day, _ b: Day) -> Int { abs(a.days(until: b)) }
                for e in typed {
                    let own = pairs.first { $0.entry.id == e.id }.map { gap(e.date, $0.row.date) } ?? Importer.typedInWithin + 1
                    for r in fromFile where r.amount == e.amount && gap(e.date, r.date) < own {
                        let holder = pairs.first { $0.row.id == r.id }
                        expect(holder.map { gap($0.entry.date, r.date) <= gap(e.date, r.date) } ?? false,
                               "\(what): \(e.memo) on \(e.date) passed over \(s.seen(r))")
                    }
                }
                let dates = Dictionary(uniqueKeysWithValues: pairs.map { ($0.entry.memo, $0.row.date) })
                if let p = pairedDates { expect(p == dates, "\(what): \(p) vs \(dates)") } else { pairedDates = dates }
            }
        }
    }
}

/// The replay's seeded generator, for `shuffled(using:)` and `random(in:using:)`.
extension SettlementChecks.SplitMix64: RandomNumberGenerator {}

extension NearestRowChecks: CheckList {
    static var checks: [Check] {
        [
            ("earlierRowLeavesMarkedPaid", { NearestRowChecks().earlierRowLeavesMarkedPaid() }),
            ("earlierRowLeavesTypedIn", { NearestRowChecks().earlierRowLeavesTypedIn() }),
            ("pairedRowKeepsItsPayment", { NearestRowChecks().pairedRowKeepsItsPayment() }),
            ("mortgageTextWinsATie", { NearestRowChecks().mortgageTextWinsATie() }),
            ("namedRowWinsATie", { NearestRowChecks().namedRowWinsATie() }),
            ("shuffledFilesPairNearest", { NearestRowChecks().shuffledFilesPairNearest() }),
        ]
    }
}
