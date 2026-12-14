import Foundation
import FinanceCore

/// One rule for whether a pay statement is a pay day's (#251): `PayrollEngine.pays`, `applyPayStatements` and
/// `Importer.match` used to write it out each. Made-up statements only.
struct PayDayRuleChecks {
    // The three places as they were written before the rule had one home, kept here as the reference.
    func oldOnlyOneTime(_ s: PayStatement) -> Bool { s.gross > 0 && s.regularGross == 0 }
    func oldNear(_ p: PayrollProfile, _ d: Day, except taken: Set<UUID>) -> PayStatement? {
        p.statements.filter { !taken.contains($0.id) && abs($0.payDate.days(until: d)) <= 4 }
            .min { abs($0.payDate.days(until: d)) < abs($1.payDate.days(until: d)) }
    }
    func oldPaysDay(_ p: PayrollProfile, _ d: Day, used: Set<UUID>) -> PayStatement? {
        oldNear(p, d, except: used.union(Set(p.statements.filter(oldOnlyOneTime).map(\.id))))
    }
    func oldDeposit(_ p: PayrollProfile, _ d: Day, estimated: Bool) -> PayStatement? {
        oldNear(p, d, except: estimated ? Set(p.statements.filter(oldOnlyOneTime).map(\.id)) : [])
    }
    func oldSkipsPayItem(_ p: PayrollProfile, _ amount: Cents, _ d: Day) -> Bool {
        p.statements.contains { $0.net == amount && abs($0.payDate.days(until: d)) <= 4 && oldOnlyOneTime($0) }
    }

    /// Kinds of statement: regular pay, a bonus alone, both, back pay taken back alone (gross below zero), no
    /// earnings at all, and retro pay alone.
    static let kinds: [[PayItem]] = [
        [PayItem(name: "Salary", kind: .earning, amount: 200_000)],
        [PayItem(name: "Annual bonus", kind: .earning, amount: 50_000)],
        [PayItem(name: "Salary", kind: .earning, amount: 200_000), PayItem(name: "Annual bonus", kind: .earning, amount: 50_000)],
        [PayItem(name: "Back pay", kind: .earning, amount: -10_000)],
        [PayItem(name: "Group life", kind: .benefit, amount: 1_500)],
        [PayItem(name: "Retro pay", kind: .earning, amount: 12_345)]
    ]

    /// Random households of up to seven statements within ±7 days of a day on a month or year end, with ties in
    /// distance, nets of zero and taken sets: the shared rule gives the old places' answers every time.
    func sharedRuleAgreesWithTheOldPlaces() {
        var rng = SettlementChecks.SplitMix64(state: 251)
        func pick(_ n: Int) -> Int { Int(rng.next() % UInt64(n)) }
        let days = [Day(2026, 12, 31), Day(2027, 1, 1), Day(2027, 2, 28), Day(2028, 2, 29), Day(2026, 11, 30)]
        let nets: [Cents] = [0, 150_000, 50_000, -10_000, 1_500]
        var compared = 0, oneTimeSeen = 0, regularSeen = 0
        for round in 0..<600 {
            let d = days[round % days.count]
            let count = pick(8)
            let statements = (0..<count).map { _ in
                PayStatement(payDate: d.adding(days: pick(15) - 7), items: Self.kinds[pick(Self.kinds.count)], net: nets[pick(nets.count)])
            }
            let p = PayrollProfile(employer: "Maple Works", statements: statements)
            let used = Set(statements.filter { _ in pick(3) == 0 }.map(\.id))
            for s in statements {
                expect(s.isForAPayDay == !oldOnlyOneTime(s), "\(s.items.map(\.name)) \(s.gross)")
                if oldOnlyOneTime(s) { oneTimeSeen += 1 } else { regularSeen += 1 }
            }
            for offset in -6...6 {
                let on = d.adding(days: offset)
                expect(p.payDayStatement(near: on, except: used)?.id == oldPaysDay(p, on, used: used)?.id, "pay day \(on) round \(round)")
                expect(p.statement(near: on, except: used)?.id == oldNear(p, on, except: used)?.id, "near \(on) round \(round)")
                for estimated in [false, true] {
                    let new = estimated ? p.payDayStatement(near: on) : p.statement(near: on)
                    expect(new?.id == oldDeposit(p, on, estimated: estimated)?.id, "deposit \(on) estimated \(estimated)")
                }
                for amount in nets + [99_999] {
                    expect((p.notAPayDays(amount, near: on) != nil) == oldSkipsPayItem(p, amount, on), "import \(amount) on \(on)")
                }
                compared += 1
            }
        }
        expect(compared == 600 * 13 && oneTimeSeen > 100 && regularSeen > 100, "\(compared) \(oneTimeSeen) \(regularSeen)")
    }

    /// On the edge of the window: a bonus alone 4 days from a pay day is still set aside, 5 days isn't near at all;
    /// the regular statement 3 days the other way is the pay day's.
    func windowEdge() {
        let d = Day(2026, 12, 31)
        let bonus = PayStatement(payDate: d.adding(days: 4), items: Self.kinds[1], net: 40_000)
        let far = PayStatement(payDate: d.adding(days: -5), items: Self.kinds[0], net: 150_000)
        let pay = PayStatement(payDate: d.adding(days: -3), items: Self.kinds[0], net: 150_000)
        let p = PayrollProfile(employer: "Maple Works", statements: [bonus, far, pay])
        expect(PayStatement.nearDays == 4)
        expect(p.payDayStatement(near: d)?.id == pay.id && p.statement(near: d.adding(days: 1))?.id == bonus.id)
        expect(p.notAPayDays(40_000, near: d) != nil && p.notAPayDays(40_000, near: d.adding(days: -1)) == nil)
        expect(p.statement(near: d.adding(days: -10)) == nil && p.payDayStatement(near: d.adding(days: -8))?.id == far.id)
        expect(PayrollProfile(employer: "Maple Works").payDayStatement(near: d) == nil, "no statements")
    }
}

extension PayDayRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("sharedRuleAgreesWithTheOldPlaces", { PayDayRuleChecks().sharedRuleAgreesWithTheOldPlaces() }),
            ("windowEdge", { PayDayRuleChecks().windowEdge() }),
        ]
    }
}
