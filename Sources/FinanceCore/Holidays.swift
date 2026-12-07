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
    /// The weekday payroll takes off for it: `observed`, or nil in a year when the holiday falls on a weekend
    /// and employers give no other day for it (Remembrance Day in Nova Scotia).
    public var payrollDay: Day?
}

/// Each province's and territory's holidays, with defaults for banks and payroll that Settings can change.
///
/// Payroll's default is whether the day is a statutory holiday for ordinary employees there. Banks' default is
/// the federal list (banks are federally regulated, so they close on those days everywhere) plus the province's
/// own days. Alberta's defaults are older than this rule and are kept as they were, so files made when the app
/// knew only Alberta forecast the same.
public enum Holidays {
    struct Def: Sendable {
        let id: String, name: String
        let date: @Sendable (Int) -> Day
        let bank: Bool, payroll: Bool
        let note: String
        /// On a weekend, employers give the next weekday instead. False when the law ties the day to its date.
        var payrollMoves = true
    }

    static let alberta: [Def] = [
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

    /// The year's days for a province, in calendar order.
    static func defs(_ p: Province) -> [Def] {
        if p == .alberta { return alberta }
        let notStatutory = "Not a statutory holiday in \(p.nameInASentence)"
        // A day banks close for everywhere; `statutory` says whether employers in the province give it too.
        func federal(_ id: String, _ name: String, statutory: Bool, note: String? = nil, payrollMoves: Bool = true,
                     _ date: @escaping @Sendable (Int) -> Day) -> Def {
            Def(id: id, name: name, date: date, bank: true, payroll: statutory, note: note ?? (statutory ? "" : notStatutory),
                payrollMoves: payrollMoves)
        }
        // A day of the province's own.
        func own(_ id: String, _ name: String, statutory: Bool = true, bank: Bool = true, note: String? = nil, _ date: @escaping @Sendable (Int) -> Day) -> Def {
            Def(id: id, name: name, date: date, bank: bank, payroll: statutory, note: note ?? (statutory ? "" : notStatutory))
        }
        var out: [Def] = [federal("new-year", "New Year's Day", statutory: true) { Day($0, 1, 1) }]

        // The third Monday in February, where there is one.
        let february: String? = switch p {
        case .britishColumbia, .newBrunswick, .ontario, .saskatchewan: "Family Day"
        case .manitoba: "Louis Riel Day"
        case .novaScotia: "Heritage Day"
        case .princeEdwardIsland: "Islander Day"
        default: nil
        }
        if let february { out.append(own("family-day", february) { Day.nth(3, weekday: 1, of: 2, $0) }) }

        if p == .quebec {
            out.append(federal("good-friday", "Good Friday", statutory: true, note: "Employers give this or Easter Monday") { easter($0).adding(days: -2) })
            out.append(own("easter-monday", "Easter Monday", statutory: false, bank: false, note: "Some employers give this instead of Good Friday") { easter($0).adding(days: 1) })
        } else {
            out.append(federal("good-friday", "Good Friday", statutory: true) { easter($0).adding(days: -2) })
        }

        let atlantic: Set<Province> = [.newBrunswick, .newfoundlandAndLabrador, .novaScotia, .princeEdwardIsland]
        out.append(federal("victoria-day", p == .quebec ? "National Patriots' Day" : "Victoria Day", statutory: !atlantic.contains(p)) { victoriaDay($0) })

        if p == .northwestTerritories || p == .yukon {
            out.append(own("indigenous-peoples-day", "National Indigenous Peoples Day") { Day($0, 6, 21) })
        }
        if p == .quebec { out.append(own("fete-nationale", "Fête nationale") { Day($0, 6, 24) }) }

        out.append(federal("canada-day", p == .newfoundlandAndLabrador ? "Memorial Day and Canada Day" : "Canada Day", statutory: true) { Day($0, 7, 1) })
        if p == .nunavut { out.append(own("nunavut-day", "Nunavut Day") { Day($0, 7, 9) }) }

        // The first Monday in August: statutory in some places, widely taken in others, and not a day off at all
        // in Quebec, Newfoundland and Labrador, Prince Edward Island and Yukon.
        let august: (name: String, statutory: Bool)? = switch p {
        case .britishColumbia: ("British Columbia Day", true)
        case .newBrunswick: ("New Brunswick Day", true)
        case .saskatchewan: ("Saskatchewan Day", true)
        case .northwestTerritories, .nunavut: ("Civic Holiday", true)
        case .manitoba: ("Terry Fox Day", false)
        case .novaScotia: ("Natal Day", false)
        case .ontario: ("Civic Holiday", false)
        default: nil
        }
        if let august {
            out.append(own("civic-holiday", august.name, statutory: august.statutory,
                           note: august.statutory ? "" : "\(notStatutory), but many employers give it") { Day.nth(1, weekday: 1, of: 8, $0) })
        }
        if p == .yukon { out.append(own("discovery-day", "Discovery Day") { Day.nth(3, weekday: 1, of: 8, $0) }) }

        out.append(federal("labour-day", "Labour Day", statutory: true) { Day.nth(1, weekday: 1, of: 9, $0) })

        let reconciliation: Set<Province> = [.britishColumbia, .manitoba, .northwestTerritories, .nunavut, .princeEdwardIsland, .yukon]
        out.append(federal("truth-reconciliation", p == .manitoba ? "Orange Shirt Day" : "Truth and Reconciliation",
                           statutory: reconciliation.contains(p),
                           note: reconciliation.contains(p) ? "" : "Federal holiday; not a statutory holiday in \(p.nameInASentence)") { Day($0, 9, 30) })

        out.append(federal("thanksgiving", "Thanksgiving", statutory: !atlantic.contains(p)) { Day.nth(2, weekday: 1, of: 10, $0) })

        let remembrance: (statutory: Bool, note: String?) = switch p {
        case .manitoba: (false, "Not a general holiday in Manitoba; most businesses close for the morning")
        case .novaScotia: (true, "Under Nova Scotia's Remembrance Day Act, always on November 11")
        case .ontario, .quebec: (false, nil)
        default: (true, nil)
        }
        // Nova Scotia's Act ties the day to November 11: on a weekend, banks may take the Monday, but ordinary
        // employers give no other day, so pay dated that Monday doesn't move.
        out.append(federal("remembrance-day", "Remembrance Day", statutory: remembrance.statutory, note: remembrance.note,
                           payrollMoves: p != .novaScotia) { Day($0, 11, 11) })

        out.append(federal("christmas", "Christmas Day", statutory: true) { Day($0, 12, 25) })
        out.append(federal("boxing-day", "Boxing Day", statutory: p == .ontario) { Day($0, 12, 26) })
        return out
    }

    /// Victoria Day: the Monday before May 25.
    static func victoriaDay(_ y: Int) -> Day {
        let may24 = Day(y, 5, 24)
        return may24.adding(days: -((may24.weekday - 1 + 7) % 7))
    }

    public static func holidays(_ year: Int, province: Province = .alberta, overrides: [String: HolidayOverride] = [:]) -> [Holiday] {
        var out: [Holiday] = []
        for d in defs(province) {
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
                               bankClosed: o?.bank ?? d.bank, noPayroll: o?.payroll ?? d.payroll, note: d.note,
                               payrollDay: d.payrollMoves || observed == date ? observed : nil))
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
            for h in Holidays.holidays(y, province: settings.home, overrides: settings.holidayOverrides) {
                if h.bankClosed { bank.insert(h.observed) }
                if h.noPayroll, let day = h.payrollDay { pay.insert(day) }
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
