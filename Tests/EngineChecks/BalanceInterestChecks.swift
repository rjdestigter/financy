import Foundation
import FinanceCore

/// A mortgage balance held on an extra payment's day near payoff keeps the interest owed that day
/// (`MortgageConfig.balanceInterest`), when the forecast before it came to the same balance: the balance alone can't say
/// which extras settled the interest. Made-up figures: $200,000.00 owed after the 1 Jan 2027 payment at 5% fixed.
struct BalanceInterestChecks {
    let base = MortgageChecks()
    var cal: BusinessCalendar { base.cal }

    func household(_ extras: [(Cents, Day)]) -> AppData {
        base.household(extras: extras.enumerated().map { base.extra("Extra \($0.offset + 1)", $0.element.0, on: [$0.element.1]) }).data
    }
    /// Copilot's: $200,000.00 on Jan 10 and $243.56 on Jan 20 each pay off what's owed, with the interest so far.
    var twoSettling: AppData { household([(20_000_000, Day(2027, 1, 10)), (24_356, Day(2027, 1, 20))]) }
    /// $199,999.00 on Jan 10 pays principal only and leaves $1.00; $50.00 on Jan 20 pays $50.00 of the interest.
    var partPaid: AppData { household([(19_999_900, Day(2027, 1, 10)), (5_000, Day(2027, 1, 20))]) }

    func regular(_ m: MortgageConfig, _ day: Day) -> MortgageRow? { base.regular(base.schedule(m), on: day) }

    /// Copilot's example: $0.33 owed known on Jan 25 is held as of Jan 20, owing no interest, so Feb 1 charges $0.00,
    /// as the forecast from Jan 1 has it. The balance alone gives $244.19.
    func twoSettlingExtras() throws {
        var d = twoSettling
        let full = d.mortgage!
        expect(base.schedule(full).rows.last { $0.date == Day(2027, 1, 20) }?.balance == 33, "\(base.schedule(full).rows)")
        d.setMortgageBalance(33, known: Day(2027, 1, 25))
        let m = d.mortgage!
        expect(m.balanceDate == Day(2027, 1, 20) && m.balanceInterest == BalanceInterest(owed: 0, balance: 33, day: Day(2027, 1, 20)),
               "\(String(describing: m.balanceInterest))")
        let feb = regular(m, Day(2027, 2, 1))
        expect(feb?.interest == 0 && feb == regular(full, Day(2027, 2, 1)), base.seen(feb))
        // update_mortgage keeps it the same way.
        var asked = twoSettling
        asked.settings.claudeActs = true
        _ = try asked.runAssistantTool("update_mortgage", ["balance": 0.33, "asOf": "2027-01-25"], today: Day(2027, 1, 26), documents: nil)
        expect(asked.mortgage!.balanceInterest == m.balanceInterest, "\(String(describing: asked.mortgage!.balanceInterest))")
        var guessed = m
        guessed.balanceInterest = nil
        expect(regular(guessed, Day(2027, 2, 1))?.interest == 24_419, base.seen(regular(guessed, Day(2027, 2, 1))))
    }

    /// $1.00 owed known on Jan 20 still owes the 19 days' interest less the $50.00 paid: Feb 1 charges that and 12 more
    /// days on $1.00, as from Jan 1. The balance alone takes Jan 10's extra as having settled it.
    func partPaidInterest() {
        var d = partPaid
        let full = d.mortgage!
        let jan20 = base.schedule(full).rows.last { $0.date == Day(2027, 1, 20) }
        expect(jan20?.interest == 5_000 && jan20?.principal == 0 && jan20?.balance == 100, base.seen(jan20))
        d.setMortgageBalance(100, known: Day(2027, 1, 20))
        let m = d.mortgage!
        let owed = full.dailyRate * Double(20_000_000 * 9 + 100 * 10) - 5_000
        expect(abs((m.balanceInterest?.owed ?? 0) - owed) < 0.001, "\(String(describing: m.balanceInterest)) vs \(owed)")
        let feb = regular(m, Day(2027, 2, 1))
        expect(feb == regular(full, Day(2027, 2, 1)) && feb?.interest == Int((owed + full.dailyRate * 100 * 12).rounded()), base.seen(feb))
        var guessed = m
        guessed.balanceInterest = nil
        // From Jan 10 only: 10 days on the $1.00 and the $50.00 paid after, then 12 days on $1.00.
        let fromJan10 = full.dailyRate * Double(100 * 10 + 5_000 * 10 + 100 * 12)
        expect(regular(guessed, Day(2027, 2, 1))?.interest == Int(fromJan10.rounded()), base.seen(regular(guessed, Day(2027, 2, 1))))
    }

    /// Nothing is kept where the balance alone gets it right, or the forecast came to another balance: a held day that's
    /// a regular payment's, an extra's far from payoff, and a balance $5.00 off. A kept figure is ignored once the
    /// balance changes.
    func keptOnlyWhenNeeded() {
        var demo = Demo.make(today: Day(2026, 12, 10))
        demo.setMortgageBalance(30_500_000, known: Day(2026, 12, 20))
        expect(demo.mortgage!.balanceDate == Day(2026, 12, 18) && demo.mortgage!.balanceInterest == nil, "far from payoff")
        var regularDay = twoSettling
        regularDay.setMortgageBalance(19_900_000, known: Day(2027, 1, 5))
        expect(regularDay.mortgage!.balanceDate == Day(2027, 1, 1) && regularDay.mortgage!.balanceInterest == nil, "a regular day")
        var off = twoSettling
        off.setMortgageBalance(533, known: Day(2027, 1, 25))
        expect(off.mortgage!.balanceInterest == nil, "$5.00 off the forecast")

        var d = twoSettling
        d.setMortgageBalance(33, known: Day(2027, 1, 25))
        let kept = d.mortgage!
        var changed = kept
        changed.balance = 34
        expect(changed.interestOwedAtBalance(calendar: cal) > 20_000, "another balance: the guess")
        // Given again for the same day, it's kept: the forecast before is the kept one.
        d.setMortgageBalance(33, known: Day(2027, 1, 28))
        expect(d.mortgage!.balanceInterest == kept.balanceInterest, "\(String(describing: d.mortgage!.balanceInterest))")
    }

    /// Switching the Jan 10 extra off and a new rate afterwards keep the part-paid interest: Feb 1 still charges it, and
    /// 12 days on $1.00 at the new rate.
    func keptThroughLaterEdits() {
        var d = partPaid
        d.setMortgageBalance(100, known: Day(2027, 1, 20))
        let kept = d.mortgage!.balanceInterest!.owed
        d.mortgage!.extras[0].enabled = false
        d.mortgage!.annualRate = 0.06
        let m = d.mortgage!
        let feb = regular(m, Day(2027, 2, 1))
        expect(feb?.interest == Int((kept + m.dailyRate * 100 * 12).rounded()), base.seen(feb))
    }

    /// The Mortgage screen writes Balance a keystroke at a time and As of after it, each on its own: the interest comes
    /// from the forecast before the first keystroke, so Copilot's example still charges $0.00 on Feb 1.
    func screenEditsInTurn() {
        var d = twoSettling
        let start = MortgageBalanceStart(d.mortgage!)
        for typed: Cents in [3, 33] { d.setMortgageBalance(typed, known: d.mortgageBalanceKnown(d.mortgage!), since: start) }
        expect(d.mortgage!.balanceDate == Day(2027, 1, 1), "\(d.mortgage!.balanceDate)")
        d.setMortgageBalance(33, known: Day(2027, 1, 25), since: start)
        expect(d.mortgage!.balanceInterest?.owed == 0 && regular(d.mortgage!, Day(2027, 2, 1))?.interest == 0,
               "\(String(describing: d.mortgage!.balanceInterest))")
        // $1.00 for Jan 20, then a 6% rate, then As of Jan 25, from one start: Jan 20's part-paid interest stays.
        var part = partPaid
        let from = MortgageBalanceStart(part.mortgage!)
        part.setMortgageBalance(100, known: Day(2027, 1, 20), since: from)
        let kept = part.mortgage!.balanceInterest
        part.mortgage!.annualRate = 0.06
        part.setMortgageBalance(100, known: Day(2027, 1, 25), since: from)
        expect(kept != nil && part.mortgage!.balanceInterest == kept, "\(String(describing: part.mortgage!.balanceInterest))")
        var without = twoSettling
        without.setMortgageBalance(33, known: Day(2027, 1, 1))
        without.setMortgageBalance(33, known: Day(2027, 1, 25))
        expect(without.mortgage!.balanceInterest == nil, "from the half-typed balance, nothing matches")
    }

    /// Written only when kept, and a kept 0 reads back as 0, not as missing. A file without it reads back equal.
    func survivesSaveAndReload() throws {
        var d = twoSettling
        d.setMortgageBalance(33, known: Day(2027, 1, 25))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let saved = try enc.encode(d)
        let read = try JSONDecoder.dataFile().decode(AppData.self, from: saved)
        expect(String(decoding: saved, as: UTF8.self).contains("balanceInterest"), "written when kept")
        expect(read == d && read.mortgage!.balanceInterest?.owed == 0, "\(String(describing: read.mortgage!.balanceInterest))")
        var old = d
        old.mortgage!.balanceInterest = nil
        let without = try enc.encode(old)
        expect(!String(decoding: without, as: UTF8.self).contains("balanceInterest"), "absent when not kept")
        expect(try JSONDecoder.dataFile().decode(AppData.self, from: without) == old, "an older file reads back equal")
    }

    /// Invariant: given the forecast's own balance on any day, the payments after it are the forecast's, each one's
    /// interest and the balance after it to the cent, and their principal adds up to that balance.
    func restartsMatchNearPayoff() {
        let three = household([(19_999_900, Day(2027, 1, 10)), (5_000, Day(2027, 1, 15)), (30_000, Day(2027, 1, 20))])
        for start in [twoSettling, partPaid, three] {
            let full = base.schedule(start.mortgage!).rows
            for offset in 0...45 {
                let day = Day(2027, 1, 1).adding(days: offset)
                var d = start
                let owed = full.last { $0.date <= day }?.balance ?? start.mortgage!.balance
                let held = d.setMortgageBalance(owed, known: day)!
                let got = base.schedule(d.mortgage!).rows, want = full.filter { $0.date > held }
                let same = got.count == want.count && zip(got, want).allSatisfy {
                    $0.date == $1.date && $0.kind == $1.kind && $0.interest == $1.interest && $0.balance == $1.balance
                }
                expect(same && got.reduce(0) { $0 + $1.principal } == owed,
                       "from \(day): \(base.seen(got.first)) vs \(base.seen(want.first))")
            }
        }
    }
}

extension BalanceInterestChecks: CheckList {
    static var checks: [Check] {
        [
            ("twoSettlingExtras", { try BalanceInterestChecks().twoSettlingExtras() }),
            ("partPaidInterest", { BalanceInterestChecks().partPaidInterest() }),
            ("keptOnlyWhenNeeded", { BalanceInterestChecks().keptOnlyWhenNeeded() }),
            ("keptThroughLaterEdits", { BalanceInterestChecks().keptThroughLaterEdits() }),
            ("screenEditsInTurn", { BalanceInterestChecks().screenEditsInTurn() }),
            ("survivesSaveAndReload", { try BalanceInterestChecks().survivesSaveAndReload() }),
            ("restartsMatchNearPayoff", { BalanceInterestChecks().restartsMatchNearPayoff() }),
        ]
    }
}
