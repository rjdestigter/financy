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

    /// The demo three questions in, with an imported payment matched to the first played transfer, one matched to a
    /// transfer of your own, and one whose item was deleted long ago. Returns the data and the three payments' ids.
    func withMatches() -> (AppData, played: UUID, mine: UUID, old: UUID, first: RecurringRule)? {
        guard var d = played(3), let first = d.rules.first(where: { $0.detail == AppData.playedDetail }),
              let own = d.rules.first(where: { $0.direction == .transfer && !d.isAppMadeTransfer($0) }) else { return nil }
        func row(_ rule: UUID?, _ account: UUID, _ day: Day, _ amount: Cents) -> UUID {
            let t = Transaction(accountID: account, date: day, payee: "Transfer", amount: amount, isTransfer: true,
                                ruleID: rule, fulfills: rule == nil ? nil : day, importHash: UUID().uuidString)
            d.transactions.append(t)
            return t.id
        }
        let played = row(first.id, first.accountID, first.schedule.start, -123_400)
        let mine = row(own.id, own.accountID, own.schedule.start, -56_700)
        let old = row(UUID(), own.accountID, Day(2025, 3, 3), -8_900)
        return (d, played, mine, old, first)
    }

    /// Start Over and Change take the tie off a payment matched to a transfer they remove, as deleting an item does;
    /// a payment matched to your own transfer keeps its tie, and so does one already tied to a deleted item. Putting
    /// the trial back (`replaceRules` with the ties kept before) gives the data back exactly as it was.
    func removedTransfersLoseTheirMatches() {
        guard let (base, played, mine, old, first) = withMatches() else { return expect(false, "the demo plays three questions") }
        let before = base.ruleLinks
        for change in ["Start Over", "Change"] {
            var d = base
            if change == "Start Over" { d.startPlayOver() } else { d.replay(from: first) }
            expect(d.rule(first.id) == nil, "\(change) removes the first played transfer")
            let t = Dictionary(uniqueKeysWithValues: d.transactions.map { ($0.id, $0) })
            expect(t[played]?.ruleID == nil && t[played]?.fulfills == nil, "\(change): the matched payment lost its tie")
            for (id, what) in [(mine, "yours keeps its tie"), (old, "an old tie is left alone")] {
                expect(t[id]?.ruleID != nil && t[id]?.ruleID == before[id]?.ruleID && t[id]?.fulfills == before[id]?.fulfills,
                       "\(change): \(what)")
            }
            d.replaceRules(base.rules, restoring: before)
            expect(d == base, "\(change), then put back: the data is as it was")
        }
    }

    /// Start Over, Change and putting them back leave every payment's amount, date and account as it was: the
    /// total in each account is the same, and so is the number of payments.
    func removingTransfersKeepsEveryPayment() {
        guard let (base, _, _, _, first) = withMatches() else { return expect(false, "the demo plays three questions") }
        func totals(_ d: AppData) -> [UUID: Cents] { d.transactions.reduce(into: [:]) { $0[$1.accountID, default: 0] += $1.amount } }
        func rows(_ d: AppData) -> [String] { d.transactions.map { "\($0.id)|\($0.accountID)|\($0.date)|\($0.amount)" } }
        for change in ["Start Over", "Change"] {
            var d = base
            if change == "Start Over" { d.startPlayOver() } else { d.replay(from: first) }
            expect(totals(d) == totals(base) && rows(d) == rows(base), "\(change) keeps every payment")
            d.replaceRules(base.rules, restoring: base.ruleLinks)
            expect(totals(d) == totals(base) && rows(d) == rows(base), "\(change), then put back, keeps every payment")
        }
    }

    /// Start Over takes away the transfers the app made, not yours (#232).
    ///
    /// Your own transfer on Scheduled, "TFSA top-up", $500 from the TFSA to the everyday account on the 1st, June to
    /// August 2027, with your note "Mine: summers off".
    /// It stays through Start Over, fixed or made as needed ("Transfers you set up yourself stay").
    func startOverKeepsYourAsNeededTransfer() {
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
        for mine in [fixed, asNeeded] {
            var d = base
            d.rules.append(mine)
            expect(!d.isAppMadeTransfer(mine), "as needed: \(mine.asNeeded == true), counted as the app's")
            d.startPlayOver()
            expect(d.rules.contains { $0.id == mine.id }, "as needed: \(mine.asNeeded == true), taken away")
            expect(!d.rules.contains { d.isAppMadeTransfer($0) }, "Start Over takes away every app-made transfer")
        }
    }
}

extension PlanPlayChecks: CheckList {
    static var checks: [Check] {
        [
            ("previewsWorkOnACopy", { PlanPlayChecks().previewsWorkOnACopy() }),
            ("pickingAppliesWhatWasPreviewed", { PlanPlayChecks().pickingAppliesWhatWasPreviewed() }),
            ("answerRestInTheScenarioOnScreen", { PlanPlayChecks().answerRestInTheScenarioOnScreen() }),
            ("removedTransfersLoseTheirMatches", { PlanPlayChecks().removedTransfersLoseTheirMatches() }),
            ("removingTransfersKeepsEveryPayment", { PlanPlayChecks().removingTransfersKeepsEveryPayment() }),
            ("startOverKeepsYourAsNeededTransfer", { PlanPlayChecks().startOverKeepsYourAsNeededTransfer() }),
        ]
    }
}
