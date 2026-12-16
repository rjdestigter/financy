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
        d.planExtraMove(c.extra, from: c.account.id, to: to.id, on: payday)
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
    /// A payday is its scheduled date: an early deposit, a pay recorded beside one that isn't, a forecast shorter than
    /// the look-ahead, and a balance set on the day of the move.
    func edges() {
        let d = Demo.make(today: written)
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        // In a day early, for the 11th: still the 11th's check-in, and done once that's handled.
        var early = d
        let rule = early.rules.first { $0.name == c.pays[0].name && $0.direction == .income }!
        early.transactions.append(Transaction(accountID: c.account.id, date: Day(2026, 12, 10), payee: "Made-up deposit",
                                              amount: 118_000, categoryID: rule.categoryID, ruleID: rule.id, fulfills: payday))
        let e = checkIn(early, Day(2026, 12, 12))
        expect(e?.payday == payday && e?.inLine == "In: $1,180 from \(rule.name), on Thu Dec 10.", "\(String(describing: e?.inLine))")
        expect(checkIn(early, Day(2026, 12, 12), handled: payday) == nil)
        // One pay recorded and one not: only the second is "about", and only it is missing.
        var mixed = c
        var other = c.pays[0]
        other.name = "Made-up bonus"; other.amount = 20_000; other.isRecorded = true
        mixed.pays = [other, c.pays[0]]
        let pay = Money.format(c.pays[0].amount, decimals: false)
        expect(mixed.inLine == "In: $200 from Made-up bonus and about \(pay) from \(c.pays[0].name). "
               + "The pay from \(c.pays[0].name) isn't in your transactions yet.", mixed.inLine)
        // Looking further ahead than the forecast reaches: nothing is called extra.
        var short = d
        short.settings.projectionMonths = 3
        short.settings.lookAheadDays = 180
        expect(ProjectionEngine.project(short, today: payday).through < payday.adding(days: 180))
        expect(checkIn(short, payday) == nil)
        // Pay recorded and Chequing's balance set today: the move goes on tomorrow, so the forecast still counts it.
        var set = d
        set.transactions.append(Transaction(accountID: c.account.id, date: payday, payee: "Made-up deposit", amount: c.pays[0].amount,
                                            categoryID: rule.categoryID, ruleID: rule.id, fulfills: payday))
        let i = set.accounts.firstIndex { $0.id == c.account.id }!
        set.accounts[i].balance = 500_000
        set.accounts[i].balanceDate = payday
        guard let s = checkIn(set, payday) else { return expect(false, "no check-in with today's balance") }
        let to = s.choices[0], tomorrow = payday.adding(days: 1)
        expect(s.moveDay(to) == tomorrow && s.movedBanner(to).contains("to \(to.name) on Sat Dec 12."), s.movedBanner(to))
        let before = ProjectionEngine.project(set, today: payday)
        set.planExtraMove(s.extra, from: s.account.id, to: to.id, on: s.moveDay(to))
        let after = ProjectionEngine.project(set, today: payday)
        expect(before.balance(s.account.id, on: tomorrow)! - after.balance(s.account.id, on: tomorrow)! == s.extra)
    }

    /// Chequing's balance set on payday, before the pay is imported: the balance counts the pay, and the check-in
    /// still finds it on the schedule. The day after, it's still that payday; a skipped pay has none (#408).
    func balanceSetBeforeImport() {
        let d = Demo.make(today: written)
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        // What's extra is the same as with no balance set: $360 on payday, $930 the day after.
        for (day, extra) in [(payday, 36_000), (payday.adding(days: 1), 93_000)] {
            guard let s = checkIn(Self.balanceSet(d, c.account.id, on: day), day) else { return expect(false, "none on \(day)") }
            expect(s.payday == payday && s.pays.count == 1 && s.pays[0].amount == c.pays[0].amount && !s.pays[0].isRecorded
                   && s.pays[0].landed == payday, "\(day): \(s.pays)")
            let unset = checkIn(d, day)?.extra
            expect(s.extra == extra && unset == extra, "\(day): \(s.extra) vs \(String(describing: unset))")
        }
        // The pay recorded too: counted once.
        var both = Self.balanceSet(d, c.account.id, on: payday)
        let rule = both.rules.first { $0.name == c.pays[0].name && $0.direction == .income }!
        both.transactions.append(Transaction(accountID: c.account.id, date: payday, payee: "Made-up deposit",
                                             amount: c.pays[0].amount, categoryID: rule.categoryID, ruleID: rule.id, fulfills: payday))
        expect(checkIn(both, payday)?.pays.map(\.isRecorded) == [true], "\(String(describing: checkIn(both, payday)?.pays))")
        // Skipped, then the balance set: no pay that day.
        var skip = d
        Manual.skip(rule: rule.id, nominal: payday, in: &skip)
        expect(checkIn(Self.balanceSet(skip, c.account.id, on: payday), payday)?.payday != payday)
        // A balance set ahead of today doesn't bring a pay that hasn't come yet.
        expect(checkIn(Self.balanceSet(d, c.account.id, on: payday), payday.adding(days: -1))?.payday != payday)
    }

    /// Setting Chequing's balance to the forecast's own figure for that day changes none of its balances across the
    /// look-ahead: what it counts (the pay, the Visa's payment) moves out of the forecast's items and into `inBalance`.
    /// From Sun Dec 13 the Visa's $1,798.83, due Dec 11, is late: a balance set after its due day, with the card still
    /// owing it, doesn't count it (the owner, on #416), so Chequing is that much lower.
    func balanceSetChangesNoFigure() {
        let d = Demo.make(today: written)
        let account = d.everydayAccount!.id
        for day in (0...3).map({ payday.adding(days: $0) }) {
            let end = day.adding(days: d.settings.lookAheadDays)
            let before = ProjectionEngine.project(d, today: day)
            let after = ProjectionEngine.project(Self.balanceSet(d, account, on: day), today: day)
            let mine = { (p: Projection) in p.items.filter { $0.accountID == account && $0.date <= end } }
            let b = before.daily[account]!.filter { $0.day >= day && $0.day <= end }
            let a = after.daily[account]!.filter { $0.day >= day && $0.day <= end }
            let late = after.items.filter { it in
                if case .cardPayment = it.source { it.isLate && it.accountID == account && it.date == day } else { false }
            }.reduce(0) { $0 + $1.amount }
            expect(late == (day <= payday.adding(days: 1) ? 0 : -179_883), "\(day): late \(late)")
            expect(a.count == b.count && zip(a, b).allSatisfy { $0.balance == $1.balance + late }, "\(day)")
            let gone = Set(mine(before).map(\.id)).subtracting(mine(after).map(\.id))
            let kept = Dictionary(after.inBalance.map { ($0.id, $0.amount) }) { a, _ in a }
            expect(after.inBalance.allSatisfy { $0.accountID == account && $0.date <= day }, "\(day): \(after.inBalance.map(\.id))")
            expect(Set(after.items.map(\.id)).isDisjoint(with: kept.keys), "\(day)")
            let moved = mine(before).filter { gone.contains($0.id) }
            expect(moved.allSatisfy { kept[$0.id] == $0.amount } && moved.count == kept.count, "\(day): \(moved.map(\.id)) vs \(kept)")
        }
    }

    /// The demo with an account's balance set at the end of `day` to what the forecast says it is then.
    static func balanceSet(_ d: AppData, _ account: UUID, on day: Day) -> AppData {
        var out = d
        let i = out.accounts.firstIndex { $0.id == account }!
        out.accounts[i].balance = ProjectionEngine.project(d, today: day).balance(account, on: day)!
        out.accounts[i].balanceDate = day
        return out
    }

    /// When the account earns interest, what the moved money would have earned stays too, so the account still
    /// doesn't go under its alert after the move.
    func interestKeepsTheFloor() {
        var d = Demo.make(today: written)
        let i = d.accounts.firstIndex { $0.id == d.everydayAccount!.id }!, id = d.accounts[i].id
        d.accounts[i].interestRate = 0.04
        let end = payday.adding(days: d.settings.lookAheadDays)
        let low = ProjectionEngine.project(d, today: payday).lowest(id, from: payday, through: end)!
        d.accounts[i].lowBalanceAlert = low.balance - 36_000
        guard let c = checkIn(d, payday) else { return expect(false, "no check-in") }
        expect(c.extra == 35_000, "exactly $360 above the alert, less a little interest: \(c.extra)")
        d.planExtraMove(c.extra, from: id, to: c.choices[0].id, on: c.moveDay(c.choices[0]))
        let after = ProjectionEngine.project(d, today: payday).lowest(id, from: payday, through: end)!
        expect(after.balance >= c.keep, "\(after) under \(c.keep)")
    }

    /// As the days pass with nothing imported, the check-in's payday never goes back, and is never older than the
    /// forecast's matching window.
    func neverGoesBack() {
        let d = Demo.make(today: written)
        var last: Day?
        for day in (0..<60).map({ written.adding(days: $0) }) {
            guard let c = checkIn(d, day) else { continue }
            expect(last.map { c.payday >= $0 } ?? true, "\(day): \(c.payday) after \(String(describing: last))")
            expect(c.payday >= day.adding(days: -ProjectionEngine.matchWindowDays), "\(day): \(c.payday)")
            last = c.payday
        }
        expect(last != nil)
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
            ("edges", { PaydayCheckInChecks().edges() }),
            ("interestKeepsTheFloor", { PaydayCheckInChecks().interestKeepsTheFloor() }),
            ("neverGoesBack", { PaydayCheckInChecks().neverGoesBack() }),
            ("balanceSetBeforeImport", { PaydayCheckInChecks().balanceSetBeforeImport() }),
            ("balanceSetChangesNoFigure", { PaydayCheckInChecks().balanceSetChangesNoFigure() }),
        ]
    }
}
