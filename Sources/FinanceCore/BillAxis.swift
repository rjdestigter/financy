/// The month labels under a chart of bills, shortened to fit the room each bar has so they never run into each other.
/// Every bar keeps a label; the year moves to a second line, under the first bar and wherever it changes.
public struct BillAxisLabel: Equatable, Sendable {
    public var month: String
    public var year: String?

    public init(month: String, year: String? = nil) {
        self.month = month
        self.year = year
    }
}

public enum BillAxis {
    /// The narrowest bar slot, in points, that holds each form of the label at the charts' 10 pt type, with a gap.
    public enum Slot {
        /// "Nov ’26" measures about 39 pt.
        public static let full = 44.0
        /// "May" measures about 20 pt.
        public static let month = 26.0
    }

    /// One label per bill date, in order, for bars `slotWidth` points apart.
    public static func labels(_ dates: [Day], slotWidth: Double) -> [BillAxisLabel] {
        if slotWidth >= Slot.full { return dates.map { BillAxisLabel(month: "\(month($0)) \(year($0))") } }
        let initial = slotWidth < Slot.month
        return dates.indices.map { i in
            let d = dates[i], name = month(d)
            let newYear = i == 0 || dates[i - 1].year != d.year
            return BillAxisLabel(month: initial ? String(name.prefix(1)) : name, year: newYear ? year(d) : nil)
        }
    }

    static func month(_ d: Day) -> String { Day.monthNames[d.month - 1] }
    static func year(_ d: Day) -> String { "’\(String(format: "%02d", d.year % 100))" }
}
