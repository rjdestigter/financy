import Foundation
import FinanceCore

/// `Day.clamped(year:month:day:)` (#250): a day of the month past the month's end becomes its last day.
struct DayClampedChecks {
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
}
