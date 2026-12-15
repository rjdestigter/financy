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
    /// Those words as the bank printed them: kept on import, or for one imported before they were kept, its payee or
    /// the memo a rule moved them to when it renamed it. Nil when a memo no rule explains leaves that unclear.
    func bankWords(of t: Transaction) -> String? {
        if let kept = t.bankDescription { return kept.trimmingCharacters(in: .whitespacesAndNewlines) }
        let renamed = payeeRules.contains { $0.renameTo == t.payee && $0.matches(t.memo, accountID: t.accountID) }
        let words = renamed ? t.memo : t.memo.isEmpty ? t.payee : nil
        return words?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Makes a rule for each of these payees, as now filed under a category, and files what's waiting from the same
    /// payee. Each fits that whole description only. A payee another rule already files, or with the same text, is left
    /// to that rule; so are transfers, split ones and those typed in by hand. New rules go last, so none shadows one the
    /// person made. A whole rule with the same text that only names the payee gets the category instead
    /// (`fileByNamingRule`). `words` gives the bank's words for a transaction whose payee was just renamed.
    @discardableResult
    public mutating func learnRules(from ids: Set<UUID>, words: [UUID: String] = [:]) -> LearnedRules {
        var made: [PayeeRule] = [], filing: [PayeeRule] = []
        for t in transactions where ids.contains(t.id) {
            // Rules ahead are checked against the words as printed, as an import does; a whole rule keeps them tidied.
            guard !t.isManual, !t.isTransfer, !t.isSplit, let category = t.categoryID, let printed = words[t.id] ?? bankWords(of: t)
            else { continue }
            let text = PayeeRule.wholeText(printed)
            guard text.count >= PayeeRule.shortestText else { continue }
            let known = payeeRules + made
            guard !known.contains(where: { $0.files && $0.matches(printed, accountID: t.accountID) }) else { continue }
            if known.contains(where: { $0.hasSameText(as: [text], accountID: nil, whole: true) }) {
                if let named = fileByNamingRule(text, category: category) { filing.append(named) }
                continue
            }
            made.append(PayeeRule(contains: [text], categoryID: category, whole: true))
        }
        guard !made.isEmpty || !filing.isEmpty else { return LearnedRules() }
        payeeRules.append(contentsOf: made)
        return LearnedRules(rules: filing + made, filed: fileWaiting(learned: filing + made))
    }

    /// Adds the category to the whole rule with this text that names the payee and files nothing (a suggested rule), so
    /// one rule does both. Not when a filing rule's words are in that text, spaced some other way: those it would take.
    private mutating func fileByNamingRule(_ text: String, category: UUID) -> PayeeRule? {
        guard let i = payeeRules.firstIndex(where: { $0.hasSameText(as: [text], accountID: nil, whole: true)
                                                     && $0.renameTo != nil && !$0.files }),
              !payeeRules.contains(where: { r in r.files && r.contains.contains { text.contains(PayeeRule.wholeText($0)) } })
        else { return nil }
        payeeRules[i].categoryID = category
        return payeeRules[i]
    }

    /// Files what's waiting whose bank words are exactly a new rule's text, when no rule ahead of it files them: a
    /// longer description the rule's text is part of waits to be picked, and so does a split one, so nothing is filed
    /// by surprise.
    private mutating func fileWaiting(learned made: [PayeeRule]) -> Int {
        let new = Set(made.map(\.id))
        var filed = 0
        for i in transactions.indices where transactions[i].needsReview && !transactions[i].isSplit {
            let t = transactions[i]
            guard let words = bankWords(of: t),
                  let rule = payeeRules.first(where: { $0.files && $0.matches(words, accountID: t.accountID) }),
                  new.contains(rule.id) else { continue }
            transactions[i].categoryID = rule.categoryID
            transactions[i].needsReview = false
            filed += 1
        }
        return filed
    }

    /// Takes these off the To review queue as chosen and, when `learning`, makes rules from a category picked
    /// for them (`learnRules`).
    public mutating func review(_ ids: Set<UUID>, as choice: ReviewChoice, learning: Bool) -> (taken: Int, learned: LearnedRules) {
        // Only what needed a category teaches: one a rule filed already has a rule, and a second would fight it.
        let waiting = Set(transactions.filter { $0.needsReview && ids.contains($0.id) }.map(\.id))
        let taken = review(ids, as: choice)
        guard learning, case .category = choice else { return (taken, LearnedRules()) }
        return (taken, learnRules(from: waiting))
    }
}

extension Manual {
    /// After the sheet saved an imported transaction under a new category, makes a rule for its payee (`learnRules`).
    /// Not when its note changed too and no description was kept on import, which leaves the bank's words unclear. Given
    /// a new name in the same save, it learns from the words it was opened with, which the next import has.
    public static func learn(from opened: Opened?, in data: inout AppData) -> LearnedRules {
        guard let was = opened?.transaction, !was.isManual,
              let now = data.transactions.first(where: { $0.id == was.id }),
              now.memo == was.memo || was.bankDescription != nil,
              now.categoryID != was.categoryID || now.isTransfer != was.isTransfer else { return LearnedRules() }
        // Renamed in the same save: the bank's words are the ones it was opened with.
        guard now.payee != was.payee else { return data.learnRules(from: [now.id]) }
        guard let words = data.bankWords(of: was) else { return LearnedRules() }
        return data.learnRules(from: [now.id], words: [now.id: words])
    }
}
