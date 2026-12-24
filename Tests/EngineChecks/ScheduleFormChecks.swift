import FinanceCore
import Foundation

/// A one-time item's form is a name, an amount and one date (#513): what it hides, and what it saves.
struct ScheduleFormChecks {
    let today = Day(2026, 12, 7)
    let cal = BusinessCalendar(years: 2025...2029)

    /// As an older app saved one: added on the 7th for the 18th, moved off weekends, ending after one time.
    var older: Schedule { Schedule(.once(Day(2026, 12, 18)), shift: .before, start: Day(2026, 12, 7), end: .after(count: 1)) }

    func dates(_ s: Schedule) -> [Day] { s.occurrences(from: Day(2025, 1, 1), through: Day(2029, 12, 31), calendar: cal).map(\.actual) }

    /// Only the date shows for a one-time item; a repeating one shows the rest. A pattern or rise it already has
    /// still shows, so it can be undone.
    func oneTimeShowsOnlyTheDate() {
        let monthly = Schedule(.monthly(.day(15)), start: today)
        expect(!ScheduleForm.showsRepeating(older), "one-time: no weekend choice, start, end or next dates")
        expect(ScheduleForm.showsRepeating(monthly), "monthly: weekend choice, start, end and next dates")
        expect(!ScheduleForm.showsAmountPattern(older, amount: .fixed(150_000)), "one-time, one amount: no amount pattern")
        expect(ScheduleForm.showsAmountPattern(monthly, amount: .fixed(150_000)), "monthly: amount pattern offered")
        let seasons = AmountRule.seasonal([SeasonPeriod(1, 6, 10_000), SeasonPeriod(7, 12, 12_000)])
        expect(ScheduleForm.showsAmountPattern(older, amount: seasons), "one-time with seasons already: the pattern still shows")
        expect(!ScheduleForm.showsRise(older, rises: nil), "one-time: no rise each year")
        expect(ScheduleForm.showsRise(older, rises: AmountRise(from: today)), "one-time with a rise already: it still shows")
        expect(ScheduleForm.showsRise(monthly, rises: nil), "monthly: rise each year offered")
    }

    /// Picking the date saves start = date, kept on that day, no end: one payment on the day picked, whatever day.
    func pickedDateSavesOnePaymentThatDay() {
        let picked = Day(2026, 12, 26)  // A Saturday and Boxing Day.
        let s = ScheduleForm.oneTime(older, on: picked)
        expect(s.recurrence == .once(picked) && s.start == picked && s.shift == .keep && s.end == .never,
               "picked \(picked): saved as \(s)")
        expect(dates(s) == [picked], "one payment, on \(picked): \(dates(s))")
        expect(ScheduleForm.oneTime(s, on: picked) == s, "saving the same date again changes nothing")
        // Every day of two years, month ends, Feb 29, weekends and holidays included: once, on that day.
        var day = Day(2027, 1, 1), wrong: [Day] = []
        while day <= Day(2028, 12, 31) {
            if dates(ScheduleForm.oneTime(older, on: day)) != [day] { wrong.append(day) }
            day = day.adding(days: 1)
        }
        expect(wrong.isEmpty, "one payment on the day picked, every day of 2027-28: wrong on \(wrong.prefix(5))")
    }

    /// Once to repeating starts on the date; back to once keeps it. The hidden end doesn't come back with it.
    func switchingKeepsTheDate() {
        let monthly = ScheduleForm.repeating(older, as: { HowOften.monthly.recurrence(from: $0) })
        expect(monthly.start == Day(2026, 12, 18) && monthly.recurrence == .monthly(.day(18)) && monthly.end == .never,
               "once on Dec 18 to monthly: \(monthly)")
        let back = ScheduleForm.oneTime(monthly, on: monthly.placedOn)
        expect(back.recurrence == .once(Day(2026, 12, 18)) && back.start == Day(2026, 12, 18), "back to once: \(back)")
        // Repeating to repeating keeps its start and end, as before.
        let ending = Schedule(.monthly(.day(3)), start: Day(2027, 3, 3), end: .on(Day(2027, 12, 31)))
        let weekly = ScheduleForm.repeating(ending, as: { .weekly(weeks: 1, anchor: $0) })
        expect(weekly.start == Day(2027, 3, 3) && weekly.end == .on(Day(2027, 12, 31)), "monthly to weekly: \(weekly)")
        expect(ScheduleForm.oneTime(ending, on: ending.placedOn).recurrence == .once(Day(2027, 3, 3)), "monthly to once: its start")
    }

    /// An older one-time item opens on its date, and comes to the same one payment it always did.
    func olderItemOpensOnItsDate() {
        expect(older.placedOn == Day(2026, 12, 18), "the form's date is the payment's: \(older.placedOn)")
        expect(dates(older) == [Day(2026, 12, 18)], "still one payment, on Dec 18: \(dates(older))")
    }

    /// Made with only a name, an amount and a date, it's in the forecast once, for its amount, on that day.
    func madeFromTheFormIsForecastOnce() {
        var d = Demo.make(today: today)
        let picked = Day(2026, 12, 19)  // A Saturday.
        let account = d.accounts.first { $0.kind == .chequing }!.id
        let fresh = Schedule(.monthly(.day(1)), shift: .before, start: today, end: .after(count: 12))
        let rule = RecurringRule(name: "Extra mortgage payment", direction: .expense, amount: .fixed(150_000),
                                 schedule: ScheduleForm.oneTime(fresh, on: picked), accountID: account)
        let before = ProjectionEngine.project(d, today: today, months: 3)
        d.rules.append(rule)
        let after = ProjectionEngine.project(d, today: today, months: 3)
        let its = after.items.filter { $0.source == .rule(rule.id) }
        expect(its.map(\.date) == [picked] && its.map(\.amount) == [-150_000],
               "one payment of $1,500 on \(picked): \(its.map { ($0.date, $0.amount) })")
        // Money conserved: the account has exactly $1,500 less from that day, and nothing changes before it.
        func change(_ day: Day) -> Cents { (before.balance(account, on: day) ?? 0) - (after.balance(account, on: day) ?? 0) }
        expect(change(picked.adding(days: -1)) == 0 && change(picked) == 150_000,
               "chequing: \(change(picked.adding(days: -1))) less the day before, \(change(picked)) less on the day")
    }
}

extension ScheduleFormChecks: CheckList {
    static var checks: [Check] {
        [
            ("oneTimeShowsOnlyTheDate", { ScheduleFormChecks().oneTimeShowsOnlyTheDate() }),
            ("pickedDateSavesOnePaymentThatDay", { ScheduleFormChecks().pickedDateSavesOnePaymentThatDay() }),
            ("switchingKeepsTheDate", { ScheduleFormChecks().switchingKeepsTheDate() }),
            ("olderItemOpensOnItsDate", { ScheduleFormChecks().olderItemOpensOnItsDate() }),
            ("madeFromTheFormIsForecastOnce", { ScheduleFormChecks().madeFromTheFormIsForecastOnce() }),
        ]
    }
}
