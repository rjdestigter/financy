import Foundation
import FinanceCore

/// A statement's payment comes off credits that arrive after it closes and before it's due (#454), however far the
/// forecast runs: one moved inside a short forecast is paid the same as in a long one. Made-up households only.
struct CardStatementCreditChecks {
    let today = Day(2026, 12, 7)
    let feb18 = Day(2027, 2, 18), mar5 = Day(2027, 3, 5), mar7 = Day(2027, 3, 7), mar12 = Day(2027, 3, 12)

    struct Household {
        var data: AppData
        var chequing: UUID
        var visa: UUID
        var refund: UUID
    }

    /// Chequing with $3,000.00 pays a Visa owing nothing today, whose statement closes on the 18th and is due on the 12th.
    /// A $100.00 jacket goes on it Feb 1, 2027, and a $40.00 refund comes back on `refundOn`, by default Mar 10.
    func household(refundOn: Day? = nil, transfer: Bool = false) -> Household {
        let asOf = Day(2026, 12, 6)
        let c = Account(name: "Chequing", kind: .chequing, balance: 300_000, balanceDate: asOf)
        let visa = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: asOf,
                           cardHabit: .statementInFull(statementDay: 18, dueDay: 12), paidFrom: c.id)
        let on = refundOn ?? Day(2027, 3, 10)
        let jacket = RecurringRule(name: "Jacket", direction: .expense, amount: .fixed(10_000),
                                   schedule: Schedule(.once(Day(2027, 2, 1)), start: Day(2027, 2, 1)), accountID: visa.id)
        // A credit comes as a refund onto the card, or as a transfer into it.
        let refund = transfer
            ? RecurringRule(name: "Top-up", direction: .transfer, amount: .fixed(4_000), schedule: Schedule(.once(on), start: on),
                            accountID: c.id, toAccountID: visa.id)
            : RecurringRule(name: "Jacket refund", direction: .income, amount: .fixed(4_000), schedule: Schedule(.once(on), start: on),
                            accountID: visa.id)
        return Household(data: AppData(accounts: [c, visa], rules: [jacket, refund]), chequing: c.id, visa: visa.id, refund: refund.id)
    }

    func forecast(_ d: AppData, months: Int, today: Day? = nil) -> Projection {
        ProjectionEngine.project(d, today: today ?? self.today, months: months)
    }

    /// The Feb 18 statement's payment in the forecast, as "amount on date".
    func febPayment(_ p: Projection, _ visa: UUID) -> String? {
        p.items.first { $0.source == .cardPayment(visa) && $0.cardSlot?.key == .statement(closing: feb18) }
            .map { "\(Money.format(-$0.amount)) on \($0.date)" }
    }

    func moved(_ h: Household, to day: Day, today: Day? = nil) -> AppData {
        var d = h.data
        if case .failure(let why) = d.moveCardPayment(card: h.visa, key: .statement(closing: feb18), to: day, today: today ?? self.today) {
            expect(false, "move refused: \(why)")
        }
        return d
    }

    /// The issue's example: moved to Mar 5, the statement is paid $60.00, less the refund of Mar 10, whether the forecast
    /// ends Mar 7 or runs a year. Unmoved, it's $60.00 on Mar 12 once the forecast reaches it, and missing before that.
    func movedSameAtAnyLength() {
        let h = household()
        let d = moved(h, to: mar5)
        for months in 3...12 {
            expect(febPayment(forecast(d, months: months), h.visa) == "$60.00 on 2027-03-05", "\(months) months")
        }
        expect(febPayment(forecast(h.data, months: 3), h.visa) == nil)
        expect(febPayment(forecast(h.data, months: 4), h.visa) == "$60.00 on 2027-03-12")
        // A transfer into the card is a credit the same way.
        let t = household(transfer: true)
        expect(febPayment(forecast(moved(t, to: mar5), months: 3), t.visa) == "$60.00 on 2027-03-05")
        // The forecast ending on the day the statement closes: moved to that day, the same.
        let dec18 = Day(2026, 12, 18)
        let close = moved(h, to: feb18, today: dec18)
        expect(forecast(close, months: 2, today: dec18).through == feb18)
        for months in [2, 3, 6] {
            expect(febPayment(forecast(close, months: months, today: dec18), h.visa) == "$60.00 on 2027-02-18", "\(months) months")
        }
    }

    /// Only credits up to the usual due day count, and not a skipped one: a refund on the due day comes off, one the day
    /// after doesn't, the day after the forecast's end does. Short and long forecasts agree on each.
    func onlyUpToTheDueDay() {
        for (on, amount) in [(Day(2027, 3, 8), "$60.00"), (mar12, "$60.00"), (Day(2027, 3, 13), "$100.00"), (Day(2027, 3, 3), "$60.00")] {
            let h = household(refundOn: on)
            let d = moved(h, to: mar5)
            expect(febPayment(forecast(d, months: 3), h.visa) == "\(amount) on 2027-03-05", "refund \(on): short")
            expect(febPayment(forecast(d, months: 6), h.visa) == "\(amount) on 2027-03-05", "refund \(on): long")
        }
        let h = household()
        var d = moved(h, to: mar5)
        Manual.skip(rule: h.refund, nominal: Day(2027, 3, 10), in: &d)
        expect(febPayment(forecast(d, months: 3), h.visa) == "$100.00 on 2027-03-05")
        expect(febPayment(forecast(d, months: 6), h.visa) == "$100.00 on 2027-03-05")
    }

    /// Money kept: through Mar 7, a short and a long forecast pay the card the same in count and dollars and leave chequing
    /// the same, moved or not; and moving changes only the day, so through Mar 12 both pay the same.
    func totalsKept() {
        let h = household()
        func span(_ d: AppData, months: Int, end: Day) -> (count: Int, total: Cents, chequing: Cents?) {
            let p = forecast(d, months: months)
            let its = p.items.filter { $0.date <= end && $0.source == .cardPayment(h.visa) }
            return (its.count, its.reduce(0) { $0 + $1.amount }, p.balance(h.chequing, on: end))
        }
        for d in [h.data, moved(h, to: mar5)] {
            let short = span(d, months: 3, end: mar7), long = span(d, months: 6, end: mar7)
            expect(short.count == long.count && short.total == long.total && short.chequing == long.chequing,
                   "\(short) \(long)")
        }
        let before = span(h.data, months: 6, end: mar12), after = span(moved(h, to: mar5), months: 6, end: mar12)
        expect(before.count == after.count && before.total == after.total && before.chequing == after.chequing && before.total == -6_000,
               "\(before) \(after)")
    }
}

extension CardStatementCreditChecks: CheckList {
    static var checks: [Check] {
        [
            ("movedSameAtAnyLength", { CardStatementCreditChecks().movedSameAtAnyLength() }),
            ("onlyUpToTheDueDay", { CardStatementCreditChecks().onlyUpToTheDueDay() }),
            ("totalsKept", { CardStatementCreditChecks().totalsKept() }),
        ]
    }
}
