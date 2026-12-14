import Foundation
import FinanceCore

/// `Day.clamped(year:month:day:)` (#250): a day of the month past the month's end becomes its last day.
/// Each site that wrote the rule by hand now calls it; `agreesAtReplacedSites` holds them to the old expression.
struct DayClampedChecks {
    /// The expression each site wrote by hand before #250, kept here as the reference.
    func old(_ y: Int, _ m: Int, _ d: Int) -> Day { Day(y, m, min(d, Day.daysIn(y, m))) }

    func lengths(_ y: Int) -> [Int] { [31, y % 4 == 0 && (y % 100 != 0 || y % 400 == 0) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31] }

    /// Every month of 2026–2028, days 0–31: the day itself while the month has it, else the month's last day.
    /// Day 0 stays what it always was, the day before the 1st.
    func everyMonth() {
        for y in 2026...2028 {
            for m in 1...12 {
                let length = lengths(y)[m - 1], first = Day(y, m, 1), last = first.adding(days: length - 1)
                expect(Day.clamped(year: y, month: m, day: 0) == first.adding(days: -1), "\(y)-\(m)-0")
                for d in 1...31 {
                    let got = Day.clamped(year: y, month: m, day: d)
                    expect(got == (d <= length ? first.adding(days: d - 1) : last), "\(y)-\(m)-\(d) gave \(got)")
                }
            }
        }
        // February in a leap year, in other years, and the century rules.
        expect(Day.clamped(year: 2028, month: 2, day: 29) == Day(2028, 2, 29))
        expect(Day.clamped(year: 2028, month: 2, day: 31) == Day(2028, 2, 29))
        expect(Day.clamped(year: 2026, month: 2, day: 29) == Day(2026, 2, 28))
        expect(Day.clamped(year: 2027, month: 2, day: 30) == Day(2027, 2, 28))
        expect(Day.clamped(year: 2000, month: 2, day: 30) == Day(2000, 2, 29))
        expect(Day.clamped(year: 2100, month: 2, day: 29) == Day(2100, 2, 28))
    }

    /// Each replaced site, through its own production code, gives what the old expression gave at its inputs.
    func agreesAtReplacedSites() {
        // Day.adding(months:): every day of 2026–2028, up to two years either way.
        for s in Day(2026, 1, 1).serial...Day(2028, 12, 31).serial {
            let day = Day(serial: s), (y, m, d) = day.ymd
            for n in -24...24 {
                let total = y * 12 + (m - 1) + n, ny = Int(floor(Double(total) / 12)), nm = total - ny * 12 + 1
                expect(day.adding(months: n) == old(ny, nm, d), "\(day) + \(n) months")
            }
        }
        // RetirementPlan.birthday: born on any day of a leap year and of another year, ages 0–100.
        for s in Day(1988, 1, 1).serial...Day(1988, 12, 31).serial + 365 {
            let plan = RetirementPlan(birth: Day(serial: s)), b = plan.birth
            for age in 0...100 { expect(plan.birthday(age) == old(b.year + age, b.month, b.day), "born \(b), \(age)") }
        }
        // Schedule.nominalDates: monthly and yearly on each day of the month, 2026–2028.
        let cal = BusinessCalendar(years: 2026...2028, settings: Settings())
        let start = Day(2026, 1, 1), through = Day(2028, 12, 31)
        for d in 1...31 {
            let monthly = Schedule(.monthly(.day(d)), start: start).nominalDates(through: through, calendar: cal)
            expect(monthly == (2026...2028).flatMap { y in (1...12).map { old(y, $0, d) } }, "monthly on \(d)")
            for m in 1...12 {
                let yearly = Schedule(.yearly(month: m, .day(d)), start: start).nominalDates(through: through, calendar: cal)
                expect(yearly == (2026...2028).map { old($0, m, d) }, "yearly on \(m)-\(d)")
            }
        }
        // The day picker's go(_:_:) lives in the app: the same day of the month, any month, days 1–31.
        for y in 2026...2028 { for m in 1...12 { for d in 1...31 { expect(Day.clamped(year: y, month: m, day: d) == old(y, m, d)) } } }
    }
}

extension DayClampedChecks: CheckList {
    static var checks: [Check] {
        [
            ("everyMonth", { DayClampedChecks().everyMonth() }),
            ("agreesAtReplacedSites", { DayClampedChecks().agreesAtReplacedSites() }),
        ]
    }
}
