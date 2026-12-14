import FinanceCore
import Foundation

/// Taking money out of an account, on its own: no household or forecast, just the rules.
struct MoneyOutChecks {
    /// Born January 1, 1956, so 71 in 2027.
    let plan = RetirementPlan(birth: Day(1956, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0)
    let newYear = Day(2027, 1, 1)
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: Day(2027, 1, 1))

    func account(_ registration: Registration?) -> Account {
        var a = Account(name: "Pot", kind: .investment, balance: 10_000_000, balanceDate: newYear)
        a.registration = registration
        return a
    }

    /// Tax is held back from an RRSP, RRIF, LIF or FHSA, and not from anything else.
    func taxHeldBack() {
        for (registration, held) in [(Registration.rrsp, 200_000), (.rrif, 200_000), (.lif, 200_000), (.fhsa, 200_000), (.tfsa, 0), (nil, 0)] as [(Registration?, Cents)] {
            var out = MoneyOut()
            let t = out.take(1_000_000, from: account(registration), to: chequing, holding: 10_000_000, year: 2027)
            expect(t.gross == 1_000_000 && t.held == held && t.net == 1_000_000 - held, "\(String(describing: registration)): \(t)")
        }
    }

    /// What a LIF can still give toward spending this year is what's left of its maximum as it would arrive: less the
    /// tax held back on what's beyond the year's minimum. Other accounts count in full.
    func canTake() {
        let lif = account(.lif)
        var out = MoneyOut()
        out.setMaximum(of: lif, holding: 10_000_000, on: newYear, plan: plan)
        let most = Cents((10_000_000 * RetirementRules.lifMaximumFactor(age: 71)).rounded())
        expect(out.canTake(from: lif, holding: 10_000_000, year: 2027) == most - RetirementDrawdown.withholding(most), "all of it held back on")
        out.setMinimum(of: lif, holding: 10_000_000, on: newYear, plan: plan)
        let minimum = Cents((10_000_000 * RetirementRules.rrifFactor(age: 71)).rounded())
        expect(out.canTake(from: lif, holding: 10_000_000, year: 2027) == most - RetirementDrawdown.withholding(most - minimum), "the minimum isn't")
        let taken = out.take(1_000_000_000, from: lif, to: chequing, holding: 10_000_000, year: 2027)
        expect(taken.gross == most && out.canTake(from: lif, holding: 10_000_000 - most, year: 2027) == 0, "nothing once the maximum's out")
        expect(out.canTake(from: lif, holding: 500_000, year: 2028) == 500_000 && out.canTake(from: account(.rrif), holding: 700_000, year: 2027) == 700_000,
               "no maximum set, all of it")
    }

    /// Nothing's held back on a year's minimum, only on what's taken beyond it, and what to take for an amount to
    /// arrive allows for that.
    func minimumIsNotHeldBack() {
        let rrif = account(.rrif)
        var out = MoneyOut()
        out.setMinimum(of: rrif, holding: 10_000_000, on: newYear, plan: plan)
        let minimum = Cents((10_000_000 * RetirementRules.rrifFactor(age: 71)).rounded())
        let needed = out.gross(for: 1_000_000, from: rrif, holding: 10_000_000, year: 2027)
        let taken = out.take(needed, from: rrif, to: chequing, holding: 10_000_000, year: 2027)
        expect(taken.net == 1_000_000 && taken.held == RetirementDrawdown.withholding(needed - minimum) && taken.held > 0, "\(taken), minimum \(minimum)")
        let more = out.take(100_000, from: rrif, to: chequing, holding: 10_000_000, year: 2027)
        expect(more.held == RetirementDrawdown.withholding(100_000), "the minimum only counts once: \(more)")
        let next = out.take(100_000, from: rrif, to: chequing, holding: 10_000_000, year: 2028)
        expect(next.held == RetirementDrawdown.withholding(100_000), "and only in its own year: \(next)")
    }

    /// A LIF gives no more than its yearly maximum, however many withdrawals ask.
    func maximumIsShared() {
        let lif = account(.lif)
        var out = MoneyOut()
        out.setMaximum(of: lif, holding: 10_000_000, on: newYear, plan: plan)
        let most = Cents((10_000_000 * RetirementRules.lifMaximumFactor(age: 71)).rounded())
        let first = out.take(500_000, from: lif, to: chequing, holding: 10_000_000, year: 2027), second = out.take(5_000_000, from: lif, to: chequing, holding: 10_000_000, year: 2027), third = out.take(1, from: lif, to: chequing, holding: 10_000_000, year: 2027)
        expect(first.gross == 500_000 && second.gross == most - 500_000 && third.gross == 0, "\(first.gross), \(second.gross), \(third.gross) of \(most)")
        expect(out.gross(for: 100_000, from: lif, holding: 5_000_000, year: 2027) == 0, "and there's nothing left to count on")
    }

    /// What's due of a year's minimum is spread over the months, less what you've scheduled yourself, before or after
    /// it has come out.
    func minimumDue() {
        let rrif = account(.rrif)
        var out = MoneyOut()
        out.setMinimum(of: rrif, holding: 10_000_000, on: newYear, plan: plan)
        let minimum = Cents((10_000_000 * RetirementRules.rrifFactor(age: 71)).rounded())
        out.schedule(120_000, from: rrif.id, year: 2027)
        let rest = minimum - 120_000
        let march = Cents((Double(rest) / 4).rounded())
        expect(out.minimumDue(from: rrif, on: Day(2027, 3, 1)) == march, "a quarter of the rest by March: \(out.minimumDue(from: rrif, on: Day(2027, 3, 1)))")
        _ = out.take(120_000, from: rrif, to: chequing, holding: 10_000_000, year: 2027, announced: 120_000)
        expect(out.minimumDue(from: rrif, on: Day(2027, 3, 1)) == march, "your own doesn't count twice")
        _ = out.take(march, from: rrif, to: chequing, holding: 10_000_000, year: 2027)
        expect(out.minimumDue(from: rrif, on: Day(2027, 12, 1)) == rest - march, "all of it by December")
    }

    /// Looking ahead on a copy changes nothing.
    func lookingAhead() {
        let lif = account(.lif)
        var out = MoneyOut()
        out.setMaximum(of: lif, holding: 10_000_000, on: newYear, plan: plan)
        var ahead = out
        let there = ahead.take(5_000_000, from: lif, to: chequing, holding: 10_000_000, year: 2027), here = out.take(5_000_000, from: lif, to: chequing, holding: 10_000_000, year: 2027)
        expect(there.gross == here.gross && there.held == here.held && here.gross > 0, "\(there) ahead, \(here) on the day")
    }
}

extension MoneyOutChecks: CheckList {
    static var checks: [Check] {
        [
            ("taxHeldBack", { MoneyOutChecks().taxHeldBack() }),
            ("minimumIsNotHeldBack", { MoneyOutChecks().minimumIsNotHeldBack() }),
            ("canTake", { MoneyOutChecks().canTake() }),
            ("maximumIsShared", { MoneyOutChecks().maximumIsShared() }),
            ("minimumDue", { MoneyOutChecks().minimumDue() }),
            ("lookingAhead", { MoneyOutChecks().lookingAhead() }),
        ]
    }
}
