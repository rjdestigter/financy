import Foundation
import FinanceCore

/// Which money the Budget counts. A category's figure, the list under it, its past months, its pot and the spending
/// with no category all have to leave out the same things: the mortgage account's own side of a payment, and money a
/// scheduled transfer moves into savings.
struct BudgetCountsChecks {
    let today = Day(2026, 12, 9)
    let nov = Day(2026, 11, 1)

    private func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today) }
    private func pot(_ d: AppData, _ id: UUID) -> BudgetPot? {
        BudgetEngine.pots(d, projection: project(d), month: today).first { $0.id == id }
    }
    private func node(_ b: BudgetMonth, _ id: UUID) -> BudgetNode? { b.allNodes.first { $0.id == id } }

    /// What's on the mortgage account is the other side of a payment that already counted where the money left.
    func mortgageSideIsLeftOut() {
        var h = BudgetPlanChecks().household()
        let before = h.data
        let loan = Account(name: "Mortgage", kind: .mortgage, balance: -30_000_000, balanceDate: today)
        h.data.accounts.append(loan)
        func t(_ d: Day, _ amount: Cents, _ c: UUID?) -> Transaction {
            Transaction(accountID: loan.id, date: d, payee: "Loan", amount: amount, categoryID: c)
        }
        h.data.transactions += [t(Day(2026, 8, 4), -70_000, h.insurance), t(Day(2026, 11, 4), -70_000, h.insurance),
                                t(Day(2026, 12, 4), -70_000, h.insurance), t(Day(2026, 12, 4), -20_000, nil)]
        let p = project(h.data)
        let b = BudgetEngine.month(h.data, projection: p, month: today)
        expect(node(b, h.insurance)?.ownSpent == 0, "\(String(describing: node(b, h.insurance)?.ownSpent))")
        expect(b.uncategorizedSpent == 3_000, "\(b.uncategorizedSpent)")
        for m in [nov, today] {
            expect(BudgetEngine.entries(h.data, projection: p, month: m, categories: [h.insurance]).isEmpty, "\(m)")
        }
        // Not spent from the pot, and August doesn't start it any earlier.
        expect(pot(h.data, h.insurance)?.balance == 40_000 && pot(before, h.insurance)?.balance == 40_000,
               "\(String(describing: pot(h.data, h.insurance)?.balance))")
        let past = BudgetEngine.history(h.data, categories: [h.insurance], before: today, today: today).months
        expect(past.map(\.month) == [Day(2026, 9, 1), Day(2026, 10, 1), nov] && past.allSatisfy { $0.spent == 0 }, "\(past)")
        expect(BudgetEngine.unfiled(h.data, month: today).map(\.transaction.id)
               == BudgetEngine.unfiled(before, month: today).map(\.transaction.id))
    }

    /// Money a scheduled transfer moves into savings is set aside, whatever it's filed under: one line, once it's
    /// moved or while it's still to come, and never spending.
    func savingsTransferIsSetAside() {
        var h = BudgetPlanChecks().household()
        guard let i = h.data.rules.firstIndex(where: { $0.name == "To savings" }) else { return expect(false, "no transfer") }
        h.data.rules[i].categoryID = h.insurance
        let rule = h.data.rules[i], due = Day(2026, 12, 21)
        func listed(_ d: AppData) -> [BudgetEntry] {
            BudgetEngine.entries(d, projection: project(d), month: today, categories: [h.insurance])
        }
        // Still to come.
        var b = BudgetEngine.month(h.data, projection: project(h.data), month: today)
        expect(b.savings.count == 1 && b.savings.first?.done == false && b.savingsTotal == 50_000, "\(b.savings)")
        expect(node(b, h.insurance)?.ownScheduled == 0 && listed(h.data).isEmpty, "\(listed(h.data))")

        // Moved: one line, with only the side it left recorded or with both.
        func moved(_ category: UUID?, bothSides: Bool) -> AppData {
            var d = h.data
            for (account, amount) in [(h.chequing, -50_000), (h.savings, 50_000)].prefix(bothSides ? 2 : 1) {
                d.transactions.append(Transaction(accountID: account, date: Day(2026, 12, 8), payee: "To savings", amount: amount,
                                                  categoryID: category, ruleID: rule.id, fulfills: due))
            }
            return d
        }
        for bothSides in [false, true] {
            let filed = moved(h.insurance, bothSides: bothSides)
            b = BudgetEngine.month(filed, projection: project(filed), month: today)
            expect(b.savings.count == 1 && b.savings.first?.done == true && b.savingsTotal == 50_000, "\(b.savings)")
            expect(node(b, h.insurance)?.ownSpent == 0 && node(b, h.insurance)?.ownScheduled == 0)
            expect(listed(filed).isEmpty, "\(listed(filed))")
            expect(pot(filed, h.insurance)?.balance == 40_000 && pot(filed, h.insurance)?.spentThisMonth == 0)
        }

        // With no category, it isn't spending waiting for one.
        let open = moved(nil, bothSides: true)
        b = BudgetEngine.month(open, projection: project(open), month: today)
        expect(b.uncategorizedSpent == 3_000, "\(b.uncategorizedSpent)")
        let unfiled = BudgetEngine.unfiled(open, month: today)
        expect(unfiled.count == 1 && unfiled.first?.amount == 3_000, "\(unfiled.map(\.transaction.payee))")
    }

    /// Past months, and a pot with no start of its own, go back to the first transaction there is, even one that
    /// isn't spending or is too long ago to show. Past months start at the first full month (#208): a first
    /// transaction on Aug 21 leaves August out, as September is over; one on Aug 1 keeps it.
    func historyStartsAtFirstTransaction() {
        var h = BudgetPlanChecks().household()
        guard let rule = h.data.rules.first(where: { $0.name == "To savings" }) else { return expect(false, "no transfer") }
        func starting(_ day: Day) -> AppData {
            var d = h.data
            d.transactions.append(Transaction(accountID: h.chequing, date: day, payee: "To savings", amount: -50_000,
                                              categoryID: h.groceries, ruleID: rule.id, fulfills: day))
            return d
        }
        let early = starting(Day(2026, 8, 21))
        let late = BudgetEngine.history(early, categories: [h.groceries], before: today, today: today).months
        expect(late.map(\.spent) == [58_000, 62_000, 55_000], "\(late)")
        let past = BudgetEngine.history(starting(Day(2026, 8, 1)), categories: [h.groceries], before: today, today: today).months
        expect(past.first?.month == Day(2026, 8, 1) && past.map(\.spent) == [0, 58_000, 62_000, 55_000], "\(past)")
        // August through December at $100: a pot still starts at the first transaction's month.
        expect(pot(early, h.insurance)?.balance == 50_000, "\(String(describing: pot(early, h.insurance)?.balance))")

        // Something from before the months shown: every one of them is there, the empty ones too.
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2025, 6, 3), payee: "Corner Market", amount: -9_000,
                                               categoryID: h.groceries))
        let year = BudgetEngine.history(h.data, categories: [h.groceries], before: today, today: today).months
        expect(year.count == 12 && year.first?.month == Day(2025, 12, 1) && year.reduce(0) { $0 + $1.spent } == 175_000, "\(year)")
        // Nothing at all: no months.
        h.data.transactions = []
        expect(BudgetEngine.history(h.data, categories: [h.groceries], before: today, today: today).months.isEmpty)
    }

    /// A pot nobody funds counts what's spent from it, not what's spent in a later month: in November it's still empty.
    func potsStopAtTheMonth() {
        var h = BudgetPlanChecks().household()
        guard let gifts = h.data.addCategory(name: "Gifts", under: nil) else { return expect(false, "no category") }
        h.data.setKind(gifts, .irregular)
        h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 8), payee: "Toy shop", amount: -6_000,
                                               categoryID: gifts))
        expect(pot(h.data, gifts)?.balance == -6_000 && pot(h.data, gifts)?.spentThisMonth == 6_000)
        let november = BudgetEngine.pots(h.data, projection: project(h.data), month: nov)
        let empty = november.first { $0.id == gifts }
        expect(empty?.balance == 0 && empty?.spentThisMonth == 0 && november.contains { $0.id == h.insurance },
               "\(november.map { "\($0.path) \($0.balance)" })")
    }

    /// The list under a category adds up to its figure, for every category of the demo's budget.
    func entriesMatchTheRow() {
        let d = Demo.make(today: today)
        let p = project(d)
        for m in [nov, today, Day(2027, 1, 1)] {
            let nodes = BudgetEngine.month(d, projection: p, month: m).allNodes
            expect(nodes.contains { $0.ownSpent != 0 || $0.ownScheduled != 0 }, "nothing to compare in \(m)")
            for n in nodes {
                let listed = BudgetEngine.entries(d, projection: p, month: m, categories: [n.id])
                let spent = listed.filter { !$0.isScheduled }.reduce(0) { $0 + $1.spent }
                let scheduled = listed.filter(\.isScheduled).reduce(0) { $0 + $1.spent }
                expect(spent == n.ownSpent && scheduled == n.ownScheduled,
                       "\(m) \(n.category.name): listed \(spent) and \(scheduled), not \(n.ownSpent) and \(n.ownScheduled)")
            }
        }
    }
}

/// The bills and fixed payments listed on the Budget screen, one row for each payment however many lines it has, and
/// what's yours to spend until payday.
struct BudgetPaymentChecks {
    let today = Day(2026, 12, 9)

    private func project(_ d: AppData) -> Projection { ProjectionEngine.project(d, today: today) }

    /// A split payment is one row with its fixed lines added. Payments stay apart otherwise: each time a repeating
    /// item comes up, and two to the same payee on the same day.
    func oneRowForEachPayment() {
        var h = BudgetPlanChecks().household()
        var split = Transaction(accountID: h.chequing, date: Day(2026, 12, 4), payee: "Club", amount: -10_000)
        split.lines = [LineItem(name: "Phone", amount: 5_000, categoryID: h.phone),
                       LineItem(name: "Gym", amount: 3_000, categoryID: h.gym),
                       LineItem(name: "Snacks", amount: 2_000, categoryID: h.groceries)]
        h.data.transactions.append(split)
        for amount in [-1_000, -2_000] {
            h.data.transactions.append(Transaction(accountID: h.chequing, date: Day(2026, 12, 6), payee: "Phone case",
                                                   amount: amount, categoryID: h.phone))
        }
        guard let gym = h.data.rules.firstIndex(where: { $0.name == "Gym" }) else { return expect(false, "no gym") }
        h.data.rules[gym].schedule = Schedule(.weekly(weeks: 1, anchor: Day(2026, 12, 10)), start: Day(2026, 12, 10))
        let p = project(h.data)
        let rows = BudgetEngine.fixedPayments(h.data, projection: p, in: BudgetEngine.month(h.data, projection: p, month: today))
        let listed = rows.map { "\($0.date.day) \($0.name) \($0.amount) \($0.isPaid ? "paid" : "to come")" }
        expect(listed == ["4 Club 8000 paid", "5 Phone 8000 paid", "6 Phone case 1000 paid", "6 Phone case 2000 paid",
                          "10 Gym 4500 to come", "17 Gym 4500 to come", "24 Gym 4500 to come", "31 Gym 4500 to come"], "\(listed)")
        expect(Set(rows.map(\.id)).count == rows.count, "\(rows.map(\.id))")
    }

    /// The demo's rows: by date and then name, with the mortgage payment and what comes off each pay on one row each,
    /// adding up to what the fixed categories come to.
    func demoRowsAddUp() {
        let d = Demo.make(today: today)
        let p = project(d)
        func rows(_ m: Day) -> [BudgetPayment] {
            BudgetEngine.fixedPayments(d, projection: p, in: BudgetEngine.month(d, projection: p, month: m))
        }
        for m in [Day(2026, 11, 1), today, Day(2027, 1, 1)] {
            let b = BudgetEngine.month(d, projection: p, month: m), listed = rows(m)
            expect(!listed.isEmpty && zip(listed, listed.dropFirst()).allSatisfy { ($0.date, $0.name) <= ($1.date, $1.name) }, "\(m)")
            let fixed = b.allNodes.filter { $0.kind == .fixed }.reduce(0) { $0 + $1.ownSpent + $1.ownScheduled }
            expect(listed.filter(\.isPaid).reduce(0) { $0 + $1.amount } == b.fixedPaid, "\(m) paid")
            expect(listed.reduce(0) { $0 + $1.amount } == fixed, "\(m) in all")
        }
        let mortgage = d.transactions.first { $0.payee == "Mortgage payment" && $0.date == Day(2026, 12, 1) && $0.isSplit }
        expect((mortgage?.lines?.count ?? 0) > 1, "\(String(describing: mortgage))")
        expect(rows(today).filter { $0.name == "Mortgage payment" }.map(\.amount) == [mortgage.map { -$0.amount }], "\(rows(today))")
        let offPay = rows(today).filter { $0.name.hasPrefix("Off your pay from ") }.map { "\($0.date.day) \($0.name)" }
        expect(offPay == ["15 Off your pay from Payroll RRSP contribution", "15 Off your pay from Prairie Ridge Engineering",
                          "31 Off your pay from Payroll RRSP contribution", "31 Off your pay from Prairie Ridge Engineering"], "\(offPay)")
    }

    /// Until payday, the days' share of what's left for the month, and what's already counted that goes out first.
    func untilPayday() {
        func until(_ d: AppData) -> UntilPayday? {
            let p = project(d)
            return BudgetEngine.untilPayday(d, projection: p, in: BudgetEngine.month(d, projection: p, month: today), today: today)
        }
        func move(_ name: String, to day: Int, in d: inout AppData) {
            guard let i = d.rules.firstIndex(where: { $0.name == name }) else { return expect(false, "no \(name)") }
            d.rules[i].schedule = Schedule(.monthly(.day(day)), start: Day(2026, 9, 1))
        }
        // $2,045 left for 23 days, and the pay is 6 days off. The gym and the transfer are after it.
        var h = BudgetPlanChecks().household()
        var u = until(h.data)
        expect(u?.payday == Day(2026, 12, 15) && u?.pay == 300_000 && u?.days == 6, "\(String(describing: u))")
        expect(u?.toSpend == 53_347 && u?.perDay == 8_891, "\(String(describing: u))")
        expect(u?.goingOut.isEmpty == true && u?.toSavings == 0, "\(String(describing: u))")

        // Before it, largest first, and by date when they're the same. Not what's paid, or due on the day itself.
        move("Gym", to: 11, in: &h.data)
        move("To savings", to: 14, in: &h.data)
        for (name, amount, day) in [("Tablet", 6_000, 14), ("Locker", 4_500, 10), ("Parking", 9_000, 15)] {
            h.data.rules.append(RecurringRule(name: name, direction: .expense, amount: .fixed(amount),
                                              schedule: Schedule(.monthly(.day(day)), start: Day(2026, 12, 1)),
                                              accountID: h.chequing, categoryID: h.gym))
        }
        u = until(h.data)
        expect(u?.goingOut.map(\.name) == ["Tablet", "Locker", "Gym"] && u?.toSavings == 50_000, "\(String(describing: u))")
        // Once the transfer is made, it isn't still to come.
        let transfer = h.data.rules.first { $0.name == "To savings" }
        h.data.transactions.append(Transaction(accountID: h.chequing, date: today, payee: "To savings", amount: -50_000,
                                               ruleID: transfer?.id, fulfills: Day(2026, 12, 14)))
        u = until(h.data)
        expect(u?.goingOut.count == 3 && u?.toSavings == 0, "\(String(describing: u))")

        // Payday tomorrow.
        h = BudgetPlanChecks().household()
        move("Pay", to: 10, in: &h.data)
        u = until(h.data)
        expect(u?.payday == Day(2026, 12, 10) && u?.days == 1 && u?.toSpend == 8_891 && u?.perDay == 8_891, "\(String(describing: u))")
        // Nothing left: nothing to spend, not less than nothing.
        h.data.transactions.append(Transaction(accountID: h.chequing, date: today, payee: "Sofa", amount: -300_000, categoryID: h.fun))
        u = until(h.data)
        expect(u?.days == 1 && u?.toSpend == 0 && u?.perDay == 0, "\(String(describing: u))")
        // No more pay this month.
        move("Pay", to: 5, in: &h.data)
        u = until(h.data)
        expect(u == nil, "\(String(describing: u))")
    }
}

extension BudgetCountsChecks: CheckList {
    static var checks: [Check] {
        [
            ("mortgageSideIsLeftOut", { BudgetCountsChecks().mortgageSideIsLeftOut() }),
            ("savingsTransferIsSetAside", { BudgetCountsChecks().savingsTransferIsSetAside() }),
            ("historyStartsAtFirstTransaction", { BudgetCountsChecks().historyStartsAtFirstTransaction() }),
            ("potsStopAtTheMonth", { BudgetCountsChecks().potsStopAtTheMonth() }),
            ("entriesMatchTheRow", { BudgetCountsChecks().entriesMatchTheRow() }),
        ]
    }
}

extension BudgetPaymentChecks: CheckList {
    static var checks: [Check] {
        [
            ("oneRowForEachPayment", { BudgetPaymentChecks().oneRowForEachPayment() }),
            ("demoRowsAddUp", { BudgetPaymentChecks().demoRowsAddUp() }),
            ("untilPayday", { BudgetPaymentChecks().untilPayday() }),
        ]
    }
}
