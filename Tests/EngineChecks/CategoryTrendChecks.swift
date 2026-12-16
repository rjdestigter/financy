import Foundation
import FinanceCore

/// A category's spending month by month in Where it went (`CategoryTrend.swift`). Made-up household and amounts.
struct CategoryTrendChecks {
    let food = FinanceCore.Category(name: "Food", group: "Food")
    let groceries: FinanceCore.Category, takeout: FinanceCore.Category
    let visa = Account(name: "Visa", kind: .creditCard, balance: -5_000, balanceDate: Day(2026, 12, 7))
    let today = Day(2026, 12, 7)

    init() {
        groceries = FinanceCore.Category(name: "Groceries", group: "Food", parentID: food.id)
        takeout = FinanceCore.Category(name: "Takeout", group: "Food", parentID: food.id)
    }

    func tx(_ day: Day, _ payee: String, _ cents: Cents, _ c: FinanceCore.Category) -> FinanceCore.Transaction {
        FinanceCore.Transaction(accountID: visa.id, date: day, payee: payee, amount: cents, categoryID: c.id,
                                importHash: "made-up|\(payee)|\(day)|\(cents)")
    }

    /// Groceries every month from November 2025 except August 2026, a refund in October, takeout only in September,
    /// something filed under Food itself in July, and $40 of groceries so far in December 2026.
    func household() -> AppData {
        var d = AppData(accounts: [visa])
        d.categories = [food, groceries, takeout]
        var t: [FinanceCore.Transaction] = [tx(Day(2025, 11, 1), "Corner Grocer", -10_000, groceries),
                                            tx(Day(2025, 12, 20), "Corner Grocer", -11_000, groceries)]
        for m in 1...11 where m != 8 { t.append(tx(Day(2026, m, 10), "Corner Grocer", -(10_000 + m * 100), groceries)) }
        t += [tx(Day(2026, 10, 15), "Corner Grocer", 2_500, groceries), tx(Day(2026, 9, 5), "Noodle Bar", -3_000, takeout),
              tx(Day(2026, 7, 4), "Market", -1_200, food), tx(Day(2026, 12, 2), "Corner Grocer", -4_000, groceries)]
        d.transactions = t
        return d
    }

    func trend(_ d: AppData, _ c: FinanceCore.Category, endingIn m: Day? = nil, row: Bool = true) -> CategoryTrend {
        CategoryTrend(d, categories: Set([c.id] + (row ? d.descendants(of: c.id).map(\.id) : [])), endingIn: m ?? today, today: today)
    }

    func spent(_ t: CategoryTrend, _ m: Day) -> Cents? { t.months.first { $0.month == m }?.spent }

    /// Twelve months up to December 2026, one after the other: August, with nothing spent, is there at $0.
    func everyMonthShown() {
        let t = trend(household(), groceries)
        expect(t.months.count == CategoryTrend.monthsShown && t.months.first?.month == Day(2026, 1, 1), "\(t.months.map(\.month))")
        expect(zip(t.months, t.months.dropFirst()).allSatisfy { $0.month.adding(months: 1) == $1.month }, "a gap")
        expect(spent(t, Day(2026, 8, 1)) == 0 && spent(t, Day(2026, 7, 1)) == 10_700, "\(t.months.map(\.spent))")
    }

    /// December 2026 is still going: it's shown as unfinished and left out of the average; December 2025 is beside it.
    func unfinishedMonth() {
        let t = trend(household(), groceries)
        expect(t.months.last == .init(month: Day(2026, 12, 1), spent: 4_000, isUnfinished: true), "\(String(describing: t.months.last))")
        expect(t.months.dropLast().allSatisfy { !$0.isUnfinished })
        let finished = t.months.dropLast().map(\.spent)
        expect(t.average == finished.reduce(0, +) / finished.count, "\(String(describing: t.average))")
        expect(t.yearEarlier == .init(month: Day(2025, 12, 1), spent: 11_000, isUnfinished: false), "\(String(describing: t.yearEarlier))")
    }

    /// A refund comes off its month.
    func refundLowersMonth() {
        expect(spent(trend(household(), groceries), Day(2026, 10, 1)) == 11_000 - 2_500)
    }

    /// The parent adds up what's filed under it and inside it, month by month: Food is Groceries, Takeout and Food itself.
    func parentAddsUp() {
        let d = household()
        let f = trend(d, food), g = trend(d, groceries), k = trend(d, takeout), own = trend(d, food, row: false)
        expect(f.months.map(\.month) == g.months.map(\.month))
        for (i, m) in f.months.enumerated() {
            expect(m.spent == g.months[i].spent + k.months[i].spent + own.months[i].spent, "\(m.month): \(m.spent)")
        }
        expect(spent(f, Day(2026, 9, 1)) == 10_900 + 3_000 && spent(f, Day(2026, 7, 1)) == 10_700 + 1_200)
    }

    /// A finished month as the last: no unfinished month, and only the months there's data for.
    func endingInPastMonth() {
        let t = trend(household(), groceries, endingIn: Day(2026, 6, 18))
        expect(t.months.map(\.month).first == Day(2025, 11, 1) && t.months.last?.month == Day(2026, 6, 1) && t.months.count == 8,
               "\(t.months.map(\.month))")
        expect(t.months.allSatisfy { !$0.isUnfinished } && t.yearEarlier == nil)
        expect(t.average == t.months.reduce(0) { $0 + $1.spent } / 8)
    }

    /// The Where it went row's categories: all of those inside it, or the category alone for its "general" row.
    func rowCategories() {
        let d = household()
        let w = WhereItWent(d, period: SpendingPeriod(.month, containing: Day(2026, 7, 1)), comparedWith: nil)
        guard let f = w.out.first(where: { $0.name == "Food" }), let general = f.children.first(where: \.isGeneral) else {
            expect(false, "\(w.out.map(\.name))"); return
        }
        expect(CategoryTrend.categories(of: f, in: d) == [food.id, groceries.id, takeout.id])
        expect(CategoryTrend.categories(of: general, in: d) == [food.id])
    }

    /// On the demo, every month's bar is what Where it went shows for that month and category.
    func matchesWhereItWent() {
        let d = Demo.make(today: today)
        var trends: [String: CategoryTrend] = [:]
        var compared = 0
        for back in 0..<CategoryTrend.monthsShown {
            let p = SpendingPeriod(.month, containing: today).moved(by: -back)
            let w = WhereItWent(d, period: p, comparedWith: nil)
            for r in everyRow(w.out) where !r.isNotFiled {
                let t = trends[r.id] ?? CategoryTrend(d, categories: CategoryTrend.categories(of: r, in: d), endingIn: today, today: today)
                trends[r.id] = t
                expect(spent(t, p.first) == r.amount, "\(r.name) \(p.name): \(String(describing: spent(t, p.first))) vs \(r.amount)")
                compared += 1
            }
        }
        expect(compared > CategoryTrend.monthsShown, "only \(compared)")
    }

    func everyRow(_ rows: [WhereItWent.Row]) -> [WhereItWent.Row] {
        rows.flatMap { [$0] + everyRow($0.children) }
    }

    func emptyFile() {
        let t = CategoryTrend(AppData(), categories: [food.id], endingIn: today, today: today)
        expect(t.months.isEmpty && t.average == nil && t.yearEarlier == nil)
    }
}

extension CategoryTrendChecks: CheckList {
    static var checks: [Check] {
        [
            ("everyMonthShown", { CategoryTrendChecks().everyMonthShown() }),
            ("unfinishedMonth", { CategoryTrendChecks().unfinishedMonth() }),
            ("refundLowersMonth", { CategoryTrendChecks().refundLowersMonth() }),
            ("parentAddsUp", { CategoryTrendChecks().parentAddsUp() }),
            ("endingInPastMonth", { CategoryTrendChecks().endingInPastMonth() }),
            ("rowCategories", { CategoryTrendChecks().rowCategories() }),
            ("matchesWhereItWent", { CategoryTrendChecks().matchesWhereItWent() }),
            ("emptyFile", { CategoryTrendChecks().emptyFile() }),
        ]
    }
}
