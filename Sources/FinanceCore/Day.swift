import Foundation

/// A calendar date with no time or time zone. Money moves on days, not instants,
/// so the whole engine works in `Day`s to avoid time-zone surprises.
public struct Day: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    /// Days since 1970-01-01.
    public let serial: Int

    public init(serial: Int) { self.serial = serial }

    public init(_ year: Int, _ month: Int, _ day: Int) {
        serial = Day.daysFromCivil(year, month, day)
    }

    public var ymd: (year: Int, month: Int, day: Int) { Day.civilFromDays(serial) }
    public var year: Int { ymd.year }
    public var month: Int { ymd.month }
    public var day: Int { ymd.day }

    /// 1 = Monday … 7 = Sunday (ISO).
    public var weekday: Int { ((serial % 7) + 7 + 3) % 7 + 1 }
    public var isWeekend: Bool { weekday >= 6 }

    public func adding(days n: Int) -> Day { Day(serial: serial + n) }
    public func adding(months n: Int) -> Day {
        let (y, m, d) = ymd
        let total = y * 12 + (m - 1) + n
        let ny = Int(floor(Double(total) / 12)), nm = total - ny * 12 + 1
        return Day.clamped(year: ny, month: nm, day: d)
    }
    public func days(until other: Day) -> Int { other.serial - serial }
    /// Days in an average year, leap years included: how a span of days is counted in years.
    public static let daysPerYear = 365.25
    /// The years from this day to `other`, with a fraction: below zero when `other` is earlier.
    public func years(until other: Day) -> Double { Double(days(until: other)) / Day.daysPerYear }
    /// What 1 grows to from this day to `other` at `perYear` a year (1.02 for 2%): 1 when `other` isn't later.
    public func growth(_ perYear: Double, until other: Day) -> Double { pow(perYear, max(0, years(until: other))) }

    public var firstOfMonth: Day { Day(year, month, 1) }
    public var lastOfMonth: Day { Day(year, month, Day.daysIn(year, month)) }
    /// `day` in that month, or the month's last day when the month is shorter: the 31st of April is the 30th.
    public static func clamped(year: Int, month: Int, day: Int) -> Day { Day(year, month, min(day, daysIn(year, month))) }

    public static func < (a: Day, b: Day) -> Bool { a.serial < b.serial }

    public static func daysIn(_ year: Int, _ month: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// The nth weekday (1 = Monday) of a month; n = -1 for the last one.
    public static func nth(_ n: Int, weekday: Int, of month: Int, _ year: Int) -> Day {
        if n > 0 {
            let first = Day(year, month, 1)
            let offset = (weekday - first.weekday + 7) % 7
            return first.adding(days: offset + (n - 1) * 7)
        }
        let last = Day(year, month, daysIn(year, month))
        return last.adding(days: -((last.weekday - weekday + 7) % 7))
    }

    public static func today(_ date: Date = Date(), calendar: Calendar = .current) -> Day {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return Day(c.year!, c.month!, c.day!)
    }

    public var date: Date {
        var c = DateComponents(); c.year = year; c.month = month; c.day = day; c.hour = 12
        return Calendar.current.date(from: c)!
    }

    /// "YYYY-MM-DD". Written out by hand: forecasts make these by the thousand, and `String(format:)` is slow.
    public var description: String {
        let (y, m, d) = ymd
        guard (0...9999).contains(y) else { return String(format: "%04d-%02d-%02d", y, m, d) }
        return String(unsafeUninitializedCapacity: 10) { b in
            let zero = UInt8(ascii: "0"), dash = UInt8(ascii: "-")
            b[0] = zero + UInt8(y / 1000); b[1] = zero + UInt8(y / 100 % 10); b[2] = zero + UInt8(y / 10 % 10); b[3] = zero + UInt8(y % 10)
            b[4] = dash; b[5] = zero + UInt8(m / 10); b[6] = zero + UInt8(m % 10)
            b[7] = dash; b[8] = zero + UInt8(d / 10); b[9] = zero + UInt8(d % 10)
            return 10
        }
    }

    /// "2026-12-15": a four-digit year, a month from 1 to 12 and a day that month has. Nil for anything else.
    public init?(iso: String) {
        let p = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 3, p[0].count == 4, (1...2).contains(p[1].count), (1...2).contains(p[2].count),
              p.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]), (1...12).contains(m), (1...Day.daysIn(y, m)).contains(d)
        else { return nil }
        self.init(y, m, d)
    }

    /// Any three numbers split by dashes, a day past a month's end counted on into the next: how the data file has
    /// always been read, so a date edited by hand never stops it opening.
    init?(rollingISO iso: String) {
        let p = iso.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        self.init(p[0], p[1], p[2])
    }

    // Codable as "YYYY-MM-DD" so the data file stays readable. Only a decoder from `JSONDecoder.dataFile()` takes a
    // date that doesn't exist; any other file is refused, naming the field.
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        let lenient = decoder.userInfo[.rollingDays] as? Bool == true
        guard let d = Day(iso: s) ?? (lenient ? Day(rollingISO: s) : nil) else {
            let field = decoder.codingPath.last.map(\.stringValue) ?? "date"
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "“\(field)” should be a date like 2026-12-15."))
        }
        self = d
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer(); try c.encode(description)
    }

    // Howard Hinnant's civil-date algorithms.
    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
    static func civilFromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        return (m <= 2 ? y + 1 : y, m, d)
    }
}

public extension Day {
    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let weekdayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    /// "Mon Dec 14"
    var short: String { "\(Day.weekdayNames[weekday - 1]) \(Day.monthNames[month - 1]) \(day)" }
    /// "Dec 14"
    var monthDay: String { "\(Day.monthNames[month - 1]) \(day)" }
    /// "Dec 14, 2026"
    var medium: String { "\(Day.monthNames[month - 1]) \(day), \(year)" }
    /// "Feb 2028"
    var monthYear: String { "\(Day.monthNames[month - 1]) \(year)" }
    /// "December", in the Mac's language.
    var monthName: String { date.formatted(.dateTime.month(.wide)) }
    /// "December 2026", in the Mac's language.
    var monthNameYear: String { date.formatted(.dateTime.month(.wide).year()) }
}
