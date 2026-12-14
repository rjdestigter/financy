import Foundation
import FinanceCore

/// Where the plan stops: the birthday after the age you plan to, or after today's age once you've reached it. Play's
/// questions, the gaps, the suggested transfers, "money lasts" and the forecast's "runs out" all stop on the same day.
struct PlanEndChecks {
    /// 70 today, born Jan 1, 1956.
    let today = Day(2026, 12, 11)

    /// $1,000 in chequing, `inTFSA` in a TFSA, nothing earning, no income, and one $10,000 bill out of chequing on `bill`,
    /// so chequing is $9,000 short from that day on. With $5,000 in the TFSA everything together is short too; with
    /// $20,000 it isn't. With no savings account outside a plan there's nowhere for extra to go, so the only transfer
    /// the app can suggest is from the TFSA.
    func household(lifeExpectancy: Int, bill: Day, inTFSA: Cents) -> (data: AppData, chq: UUID, tfsa: UUID) {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 100_000
        var tfsa = Account(name: "TFSA", kind: .investment, balance: inTFSA, balanceDate: today)
        tfsa.registration = .tfsa
        tfsa.interestRate = 0
        d.accounts.append(tfsa)
        d.rules.append(RecurringRule(name: "Roof", direction: .expense, amount: .fixed(1_000_000),
                                     schedule: Schedule(.once(bill), start: today), accountID: chq))
        var plan = RetirementPlan(birth: Day(1956, 1, 1), retireAge: 65, lifeExpectancy: lifeExpectancy, cppAt65: 0,
                                  cppStartAge: 70, oasStartAge: 70, yearsInCanada: 0)
        plan.inflation = 0
        d.retirement = plan
        return (d, chq, tfsa.id)
    }

    /// The plan's last age and end day: the age planned to, or today's once it's reached.
    func endDay() {
        for (le, last, end) in [(69, 70, Day(2027, 1, 1)), (70, 70, Day(2027, 1, 1)), (71, 71, Day(2028, 1, 1))] {
            let plan = household(lifeExpectancy: le, bill: today, inTFSA: 0).data.retirement!
            expect(plan.lastAge(today: today) == last && plan.endDay(today: today) == end,
                   "planning to \(le): \(plan.lastAge(today: today)), \(plan.endDay(today: today))")
        }
    }

    /// At 70, planning to 69 or 70 stops on the 71st birthday, Jan 1, 2027; planning to 71 stops on Jan 1, 2028. A bill
    /// the day before the end counts in everything; one on the end day counts in nothing.
    func everyFeatureStopsOnTheSameDay() {
        for (le, end) in [(69, Day(2027, 1, 1)), (70, Day(2027, 1, 1)), (71, Day(2028, 1, 1))] {
            for bill in [end.adding(days: -1), end] {
                let counts = bill < end
                let say = "planning to \(le), the bill on \(bill)"

                // Money lasts, and the headline's "runs out", agree.
                let (d, _, _) = household(lifeExpectancy: le, bill: bill, inTFSA: 500_000)
                let plan = d.resolvedRetirement!
                expect(plan.age(on: today) == 70, say)
                let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: .expected)
                expect(p.shortfalls.first == bill, "\(say): short from the bill on: \(String(describing: p.shortfalls.first))")
                expect(p.through > end, "\(say): the forecast runs past the end: \(p.through)")
                expect(d.moneyLasts(today: today, scenario: .expected) == !counts, "\(say): money lasts")
                let f = d.retirementForecast(plan, today: today, projection: p, scenario: .expected)
                expect(f.runsOut == (counts ? bill : nil), "\(say): runs out \(String(describing: f.runsOut))")

                // The rest with the TFSA able to cover chequing.
                let (data, chq, tfsa) = household(lifeExpectancy: le, bill: bill, inTFSA: 2_000_000)
                var c = data
                let cp = ProjectionEngine.project(c, today: today, months: c.retirementProjectionMonths(plan, today: today), scenario: .expected)
                expect(cp.shortfalls.isEmpty, "\(say): everything together covers it")

                // The gaps: chequing is $9,000 short in the bill's month.
                let from = max(bill.firstOfMonth, today)
                let gaps = c.planGaps(plan, today: today, projection: cp)
                let want = counts ? ["short Chequing \(from) \(bill) 900000 900000"] : []
                expect(gaps.map { "\($0.kind) \($0.name) \($0.from) \($0.to) \($0.monthly) \($0.most)" } == want, "\(say): gaps \(gaps.map(\.id))")

                // Play asks about it from the 1st of the bill's month (today, in December), with the TFSA to answer.
                let pp = c.playProjection(today: today)!
                let q = c.nextPlayQuestion(today: today, projection: pp)
                if counts {
                    expect(q?.kind == .short && q?.date == from && q?.accounts == [tfsa], "\(say): asked \(String(describing: q))")
                    // Answering with the TFSA moves the $9,000 on the 1st. Before Jan 1, 2027 that's too late for a bill
                    // on Dec 31, so chequing is still short on the bill's day; on Dec 1, 2027 it covers it.
                    if let q {
                        let options = c.playOptions(q, today: today, projection: pp)
                        let lasts = bill < Day(2027, 1, 1) ? bill : nil
                        expect(options.map(\.account.id) == [tfsa] && options[0].lastsUntil == lasts && options[0].first == 900_000
                               && options[0].monthly == 0, "\(say): \(options.map { "\(String(describing: $0.lastsUntil)) \($0.first) \($0.monthly)" })")
                    }
                } else {
                    expect(q == nil, "\(say): nothing to ask: \(String(describing: q))")
                }

                // Suggested transfers: one from the TFSA from the 1st of the bill's month when it can cover the bill. A
                // short day before Jan 1, 2027 it can't (its first transfer is on the 1st), so the one tried is dropped.
                let n = c.suggestTransfers(today: today)
                let made = c.rules.filter { $0.asNeeded == true }.map { "\($0.accountID == tfsa ? "TFSA" : "?") to \($0.toAccountID == chq ? "Chequing" : "?") \($0.schedule.start)" }
                let suggested = counts && bill > Day(2027, 1, 1) ? ["TFSA to Chequing \(from)"] : []
                expect(n == suggested.count && made == suggested, "\(say): suggested \(n) \(made)")
            }
        }
    }
}

extension PlanEndChecks: CheckList {
    static var checks: [Check] {
        [
            ("everyFeatureStopsOnTheSameDay", { PlanEndChecks().everyFeatureStopsOnTheSameDay() }),
            ("endDay", { PlanEndChecks().endDay() }),
        ]
    }
}
