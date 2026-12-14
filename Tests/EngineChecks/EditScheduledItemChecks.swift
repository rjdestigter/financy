import Foundation
import FinanceCore

/// edit_scheduled_item (`AssistantEditSchedule.swift`): an assistant changes a scheduled item the way the Scheduled
/// screen's editor does. New dates go through `changeSchedule`, a new amount from a date becomes a dated step, and
/// what the app works out is refused with nothing changed. Made-up items on the demo household, reading off unless said.
struct EditScheduledItemChecks {
    let today = Day(2026, 12, 5)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("edit_scheduled_item", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool("edit_scheduled_item", args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    func rule(_ d: AppData, _ name: String) -> RecurringRule? { d.rules.first { $0.name == name } }
    func payments(_ d: AppData, _ name: String, months: Int = 6) -> [(Day, Cents)] {
        guard let id = rule(d, name)?.id else { return [] }
        return ProjectionEngine.project(d, today: today, months: months).items
            .filter { if case .rule(id) = $0.source { return true }; return false }.map { ($0.nominal, $0.amount) }
    }
    func amounts(_ s: String) -> Set<String> {
        let re = try! NSRegularExpression(pattern: "\\$[0-9,]+(\\.[0-9]{2})?")
        return Set(re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { String(s[Range($0.range, in: s)!]) })
    }

    /// Daycare goes from $650 to $700 from 1 Mar 2027: February is still $650, March on $700, and nothing else changes.
    func amountFromADate() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, ["name": "little explorers daycare", "amount": 700, "amountFrom": "2027-03-01"])
        guard let item = rule(d, "Little Explorers Daycare") else { return expect(false, "no daycare") }
        let steps = [AmountStep(from: item.schedule.start, amount: 65_000), AmountStep(from: Day(2027, 3, 1), amount: 70_000)]
        expect(item.amount == .steps(steps), "\(item.amount)")
        let p = payments(d, "Little Explorers Daycare")
        expect(p.first { $0.0 == Day(2027, 2, 1) }?.1 == -65_000 && p.first { $0.0 == Day(2027, 3, 1) }?.1 == -70_000
               && p.first { $0.0 == Day(2027, 5, 1) }?.1 == -70_000, "\(p)")
        var same = d
        same.rules = before.rules
        func others(_ x: AppData) -> [RecurringRule] { x.rules.filter { $0.name != "Little Explorers Daycare" } }
        expect(same == before && others(d) == others(before),
               "only the daycare changed")
        expect(r.banner == "changed Little Explorers Daycare: amount.", r.banner ?? r.text)
        expect(amounts(r.text) == ["$700.00"], "with reading off, only the amount sent: \(r.text)")
        // With reading on, it says what it was.
        var reading = before
        reading.settings.claudeReads = true
        let on = try call(&reading, ["name": "Little Explorers Daycare", "amount": 700, "amountFrom": "2027-03-01"])
        expect(amounts(on.text) == ["$700.00", "$650.00"], on.text)
    }

    /// Outright: Netflix is $22.99 from its next payment on. A dated amount takes a later step in place of those
    /// after it, and one from the item's start replaces the amount.
    func amountOutright() throws {
        var d = allowed()
        _ = try call(&d, ["name": "Netflix", "amount": 22.99])
        expect(rule(d, "Netflix")?.amount == .fixed(2_299) && payments(d, "Netflix").first?.1 == -2_299, "\(payments(d, "Netflix"))")
        guard let n = rule(d, "Netflix") else { return }
        expect(n.amount(25_00, from: n.schedule.start) == .fixed(2_500), "from the start: outright")
        var s = n
        s.amount = .steps([AmountStep(from: n.schedule.start, amount: 2_000), AmountStep(from: Day(2027, 6, 1), amount: 2_400)])
        let march = [AmountStep(from: n.schedule.start, amount: 2_000), AmountStep(from: Day(2027, 3, 1), amount: 2_200)]
        expect(s.amount(2_200, from: Day(2027, 3, 1)) == .steps(march),
               "the June step goes")
    }

    /// Review of #323: steps that start after the item keep its first amount before them; an outright amount on a
    /// rising item counts the rise again from today even when it's the stored amount; and the matching words can be
    /// cleared, as the editor allows.
    func reviewCases() throws {
        var n = rule(allowed(), "Netflix")!
        n.amount = .steps([AmountStep(from: Day(2027, 6, 1), amount: 2_000)])
        let march = [AmountStep(from: n.schedule.start, amount: 2_000), AmountStep(from: Day(2027, 3, 1), amount: 2_200)]
        expect(n.amount(2_200, from: Day(2027, 3, 1)) == .steps(march),
               "February keeps the first step's amount")
        var d = allowed()
        let gym = d.rules.firstIndex { $0.name == "Gym membership" }!
        d.rules[gym].rises = AmountRise(rate: 0.1, from: Day(2025, 1, 1))
        let r = try call(&d, ["name": "Gym membership", "amount": 64.99])
        expect(d.rules[gym].rises?.from == today && d.rules[gym].amount == .fixed(6_499) && r.banner == "changed Gym membership: amount.",
               r.banner ?? r.text)
        expect(payments(d, "Gym membership").first?.1 == -6_499, "today's dollars: \(payments(d, "Gym membership"))")
        let cleared = try call(&d, ["name": "Netflix", "matchText": [String]()])
        expect(rule(d, "Netflix")?.matchText == [] && cleared.text.contains("by amount and date"), cleared.text)
    }

    /// Second review: an earlier start in the same call keeps the old amount until `amountFrom`; "it was" is the payment
    /// with its rise; a `matchText` that isn't a list of words is refused, not taken as none.
    func secondReviewCases() throws {
        var d = allowed()
        let n = d.rules.firstIndex { $0.name == "Netflix" }!
        d.rules[n].schedule = Schedule(.monthly(.day(1)), start: Day(2027, 3, 1))
        d.rules[n].amount = .fixed(600)
        _ = try call(&d, ["name": "Netflix", "startDate": "2027-01-01", "amount": 7, "amountFrom": "2027-02-01"])
        let steps = [AmountStep(from: Day(2027, 1, 1), amount: 600), AmountStep(from: Day(2027, 2, 1), amount: 700)]
        expect(d.rules[n].amount == .steps(steps),
               "January keeps $6: \(d.rules[n].amount)")

        var reading = allowed()
        reading.settings.claudeReads = true
        let gym = reading.rules.firstIndex { $0.name == "Gym membership" }!
        reading.rules[gym].amount = .fixed(10_000)
        reading.rules[gym].rises = AmountRise(rate: 0.1, from: Day(2025, 1, 1))
        let grown = reading.rules[gym].expectedPayment(on: today, received: [:], inflation: reading.inflationRate).amount
        let r = try call(&reading, ["name": "Gym membership", "amount": 120])
        expect(grown > 10_000 && r.text.contains("(it was \(Money.format(grown)))"), "with its rise: \(r.text)")

        let words = d.rules[n].matchText
        for bad: Any in ["netflix", [1, 2], ["netflix", 3]] {
            let m = refusal(d, ["name": "Netflix", "matchText": bad]) ?? "went through"
            expect(m.contains("list of words") && m.contains("Nothing was changed"), m)
        }
        expect(d.rules[n].matchText == words, "the words it had stay")
    }

    /// Paused, the gym is off the forecast and still there; started again, it's back.
    func pauseAndResume() throws {
        var d = allowed()
        let count = d.rules.count
        let r = try call(&d, ["name": "Gym", "active": false])
        expect(rule(d, "Gym membership")?.isActive == false && payments(d, "Gym membership").isEmpty && d.rules.count == count, r.text)
        expect(r.banner == "changed Gym membership: paused.", r.banner ?? r.text)
        _ = try call(&d, ["name": "Gym", "active": true])
        expect(rule(d, "Gym membership")?.isActive == true && payments(d, "Gym membership").count == 6)
        let again = try call(&d, ["name": "Gym", "active": true])
        expect(again.banner == nil, again.text)
    }

    /// New dates go through changeSchedule: daycare paid on 1 Dec moves to the 5th, December stays paid, and the data is
    /// what the editor's own change leaves.
    func newDatesKeepWhatsPaid() throws {
        let before = allowed()
        guard let item = rule(before, "Little Explorers Daycare"),
              before.transactions.contains(where: { $0.ruleID == item.id && $0.fulfills == Day(2026, 12, 1) }) else {
            return expect(false, "the demo paid December's daycare")
        }
        var d = before
        let r = try call(&d, ["name": "Little Explorers Daycare", "frequency": "monthly", "startDate": "2026-12-05"])
        var screen = before
        var s = item.schedule
        s.recurrence = .monthly(.day(5)); s.start = Day(2026, 12, 5)
        let moves = screen.changeSchedule(of: item.id, to: s, today: today)
        expect(d == screen && !moves.isEmpty, "the same as the editor")
        expect(payments(d, "Little Explorers Daycare").first?.0 == Day(2027, 1, 5), "December isn't expected again")
        expect(r.text.contains("stays paid") && r.text.contains("Next: Jan 5, 2027"), r.text)
        // An end date, and "none" to take it away.
        _ = try call(&d, ["name": "Little Explorers Daycare", "endDate": "2027-06-30"])
        expect(payments(d, "Little Explorers Daycare", months: 12).count == 6)
        _ = try call(&d, ["name": "Little Explorers Daycare", "endDate": "none"])
        expect(rule(d, "Little Explorers Daycare")?.schedule.end == .never)
    }

    /// Account, category, name and matching words; a job's pay can move account even though its amount can't change.
    func otherFields() throws {
        var d = allowed()
        _ = try call(&d, ["name": "Spotify", "newName": "Spotify Family", "account": "Cashback Mastercard",
                          "category": "Subscriptions", "matchText": ["Spotify", "SPOTIFY AB"]])
        guard let s = rule(d, "Spotify Family") else { return expect(false, "renamed") }
        expect(s.accountID == d.accounts.first { $0.name == "Cashback Mastercard" }?.id && s.matchText == ["spotify", "spotify ab"], "\(s)")
        guard let pay = d.jobs.first?.ruleID.flatMap({ id in d.rules.first { $0.id == id } }) else { return expect(false, "a job") }
        _ = try call(&d, ["name": pay.name, "account": "High-Interest Savings"])
        expect(d.rule(pay.id)?.accountID == d.accounts.first { $0.name == "High-Interest Savings" }?.id)
    }

    /// Refused, with nothing changed.
    func refusals() throws {
        let d = allowed()
        var rising = d
        rising.rules[rising.rules.firstIndex { $0.name == "Gym membership" }!].rises = AmountRise(rate: 0.1, from: Day(2026, 1, 1))
        var seasonal = d
        let gym = seasonal.rules.firstIndex { $0.name == "Gym membership" }!
        seasonal.rules[gym].amount = .seasonal([SeasonPeriod(1, 6, 6_000), SeasonPeriod(7, 12, 7_000)])
        let card = ProjectionEngine.project(d, today: today).items.first { if case .cardPayment = $0.source { return true }; return false }
        let pay = d.jobs.first?.ruleID.flatMap { id in d.rules.first { $0.id == id }?.name } ?? "no job"
        let cases: [(AppData, [String: Any], String)] = [
            (d, ["name": "Yacht club", "amount": 10], "Nothing scheduled is called"),
            (d, ["name": "s", "amount": 10], "More than one item matches"),
            (d, ["name": card?.name ?? "no card payment", "amount": 10], "worked out by the app"),
            (d, ["name": pay, "amount": 10], "record a raise"),
            (d, ["name": "Enmax", "amount": 10], "from its bills"),
            (seasonal, ["name": "Gym membership", "amount": 10], "month of the year"),
            (seasonal, ["name": "Gym membership", "amount": 10, "amountFrom": "2027-01-01"], "month of the year"),
            (d, ["name": "Bow Valley Health", "amount": 10], "set dates"),
            (d, ["name": "Netflix", "amount": 0], "more than zero"),
            (d, ["name": "Netflix", "amountFrom": "2027-01-01"], "needs the `amount`"),
            (d, ["name": "Netflix", "category": "Salary"], "income category"),
            (d, ["name": "Canada Child Benefit", "category": "Groceries"], "spending category"),
            (d, ["name": "Savings", "toAccount": "Everyday Chequing"], "account it comes from"),
            (d, ["name": "Netflix", "toAccount": "Everyday Chequing"], "isn't a transfer"),
            (d, ["name": "Netflix", "endDate": "2020-01-01"], "before the start"),
            (d, ["name": "Netflix", "frequency": "monthly"], "needs the `startDate`"),
            (d, ["name": "Netflix", "frequency": "daily", "startDate": "2027-01-01"], "`frequency` should be"),
            (d, ["name": "Netflix", "newName": "spotify"], "already scheduled"),
            (rising, ["name": "Gym membership", "amount": 70, "amountFrom": "2027-03-01"], "rises each year"),
            (d, ["name": "Netflix", "startDate": "2027-02-30"], "like 2026-12-15")
        ]
        for (data, args, says) in cases {
            let m = refusal(data, args)
            expect(m?.contains(says) == true, "\(args): \(m ?? "went through")")
        }
        var off = d
        off.settings.claudeActs = nil
        do { _ = try call(&off, ["name": "Netflix", "amount": 5]); expect(false, "needs the switch") }
        catch let e as AssistantSwitchOff { expect(e.which == .acting) }
    }

    /// Undo puts the item back as it was.
    func undo() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, ["name": "Netflix", "amount": 24.99, "active": false])
        let undo = DataUndo(before: before, after: d)
        expect(r.banner != nil && undo.isSafe(on: d) && undo.before == before, "Undo takes it back")
    }
}

extension EditScheduledItemChecks: CheckList {
    static var checks: [Check] {
        [
            ("amountFromADate", { try EditScheduledItemChecks().amountFromADate() }),
            ("amountOutright", { try EditScheduledItemChecks().amountOutright() }),
            ("reviewCases", { try EditScheduledItemChecks().reviewCases() }),
            ("secondReviewCases", { try EditScheduledItemChecks().secondReviewCases() }),
            ("pauseAndResume", { try EditScheduledItemChecks().pauseAndResume() }),
            ("newDatesKeepWhatsPaid", { try EditScheduledItemChecks().newDatesKeepWhatsPaid() }),
            ("otherFields", { try EditScheduledItemChecks().otherFields() }),
            ("refusals", { try EditScheduledItemChecks().refusals() }),
            ("undo", { try EditScheduledItemChecks().undo() }),
        ]
    }
}
