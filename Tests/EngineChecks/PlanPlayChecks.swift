import Foundation
import FinanceCore

/// Play your plan on Plan, on the made-up demo household on Sat 5 Dec 2026: an answer's preview is worked out on a
/// copy and picking it applies exactly what was previewed, in the rates scenario on screen.
///
/// Already pinned elsewhere, so not copied here: questions in time order, answering the rest leaving no question on
/// Expected, and Change bringing a question back with taken-over transfers' ends put back
/// (`ScheduledMovesChecks.playing`, `.changingAnAnswer`).
///
/// Known difference, pinned as it is today: Start Over taking away your own transfer once it's made as needed (#232).
struct PlanPlayChecks {
    let today = Day(2026, 12, 5)

    /// The demo after Start Over, with the first `answered` questions answered by the first account offered.
    func played(_ answered: Int) -> AppData? {
        var d = Demo.make(today: today)
        d.startPlayOver()
        for _ in 0..<answered {
            guard let p = d.playProjection(today: today), let q = d.nextPlayQuestion(today: today, projection: p),
                  let a = q.accounts.first.flatMap(d.account), d.answerPlay(q, with: a, today: today) != nil else { return nil }
        }
        return d
    }

    /// Each account's balance on each day of a forecast.
    func balances(_ p: Projection) -> [UUID: [Cents]] { p.daily.mapValues { $0.map(\.balance) } }

    // MARK: - Checks

    /// Working out each answer's preview changes nothing: three questions in (so an answer takes over from a transfer
    /// before it, changing that one's end), the data is the same after the previews on Expected and on Conservative.
    func previewsWorkOnACopy() {
        guard let d = played(3) else { return expect(false, "the demo plays three questions") }
        let before = d
        var tookOver = false
        for s in [RateScenario.expected, .conservative] {
            guard let p = d.playProjection(today: today, scenario: s), let q = d.nextPlayQuestion(today: today, projection: p) else {
                expect(false, "a fourth question on \(s)"); continue
            }
            let options = d.playOptions(q, today: today, projection: p, scenario: s)
            expect(!options.isEmpty && options.count == q.accounts.count, "\(s): \(options.count) answers for \(q.accounts.count) accounts")
            expect(d == before, "\(s): previewing the \(q.kind) question on \(q.date) changed the data")
            if let a = options.first?.account {
                var c = d
                c.answerPlay(q, with: a, today: today)
                tookOver = tookOver || c.rules.contains { r in before.rules.contains { $0.id == r.id && $0.schedule.end != r.schedule.end } }
            }
        }
        expect(tookOver, "an answer here takes over from a transfer before it, so the copy had something to change")
    }

    /// Picking an answer applies exactly what its preview showed: for every answer to the first question after Start
    /// Over (extra piling up) and to the fourth (short), on Expected and on Conservative, answering it gives the
    /// forecast the preview had, to the cent on every day in every account, and a top-up lasts until the day its
    /// preview said.
    func pickingAppliesWhatWasPreviewed() {
        for answered in [0, 3] {
            guard let d = played(answered) else { expect(false, "the demo plays \(answered) questions"); continue }
            let everyday = d.resolvedRetirement.flatMap { d.everydayAccount($0) }
            for s in [RateScenario.expected, .conservative] {
                guard let p = d.playProjection(today: today, scenario: s), let q = d.nextPlayQuestion(today: today, projection: p) else {
                    expect(false, "question \(answered + 1) on \(s)"); continue
                }
                let options = d.playOptions(q, today: today, projection: p, scenario: s)
                expect(!options.isEmpty, "question \(answered + 1) on \(s) has answers")
                for o in options {
                    var c = d
                    guard c.answerPlay(q, with: o.account, today: today) != nil, let after = c.playProjection(today: today, scenario: s) else {
                        expect(false, "\(s): \(o.account.name) answers the \(q.kind) question on \(q.date)"); continue
                    }
                    expect(balances(after) == balances(o.projection), "\(s): \(o.account.name) for the \(q.kind) question on \(q.date)")
                    if q.kind == .short, let everyday {
                        let lasts = c.firstShort(after, everyday: everyday.id, from: q.date,
                                                 end: min(c.resolvedRetirement?.endDay(today: today) ?? after.through, after.through))
                        expect(lasts == o.lastsUntil, "\(s): \(o.account.name) lasts until \(String(describing: lasts)), "
                               + "previewed \(String(describing: o.lastsUntil))")
                    }
                }
            }
        }
    }

    /// Answer the Rest for Me answers in the rates scenario on screen: after Start Over, pressing it on Conservative,
    /// Expected or Optimistic leaves no question in that scenario's forecast, and a second press has nothing left
    /// to answer and changes nothing.
    func answerRestInTheScenarioOnScreen() {
        for s in RateScenario.allCases {
            guard var d = played(0) else { return expect(false, "Start Over") }
            let first = d.answerRestOfPlay(today: today, scenario: s)
            expect(first > 0, "\(s): the first press answers something: \(first)")
            guard let p = d.playProjection(today: today, scenario: s) else { expect(false, "\(s): a forecast"); continue }
            let left = d.nextPlayQuestion(today: today, projection: p)
            expect(left == nil, "\(s): \(String(describing: left?.kind)) left on \(String(describing: left?.date))")
            let rules = d.rules
            let again = d.answerRestOfPlay(today: today, scenario: s)
            expect(again == 0 && d.rules == rules, "\(s): the second press answered \(again)")
        }
    }

    // MARK: - Known differences

    /// Known difference, see #232: Start Over takes away your own transfer once it's made as needed.
    ///
    /// Your own transfer on Scheduled, "TFSA top-up", $500 from the TFSA to the everyday account on the 1st, June to
    /// August 2027, with your note "Mine: summers off".
    /// - Should be: it stays through Start Over, fixed or made as needed: Start Over takes away the transfers the app
    ///   made ("Transfers you set up yourself stay").
    /// - Today: the fixed one stays, but made as needed it counts as the app's (`isAppMadeTransfer`) and goes.
    func knownDifferenceStartOverTakesYourAsNeededTransfer() {
        let base = Demo.make(today: today)
        guard let everyday = base.resolvedRetirement.flatMap({ base.everydayAccount($0) }),
              let tfsa = base.accounts.first(where: { $0.registration == .tfsa }) else {
            return expect(false, "the demo has an everyday account and a TFSA")
        }
        let fixed = RecurringRule(name: "TFSA top-up", detail: "Mine: summers off", direction: .transfer, amount: .fixed(50_000),
                                  schedule: Schedule(.monthly(.day(1)), start: Day(2027, 6, 1), end: .on(Day(2027, 8, 31))),
                                  accountID: tfsa.id, toAccountID: everyday.id, isEstimate: false)
        var asNeeded = fixed
        asNeeded.asNeeded = true
        for (mine, stays) in [(fixed, true), (asNeeded, false)] {
            var d = base
            d.rules.append(mine)
            // Should be false for both.
            expect(d.isAppMadeTransfer(mine) == !stays, "as needed: \(mine.asNeeded == true), counted as the app's: \(d.isAppMadeTransfer(mine))")
            d.startPlayOver()
            // Should be true for both.
            expect(d.rules.contains { $0.id == mine.id } == stays, "as needed: \(mine.asNeeded == true), still there: \(!stays)")
            expect(!d.rules.contains { d.isAppMadeTransfer($0) }, "Start Over takes away every app-made transfer")
        }
    }
}
