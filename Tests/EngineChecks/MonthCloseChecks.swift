import Foundation
import FinanceCore

/// Closing a month on the Budget (`closeMonth`) and covering overspending (`cover`), on a small made-up household on
/// Mon 7 Dec 2026: where a month's leftover goes, that nothing is made up on the way, where a pot starts, and what
/// merging, renaming and a refund in the next month do to what moved.
///
/// Already pinned elsewhere, so not copied here: covering from a category or next month and closing into a pot or a
/// category (`BudgetPlanChecks.covering`, `.closing`), a pot closed into keeping its money when merged
/// (`BudgetPlanChecks.mergingKeepsTheBook`), and a plan change leaving closed months alone (`ClosedMonthChecks`).
///
/// What changes in a closed month after it's closed moves on to the first month still open (#229), and closing a month
/// after a later one is closed sends its "next month" money to the first month still open too (#230).
struct MonthCloseChecks {
    let today = Day(2026, 12, 7)
    let aug = Day(2026, 8, 1), sep = Day(2026, 9, 1), oct = Day(2026, 10, 1), nov = Day(2026, 11, 1), dec = Day(2026, 12, 1)
    let jan = Day(2027, 1, 1)
    var months: [Day] { [sep, oct, nov, dec, jan] }

    struct Household {
        var data: AppData
        var chequing, groceries, fun, insurance, rent: UUID
    }

    /// Chequing, since September:
    /// - pay $3,000 on the 15th and rent $2,000 on the 1st, scheduled, and paid each month through December's rent;
    /// - Groceries planned at $600, with $500 spent on the 9th of each past month;
    /// - Fun planned at $200, nothing spent;
    /// - Car insurance, a pot, planned at $100 a month, nothing spent from it.
    ///
    /// So each month's yours to spend is $3,000 − $2,000 rent − $100 set aside = $900. Each past month spends $500 of
    /// it and has $400 left. December has spent nothing yet. Nothing is closed.
    func household() -> Household {
        let chq = Account(name: "Chequing", kind: .chequing, balance: 600_000, balanceDate: today)
        var d = AppData(accounts: [chq], categories: [
            FinanceCore.Category(name: "Groceries", group: "Groceries", monthlyBudget: 60_000),
            FinanceCore.Category(name: "Fun", group: "Fun", monthlyBudget: 20_000),
            FinanceCore.Category(name: "Car insurance", group: "Car insurance", monthlyBudget: 10_000, isIrregular: true),
            FinanceCore.Category(name: "Rent", group: "Rent"),
            FinanceCore.Category(name: "Salary", group: "Salary", isIncome: true)])
        func id(_ n: String) -> UUID { d.categories.first { $0.name == n }!.id }
        func monthly(_ day: Int) -> Schedule { Schedule(.monthly(.day(day)), start: sep) }
        let pay = RecurringRule(name: "Pay", direction: .income, amount: .fixed(300_000), schedule: monthly(15),
                                accountID: chq.id, categoryID: id("Salary"))
        let rent = RecurringRule(name: "Rent", direction: .expense, amount: .fixed(200_000), schedule: monthly(1),
                                 accountID: chq.id, categoryID: id("Rent"))
        d.rules = [pay, rent]
        func paid(_ on: Day, _ payee: String, _ amount: Cents, _ category: UUID, rule: UUID? = nil) {
            d.transactions.append(Transaction(accountID: chq.id, date: on, payee: payee, amount: amount, categoryID: category,
                                              ruleID: rule, fulfills: rule == nil ? nil : on))
        }
        for m in [sep, oct, nov] {
            paid(Day(m.year, m.month, 15), "Pay", 300_000, id("Salary"), rule: pay.id)
            paid(Day(m.year, m.month, 1), "Rent", -200_000, id("Rent"), rule: rent.id)
            paid(Day(m.year, m.month, 9), "Grocer", -50_000, id("Groceries"))
        }
        paid(dec, "Rent", -200_000, id("Rent"), rule: rent.id)
        return Household(data: d, chequing: chq.id, groceries: id("Groceries"), fun: id("Fun"), insurance: id("Car insurance"),
                         rent: id("Rent"))
    }

    func forecast(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }
    func budget(_ d: AppData, _ m: Day) -> BudgetMonth { BudgetEngine.month(d, projection: forecast(d), month: m) }
    func plan(_ d: AppData, _ c: UUID, _ m: Day) -> Cents? { budget(d, m).allNodes.first { $0.id == c }?.ownPlanned }
    func spent(_ d: AppData, _ c: UUID, _ m: Day) -> Cents? { budget(d, m).allNodes.first { $0.id == c }?.ownSpent }
    /// What's in a pot at the end of a month.
    func pot(_ d: AppData, _ c: UUID, _ m: Day) -> Cents? {
        BudgetEngine.pots(d, projection: forecast(d), month: m).first { $0.id == c }?.balance
    }
    func spend(_ d: inout AppData, _ h: Household, _ on: Day, _ payee: String, _ amount: Cents, _ category: UUID) {
        d.transactions.append(Transaction(accountID: h.chequing, date: on, payee: payee, amount: amount, categoryID: category))
    }

    // MARK: - Checks

    /// November's $400 closed into December's day to day: November ends on plan, with $500 of its $900 to spend, and
    /// December has $900 + $400 = $1,300 to spend, all of it left. It goes one month on: January carries nothing.
    /// Overspent the other way: a $550 concert on 20 Nov takes November to $900 − $1,050 = −$150, and closing it takes
    /// the $150 out of December, leaving $750.
    func leftoverGoesToNextMonth() {
        let h = household()
        let n0 = budget(h.data, nov), d0 = budget(h.data, dec)
        expect(n0.left == 40_000 && n0.yoursToSpend == 90_000, "November before: \(Money.format(n0.left)) left of \(Money.format(n0.yoursToSpend))")
        expect(d0.yoursToSpend == 90_000 && d0.carried == 0, "December before: \(Money.format(d0.yoursToSpend))")

        var d = h.data
        d.closeMonth(nov, leftover: n0.left, to: .nextMonth, label: "December's day to day")
        let n = budget(d, nov), x = budget(d, dec)
        expect(d.isClosed(nov) && n.left == 0 && n.yoursToSpend == 50_000,
               "November closed: \(Money.format(n.left)) left of \(Money.format(n.yoursToSpend))")
        expect(d.budgetBook?.closing(nov) == ClosedMonth(month: nov, leftover: 40_000, destination: "December's day to day"),
               "November's record: \(String(describing: d.budgetBook?.closing(nov)))")
        expect(x.carried == 40_000 && x.yoursToSpend == 130_000 && x.left == 130_000,
               "December gets \(Money.format(40_000)): carried \(Money.format(x.carried)), \(Money.format(x.yoursToSpend)) to spend")
        expect(budget(d, jan).carried == 0, "January carries \(Money.format(budget(d, jan).carried))")

        var o = h.data
        spend(&o, h, Day(2026, 11, 20), "Concert", -55_000, h.fun)
        let over = budget(o, nov).left
        expect(over == -15_000, "November overspent: \(Money.format(over))")
        o.closeMonth(nov, leftover: over, to: .nextMonth, label: "December's day to day")
        let ox = budget(o, dec)
        expect(budget(o, nov).left == 0, "November closed on plan: \(Money.format(budget(o, nov).left))")
        expect(ox.carried == -15_000 && ox.yoursToSpend == 75_000,
               "December gives up \(Money.format(15_000)): carried \(Money.format(ox.carried)), \(Money.format(ox.yoursToSpend)) to spend")
    }

    /// Covering and closing move money, they don't make any. September to January each have $900 to spend, and the pot
    /// holds $100 for each of the five months by January: $4,500 + $500 = $5,000. Each way of covering or closing,
    /// on a fresh copy, leaves that $5,000 as it is, and each close leaves its month with nothing left.
    func nothingIsMadeUp() {
        let h = household()
        func money(_ d: AppData) -> Cents { months.reduce(0) { $0 + budget(d, $1).yoursToSpend } + (pot(d, h.insurance, jan) ?? 0) }
        expect(money(h.data) == 500_000, "before: \(Money.format(money(h.data)))")
        let actions: [(String, (inout AppData) -> Void)] = [
            ("cover December's Groceries from Fun", { $0.cover(h.groceries, amount: 5_000, in: dec, from: .category(h.fun)) }),
            ("cover December's Groceries from next month", { $0.cover(h.groceries, amount: 5_000, in: dec, from: .nextMonth) }),
            ("close November into next month", { $0.closeMonth(nov, leftover: 40_000, to: .nextMonth, label: "December's day to day") }),
            ("close November into December's Fun", { $0.closeMonth(nov, leftover: 40_000, to: .category(h.fun), label: "December's Fun") }),
            ("close November into the pot", { $0.closeMonth(nov, leftover: 40_000, to: .pot(h.insurance), label: "Car insurance") }),
            ("close an overspent November out of December's Groceries", { d in
                d.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 11, 20), payee: "Concert", amount: -55_000,
                                                  categoryID: h.fun))
                d.closeMonth(nov, leftover: -15_000, to: .category(h.groceries), label: "December's Groceries")
            })
        ]
        for (what, action) in actions {
            var d = h.data
            action(&d)
            expect(d.budgetBook?.adjustments.isEmpty == false, "\(what): nothing recorded")
            expect(money(d) == 500_000, "\(what): \(Money.format(money(d)))")
            if d.isClosed(nov) { expect(budget(d, nov).left == 0, "\(what): November left \(Money.format(budget(d, nov).left))") }
        }
    }

    /// A pot counts its plan from the first month with any transaction in it at all, not from its own first one. Car
    /// insurance has nothing spent from it; the household starts with September's rent, so by December it holds
    /// $100 × 4 = $400. A $25 grocery shop on 20 Aug, in another category, starts it in August: $500.
    func potStartsAtTheFirstTransaction() {
        let h = household()
        expect(pot(h.data, h.insurance, dec) == 40_000, "from September: \(pot(h.data, h.insurance, dec).map { Money.format($0) } ?? "no pot")")
        var d = h.data
        spend(&d, h, Day(2026, 8, 20), "Grocer", -2_500, h.groceries)
        expect(pot(d, h.insurance, dec) == 50_000, "from August: \(pot(d, h.insurance, dec).map { Money.format($0) } ?? "no pot")")
        expect(pot(d, h.insurance, aug) == 10_000, "August alone: \(pot(d, h.insurance, aug).map { Money.format($0) } ?? "no pot")")
    }

    /// Merging carries what closing and covering moved into a category's plan. November's $400 closed into December's
    /// Fun takes it to $200 + $400 = $600, and $50 covered from January's Fun to $650, leaving January's at $150.
    /// Fun merged into Groceries: December's Groceries plans $600 + $650 = $1,250 and January's $600 + $150 = $750,
    /// what's yours to spend in each month stays as it was, and nothing refers to Fun any more.
    func mergingCarriesWhatMoved() {
        let h = household()
        var d = h.data
        d.closeMonth(nov, leftover: 40_000, to: .category(h.fun), label: "December's Fun")
        d.cover(h.fun, amount: 5_000, in: dec, from: .nextMonth)
        expect(plan(d, h.fun, dec) == 65_000 && plan(d, h.fun, jan) == 15_000,
               "Fun before: \(plan(d, h.fun, dec) ?? -1) and \(plan(d, h.fun, jan) ?? -1)")
        let yours = months.map { budget(d, $0).yoursToSpend }
        expect(yours == [90_000, 90_000, 50_000, 135_000, 85_000], "yours to spend before: \(yours)")

        d.mergeCategory(h.fun, into: h.groceries)
        expect(plan(d, h.groceries, dec) == 125_000,
               "December's Groceries: \(plan(d, h.groceries, dec).map { Money.format($0) } ?? "none"), not \(Money.format(125_000))")
        expect(plan(d, h.groceries, jan) == 75_000,
               "January's Groceries: \(plan(d, h.groceries, jan).map { Money.format($0) } ?? "none"), not \(Money.format(75_000))")
        expect(months.map { budget(d, $0).yoursToSpend } == yours, "yours to spend after: \(months.map { budget(d, $0).yoursToSpend })")
        expect(d.category(h.fun) == nil && !d.budgetMentions(h.fun) && d.budgetMentions(h.groceries), "the book points at Groceries")
    }

    /// Renaming categories changes no figure. With October's Groceries covered $50 from Fun, November closed into the
    /// pot and $30 of December's Fun covered from January, Groceries renamed Food and Car insurance renamed Car (as
    /// Settings › Categories renames one) leave every month's plans, spending, places and sums, and the pot, as they
    /// were.
    func renameChangesNothing() {
        struct Figures: Equatable {
            var yoursToSpend, carried, left: Cents
            var planned, spent: [UUID: Cents]
            var kinds: [UUID: BudgetKind]
            var pots: [UUID: Cents]
        }
        func figures(_ d: AppData) -> [Figures] {
            months.map { m in
                let b = budget(d, m)
                return Figures(yoursToSpend: b.yoursToSpend, carried: b.carried, left: b.left,
                               planned: Dictionary(uniqueKeysWithValues: b.allNodes.map { ($0.id, $0.ownPlanned) }),
                               spent: Dictionary(uniqueKeysWithValues: b.allNodes.map { ($0.id, $0.ownSpent) }),
                               kinds: Dictionary(uniqueKeysWithValues: b.allNodes.map { ($0.id, $0.kind) }),
                               pots: Dictionary(uniqueKeysWithValues: BudgetEngine.pots(d, projection: forecast(d), month: m).map { ($0.id, $0.balance) }))
            }
        }
        let h = household()
        var d = h.data
        d.cover(h.groceries, amount: 5_000, in: oct, from: .category(h.fun))
        d.closeMonth(nov, leftover: budget(d, nov).left, to: .pot(h.insurance), label: "Car insurance")
        d.cover(h.fun, amount: 3_000, in: dec, from: .nextMonth)
        let before = figures(d), book = d.budgetBook
        expect(before.count == months.count && before[3].pots[h.insurance] == 80_000,
               "the pot holds \(Money.format(80_000)) in December: \(before.count == months.count ? before[3].pots[h.insurance] ?? -1 : -1)")

        for (id, name) in [(h.groceries, "Food"), (h.insurance, "Car")] {
            if let i = d.categories.firstIndex(where: { $0.id == id }) { d.categories[i].name = name }
        }
        d.normalizeCategories()
        expect(d.category(h.groceries)?.name == "Food" && d.category(h.insurance)?.group == "Car", "renamed")
        expect(figures(d) == before, "a rename moved a figure")
        expect(d.budgetBook == book, "a rename changed the book")
    }

    /// A refund that comes the month after the purchase counts in the month it arrives. November closed into December;
    /// then $80 of November's groceries comes back on 3 Dec. November stays closed on plan with its $500 spent;
    /// December's Groceries shows −$80 spent, and December has $1,300 + $80 = $1,380 left.
    func refundNextMonthCountsWhenItArrives() {
        let h = household()
        var d = h.data
        d.closeMonth(nov, leftover: 40_000, to: .nextMonth, label: "December's day to day")
        spend(&d, h, Day(2026, 12, 3), "Grocer refund", 8_000, h.groceries)
        let n = budget(d, nov), x = budget(d, dec)
        expect(n.left == 0 && spent(d, h.groceries, nov) == 50_000, "November: \(Money.format(n.left)) left")
        expect(spent(d, h.groceries, dec) == -8_000, "December's Groceries: \(spent(d, h.groceries, dec).map { Money.format($0) } ?? "none")")
        expect(x.left == 138_000, "December left: \(Money.format(x.left)), not \(Money.format(138_000))")
    }

    // MARK: - Known differences

    /// A purchase imported into a closed month comes off the first month still open (#229). November closed, its $400
    /// into December's day to day. Then a statement brings an $80 grocery shop from 28 Nov, filed under Groceries.
    /// November's Groceries shows $580 spent, but November stays closed on plan with its record as it was ($400 went
    /// to December), and says $80 changed since (`sinceClosing`). December carries $400 − $80 = $320 and has $1,220 to
    /// spend. A late $40 refund the same way: December carries $440. Either way the five months' money stays $5,000.
    ///
    /// With October closed too, an $80 October purchase passes on through November to December the same way. And
    /// October closed, then the $80 October purchase while November is still open: November gets it ($320 left), and
    /// once November is closed with that $320, nothing has changed in it since.
    func latePurchaseInAClosedMonth() {
        let h = household()
        func money(_ d: AppData) -> Cents { months.reduce(0) { $0 + budget(d, $1).yoursToSpend } + (pot(d, h.insurance, jan) ?? 0) }
        var d = h.data
        d.closeMonth(nov, leftover: 40_000, to: .nextMonth, label: "December's day to day")
        func imported(_ d: inout AppData, _ on: Day, _ amount: Cents, _ text: String) {
            var row = ParsedRow(accountText: "Chequing", date: on, description: text, amount: amount)
            row.accountID = h.chequing
            _ = Importer.apply([row], fileName: "made-up.csv", to: &d, today: today)
            if let t = d.transactions.first(where: { $0.date == on && $0.amount == amount }) {
                d.file(t.id, under: h.groceries)
            } else { expect(false, "the \(Money.format(amount)) row was imported") }
        }
        var late = d
        imported(&late, Day(2026, 11, 28), -8_000, "GROCER 228")
        let n = budget(late, nov), x = budget(late, dec)
        expect(spent(late, h.groceries, nov) == 58_000, "November's Groceries: \(spent(late, h.groceries, nov) ?? -1)")
        expect(n.left == 0 && n.sinceClosing == -8_000 && late.budgetBook?.closing(nov)?.leftover == 40_000,
               "November: \(Money.format(n.left)) left, \(Money.format(n.sinceClosing)) since closing, closed with \(Money.format(late.budgetBook?.closing(nov)?.leftover ?? 0))")
        expect(late.firstOpenMonth(after: nov) == dec, "first open month after November: \(late.firstOpenMonth(after: nov))")
        expect(x.carried == 32_000 && x.yoursToSpend == 122_000 && x.sinceClosing == 0,
               "December: carried \(Money.format(x.carried)), \(Money.format(x.yoursToSpend)) to spend")
        expect(budget(late, jan).carried == 0, "January carries \(Money.format(budget(late, jan).carried))")
        expect(money(late) == 500_000, "late purchase: \(Money.format(money(late)))")

        var refund = d
        imported(&refund, Day(2026, 11, 28), 4_000, "GROCER RETURN")
        let rn = budget(refund, nov), rx = budget(refund, dec)
        expect(rn.left == 0 && rn.sinceClosing == 4_000 && rx.carried == 44_000,
               "refund: November \(Money.format(rn.left)), \(Money.format(rn.sinceClosing)) since; December carries \(Money.format(rx.carried))")
        expect(money(refund) == 500_000, "late refund: \(Money.format(money(refund)))")

        // October and November both closed into the month after, then a late October purchase.
        var both = h.data
        both.closeMonth(oct, leftover: 40_000, to: .nextMonth, label: "November's day to day")
        both.closeMonth(nov, leftover: budget(both, nov).left, to: .nextMonth, label: "December's day to day")
        expect(both.budgetBook?.closing(nov)?.leftover == 80_000, "November closed with \(Money.format(both.budgetBook?.closing(nov)?.leftover ?? 0))")
        imported(&both, Day(2026, 10, 28), -8_000, "GROCER 228")
        let bo = budget(both, oct), bn = budget(both, nov), bx = budget(both, dec)
        expect(bo.left == 0 && bo.sinceClosing == -8_000 && bn.left == 0 && bn.sinceClosing == -8_000,
               "October \(Money.format(bo.sinceClosing)) and November \(Money.format(bn.sinceClosing)) since closing")
        expect(bx.carried == 72_000, "December carries \(Money.format(bx.carried)), not \(Money.format(72_000))")
        expect(money(both) == 500_000, "both closed: \(Money.format(money(both)))")

        // October closed, the late October purchase while November is open, then November closed.
        var inOrder = h.data
        inOrder.closeMonth(oct, leftover: 40_000, to: .nextMonth, label: "November's day to day")
        imported(&inOrder, Day(2026, 10, 28), -8_000, "GROCER 228")
        let open = budget(inOrder, nov)
        expect(open.left == 72_000 && open.carried == 32_000, "November open: \(Money.format(open.left)) left, carried \(Money.format(open.carried))")
        inOrder.closeMonth(nov, leftover: open.left, to: .nextMonth, label: "December's day to day")
        let io = budget(inOrder, nov), ix = budget(inOrder, dec)
        expect(io.left == 0 && io.sinceClosing == 0, "November closed: \(Money.format(io.sinceClosing)) since closing")
        expect(ix.carried == 72_000 && money(inOrder) == 500_000,
               "December carries \(Money.format(ix.carried)), money \(Money.format(money(inOrder)))")
    }

    /// Closing a month after a later one is closed sends its leftover to the first month still open (#230).
    ///
    /// November closed first, its $400 into December's day to day. Then October, still $400 under plan, closed into
    /// "next month", which the Close sheet now names as December. October's $400 goes straight to December: it carries
    /// $800 and has $1,700 to spend, November is as it was when it closed, and the five months' money stays $5,000.
    /// Into a category the same way: October's $400 into December's Fun takes it to $600.
    func closingOutOfOrder() {
        let h = household()
        func money(_ d: AppData) -> Cents { months.reduce(0) { $0 + budget(d, $1).yoursToSpend } + (pot(d, h.insurance, jan) ?? 0) }
        var d = h.data
        d.closeMonth(nov, leftover: budget(d, nov).left, to: .nextMonth, label: "December's day to day")
        let octLeft = budget(d, oct).left
        expect(octLeft == 40_000 && !d.isClosed(oct), "October before: \(Money.format(octLeft)), open")
        expect(d.firstOpenMonth(after: oct) == dec, "first open month after October: \(d.firstOpenMonth(after: oct))")
        var cat = d
        d.closeMonth(oct, leftover: octLeft, to: .nextMonth, label: "December's day to day")
        let n = budget(d, nov), x = budget(d, dec)
        expect(budget(d, oct).left == 0 && d.isClosed(oct), "October closed on plan")
        expect(n.left == 0 && n.sinceClosing == 0 && n.yoursToSpend == 50_000,
               "November: \(Money.format(n.sinceClosing)) since closing, \(Money.format(n.yoursToSpend)) to spend")
        expect(d.budgetBook?.adjustments.contains { $0.month == nov } == true
               && d.budgetBook?.adjustments.filter { $0.month == nov }.count == 1, "only November's own close is in November")
        expect(x.carried == 80_000 && x.yoursToSpend == 170_000,
               "December: carried \(Money.format(x.carried)), \(Money.format(x.yoursToSpend)) to spend")
        expect(money(d) == 500_000, "money: \(Money.format(money(d)))")

        cat.closeMonth(oct, leftover: octLeft, to: .category(h.fun), label: "December's Fun")
        expect(plan(cat, h.fun, dec) == 60_000 && plan(cat, h.fun, nov) == 20_000 && budget(cat, nov).sinceClosing == 0,
               "Fun: December \(plan(cat, h.fun, dec) ?? -1), November \(plan(cat, h.fun, nov) ?? -1)")
        expect(money(cat) == 500_000, "money into Fun: \(Money.format(money(cat)))")
    }
}

extension MonthCloseChecks: CheckList {
    static var checks: [Check] {
        [
            ("leftoverGoesToNextMonth", { MonthCloseChecks().leftoverGoesToNextMonth() }),
            ("nothingIsMadeUp", { MonthCloseChecks().nothingIsMadeUp() }),
            ("potStartsAtTheFirstTransaction", { MonthCloseChecks().potStartsAtTheFirstTransaction() }),
            ("mergingCarriesWhatMoved", { MonthCloseChecks().mergingCarriesWhatMoved() }),
            ("renameChangesNothing", { MonthCloseChecks().renameChangesNothing() }),
            ("refundNextMonthCountsWhenItArrives", { MonthCloseChecks().refundNextMonthCountsWhenItArrives() }),
            ("latePurchaseInAClosedMonth", { MonthCloseChecks().latePurchaseInAClosedMonth() }),
            ("closingOutOfOrder", { MonthCloseChecks().closingOutOfOrder() }),
        ]
    }
}
