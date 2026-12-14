import Foundation
import FinanceCore

/// Overview's payday check-in (#268): what came in, what goes out before the next pay, and what's extra, on the
/// made-up demo household, written on Mon Dec 7 and opened on later days with nothing more imported.
struct PaydayCheckInChecks {
    let written = Day(2026, 12, 7)
    /// The demo's next pay after Dec 7: Fri Dec 11, not yet in the transactions.
    let payday = Day(2026, 12, 11)

    func checkIn(_ d: AppData, _ today: Day, handled: Day? = nil) -> PaydayCheckIn? {
        PaydayCheckIn.now(d, projection: ProjectionEngine.project(d, today: today), today: today, handled: handled)
    }

    /// On Dec 11: the pay that's due, Chequing's lowest point ahead less its $500 alert, in whole tens.
    func example() {
        let d = Demo.make(today: written)
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        expect(c.payday == payday && c.pays.count == 1 && c.pays[0].isRecorded == false
               && c.pays[0].amount >= BudgetEngine.smallestPay, "\(c.pays)")
        expect(c.account.kind == .chequing && c.keep == 50_000 && c.nextPay?.day == Day(2026, 12, 15),
               "\(c.keep) \(String(describing: c.nextPay))")
        let p = ProjectionEngine.project(d, today: payday)
        let low = p.lowest(c.account.id, from: payday, through: payday.adding(days: d.settings.lookAheadDays))!.balance
        expect(c.extra == min(low - c.keep, c.pays[0].amount) / 1_000 * 1_000 && c.extra == 36_000, "\(c.extra) from \(low)")
        expect(c.choices.map(\.kind).allSatisfy { $0 == .savings || $0 == .investment } && c.choices.first?.kind == .savings,
               "\(c.choices.map(\.name))")
        expect(!c.choices.contains { $0.registration != nil })
    }

    /// Once handled it's gone, and stays gone while the same pay is late; the next payday brings a new one.
    func oncePerPayday() {
        let d = Demo.make(today: written)
        expect(checkIn(d, payday, handled: payday) == nil)
        // Still not recorded on the 12th: the forecast moves it to today, but it's the same payday.
        expect(checkIn(d, Day(2026, 12, 12))?.payday == payday)
        expect(checkIn(d, Day(2026, 12, 12), handled: payday) == nil)
        expect(checkIn(d, Day(2026, 12, 14), handled: payday) == nil)
        // The day before the pay, with the one before it handled: nothing new.
        expect(checkIn(d, Day(2026, 12, 10), handled: Day(2026, 11, 30)) == nil)
        let next = checkIn(d, Day(2026, 12, 15), handled: payday)
        expect(next.map { $0.payday > payday } ?? true, "\(String(describing: next?.payday))")
    }

    /// Moving the extra takes exactly that off Chequing from today on, and it never goes under what's kept there.
    func movingKeepsTheFloor() {
        var d = Demo.make(today: written)
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        let to = c.choices[0]
        let before = ProjectionEngine.project(d, today: payday)
        d.planExtraMove(c.extra, from: c.account.id, to: to.id, today: payday)
        let after = ProjectionEngine.project(d, today: payday)
        let end = payday.adding(days: d.settings.lookAheadDays)
        let b = before.daily[c.account.id]!.filter { $0.day >= payday && $0.day <= end }
        let a = after.daily[c.account.id]!.filter { $0.day >= payday && $0.day <= end }
        expect(a.count == b.count && zip(a, b).allSatisfy { $0.balance == $1.balance - c.extra }, "chequing")
        expect(a.allSatisfy { $0.balance >= c.keep }, "\(String(describing: a.min { $0.balance < $1.balance }))")
        // And it lands in the other account the same day.
        expect(after.balance(to.id, on: payday)! - before.balance(to.id, on: payday)! == c.extra)
        // With it planned, nothing more is extra.
        expect((checkIn(d, payday)?.extra ?? 0) < PaydayCheckIn.smallestExtra)
    }

    /// No check-in with nowhere for the extra to go, or with less than $50 extra.
    func skipped() {
        var d = Demo.make(today: written)
        d.accounts.removeAll { $0.kind == .savings || ($0.kind == .investment && $0.registration == nil) }
        expect(checkIn(d, payday) == nil)
        var tight = Demo.make(today: written)
        let i = tight.accounts.firstIndex { $0.kind == .chequing }!
        tight.accounts[i].lowBalanceAlert = 200_000
        expect(checkIn(tight, payday) == nil)
    }

    /// The card's words.
    func wording() {
        let d = Demo.make(today: written)
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        let pay = Money.format(c.pays[0].amount, decimals: false)
        expect(c.inLine == "In: about \(pay) from \(c.pays[0].name). It isn't in your transactions yet.", c.inLine)
        expect(c.outLine.hasPrefix("Out before your next pay on Tue Dec 15: $"), c.outLine)
        expect(c.question == "$360 is extra. Where should it go?", c.question)
        expect(c.because == "That's what \(c.account.name) won't need for bills or everyday spending, on top of the $500 you keep there.",
               c.because)
        expect(c.movedBanner(c.choices[0]) == "Planned: $360 to \(c.choices[0].name) today. Make the same transfer at your bank.")
        expect(c.leftBanner == "The $360 stays in \(c.account.name).")
        // Recorded: the bank's amount, and when it came.
        var r = d
        let rule = r.rules.first { $0.name == c.pays[0].name && $0.direction == .income }!
        r.transactions.append(Transaction(accountID: c.account.id, date: payday, payee: "Made-up deposit", amount: 118_000,
                                          categoryID: rule.categoryID, ruleID: rule.id, fulfills: payday))
        let line = checkIn(r, Day(2026, 12, 12))?.inLine
        expect(line == "In: $1,180 from \(rule.name), yesterday.", "\(String(describing: line))")
    }
}

extension PaydayCheckInChecks: CheckList {
    static var checks: [Check] {
        [
            ("example", { PaydayCheckInChecks().example() }),
            ("oncePerPayday", { PaydayCheckInChecks().oncePerPayday() }),
            ("movingKeepsTheFloor", { PaydayCheckInChecks().movingKeepsTheFloor() }),
            ("skipped", { PaydayCheckInChecks().skipped() }),
            ("wording", { PaydayCheckInChecks().wording() }),
        ]
    }
}
