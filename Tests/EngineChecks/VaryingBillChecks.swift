import Foundation
import FinanceCore

/// A bill found in the statements whose amount varies is a bill, not an allowance for everyday spending (issue #57).
struct VaryingBillChecks {
    let today = Day(2026, 12, 9)
    /// What the made-up hydro bill came to, June to November: the middle of them is $100.
    static let paid: [Cents] = [8_000, 11_000, 9_500, 10_000, 9_000, 18_000]

    /// The Budget checks' household with no day-to-day plans yet, and six hydro bills paid on the 23rd.
    func household(hydroUnder category: (BudgetPlanChecks.Household) -> UUID? = { _ in nil }) -> BudgetPlanChecks.Household {
        var h = BudgetPlanChecks().household()
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        for (month, amount) in zip(6...11, Self.paid) {
            h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, month, 23), payee: "PRAIRIE HYDRO",
                                                   amount: -amount, categoryID: category(h)))
        }
        return h
    }

    func find(_ name: String, in data: AppData) -> RegularItem? {
        let item = RegularItems.find(in: data).first { $0.name.lowercased().contains(name) }
        expect(item != nil, "\(name) isn't found")
        return item
    }

    func forecast(_ r: RecurringRule, _ d: AppData) -> Int {
        ProjectionEngine.project(d, today: today).items.filter { $0.source == .rule(r.id) }.count
    }

    /// It stays in the forecast when day-to-day spending is planned, and is pointed out when it comes in high,
    /// with no category or one the Budget plans day to day.
    func staysABill() {
        for filed in [false, true] {
            let label = filed ? "filed under Groceries" : "no category"
            var h = household { filed ? $0.groceries : nil }
            guard let found = find("hydro", in: h.data) else { continue }
            let r = h.data.schedule(found)
            expect(!r.isEstimate && r.amountVaries == true && r.amount == .fixed(10_000), "\(label): \(r.isEstimate) \(r.amount)")
            let before = forecast(r, h.data)
            var planned = h.data
            planned.setPlan(h.groceries, to: 60_000, month: today, onlyThisMonth: false)
            let p = ProjectionEngine.project(planned, today: today)
            expect(p.budgetSpending?.replaced.isEmpty == true, "\(label): the budget stands in for \(p.budgetSpending?.replaced.count ?? -1) items")
            let after = forecast(r, planned)
            expect(before > 0 && after == before, "\(label): \(before) hydro payments forecast, \(after) once Groceries is planned")
            // As the Bills card asks for them: only what's under a fixed category, or has none.
            let november = BudgetEngine.month(h.data, projection: ProjectionEngine.project(h.data, today: today), month: Day(2026, 11, 1))
            let over = BudgetEngine.billsOver(h.data, month: november.month, categories: november.fixedCategories).first { $0.ruleID == r.id }
            expect(over?.paid == 18_000 && over?.expected == 10_000, "\(label): paid $180 against $100, not pointed out")
        }
    }

    /// The next one is still matched roughly, as its amount is only about right.
    func matchesRoughly() {
        var h = household()
        guard let found = find("hydro", in: h.data) else { return }
        let r = h.data.schedule(found)
        var row = ParsedRow(accountText: "", date: Day(2026, 12, 23), description: "PRAIRIE HYDRO", amount: -12_650)
        row.accountID = h.chequing
        let out = Importer.apply([row], fileName: "december.csv", to: &h.data, today: Day(2026, 12, 24))
        let t = h.data.transactions.last
        expect(out.record.matched == 1 && t?.ruleID == r.id && t?.fulfills == Day(2026, 12, 23), "December's $126.50 isn't matched to the $100 bill")
    }

    /// A shop every week on the same day, for a different amount each time, is everyday spending: it's still an
    /// estimate, so Groceries stays day to day and its plan stands in for it rather than adding to it.
    func weeklyShopIsSpending() {
        var h = BudgetPlanChecks().household()
        for i in h.data.categories.indices { h.data.categories[i].monthlyBudget = 0 }
        for (n, a) in [14_210, 15_875, 13_340, 16_020, 14_990, 15_560, 14_115, 15_230].enumerated() {
            h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 10, 10).adding(days: 7 * n), payee: "VALLEY GROCER",
                                                   amount: -a, categoryID: h.groceries))
        }
        guard let found = find("valley", in: h.data) else { return }
        let r = h.data.schedule(found)
        expect(found.varies && r.isEstimate, "weekly shop: varies \(found.varies), estimate \(r.isEstimate)")
        let b = BudgetEngine.month(h.data, projection: ProjectionEngine.project(h.data, today: today), month: today)
        expect(b.allNodes.first { $0.id == h.groceries }?.kind == .dayToDay, "Groceries became a fixed cost")
        h.data.setPlan(h.groceries, to: 65_000, month: today, onlyThisMonth: false)
        expect(ProjectionEngine.project(h.data, today: today).budgetSpending?.replaced == [r.id], "the plan doesn't stand in for the shop")
    }

    /// A file saved when varying bills were scheduled as estimates: the finder's are made bills once, and an
    /// allowance somebody made themselves is left alone.
    func olderFile() {
        var h = household()
        guard let found = find("hydro", in: h.data) else { return }
        let r = h.data.schedule(found)
        let i = h.data.rules.firstIndex { $0.id == r.id }!
        h.data.rules[i].isEstimate = true
        h.data.rules[i].amountVaries = nil
        let allowance = RecurringRule(name: "Eating out", direction: .expense, amount: .fixed(20_000),
                                      schedule: Schedule(.monthly(.day(1)), start: Day(2026, 9, 1)), accountID: h.chequing,
                                      matchText: ["bistro"], isEstimate: true)
        h.data.rules.append(allowance)
        for month in 9...11 {
            var t = Transaction(accountID: h.chequing, date: Day(2026, month, 1), payee: "CORNER BISTRO", amount: -19_000)
            t.settle(.init(key: allowance.id, nominal: Day(2026, month, 1)))
            h.data.transactions.append(t)
        }
        h.data.version = 3
        expect(h.data.bringUpToDate(today: today))
        expect(h.data.rules[i].isEstimate == false && h.data.rules[i].amountVaries == true, "the found bill is still an estimate")
        expect(h.data.rule(allowance.id) == allowance, "the allowance changed")
        // Said to be an estimate after that, it stays one.
        h.data.rules[i].isEstimate = true
        _ = h.data.bringUpToDate(today: today)
        expect(h.data.rules[i].isEstimate, "changed back on the next opening")
    }

    /// An estimate given a bill breakdown is a bill from then on.
    func breakdownMakesABill() {
        var r = RecurringRule(name: "Hydro", direction: .expense, amount: .fixed(10_000),
                              schedule: Schedule(.monthly(.day(23)), start: Day(2026, 6, 23)), accountID: UUID(), isEstimate: true)
        r.setUpBill(BillTemplate(lines: [BillLine(name: "Hydro", basis: .fixed, fixed: 10_000)]))
        expect(!r.isEstimate && r.amountVaries == true && r.hasBill)
    }
}

extension VaryingBillChecks: CheckList {
    static var checks: [Check] {
        [
            ("staysABill", { VaryingBillChecks().staysABill() }),
            ("matchesRoughly", { VaryingBillChecks().matchesRoughly() }),
            ("weeklyShopIsSpending", { VaryingBillChecks().weeklyShopIsSpending() }),
            ("olderFile", { VaryingBillChecks().olderFile() }),
            ("breakdownMakesABill", { VaryingBillChecks().breakdownMakesABill() }),
        ]
    }
}
