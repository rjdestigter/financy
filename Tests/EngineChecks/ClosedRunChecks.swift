import Foundation
import FinanceCore

/// A long run of closed months on the Budget (#246): the made-up demo household on Mon 7 Dec 2026 with every month from
/// December 2023 to November 2026 closed (36 months), each with nothing left over when it closed, so each passes on
/// all it has left now (`sinceClosing`) to the month after it, and on to December.
///
/// Reading a month costs about the same however many are closed before it, each month gets exactly what the closed
/// month before it passes on whichever order they're read in, and a late purchase in the oldest closed month comes off
/// December and nothing else.
struct ClosedRunChecks {
    let today = Day(2026, 12, 7)
    var dec: Day { today.firstOfMonth }
    /// How many months before December are closed.
    let closedMonths = 36

    func closed(_ d: AppData, through last: Day, count: Int) -> AppData {
        var d = d
        for k in stride(from: count - 1, through: 0, by: -1) {
            d.closeMonth(last.adding(months: -k), leftover: 0, to: .nextMonth, label: "next month's day to day")
        }
        return d
    }
    func household() -> AppData { closed(Demo.make(today: today), through: dec.adding(months: -1), count: closedMonths) }

    /// What came to a month from the closed month before it: its carried, less what covering and closing moved
    /// (`carried(into:)`), with what it passes on itself added back.
    func incoming(_ b: BudgetMonth, _ d: AppData) -> Cents { b.carried + b.sinceClosing - d.carried(into: b.month) }

    // MARK: - Checks

    /// Reading December with 36 closed months before it takes at most 3× as long as with none (it was 26× before). The
    /// two are timed in turns and the fastest of each kept, so a busy Mac slows both alike. The first read after a
    /// change works out the run once; this times the reads after it, as the Budget screen and the forecast make them.
    func readsCostTheSame() {
        let none = Demo.make(today: today), long = household()
        let p0 = ProjectionEngine.project(none, today: today), p36 = ProjectionEngine.project(long, today: today)
        func fastest(_ d: AppData, _ p: Projection, _ best: inout UInt64) {
            let reads = 5, start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<reads { _ = BudgetEngine.month(d, projection: p, month: dec) }
            best = min(best, (DispatchTime.now().uptimeNanoseconds - start) / UInt64(reads))
        }
        var best0 = UInt64.max, best36 = UInt64.max
        for _ in 0..<8 { fastest(none, p0, &best0); fastest(long, p36, &best36) }
        let ratio = Double(best36) / Double(max(best0, 1))
        expect(ratio <= 3, "36 closed months: \(best36 / 1000) µs a read, \(best0 / 1000) µs with none (\(ratio)×)")
    }

    /// Every month from December 2023 to January 2027 gets what the closed month before it passes on, and nothing when
    /// the month before is open, read newest first or oldest first. Also with today on 1 Dec, and on 30 Nov with
    /// November closed early, when the last closed month is today's and depends on the forecast.
    func chainPassesOnInOrder() {
        let d = household()
        // A copy that differs only where the Budget doesn't look, so it starts with nothing worked out.
        var copy = d
        copy.imports.append(ImportRecord(fileName: "made-up.csv"))
        let months = (0...closedMonths + 1).map { dec.adding(months: $0 - closedMonths) }
        for (data, order, day) in [(d, months.reversed(), today), (copy, months, today),
                                   (d, months, Day(2026, 12, 1)), (copy, months.reversed(), Day(2026, 11, 30))] {
            let p = ProjectionEngine.project(data, today: day)
            var read: [Day: BudgetMonth] = [:]
            for m in order { read[m] = BudgetEngine.month(data, projection: p, month: m) }
            for m in months {
                guard let b = read[m] else { continue }
                let before = m.adding(months: -1)
                let expected = data.isClosed(before) ? read[before]?.sinceClosing ?? 0 : 0
                expect(incoming(b, data) == expected,
                       "today \(day), \(m): \(Money.format(incoming(b, data))) came in, not \(Money.format(expected))")
                if data.isClosed(m) { expect(b.left == 0, "today \(day), \(m) closed: \(Money.format(b.left)) left") }
            }
        }
        expect(BudgetEngine.month(d, projection: ProjectionEngine.project(d, today: today), month: dec).carried
               == BudgetEngine.month(copy, projection: ProjectionEngine.project(copy, today: today), month: dec).carried,
               "December carries the same in the copy")
    }

    /// A $123.45 purchase on 31 Dec 2023, the oldest closed month, read before and after: every closed month still
    /// ends on plan, December carries $123.45 less, January carries the same, and the money to spend from December
    /// 2023 to January 2027 stays the same.
    func latePurchaseConservesMoney() {
        let d = household()
        let oldest = dec.adding(months: -closedMonths), amount: Cents = 12_345
        let months = (0...closedMonths + 1).map { oldest.adding(months: $0) }
        func read(_ d: AppData) -> [BudgetMonth] {
            let p = ProjectionEngine.project(d, today: today)
            return months.map { BudgetEngine.month(d, projection: p, month: $0) }
        }
        let before = read(d)
        guard let grocery = before[0].allNodes.first(where: { $0.kind == .dayToDay && $0.ownPlanned > 0 }),
              let account = d.accounts.first(where: { $0.kind == .chequing }) else {
            expect(false, "the demo has a day-to-day plan and a chequing account in December 2023"); return
        }
        var late = d
        late.transactions.append(Transaction(accountID: account.id, date: oldest.lastOfMonth, payee: "Late shop",
                                             amount: -amount, categoryID: grocery.id))
        let after = read(late)
        for a in after where late.isClosed(a.month) {
            expect(a.left == 0, "\(a.month): \(Money.format(a.left)) left after the purchase")
        }
        func money(_ ms: [BudgetMonth]) -> Cents { ms.reduce(0) { $0 + $1.yoursToSpend } }
        expect(money(after) == money(before), "to spend over the months: \(Money.format(money(before))) → \(Money.format(money(after)))")
        let x = closedMonths, carriedBefore = before[x].carried, carriedAfter = after[x].carried
        expect(carriedAfter == carriedBefore - amount,
               "December carries \(Money.format(carriedAfter)), not \(Money.format(carriedBefore - amount))")
        expect(after[x + 1].carried == before[x + 1].carried, "January carries \(Money.format(after[x + 1].carried))")
        expect(after[0].spent == before[0].spent + amount, "December 2023 spent \(Money.format(after[0].spent))")
    }
}

extension ClosedRunChecks: CheckList {
    static var checks: [Check] {
        [
            ("readsCostTheSame", { ClosedRunChecks().readsCostTheSame() }),
            ("chainPassesOnInOrder", { ClosedRunChecks().chainPassesOnInOrder() }),
            ("latePurchaseConservesMoney", { ClosedRunChecks().latePurchaseConservesMoney() }),
        ]
    }
}
