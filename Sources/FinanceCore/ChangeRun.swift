import Foundation

/// Where the app stands for a run of changes (typing in a field, one assistant's changes): how many times the data has
/// changed and how many banners have gone up or down. A run goes on only while both are as it left them, so it never
/// reads the banner's words.
public struct RunMark: Equatable, Sendable {
    public private(set) var edits = 0
    public private(set) var banners = 0

    public init() {}

    /// The data changed, by anyone.
    public mutating func dataChanged() { edits += 1 }

    /// A banner went up, was replaced or was taken down. Clearing a banner that isn't there changes nothing.
    public mutating func bannerSet(shown: Bool, wasShown: Bool) {
        if shown || wasShown { banners += 1 }
    }

    /// This mark, with the banner as `run` left it: for a run's own change that put up no banner of its own.
    public func keepingBanner(of run: RunMark) -> RunMark {
        var m = self
        m.banners = run.banners
        return m
    }
}

/// Typing in Settings › Categories' Monthly budget field, which passes on each keystroke. While its banner is up as it
/// left it and nothing else changed the data, each keystroke plans again from where the typing started: Undo takes back
/// the whole amount typed, not its last digit.
public struct PlanTyping: Sendable {
    public let category: UUID
    /// The month whose plan the typing set.
    public let month: Day
    /// The data when the typing started: what Undo puts back.
    public let before: AppData
    /// The data with the amount typed planned from `month` on.
    public let after: AppData
    public let amount: Cents
    /// Whether the forecast followed the Budget when the typing started.
    public let followedBudget: Bool
    /// Where the app stood after this keystroke; the caller sets it once the keystroke's change and banner are in.
    public var mark: RunMark

    /// What a keystroke of `base` for `id` plans, after the `last` one, or nil when it plans nothing: Submit and leaving
    /// the field pass the amount on as it is, and after Undo the field can still hold the amount Undo took back.
    public static func next(after last: PlanTyping?, now: RunMark, category id: UUID, base: Cents, data: AppData,
                            today: Day, followsBudget: Bool) -> PlanTyping? {
        guard let c = data.category(id) else { return nil }
        let month = today.firstOfMonth, amount = max(base, 0)
        let run = last.flatMap { $0.category == id && $0.mark == now && $0.month == month ? $0 : nil }
        if run == nil {
            if amount == c.monthlyBudget { return nil }
            if let last, last.category == id, last.amount == amount, data == last.before { return nil }
        }
        let before = run?.before ?? data
        var after = before
        after.setMonthlyBudget(id, to: amount, today: today)
        after.normalizeCategories()
        return PlanTyping(category: id, month: month, before: before, after: after, amount: amount,
                          followedBudget: run?.followedBudget ?? followsBudget, mark: now)
    }
}
