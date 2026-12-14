import Foundation
import FinanceCore

/// Where it went (`WhereItWent.swift`): what came in and went out in a period, by category, against another period,
/// counted as the Budget counts it. Made-up household and amounts.
struct WhereItWentChecks {
    let food = FinanceCore.Category(name: "Food", group: "Food")
    let groceries: FinanceCore.Category, takeout: FinanceCore.Category
    let home = FinanceCore.Category(name: "Home", group: "Home")
    let income = FinanceCore.Category(name: "Income", group: "Income", isIncome: true)
    let salary: FinanceCore.Category
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 7))
    let visa = Account(name: "Visa", kind: .creditCard, balance: -5_000, balanceDate: Day(2026, 12, 7))
    let savings = Account(name: "Savings", kind: .savings, balance: 50_000, balanceDate: Day(2026, 12, 7))
    let december = SpendingPeriod(.month, containing: Day(2026, 12, 7))

    init() {
        groceries = FinanceCore.Category(name: "Groceries", group: "Food", parentID: food.id)
        takeout = FinanceCore.Category(name: "Takeout", group: "Food", parentID: food.id)
        salary = FinanceCore.Category(name: "Salary", group: "Income", isIncome: true, parentID: income.id)
    }

    func tx(_ day: Day, _ payee: String, _ cents: Cents, _ c: FinanceCore.Category? = nil, on a: Account? = nil, transfer: Bool = false)
        -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: (a ?? visa).id, date: day, payee: payee, amount: cents, categoryID: c?.id,
                                isTransfer: transfer, importHash: "made-up|\(payee)|\(day)|\(cents)")
    }

    /// December: pay in, groceries and takeout (one split with a home line, one refund), a card payment and an
    /// unfiled purchase and deposit. November: groceries and takeout.
    func household() -> AppData {
        var d = AppData(accounts: [chequing, visa, savings])
        d.categories = [food, groceries, takeout, home, income, salary]
        var split = tx(Day(2026, 12, 3), "Big Box", -9_000, groceries)
        split.lines = [LineItem(name: "Shelf", amount: 2_500, categoryID: home.id)]
        d.transactions = [
            tx(Day(2026, 12, 1), "Made-up Employer", 300_000, salary, on: chequing),
            tx(Day(2026, 12, 2), "Corner Grocer", -12_000, groceries),
            split,
            tx(Day(2026, 12, 4), "Noodle Bar", -4_500, takeout),
            tx(Day(2026, 12, 5), "Corner Grocer", 1_000, groceries),
            tx(Day(2026, 12, 6), "Card payment", -20_000, on: chequing, transfer: true),
            tx(Day(2026, 12, 6), "Card payment", 20_000, transfer: true),
            tx(Day(2026, 12, 6), "Mystery shop", -700),
            tx(Day(2026, 12, 6), "Cash deposit", 5_000, on: chequing),
            tx(Day(2026, 11, 30), "Corner Grocer", -15_000, groceries),
            tx(Day(2026, 11, 14), "Noodle Bar", -4_500, takeout),
            tx(Day(2025, 12, 20), "Corner Grocer", -11_000, groceries),
        ]
        return d
    }

    /// Totals by category: a parent adds up what's inside it, a split line counts under its own category, a refund
    /// comes off its category, a transfer between accounts counts as nothing, and unfiled money sits on its own row.
    func totalsByCategory() {
        let w = WhereItWent(household(), period: december, comparedWith: nil)
        guard let f = w.out.first(where: { $0.name == "Food" }) else { expect(false, "\(w.out.map(\.name))"); return }
        expect(f.amount == 12_000 + 6_500 + 4_500 - 1_000 && f.compared == nil, "food \(f.amount)")
        expect(f.children.map(\.name) == ["Groceries", "Takeout"] && f.children[0].amount == 17_500, "\(f.children.map(\.amount))")
        expect(w.out.map(\.name) == ["Food", "Home", "Not filed yet"] && w.out[1].amount == 2_500 && w.out[2].amount == 700,
               "\(w.out.map { "\($0.name) \($0.amount)" })")
        expect(w.in.map(\.name) == ["Income", "Not filed yet"] && w.in[0].amount == 300_000 && w.in[1].amount == 5_000,
               "\(w.in.map { "\($0.name) \($0.amount)" })")
        expect(w.moneyOut.amount == 25_200 && w.moneyIn.amount == 305_000, "\(w.moneyOut) \(w.moneyIn)")
    }

    /// Money is conserved: in less out is what every counted transaction adds up to, and each row's list adds up to it.
    func conserved() {
        let d = household()
        let w = WhereItWent(d, period: december, comparedWith: SpendingPeriod(.month, containing: Day(2026, 11, 1)))
        let net = d.transactions.filter { december.contains($0.date) && !$0.isTransfer }.reduce(0) { $0 + $1.amount }
        expect(w.moneyIn.amount - w.moneyOut.amount == net, "\(w.moneyIn.amount) − \(w.moneyOut.amount) vs \(net)")
        for (rows, isIn) in [(w.out, false), (w.in, true)] {
            for r in rows + rows.flatMap(\.children) {
                let sum = WhereItWent.entries(d, period: december, row: r, moneyIn: isIn).reduce(0) { $0 + $1.amount }
                expect(sum == (isIn ? r.amount : -r.amount), "\(r.name): \(sum) vs \(r.amount)")
            }
        }
    }

    /// The list under a row is newest first, with a split line named; what isn't filed is split by direction.
    func drillDown() {
        let d = household()
        let w = WhereItWent(d, period: december, comparedWith: nil)
        let groceries = w.out[0].children[0]
        let list = WhereItWent.entries(d, period: december, row: groceries, moneyIn: false)
        expect(list.map(\.date) == [Day(2026, 12, 5), Day(2026, 12, 3), Day(2026, 12, 2)], "\(list.map(\.date))")
        let home = WhereItWent.entries(d, period: december, row: w.out[1], moneyIn: false)
        expect(home.count == 1 && home[0].line == "Shelf" && home[0].amount == -2_500, "\(home)")
        expect(WhereItWent.entries(d, period: december, row: w.out[2], moneyIn: false).map(\.payee) == ["Mystery shop"])
        expect(WhereItWent.entries(d, period: december, row: w.in[1], moneyIn: true).map(\.payee) == ["Cash deposit"])
    }

    /// A receipt with two lines in one category is two rows in the list but one transaction; on every row the count
    /// is the distinct transactions its rows open, each in the period, and never more than the rows.
    func countsTransactions() {
        var d = household()
        var receipt = tx(Day(2026, 12, 4), "Corner Grocer", -9_000, groceries)
        receipt.lines = [LineItem(name: "Milk", amount: 1_000, categoryID: groceries.id)]
        d.transactions.append(receipt)
        let w = WhereItWent(d, period: december, comparedWith: nil)
        let list = WhereItWent.entries(d, period: december, row: w.out[0].children[0], moneyIn: false)
        expect(list.count == 5 && WhereItWent.transactionCount(list) == 4, "\(list.count) rows")
        for (rows, isIn) in [(w.out, false), (w.in, true)] {
            for r in rows + rows.flatMap(\.children) {
                let list = WhereItWent.entries(d, period: december, row: r, moneyIn: isIn)
                let opened = d.transactions.filter { t in list.contains { $0.transactionID == t.id } }
                expect(WhereItWent.transactionCount(list) == opened.count && opened.count <= list.count
                       && opened.allSatisfy { december.contains($0.date) }, "\(r.name)")
            }
        }
    }

    /// Against last month and the same month a year earlier; a category only in the other period still shows.
    func comparesPeriods() {
        let d = household()
        let last = WhereItWent(d, period: december, comparedWith: Comparison.previous.period(for: december))
        let food = last.out[0]
        expect(food.compared == 19_500 && food.children[0].compared == 15_000 && food.children[1].compared == 4_500, "\(food)")
        expect(last.moneyOut.compared == 19_500 && last.moneyIn.compared == 0)
        expect(SpendingChange(food.amount, comparedWith: food.compared) == .more(2_500))
        let year = WhereItWent(d, period: december, comparedWith: Comparison.yearEarlier.period(for: december))
        expect(year.compared == SpendingPeriod(.month, containing: Day(2025, 12, 31)) && year.out[0].children[0].compared == 11_000)
        let november = WhereItWent(d, period: SpendingPeriod(.month, containing: Day(2026, 11, 2)), comparedWith: december)
        expect(november.out.map(\.name) == ["Food", "Home", "Not filed yet"] && november.out[1].amount == 0
               && november.out[1].compared == 2_500, "\(november.out.map { "\($0.name) \($0.amount)" })")
        let wholeYear = WhereItWent(d, period: SpendingPeriod(.year, containing: Day(2026, 6, 1)), comparedWith: nil)
        expect(wholeYear.out[0].amount == 22_000 + 19_500, "the year adds both months: \(wholeYear.out[0].amount)")
    }

    /// Periods step across year ends and leap days; a year has no "same month last year" and compares to the year before.
    func periods() {
        let jan = SpendingPeriod(.month, containing: Day(2026, 1, 31))
        expect(jan.moved(by: -1).first == Day(2025, 12, 1) && jan.moved(by: -1).last == Day(2025, 12, 31))
        let feb = SpendingPeriod(.month, containing: Day(2028, 2, 10))
        expect(feb.last == Day(2028, 2, 29) && feb.yearEarlier.last == Day(2027, 2, 28))
        let y = SpendingPeriod(.year, containing: Day(2026, 12, 31))
        expect(y.first == Day(2026, 1, 1) && y.last == Day(2026, 12, 31) && Comparison.yearEarlier.period(for: y) == nil
               && Comparison.previous.period(for: y)?.first == Day(2025, 1, 1))
        expect(SpendingChange(5_000, comparedWith: 5_050) == .aboutTheSame && SpendingChange(5_000, comparedWith: 0) == .new
               && SpendingChange(3_000, comparedWith: 5_000) == .less(2_000) && SpendingChange(0, comparedWith: nil) == .none)
    }

    /// Counted as the Budget counts it: each top-level category's spending in a past month matches the Budget's.
    func matchesBudget() {
        let today = Day(2026, 12, 7)
        let d = Demo.make(today: today)
        let p = ProjectionEngine.project(d, today: today)
        let october = SpendingPeriod(.month, containing: Day(2026, 10, 1))
        let b = BudgetEngine.month(d, projection: p, month: october.first)
        let w = WhereItWent(d, period: october, comparedWith: nil)
        expect(!w.out.isEmpty)
        for g in b.groups where g.spent != 0 {
            let row = w.out.first { $0.id == g.id.uuidString }
            expect(row?.amount == g.spent, "\(g.category.name): \(row?.amount ?? -1) vs Budget \(g.spent)")
        }
    }

    /// A purchase and its refund still show their category, at $0, and its list has both; three levels nest.
    func cancelledOutStays() {
        var d = household()
        let usage = FinanceCore.Category(name: "Usage", group: "Food", parentID: groceries.id)
        d.categories.append(usage)
        d.transactions = [tx(Day(2026, 12, 2), "Corner Grocer", -2_000, groceries), tx(Day(2026, 12, 3), "Corner Grocer", 2_000, groceries),
                          tx(Day(2026, 12, 4), "Noodle Bar", -1_000, takeout), tx(Day(2026, 12, 5), "Meter", -500, usage)]
        let w = WhereItWent(d, period: december, comparedWith: nil)
        guard let f = w.out.first, f.name == "Food" else { expect(false, "\(w.out.map(\.name))"); return }
        expect(f.amount == 1_500 && f.categoryIDs == [groceries.id, takeout.id, usage.id], "\(f.amount)")
        expect(WhereItWent.entries(d, period: december, row: f, moneyIn: false).count == 4)
        let g = f.children.first { $0.name == "Groceries" }
        expect(g?.amount == 500 && g?.children.map(\.name) == ["Usage", "Groceries, general"]
               && g?.children.last?.amount == 0, "\(String(describing: g))")
    }

    /// An empty file: nothing in, nothing out, no rows.
    func emptyFile() {
        let w = WhereItWent(AppData(), period: december, comparedWith: december.moved(by: -1))
        expect(w.out.isEmpty && w.in.isEmpty && w.moneyIn.amount == 0 && w.moneyIn.compared == 0 && w.moneyOut.amount == 0)
    }
}

extension WhereItWentChecks: CheckList {
    static var checks: [Check] {
        [
            ("totalsByCategory", { WhereItWentChecks().totalsByCategory() }),
            ("conserved", { WhereItWentChecks().conserved() }),
            ("drillDown", { WhereItWentChecks().drillDown() }),
            ("countsTransactions", { WhereItWentChecks().countsTransactions() }),
            ("comparesPeriods", { WhereItWentChecks().comparesPeriods() }),
            ("periods", { WhereItWentChecks().periods() }),
            ("matchesBudget", { WhereItWentChecks().matchesBudget() }),
            ("cancelledOutStays", { WhereItWentChecks().cancelledOutStays() }),
            ("emptyFile", { WhereItWentChecks().emptyFile() }),
        ]
    }
}
