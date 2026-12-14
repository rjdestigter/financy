import Foundation

// When a scheduled item happens, as add_scheduled_item and edit_scheduled_item read it: how often (twice a month
// included), and what's done with a date on a weekend or holiday, made the way the Scheduled screen's editor makes them.

extension AssistantTools {
    /// The frequency word for twice a month: `startDate` gives the first day, `secondDay` the other.
    static let twiceMonthlyWord = "twiceMonthly"
    /// What `secondDay` takes besides a day of the month: the month's last day.
    static let lastDayWord = "last"

    /// Every frequency word the two tools take.
    static var frequencyWords: [String] { scheduleFrequencies.map(\.rawValue) + [twiceMonthlyWord] }

    /// "weekly, biweekly, …, yearly or twiceMonthly", for a refusal.
    static var frequencyList: String {
        let w = frequencyWords
        return w.dropLast().joined(separator: ", ") + " or " + w.last!
    }

    /// The arguments both tools take for twice a month and for weekends and holidays.
    nonisolated(unsafe) static let whenProperties: [String: Any] = [
        "secondDay": ["type": ["integer", "string"],
                      "description": "For twiceMonthly: the other day of the month, 1 to 31, or \"\(lastDayWord)\" for the last day of the "
                          + "month. `startDate` gives the first."],
        "shift": ["type": "string", "enum": Shift.allCases.map(\.rawValue),
                  "description": "When a date falls on a weekend or holiday: keep it (the default), or move it to the business day "
                      + "before or after."],
        "calendar": ["type": "string", "enum": CalendarKind.allCases.map(\.rawValue),
                     "description": "Whose holidays `shift` goes by: bank (the default) or payroll, which closes on different days."],
    ]
}

extension HowOften {
    /// "monthly", "every two weeks": how often, inside a sentence.
    var inWords: String {
        switch self {
        case .weekly: "every week"
        case .biweekly: "every two weeks"
        case .monthly: "monthly"
        case .quarterly: "quarterly"
        case .semiannual: "twice a year"
        case .yearly: "yearly"
        }
    }
}

extension AppData {
    /// A `secondDay` argument as the day of the month the screen's picker would hold.
    static func assistantSecondDay(_ value: Any?) throws -> MonthDay {
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == n.doubleValue.rounded(),
           (1...31).contains(n.intValue) {
            return .day(n.intValue)
        }
        if let s = (value as? String)?.trimmingCharacters(in: .whitespaces) {
            if let d = Int(s), (1...31).contains(d) { return .day(d) }
            if s.lowercased() == AssistantTools.lastDayWord { return .last }
        }
        throw AssistantError("`secondDay` should be a day of the month, 1 to 31, or \"\(AssistantTools.lastDayWord)\".")
    }

    /// How often a frequency word repeats from `start`: HowOften's own, or twice a month on `start`'s day and
    /// `secondDay`, the earlier first, as the screen lists them.
    static func assistantRecurrence(_ word: String?, start: Day, secondDay: Any?) throws -> Recurrence {
        let given = secondDay != nil && !(secondDay is NSNull)
        if word?.lowercased() == AssistantTools.twiceMonthlyWord.lowercased() {
            guard given else {
                throw AssistantError("Twice a month needs `secondDay`, the other day of the month: `startDate` gives the first.")
            }
            return try twiceMonthly(start, assistantSecondDay(secondDay))
        }
        guard let how = word.flatMap({ HowOften(rawValue: $0.lowercased()) }), AssistantTools.scheduleFrequencies.contains(how) else {
            throw AssistantError("`frequency` should be \(AssistantTools.frequencyList).")
        }
        if given { throw AssistantError("`secondDay` is only for twiceMonthly.") }
        return how.recurrence(from: start)
    }

    /// Twice a month, on `start`'s day and `second`, the earlier of the two first. Refused when they're the same day.
    static func twiceMonthly(_ start: Day, _ second: MonthDay) throws -> Recurrence {
        try twiceMonthly(.day(start.day), second)
    }

    /// Twice a month on two days, the earlier first and the last day after any other. The 31st and the last day are
    /// the same day every month, so they're refused like two of the same.
    static func twiceMonthly(_ a: MonthDay, _ b: MonthDay) throws -> Recurrence {
        func order(_ m: MonthDay) -> Int { if case .day(let d) = m { return d }; return 31 }
        guard order(a) != order(b) else {
            throw AssistantError("`secondDay` is the same day of the month as the other one; give a different day.")
        }
        return order(a) < order(b) ? .twiceMonthly(a, b) : .twiceMonthly(b, a)
    }

    /// `shift` and `calendar` read onto `schedule`: what's left out stays as it is. Holidays matter only to a date that
    /// moves or a last business day, so `calendar` is refused otherwise, rather than kept where it changes nothing.
    static func assistantShift(_ args: [String: Any], onto schedule: inout Schedule) throws {
        func word(_ k: String) -> String? {
            guard let v = args[k], !(v is NSNull) else { return nil }
            return (v as? String)?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        }
        if let s = word("shift") {
            guard let shift = Shift(rawValue: s) else {
                throw AssistantError("`shift` should be \(Shift.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            schedule.shift = shift
        }
        if let c = word("calendar") {
            guard let kind = CalendarKind(rawValue: c) else {
                throw AssistantError("`calendar` should be \(CalendarKind.allCases.map(\.rawValue).joined(separator: " or ")).")
            }
            guard schedule.shift != .keep || schedule.followsDaysOff else {
                throw AssistantError("`calendar` says whose holidays move a date, and this one keeps its dates: give `shift` "
                    + "before or after too.")
            }
            schedule.calendar = kind
        }
    }
}

extension Schedule {
    /// "monthly", "twice a month, the 1st and the 15th": how often, inside a sentence.
    var howOftenInWords: String {
        if case .twiceMonthly(let a, let b) = recurrence { return "twice a month, the \(a.label) and the \(b.label)" }
        if let how = HowOften(recurrence) { return how.inWords }
        let l = recurrence.label
        return l.prefix(1).lowercased() + l.dropFirst()
    }

    /// "When a date lands on a weekend or a payroll holiday, it moves to the business day before.", or nothing.
    var shiftInWords: String {
        guard shift != .keep else { return "" }
        return " When a date lands on a weekend or a \(calendar.rawValue) holiday, it moves to the business day "
            + "\(shift == .before ? "before" : "after")."
    }
}
