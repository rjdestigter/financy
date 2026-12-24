import Foundation

/// What the schedule form asks for, and what it saves. A one-time item is a name, an amount and one date: nothing
/// about repeating, so none of it can move or drop the payment out of sight.
public enum ScheduleForm {
    /// A one-time item on `day`, as the form saves it: the date is also the start, kept on a weekend or holiday,
    /// with no end. Used when its date is picked and when a repeating item becomes one-time.
    public static func oneTime(_ schedule: Schedule, on day: Day) -> Schedule {
        var s = schedule
        s.recurrence = .once(day)
        s.start = day
        s.shift = .keep
        s.end = .never
        return s
    }

    /// The item repeating as `make` says from its date: a one-time item's date becomes the start, and the end it had
    /// as a one-time item, which the form didn't show, goes.
    public static func repeating(_ schedule: Schedule, as make: (Day) -> Recurrence) -> Schedule {
        var s = schedule
        let day = s.placedOn
        if s.isOneTime { s.end = .never }
        s.start = day
        s.recurrence = make(day)
        return s
    }

    /// Shows how it repeats: weekends and holidays, the start, the end and the next dates. Not for a one-time item.
    public static func showsRepeating(_ schedule: Schedule) -> Bool { !schedule.isOneTime }

    /// Offers amounts by season or from a date. Not for a one-time item, unless it already has one, so it can go back.
    public static func showsAmountPattern(_ schedule: Schedule, amount: AmountRule) -> Bool {
        if case .fixed = amount { return !schedule.isOneTime }
        return true
    }

    /// Offers a rise each year. Not for a one-time item, unless it already has one, so it can be turned off.
    public static func showsRise(_ schedule: Schedule, rises: AmountRise?) -> Bool { !schedule.isOneTime || rises != nil }
}
