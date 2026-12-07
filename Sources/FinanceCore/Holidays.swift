import Foundation

public struct Holiday: Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// The calendar date of the holiday.
    public var date: Day
    /// The day businesses take off (Mon after a weekend Christmas, for example).
    public var observed: Day
    public var bankClosed: Bool
    public var noPayroll: Bool
    public var note: String
}

/// Alberta and federal statutory holidays, with defaults for banks and payroll.
public enum AlbertaHolidays {
    struct Def: Sendable {
        let id: String, name: String
        let date: @Sendable (Int) -> Day
        let bank: Bool, payroll: Bool
        let note: String
    }

    static let defs: [Def] = [
        Def(id: "new-year", name: "New Year's Day", date: { Day($0, 1, 1) }, bank: true, payroll: true, note: ""),
        Def(id: "family-day", name: "Family Day", date: { Day.nth(3, weekday: 1, of: 2, $0) }, bank: true, payroll: true, note: ""),
        Def(id: "good-friday", name: "Good Friday", date: { easter($0).adding(days: -2) }, bank: true, payroll: true, note: ""),
        Def(id: "victoria-day", name: "Victoria Day", date: { victoriaDay($0) }, bank: true, payroll: true, note: ""),
        Def(id: "canada-day", name: "Canada Day", date: { Day($0, 7, 1) }, bank: true, payroll: true, note: ""),
        Def(id: "heritage-day", name: "Heritage Day", date: { Day.nth(1, weekday: 1, of: 8, $0) }, bank: true, payroll: false, note: "Optional in Alberta"),
        Def(id: "labour-day", name: "Labour Day", date: { Day.nth(1, weekday: 1, of: 9, $0) }, bank: true, payroll: true, note: ""),
        Def(id: "truth-reconciliation", name: "Truth and Reconciliation", date: { Day($0, 9, 30) }, bank: false, payroll: true, note: "Federal holiday"),
        Def(id: "thanksgiving", name: "Thanksgiving", date: { Day.nth(2, weekday: 1, of: 10, $0) }, bank: true, payroll: true, note: ""),
        Def(id: "remembrance-day", name: "Remembrance Day", date: { Day($0, 11, 11) }, bank: true, payroll: true, note: ""),
        Def(id: "christmas", name: "Christmas Day", date: { Day($0, 12, 25) }, bank: true, payroll: true, note: ""),
        Def(id: "boxing-day", name: "Boxing Day", date: { Day($0, 12, 26) }, bank: true, payroll: true, note: "")
    ]

    /// Victoria Day: the Monday before May 25.
    static func victoriaDay(_ y: Int) -> Day {
        let may24 = Day(y, 5, 24)
        return may24.adding(days: -((may24.weekday - 1 + 7) % 7))
    }

    public static func holidays(_ year: Int, overrides: [String: HolidayOverride] = [:]) -> [Holiday] {
        var out: [Holiday] = []
        for d in defs {
            let date = d.date(year)
            var observed = date
            if d.id == "boxing-day" {
                // Boxing Day moves past both the weekend and an observed Christmas.
                let xmas = Day(year, 12, 25)
                if xmas.weekday == 6 { observed = Day(year, 12, 28) }        // Sat Xmas → Mon 27, Tue 28
                else if xmas.weekday == 7 { observed = Day(year, 12, 27) }   // Sun Xmas → Mon 26 (Boxing Day), Tue 27
                else if date.weekday == 6 { observed = date.adding(days: 2) }
            } else if d.id == "christmas" && date.weekday == 7 {
                observed = date.adding(days: 1)
            } else if date.weekday == 6 {
                observed = date.adding(days: 2)
            } else if date.weekday == 7 {
                observed = date.adding(days: 1)
            }
            let o = overrides[d.id]
            out.append(Holiday(id: d.id, name: d.name, date: date, observed: observed,
                               bankClosed: o?.bank ?? d.bank, noPayroll: o?.payroll ?? d.payroll, note: d.note))
        }
        return out
    }

    /// Anonymous Gregorian algorithm.
    public static func easter(_ y: Int) -> Day {
        let a = y % 19, b = y / 100, c = y % 100, d = b / 4, e = b % 4
        let f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4, k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return Day(y, month, day)
    }
}

/// Answers "is this a business day?" for banks or payroll, with caching per year.
public struct BusinessCalendar: Sendable {
    let bankClosed: Set<Day>
    let payrollOff: Set<Day>
    public let holidaysByDay: [Day: Holiday]

    public init(years: ClosedRange<Int>, settings: Settings = Settings()) {
        var bank = Set<Day>(), pay = Set<Day>(), byDay: [Day: Holiday] = [:]
        for y in years {
            for h in AlbertaHolidays.holidays(y, overrides: settings.holidayOverrides) {
                if h.bankClosed { bank.insert(h.observed) }
                if h.noPayroll { pay.insert(h.observed) }
                byDay[h.observed] = h
            }
        }
        for d in settings.extraDaysOff { bank.insert(d); pay.insert(d) }
        bankClosed = bank; payrollOff = pay; holidaysByDay = byDay
    }

    public func isBusinessDay(_ d: Day, _ kind: CalendarKind) -> Bool {
        if d.isWeekend { return false }
        return !(kind == .bank ? bankClosed : payrollOff).contains(d)
    }

    public func adjust(_ d: Day, _ shift: Shift, _ kind: CalendarKind) -> Day {
        guard shift != .keep else { return d }
        var x = d
        let step = shift == .before ? -1 : 1
        while !isBusinessDay(x, kind) { x = x.adding(days: step) }
        return x
    }

    /// Why a day isn't a business day, for "moved from" notes.
    public func reason(_ d: Day) -> String {
        if let h = holidaysByDay[d] { return h.name }
        return d.weekday == 6 ? "Saturday" : d.weekday == 7 ? "Sunday" : "day off"
    }

    public func lastBusinessDay(_ year: Int, _ month: Int, _ kind: CalendarKind) -> Day {
        var d = Day(year, month, Day.daysIn(year, month))
        while !isBusinessDay(d, kind) { d = d.adding(days: -1) }
        return d
    }
}
