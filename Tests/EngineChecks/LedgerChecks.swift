import Foundation
import FinanceCore

/// Cash flow's rows and totals for one account.
struct LedgerChecks {
    let today = Day(2026, 12, 7)

    func account(_ name: String, _ d: AppData) -> UUID { d.accounts.first { $0.name == name }!.id }
    func rule(_ name: String, _ d: AppData) -> Int { d.rules.firstIndex { $0.name == name }! }

    /// What each kind of recorded transaction says, in order of date and then as they came.
    func pastRows() {
        let chequing = Account(name: "Everyday", kind: .chequing, balance: 100_000, balanceDate: today)
        let savings = Account(name: "Savings", kind: .savings, balance: 0, balanceDate: today)
        let cats = ["Groceries", "Home", "Health", "Gifts"].map { FinanceCore.Category(name: $0, group: $0) }
        let start = Day(2026, 11, 7)
        var tx: [Transaction] = []
        func add(_ day: Day, _ payee: String, _ amount: Cents, _ cat: Int? = nil, to: UUID? = nil, transfer: Bool = false,
                 typed: Bool = false, memo: String = "", review: Bool = false, change: (inout Transaction) -> Void = { _ in }) {
            var t = Transaction(accountID: to ?? chequing.id, date: day, payee: payee, amount: amount, categoryID: cat.map { cats[$0].id },
                                isTransfer: transfer, memo: memo, needsReview: review, importHash: typed ? nil : payee)
            change(&t)
            tx.append(t)
        }
        func line(_ amount: Cents, _ cat: Int?) -> LineItem { LineItem(name: "Part", amount: amount, categoryID: cat.map { cats[$0].id }) }
        add(today, "Last day", -100, 0, memo: "Not typed in, so not shown")
        add(start, "First day", -200, 0) { $0.bankBalance = 12_345 }
        add(start.adding(days: -1), "Too early", -300, 0)
        add(today.adding(days: 1), "Too late", -400, 0)
        add(today, "Other account", -500, 0, to: savings.id)
        let mid = Day(2026, 11, 20)
        add(mid, "Typed in", -600, 1, typed: true, memo: "Paid in cash")
        add(mid, "Unfiled", -700, review: true) { $0.foreignAmount = "€4.50" }
        add(mid, "Filed, to check", -800, 2, review: true)
        add(mid, "Transfer", -900, 0, transfer: true) { $0.lines = [line(900, 1)]; $0.link(to: UUID()) }
        add(mid, "Split", -1_000) { $0.lines = [line(300, 0), line(300, 1), line(200, 2), line(100, 3), line(100, 0)] }
        add(mid, "Split, some left", 1_000, 3) { $0.lines = [line(600, 0), line(300, nil)] }
        add(mid, "Nothing known", -50)
        let d = AppData(accounts: [chequing, savings], transactions: tx, categories: cats)

        let rows = d.ledgerPast(chequing.id, from: start, through: today, showTransfers: true)
        let said = rows.map { "\($0.name): \($0.detail)" }
        expect(said == ["First day: Groceries", "Typed in: Added in Financy · Home · Paid in cash",
                        "Unfiled: Needs a category · €4.50",
                        "Filed, to check: Health", "Transfer: Transfer · Matched to a scheduled item",
                        "Split: Split 5 ways: Groceries, Home, Health…", "Split, some left: Split 2 ways: Groceries, Gifts",
                        "Nothing known: ", "Last day: Groceries"], "\(said)")
        let hidden = d.ledgerPast(chequing.id, from: start, through: today, showTransfers: false)
        expect(hidden.map(\.name) == rows.map(\.name).filter { $0 != "Transfer" }, "transfers hidden: \(hidden.map(\.name))")
        func row(_ name: String) -> CashFlowLedger.Row { rows.first { $0.name == name }! }
        // Both need a look, but only the one with no category says so in its detail.
        expect(rows.filter { $0.status == .needsCategory }.map(\.name) == ["Unfiled", "Filed, to check"], "to check")
        expect(rows.filter(\.warnDetail).map(\.name) == ["Unfiled"], "warned about")
        expect(rows.allSatisfy { $0.status == .cleared || $0.status == .needsCategory }, "all recorded")
        expect(rows.filter(\.isTransfer).map(\.name) == ["Transfer"] && rows.filter(\.isManual).map(\.name) == ["Typed in"], "kinds")
        expect(rows.filter { $0.unassigned != 0 }.map(\.name) == ["Split, some left"] && row("Split, some left").unassigned == 100, "left over")
        expect(row("Split").lines.count == 5 && row("First day").lines.isEmpty, "lines")
        expect(row("First day").balance == 12_345 && row("Last day").balance == nil, "the bank's balance")
        expect(rows.allSatisfy { r in r.item == nil && tx.contains { $0.id == r.transactionID && $0.amount == r.amount } }, "behind each")
    }

    /// Whoever adds a transaction that isn't from a statement, Cash flow says "Added in Financy" (#329): one typed in,
    /// one an assistant records, and one the app records on its day all read the same, never "Added by you". Every
    /// imported row says nothing of it.
    func addedInFinancy() throws {
        let today = Day(2026, 12, 10)
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        _ = try d.runAssistantTool("record_transaction", ["amount": 180.0, "account": "Everyday Chequing", "payee": "Plumber"],
                                   today: today, documents: nil)
        let chequing = account("Everyday Chequing", d)
        guard let i = d.transactions.lastIndex(where: { $0.accountID == chequing && $0.importHash != nil && $0.date <= today }) else {
            return expect(false, "an imported row")
        }
        d.transactions[i].importHash = nil
        d.transactions[i].memo = Manual.automaticMemo
        let rows = d.ledgerPast(chequing, from: today.adding(days: -90), through: today, showTransfers: true)
        let plumber = rows.first { $0.name == "Plumber" }
        expect(plumber?.detail.hasPrefix(CashFlowLedger.addedInFinancy) == true, "\(String(describing: plumber?.detail))")
        let automatic = rows.first { $0.transactionID == d.transactions[i].id }
        expect(automatic?.detail.hasPrefix(CashFlowLedger.addedInFinancy) == true, "automatic")
        for r in rows {
            let manual = d.transactions.first { $0.id == r.transactionID }?.isManual == true
            expect(r.detail.hasPrefix(CashFlowLedger.addedInFinancy) == manual && !r.detail.contains("Added by you"),
                   "\(r.name): \(r.detail)")
        }
    }

    /// Expected rows: each with its balance, the sign turned for the account a transfer goes to, and late ones on today.
    func aheadRows() {
        var d = Demo.make(today: today)
        let chequing = account("Everyday Chequing", d), savings = account("High-Interest Savings", d)
        // The insurance due Thursday the 3rd isn't in the statements.
        let insurance = d.rules[rule("Intact Insurance", d)].id
        d.transactions.removeAll { $0.ruleID == insurance && $0.date >= Day(2026, 12, 1) }
        d.accounts[d.accounts.firstIndex { $0.id == chequing }!].balanceDate = Day(2026, 12, 2)
        let p = ProjectionEngine.project(d, today: today), end = Day(2026, 12, 31)
        let rows = d.ledgerAhead(chequing, p, through: end, showTransfers: true)
        expect(rows.map(\.date) == rows.map(\.date).sorted() && rows.last?.date == end, "in order, to the last day")
        expect(rows.count == p.items(for: chequing).filter { $0.date <= end }.count, "all of them")
        for r in rows {
            expect(r.balance == p.balance(chequing, on: r.date) && r.balance != nil, "\(r.name) balance")
            expect(r.status == (r.item?.isEstimate == true ? .estimate : .scheduled) && r.transactionID == nil, "\(r.name) status")
        }
        let late = rows.first { $0.source == .rule(insurance) }
        expect(late?.date == today && late?.warnDetail == true
               && late?.detail == "Home & auto · Expected Thu Dec 3, not in your statements yet", "late: \(String(describing: late?.detail))")
        expect(rows.filter(\.warnDetail).count == 1, "only that one")

        let moved = Day(2026, 12, 16), saving = d.rules[rule("Savings", d)].id
        let out = rows.first { $0.source == .rule(saving) }
        let into = d.ledgerAhead(savings, p, through: end, showTransfers: true).first { $0.source == .rule(saving) }
        expect(out?.amount == -30_000 && out?.date == moved && into?.amount == 30_000 && into?.date == moved, "both sides")
        expect(into?.id == (out?.id ?? "") + "|in" && into?.balance == p.balance(savings, on: moved), "the side it goes to")

        // Hiding transfers hides filed ones too, like the mortgage payment, though a filed one isn't marked as one.
        let later = Day(2027, 1, 31)
        let all = d.ledgerAhead(chequing, p, through: later, showTransfers: true)
        let hidden = d.ledgerAhead(chequing, p, through: later, showTransfers: false)
        expect(hidden.map(\.id) == all.filter { $0.item?.isTransfer == false }.map(\.id) && hidden.count < all.count, "transfers hidden")
        let mortgage = all.first { $0.source == .mortgagePayment }
        expect(mortgage?.isTransfer == false && mortgage?.item?.isTransfer == true && mortgage?.lines.isEmpty == false, "mortgage payment")
        expect(all.contains { $0.isTransfer && $0.categoryID == nil }, "card payments are marked")
    }

    /// Skipped ones come after the same day's others, with no balance, and turn their sign like the rest.
    func skippedRows() {
        var d = Demo.make(today: today)
        let chequing = account("Everyday Chequing", d), savings = account("High-Interest Savings", d)
        let day = Day(2026, 12, 16), saving = d.rules[rule("Savings", d)].id
        Manual.skip(rule: saving, nominal: day, in: &d)
        let p = ProjectionEngine.project(d, today: today)
        let rows = d.ledgerAhead(chequing, p, through: day, showTransfers: true)
        expect(rows.filter(\.skipped).count == 1 && rows.last?.skipped == true, "after the day's others")
        expect(rows.filter { $0.date == day }.count > 1, "there are others that day")
        guard let out = rows.last, let into = d.ledgerAhead(savings, p, through: day, showTransfers: true).first(where: \.skipped) else {
            return expect(false, "skipped on both accounts")
        }
        expect(out.id == "skip|\(saving)|\(day)" && out.detail == "Skipped · Automatic transfer", "\(out.id) \(out.detail)")
        expect(out.balance == nil && out.status == .scheduled && out.amount == -30_000 && into.amount == 30_000, "both sides")
        expect(!d.ledgerAhead(chequing, p, through: day, showTransfers: false).contains(where: \.skipped), "a hidden transfer")
        expect(!d.ledgerAhead(chequing, p, through: day.adding(days: -1), showTransfers: true).contains(where: \.skipped), "past the end")
        // A month's totals leave them out, whichever way the money was going (#101).
        let counted = rows.filter { !$0.skipped && $0.amount < 0 }, month = CashFlowLedger.MonthTotals(counted + [out, into])
        let without = CashFlowLedger.MonthTotals(counted)
        expect(!out.isTransfer && !into.isTransfer && without.moneyOut >= 50_000, "they would count if they weren't skipped")
        expect(month.moneyIn == 0 && month.moneyOut == without.moneyOut && month.net == without.net && month.count == counted.count, "\(month)")
    }

    /// A bill says when it came, or what its estimate assumes for the month it's due in.
    func billNotes() {
        var d = Demo.make(today: today)
        let power = rule("Enmax", d), water = rule("City of Calgary", d)
        d.rules[power].bills?.append(Bill(date: Day(2026, 12, 4), lines: [LineItem(name: "Electricity", amount: 21_000)]))
        // The water bill's meters read their month's number. January 31st is a Sunday, so it's paid in February.
        for i in d.rules[water].bill!.meters.indices { d.rules[water].bill!.meters[i].usage = (1...12).map { Double($0) + 0.25 } }
        d.rules[water].schedule.shift = .after
        let units = d.rules[water].bill!.meters.map(\.unit)
        let p = ProjectionEngine.project(d, today: today), end = Day(2027, 2, 10)
        let rows = d.ledgerAhead(account("Everyday Chequing", d), p, through: end, showTransfers: true)
        func notes(_ i: Int) -> [String] { rows.filter { $0.source == .rule(d.rules[i].id) }.map(\.detail) }
        expect(notes(power).first == "Electricity & gas · Bill of Dec 4, 2026", "\(notes(power))")
        expect(notes(power).last?.hasPrefix("Electricity & gas · Estimate · ") == true, "\(notes(power))")
        let used = units.map { "1.2 \($0)" }.joined(separator: ", ")
        expect(!units.isEmpty && notes(water).last?.hasPrefix("Water & waste · Estimate · \(used)") == true, "\(notes(water))")
        // One with no meters, and one that isn't a bill.
        let card = d.ledgerAhead(account("Rewards Visa", d), p, through: end, showTransfers: true)
        expect(card.first { $0.name == "Telus" }?.detail == "Internet & mobile · Estimate", "no meters")
        expect(card.first { $0.name == "Netflix" }?.detail == "Subscription", "not a bill")
    }

    /// What a month's header counts. This is what the app does today, not what it should do: an expected mortgage payment
    /// is in the month's money out, and leaves it once it's recorded.
    func monthTotals() {
        let d = Demo.make(today: today), chequing = account("Everyday Chequing", d)
        let p = ProjectionEngine.project(d, today: today)
        let ahead = d.ledgerAhead(chequing, p, through: Day(2027, 1, 31), showTransfers: true)
        let past = d.ledgerPast(chequing, from: Day(2026, 11, 7), through: today, showTransfers: true)
        guard let expected = ahead.first(where: { $0.name == "Mortgage payment" }), let recorded = past.last(where: { $0.name == "Mortgage payment" }),
              let card = ahead.first(where: { $0.isTransfer && $0.amount < 0 }), let pay = ahead.first(where: { $0.amount > 0 }) else {
            return expect(false, "the demo has a mortgage payment on each side, a card payment and a pay")
        }
        expect(recorded.categoryID == expected.categoryID && recorded.categoryID != nil, "both filed")
        let one = CashFlowLedger.MonthTotals([expected]), other = CashFlowLedger.MonthTotals([recorded])
        expect(one.moneyOut == -expected.amount && other.moneyOut == 0, "\(one) \(other)")
        let month = CashFlowLedger.MonthTotals([expected, recorded, card, pay])
        expect(month.moneyIn == pay.amount && month.moneyOut == -expected.amount, "\(month)")
        expect(month.net == expected.amount + recorded.amount + card.amount + pay.amount && month.count == 4, "net: \(month)")
    }

    /// The totals at the top. Like a month's, they describe what the app does today: an expected mortgage payment isn't in
    /// Going out, though its month counts it.
    func aheadTotals() {
        let d = Demo.make(today: today), end = Day(2027, 1, 31)
        let p = ProjectionEngine.project(d, today: today)
        func totals(_ name: String, _ p: Projection) -> CashFlowLedger.AheadTotals { .init(p, account: account(name, d), through: end) }
        func change(_ name: String) -> Cents { p.balance(account(name, d), on: end)! - p.balance(account(name, d), on: today)! }

        var mortgage = p
        mortgage.items = p.items.filter { $0.source == .mortgagePayment }
        expect(mortgage.items.contains { $0.date <= end }, "a mortgage payment is coming")
        expect(totals("Everyday Chequing", mortgage).moneyOut == 0, "the mortgage payment isn't in going out")
        // On their own: two child benefits, two months' fees, and the transfers into savings, which aren't counted.
        var few = p
        let names = ["Canada Child Benefit", "Monthly fee", "Savings"]
        few.items = p.items.filter { names.contains($0.name) }
        let chequing = totals("Everyday Chequing", few)
        expect(chequing.moneyIn == 2 * 51_208 && chequing.moneyOut == 2 * 400 && chequing.growth == 0, "\(chequing)")
        // $500 goes into the TFSA twice by then, and the rest of its change is growth. A home only changes in value.
        let tfsa = totals("TFSA", p), home = totals("Home", p)
        expect(tfsa.contributions == 2 * 50_000 && tfsa.growth > 0 && tfsa.contributions + tfsa.growth == change("TFSA"), "\(tfsa)")
        expect(home.contributions == 0 && home.growth > 0 && home.growth == change("Home"), "\(home)")
        // Something that loses value shows a loss.
        var falling = p
        falling.items = p.items.map { var it = $0; it.amount = -abs(it.amount); return it }
        expect(totals("Home", falling).growth == -home.growth, "a loss")
    }
}

extension LedgerChecks: CheckList {
    static var checks: [Check] {
        [
            ("pastRows", { LedgerChecks().pastRows() }),
            ("aheadRows", { LedgerChecks().aheadRows() }),
            ("skippedRows", { LedgerChecks().skippedRows() }),
            ("billNotes", { LedgerChecks().billNotes() }),
            ("monthTotals", { LedgerChecks().monthTotals() }),
            ("aheadTotals", { LedgerChecks().aheadTotals() }),
            ("addedInFinancy", { try LedgerChecks().addedInFinancy() }),
        ]
    }
}
