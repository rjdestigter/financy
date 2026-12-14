import Foundation

// Rules learned from filing: picking a category for an imported transaction makes a rule for its payee, so the next
// import files it without asking. A setting on Import turns it off; the app keeps it off the data file.

/// What learning from a change did: the rules it made, and how many others waiting for a category they then filed.
public struct LearnedRules: Sendable, Equatable {
    public var rules: [PayeeRule] = []
    public var filed = 0
    public init(rules: [PayeeRule] = [], filed: Int = 0) { self.rules = rules; self.filed = filed }
    public var isEmpty: Bool { rules.isEmpty }
}

extension AppData {
    /// The bank's own words for an imported transaction: its payee, or the memo when a rule renamed it on import.
    func bankDescription(of t: Transaction) -> String {
        let renamedFrom = payeeRules.contains { $0.renameTo == t.payee && $0.matches(t.memo, accountID: t.accountID) }
        return renamedFrom ? t.memo : t.payee
    }

    /// Makes a rule for each of these payees, as now filed under a category, and files what's waiting that the new
    /// rules fit. A payee another rule already files, or with the same text, is left to that rule; so are transfers,
    /// split ones and those typed in by hand. New rules go last, so none shadows one the person made.
    @discardableResult
    public mutating func learnRules(from ids: Set<UUID>) -> LearnedRules {
        var made: [PayeeRule] = []
        for t in transactions where ids.contains(t.id) {
            guard !t.isManual, !t.isTransfer, !t.isSplit, let category = t.categoryID else { continue }
            let text = bankDescription(of: t).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard text.count >= PayeeRule.shortestText else { continue }
            let known = payeeRules + made
            guard !known.contains(where: { ($0.files && $0.matches(text, accountID: t.accountID)) || $0.hasSameText(as: [text], accountID: nil) })
            else { continue }
            made.append(PayeeRule(contains: [text], categoryID: category))
        }
        guard !made.isEmpty else { return LearnedRules() }
        payeeRules.append(contentsOf: made)
        return LearnedRules(rules: made, filed: fileWaiting(by: made))
    }

    /// Takes these off the To review queue as chosen and, when `learning`, makes rules from a category picked
    /// for them (`learnRules`).
    public mutating func review(_ ids: Set<UUID>, as choice: ReviewChoice, learning: Bool) -> (taken: Int, learned: LearnedRules) {
        let waiting = Set(transactions.filter { $0.needsReview && ids.contains($0.id) }.map(\.id))
        let taken = review(ids, as: choice)
        guard learning, case .category = choice else { return (taken, LearnedRules()) }
        return (taken, learnRules(from: waiting))
    }
}

extension Manual {
    /// After the sheet saved an imported transaction under a new category, makes a rule for its payee (`learnRules`).
    public static func learn(from opened: Opened?, in data: inout AppData) -> LearnedRules {
        guard let was = opened?.transaction, !was.isManual,
              let now = data.transactions.first(where: { $0.id == was.id }),
              now.categoryID != was.categoryID || now.isTransfer != was.isTransfer else { return LearnedRules() }
        return data.learnRules(from: [now.id])
    }
}
