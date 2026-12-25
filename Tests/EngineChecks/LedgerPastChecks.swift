import Foundation
import FinanceCore

/// Cash flow's past in every account together, and kept to a category, a payee, or money in or out.
struct LedgerPastChecks {
    let today = Day(2026, 12, 7)
    let long = Day(2020, 1, 1)

    /// Two bank accounts, a card and a mortgage, with nothing recorded.
    struct House {
        var data: AppData
        let chequing, savings, card, home: UUID
        let food, groceries, takeout, house, pay: UUID

        init(today: Day) {
            let a = [Account(name: "Everyday", kind: .chequing, balance: 100_000, balanceDate: today),
                     Account(name: "Rainy Day", kind: .savings, balance: 0, balanceDate: today),
                     Account(name: "Blue Card", kind: .creditCard, balance: 0, balanceDate: today),
                     Account(name: "Mortgage", kind: .mortgage, balance: -10_000_000, balanceDate: today)]
            (chequing, savings, card, home) = (a[0].id, a[1].id, a[2].id, a[3].id)
            let top = FinanceCore.Category(name: "Food", group: "Food")
            let c = [top, FinanceCore.Category(name: "Groceries", group: "Food", parentID: top.id),
                     FinanceCore.Category(name: "Takeout", group: "Food", parentID: top.id),
                     FinanceCore.Category(name: "Housing", group: "Housing"),
                     FinanceCore.Category(name: "Salary", group: "Income", isIncome: true)]
            (food, groceries, takeout, house, pay) = (c[0].id, c[1].id, c[2].id, c[3].id, c[4].id)
            data = AppData(accounts: a, categories: c)
        }

        @discardableResult
        mutating func add(_ account: UUID, _ day: Day, _ payee: String, _ amount: Cents, _ category: UUID? = nil,
                          transfer: Bool = false, lines: [(Cents, UUID?)] = []) -> UUID {
            var t = Transaction(accountID: account, date: day, payee: payee, amount: amount, categoryID: category,
                                isTransfer: transfer, importHash: UUID().uuidString)
            if !lines.isEmpty { t.lines = lines.map { LineItem(name: "Part", amount: $0.0, categoryID: $0.1) } }
            data.transactions.append(t)
            return t.id
        }
    }

    func past(_ d: AppData, _ accounts: AccountFilter = .all, from: Day? = nil, transfers: Bool = true,
              filter: LedgerFilter = .init()) -> CashFlowLedger.Past {
        d.ledgerPast(in: accounts, from: from ?? long, through: today, showTransfers: transfers, filter: filter)
    }

    /// A transfer between two accounts is one row in All accounts, on the side the money left, and two rows' worth on
    /// their own. One recorded on a single side stays, and so do a purchase and a refund that happen to match.
    func transfersShowOnce() {
        var h = House(today: today)
        let out = h.add(h.chequing, Day(2026, 12, 1), "Card payment", -50_000, transfer: true)
        h.add(h.card, Day(2026, 12, 3), "Payment, thank you", 50_000, transfer: true)
        let alone = h.add(h.chequing, Day(2026, 12, 2), "To an account that isn't here", -7_500, transfer: true)
        h.add(h.chequing, Day(2026, 12, 4), "Shop", -2_000, h.groceries)
        h.add(h.card, Day(2026, 12, 4), "Shop refund", 2_000, h.groceries)
        let rows = past(h.data).rows
        let names = rows.map(\.name)
        expect(names == ["Card payment", "To an account that isn't here", "Shop", "Shop refund"], "\(names)")
        let shown = rows.first { $0.transactionID == out }
        expect(shown?.accountID == h.chequing && shown?.otherAccountID == h.card, "both accounts")
        expect(shown?.detail == "Transfer to Blue Card", "\(shown?.detail ?? "")")
        expect(rows.first { $0.transactionID == alone }?.otherAccountID == nil, "one side only")
        let m = CashFlowLedger.MonthTotals(rows)
        expect(m.moneyIn == 2_000 && m.moneyOut == 2_000 && m.net == -7_500 && m.count == 4, "\(m)")
        expect(past(h.data, .init(h.chequing)).rows.count == 3 && past(h.data, .init(h.card)).rows.count == 2, "each on its own")
        expect(past(h.data, transfers: false).rows.map(\.name) == ["Shop", "Shop refund"], "transfers hidden")
        // The side before the first day shown gives way to the one after it.
        let late = past(h.data, from: Day(2026, 12, 2))
        let arrived = late.rows.first { $0.name == "Payment, thank you" }?.detail
        expect(arrived == "Transfer from Everyday", "\(arrived ?? "not shown")")
        expect(late.older == 0 && late.oldest == nil, "counted once: \(late.older)")
        let after = past(h.data, from: Day(2026, 12, 5))
        expect(after.rows.isEmpty && after.older == 4 && after.oldest == Day(2026, 12, 1), "\(after.older)")
    }

    /// Two transfers of one amount on one day each name the account their scheduled item sends them to, and two sides
    /// typed in together stay together however far apart their dates are.
    func eachSideIsItsOwn() {
        var h = House(today: today)
        let other = Account(name: "Trip", kind: .savings, balance: 0, balanceDate: today)
        h.data.accounts.append(other)
        let day = Day(2026, 11, 16)
        var ids: [UUID: UUID] = [:]
        for to in [h.savings, other.id] {
            let r = RecurringRule(name: "Save", direction: .transfer, amount: .fixed(20_000),
                                  schedule: Schedule(.monthly(.day(16)), start: day), accountID: h.chequing, toAccountID: to)
            h.data.rules.append(r)
            var t = Transaction(accountID: h.chequing, date: day, payee: "Save", amount: -20_000, isTransfer: true,
                                importHash: to.uuidString)
            t.link(to: r.id)
            h.data.transactions.append(t)
            ids[t.id] = to
        }
        for to in [other.id, h.savings] { h.add(to, day, "Arrived", 20_000, transfer: true) }
        let pair = UUID()
        for (a, d, c) in [(h.savings, Day(2026, 11, 1), Cents(-900)), (h.chequing, Day(2026, 11, 20), 900)] {
            var t = Transaction(accountID: a, date: d, payee: "Typed in", amount: c, isTransfer: true)
            t.pairID = pair
            h.data.transactions.append(t)
        }
        let rows = past(h.data).rows
        expect(rows.count == 3, "\(rows.map { "\($0.name) \($0.amount)" })")
        for r in rows where r.name == "Save" { expect(r.otherAccountID == ids[r.transactionID!], "sent where its item says") }
        expect(rows.first { $0.name == "Typed in" }?.otherAccountID == h.chequing, "typed in together")
    }

    /// A side whose other half is known isn't given a stranger's: one typed in with a side in an account left out, or
    /// one whose scheduled item sends it to an account where nothing arrived.
    func noStrangers() {
        var h = House(today: today)
        let day = Day(2026, 11, 16)
        // Everyday to the mortgage, and savings to the card, the same amount: looking at Everyday and the card alone.
        for (from, to) in [(h.chequing, h.home), (h.savings, h.card)] {
            let pair = UUID()
            for (a, c) in [(from, Cents(-5_000)), (to, 5_000)] {
                var t = Transaction(accountID: a, date: day, payee: "Typed in", amount: c, isTransfer: true)
                t.pairID = pair
                h.data.transactions.append(t)
            }
        }
        let two = past(h.data, .only([h.chequing, h.card])).rows
        expect(two.count == 2 && two.allSatisfy { $0.otherAccountID == nil }, "\(two.map(\.detail))")
        expect(past(h.data).rows.count == 2, "every account: each once")

        var s = House(today: today)
        let r = RecurringRule(name: "Save", direction: .transfer, amount: .fixed(20_000),
                              schedule: Schedule(.monthly(.day(16)), start: day), accountID: s.chequing, toAccountID: s.savings)
        s.data.rules.append(r)
        var t = Transaction(accountID: s.chequing, date: day, payee: "Save", amount: -20_000, isTransfer: true, importHash: "save")
        t.link(to: r.id)
        s.data.transactions.append(t)
        s.add(s.card, day, "Card credit", 20_000, transfer: true)
        let apart = past(s.data).rows
        expect(apart.count == 2 && apart.allSatisfy { $0.otherAccountID == nil }, "\(apart.map(\.detail))")
        // Once it arrives in savings, that's its other side.
        s.add(s.savings, day.adding(days: 1), "Arrived", 20_000, transfer: true)
        let rows = past(s.data).rows
        expect(rows.count == 2 && rows.first { $0.name == "Save" }?.otherAccountID == s.savings, "\(rows.map(\.detail))")
    }

    /// Two sides typed in together can differ once a statement corrects one. Shown once, the month still adds up.
    func unevenSides() {
        var h = House(today: today)
        let pair = UUID()
        for (a, c) in [(h.chequing, Cents(-9_900)), (h.card, 10_000)] {
            var t = Transaction(accountID: a, date: Day(2026, 11, 16), payee: "Card payment", amount: c, isTransfer: true)
            t.pairID = pair
            h.data.transactions.append(t)
        }
        let rows = past(h.data).rows, net = CashFlowLedger.MonthTotals(rows).net
        let each = [h.chequing, h.card].reduce(0) { $0 + CashFlowLedger.MonthTotals(past(h.data, .init($1)).rows).net }
        expect(rows.count == 1 && net == 100 && net == each, "\(rows.count) rows, net \(net), each \(each)")
    }

    /// All accounts adds up to its accounts, over the whole demo: money in, money out and what's left, with every
    /// transaction there or the other side of one that is.
    func accountsAddUp() {
        let d = Demo.make(today: today)
        let all = past(d), m = CashFlowLedger.MonthTotals(all.rows)
        let each = d.accounts.map { CashFlowLedger.MonthTotals(past(d, .init($0.id)).rows) }
        expect(m.moneyIn == each.reduce(0) { $0 + $1.moneyIn } && m.moneyIn > 0, "in \(m.moneyIn)")
        expect(m.moneyOut == each.reduce(0) { $0 + $1.moneyOut } && m.moneyOut > 0, "out \(m.moneyOut)")
        expect(m.net == each.reduce(0) { $0 + $1.net }, "net \(m.net)")
        let twoSided = all.rows.filter { $0.otherAccountID != nil }.count
        expect(twoSided > 100 && all.rows.count + twoSided == d.transactions.filter { $0.date <= today }.count, "\(twoSided) two-sided")
        expect(all.rows.map(\.date) == all.rows.map(\.date).sorted(), "in order")
        expect(Set(all.rows.map(\.id)).count == all.rows.count, "once each")
    }

    /// One account with no filter is what Cash flow always showed.
    func oneAccountIsUnchanged() {
        let d = Demo.make(today: today), start = Day(2026, 6, 1)
        for a in d.accounts {
            for transfers in [true, false] {
                let mine = d.transactions.filter { $0.accountID == a.id && $0.date <= today && (transfers || !$0.isTransfer) }
                let shown = past(d, .init(a.id), from: start, transfers: transfers)
                let rows = d.ledgerPast(a.id, from: start, through: today, showTransfers: transfers)
                let want = mine.filter { $0.date >= start }.sorted { $0.date < $1.date }
                expect(shown.rows.map(\.transactionID) == want.map(\.id) && rows.map(\.id) == shown.rows.map(\.id), a.name)
                expect(zip(shown.rows, want).allSatisfy { $0.amount == $1.amount && $0.isTransfer == $1.isTransfer }, "\(a.name): amounts")
                expect(shown.older == mine.count - want.count, "\(a.name): \(shown.older) older")
            }
        }
    }

    /// A category keeps what's under it: whole transactions, and only its own lines of a split one.
    func byCategory() {
        var h = House(today: today)
        let day = Day(2026, 11, 20)
        h.add(h.chequing, day, "Corner shop", -3_000, h.groceries)
        h.add(h.card, day, "Big shop", -20_000, h.house, lines: [(15_000, h.groceries), (3_000, nil)])
        h.add(h.card, day, "Pizza", -4_000, h.takeout)
        h.add(h.card, day, "Unknown", -500)
        h.add(h.chequing, day, "Moved", -600, transfer: true)
        func rows(_ c: ItemList.CategoryFilter) -> [CashFlowLedger.Row] { past(h.data, filter: .init(category: c)).rows }
        let g = rows(.only(h.groceries))
        expect(g.map(\.amount) == [-3_000, -15_000] && CashFlowLedger.MonthTotals(g).moneyOut == 18_000, "\(g.map(\.amount))")
        expect(g.last?.partOf == -20_000 && g.last?.lines.count == 1 && g.last?.unassigned == 0, "its own lines")
        expect(g.last?.detail.hasPrefix("Part of $200.00") == true && g.first?.partOf == nil, "\(g.last?.detail ?? "")")
        // The line with no category of its own and what the lines don't cover are the transaction's.
        let house = rows(.only(h.house))
        expect(house.map(\.amount) == [-5_000] && house[0].unassigned == -2_000 && house[0].lines.count == 1, "\(house)")
        expect(rows(.only(h.food)).map(\.amount) == [-3_000, -15_000, -4_000], "what's inside it too")
        expect(rows(.noCategory).map(\.name) == ["Unknown"], "a transfer needs none")
        expect(rows(.only(UUID())).count == 5, "a deleted category filters nothing")
        expect(!LedgerFilter(category: .only(UUID()), payee: "  ").isOn(in: h.data), "nor does a blank payee")
        let offered = h.data.ledgerCategories(in: .all).map(\.name)
        expect(offered == ["Food", "Groceries", "Takeout", "Housing"], "\(offered)")
        expect(h.data.ledgerCategories(in: .init(h.chequing)).map(\.name) == ["Groceries"], "one account's")
    }

    /// Money in or out leaves moves between accounts out of both. A mortgage payment, filed under a category, is spending
    /// here as it is on Where it went, once, though both its sides are recorded.
    func byDirection() {
        var h = House(today: today)
        let day = Day(2026, 11, 20)
        h.add(h.chequing, day, "Pay", 300_000, h.pay)
        h.add(h.chequing, day, "Mortgage payment", -160_000, h.house, transfer: true)
        h.add(h.home, day, "Payment received", 160_000, transfer: true)
        h.add(h.chequing, day, "To savings", -10_000, transfer: true)
        h.add(h.savings, day, "From chequing", 10_000, transfer: true)
        h.add(h.card, day, "Refund", 1_500, h.groceries)
        let into = past(h.data, filter: .init(direction: .moneyIn)).rows, out = past(h.data, filter: .init(direction: .moneyOut)).rows
        expect(into.map(\.name) == ["Pay", "Refund"] && out.map(\.name) == ["Mortgage payment"], "\(into.map(\.name)) \(out.map(\.name))")
        let m = CashFlowLedger.MonthTotals(out)
        expect(m.moneyOut == 160_000 && m.moneyIn == 0 && m.net == -160_000, "\(m)")
        let where_ = WhereItWent(h.data, period: SpendingPeriod(.month, containing: day), comparedWith: nil)
        let filed = CashFlowLedger.MonthTotals(past(h.data, filter: .init(category: .only(h.house))).rows)
        expect(filed.moneyOut == where_.out.first { $0.name == "Housing" }?.amount && filed.moneyOut == 160_000, "as on Where it went")
    }

    /// With a category on, in or out goes by that category's part: an exchange with money back overall still has its
    /// groceries going out. With none on, it goes by the whole transaction.
    func directionOfAPart() {
        var h = House(today: today)
        h.add(h.card, Day(2026, 11, 20), "Exchange", 1_300, h.house, lines: [(2_000, h.house), (-700, h.groceries)])
        func amounts(_ c: ItemList.CategoryFilter, _ d: LedgerFilter.Direction) -> [Cents] {
            past(h.data, filter: .init(category: c, direction: d)).rows.map(\.amount)
        }
        expect(amounts(.only(h.groceries), .moneyOut) == [-700], "\(amounts(.only(h.groceries), .moneyOut))")
        expect(amounts(.only(h.groceries), .moneyIn).isEmpty, "\(amounts(.only(h.groceries), .moneyIn))")
        expect(amounts(.only(h.house), .moneyIn) == [2_000] && amounts(.only(h.house), .moneyOut).isEmpty, "the money back")
        expect(amounts(.all, .moneyIn) == [1_300] && amounts(.all, .moneyOut).isEmpty, "the whole of it")
    }

    /// Typed words are found whatever their capitals and accents, on whichever side of a transfer has them.
    func byPayee() {
        var h = House(today: today)
        let day = Day(2026, 11, 20)
        h.add(h.chequing, day, "CAFÉ DU NORD #12", -900, h.takeout)
        h.add(h.card, day, "Nordic Skis", -8_000)
        h.add(h.chequing, day, "Card payment", -8_900, transfer: true)
        h.add(h.card, day, "Payment, thank you", 8_900, transfer: true)
        func names(_ s: String) -> [String] { past(h.data, filter: .init(payee: s)).rows.map(\.name) }
        expect(names("nord") == ["CAFÉ DU NORD #12", "Nordic Skis"], "\(names("nord"))")
        expect(names(" cafe  NORD ") == ["CAFÉ DU NORD #12"], "every word")
        expect(names("payment") == ["Card payment"], "both sides fit: shown once")
        expect(names("thank") == ["Payment, thank you"], "one side fits")
        expect(names("zzz").isEmpty, "none")
    }

    /// Filters together show what every one of them shows alone, in one account and in all, whatever the order.
    func filtersCombine() {
        let d = Demo.make(today: today)
        let groceries = d.categories.first { $0.name == "Groceries" }!.id
        let store = "costco"
        for accounts in [AccountFilter.all] + d.accounts.map({ .init($0.id) }) {
            func ids(_ f: LedgerFilter) -> Set<String> { Set(past(d, accounts, filter: f).rows.map(\.id)) }
            let both = past(d, accounts, filter: .init(category: .only(groceries), payee: store, direction: .moneyOut)).rows
            let each = ids(.init(category: .only(groceries))).intersection(ids(.init(payee: store)))
                .intersection(ids(.init(direction: .moneyOut)))
            expect(Set(both.map(\.id)) == each, "\(both.count) against \(each.count)")
            if accounts == .all { expect(!both.isEmpty && both.contains { $0.partOf != nil }, "some, split ones too") }
            expect(past(d, accounts, filter: .init(payee: store, direction: .moneyIn)).rows.isEmpty, "nothing fits")
        }
        // Each month's total is the rows shown, and Groceries comes to what Where it went says.
        let rows = past(d, filter: .init(category: .only(groceries))).rows
        for m in 1...11 {
            let month = Day(2026, m, 1), t = CashFlowLedger.MonthTotals(rows.filter { $0.date.firstOfMonth == month })
            let went = WhereItWent(d, period: SpendingPeriod(.month, containing: month), comparedWith: nil)
            let row = went.out.flatMap { [$0] + $0.children }.first { $0.categoryID == groceries && !$0.isGeneral }
            expect(t.moneyOut - t.moneyIn == row?.amount && t.moneyOut > 0, "\(month): \(t.moneyOut) \(row?.amount ?? 0)")
        }
    }

    /// Nothing recorded, no accounts at all, and only what's still to come.
    func empty() {
        let none = past(AppData(), filter: .init(payee: "shop"))
        expect(none.rows.isEmpty && none.older == 0 && none.oldest == nil, "an empty file")
        expect(AppData().firstRecorded(in: .all) == nil && AppData().ledgerCategories(in: .all).isEmpty, "nothing to offer")
        var h = House(today: today)
        h.add(h.chequing, today, "Today", -100, h.groceries)
        h.add(h.chequing, today.adding(days: 1), "Tomorrow", -100, h.groceries)
        expect(past(h.data, from: today).rows.map(\.name) == ["Today"], "today counts, tomorrow doesn't")
        expect(h.data.firstRecorded(in: .all) == today && h.data.firstRecorded(in: .init(h.card)) == nil, "first recorded")
    }

    /// Five years, 5,000 transactions: quick enough to work out while typing.
    func quickWithYears() {
        var h = House(today: today)
        for i in 0..<5_000 {
            let day = today.adding(days: -(i * 1_825 / 5_000)), amount = Cents(1_000 + i % 97 * 50)
            switch i % 5 {
            case 0: h.add(h.chequing, day, "Card payment", -amount, transfer: true)
            case 1: h.add(h.card, day, "Payment, thank you", Cents(1_000 + (i - 1) % 97 * 50), transfer: true)
            case 2: h.add(h.card, day, "Big shop \(i)", -amount, lines: [(amount / 2, h.groceries), (amount - amount / 2, h.house)])
            default: h.add(h.card, day, "Café \(i)", -amount, h.takeout)
            }
        }
        for (name, f) in [("no filter", LedgerFilter()),
                          ("three filters", .init(category: .only(h.food), payee: "cafe 1", direction: .moneyOut)),
                          ("a category", .init(category: .only(h.food)))] {
            let start = Date()
            let rows = past(h.data, filter: f).rows
            let menu = h.data.ledgerCategories(in: .all)
            let ms = Date().timeIntervalSince(start) * 1_000
            print("  All accounts, 5,000 transactions, \(name): \(rows.count) rows in \(Int(ms.rounded())) ms")
            expect(!rows.isEmpty && !menu.isEmpty && ms < Self.slowMilliseconds, "\(name): \(ms) ms")
        }
    }
    /// Far above what it takes, so a busy machine doesn't fail it, and far below what pairing every row with every other would.
    static let slowMilliseconds = 3_000.0
}

extension LedgerPastChecks: CheckList {
    static var checks: [Check] {
        [
            ("transfersShowOnce", { LedgerPastChecks().transfersShowOnce() }),
            ("eachSideIsItsOwn", { LedgerPastChecks().eachSideIsItsOwn() }),
            ("noStrangers", { LedgerPastChecks().noStrangers() }),
            ("unevenSides", { LedgerPastChecks().unevenSides() }),
            ("accountsAddUp", { LedgerPastChecks().accountsAddUp() }),
            ("oneAccountIsUnchanged", { LedgerPastChecks().oneAccountIsUnchanged() }),
            ("byCategory", { LedgerPastChecks().byCategory() }),
            ("byDirection", { LedgerPastChecks().byDirection() }),
            ("directionOfAPart", { LedgerPastChecks().directionOfAPart() }),
            ("byPayee", { LedgerPastChecks().byPayee() }),
            ("filtersCombine", { LedgerPastChecks().filtersCombine() }),
            ("empty", { LedgerPastChecks().empty() }),
            ("quickWithYears", { LedgerPastChecks().quickWithYears() }),
        ]
    }
}
