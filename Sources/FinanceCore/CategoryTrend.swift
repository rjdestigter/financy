import Foundation

/// A category's spending month by month up to a month, for Where it went. It reads the Budget's own figures
/// (`BudgetEngine.history`), so each month matches Where it went and the Budget.
public struct CategoryTrend: Sendable {
    public struct Month: Sendable, Equatable {
        public var month: Day
        /// Money out less money back; negative when more came back than went.
        public var spent: Cents
        /// The month today is in, still going: shown, but not part of the average.
        public var isUnfinished: Bool

        public init(month: Day, spent: Cents, isUnfinished: Bool) {
            self.month = month; self.spent = spent; self.isUnfinished = isUnfinished
        }
    }

    /// How many months the trend shows, the last one included.
    public static let monthsShown = 12

    /// Oldest first, from when there's data, every month in between included (nothing spent shows as 0).
    public var months: [Month]
    /// The finished months shown, on average; nil when none is finished.
    public var average: Cents?
    /// The same month a year before the last one shown, when there's data for it.
    public var yearEarlier: Month?

    /// The trend for these categories in these accounts ending in `month`'s month, or in the month today is in when
    /// that's earlier.
    public init(_ data: AppData, categories: Set<UUID>, endingIn month: Day, today: Day, accounts: AccountFilter = .all) {
        let last = min(month.firstOfMonth, today.firstOfMonth)
        let unfinished = last == today.firstOfMonth
        // One month more than shown, so the same month a year earlier is there too.
        let h = BudgetEngine.history(data, categories: categories, before: last.adding(months: 1), today: today,
                                     months: Self.monthsShown + 1, accounts: accounts)
        var all = h.months.map { Month(month: $0.month, spent: $0.spent, isUnfinished: false) }
        if unfinished && BudgetEngine.historyStart(data, end: last) != nil {
            all.append(Month(month: last, spent: BudgetEngine.spent(data, categories: categories, in: last, accounts: accounts),
                             isUnfinished: true))
        }
        months = Array(all.suffix(Self.monthsShown))
        let finished = months.filter { !$0.isUnfinished }
        average = finished.isEmpty ? nil : finished.reduce(0) { $0 + $1.spent } / finished.count
        yearEarlier = h.sameMonthLastYear(as: last).map { Month(month: last.adding(months: -12), spent: $0, isUnfinished: false) }
    }

    /// The categories a Where it went row stands for in any month: all of those inside it, or for its "general" row
    /// the category alone. Empty for what isn't filed.
    public static func categories(of row: WhereItWent.Row, in data: AppData) -> Set<UUID> {
        guard let c = row.categoryID else { return [] }
        return row.isGeneral ? [c] : categories(under: c, in: data)
    }

    /// A category and all of those inside it.
    public static func categories(under id: UUID, in data: AppData) -> Set<UUID> {
        Set([id] + data.descendants(of: id).map(\.id))
    }
}
