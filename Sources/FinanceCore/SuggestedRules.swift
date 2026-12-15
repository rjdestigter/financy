import Foundation

// Rules suggested from renaming: giving an imported payee a new name offers a rule that gives it that name on every
// import, listing the transactions it would rename now so some can be left out. The app keeps it in memory only.

/// A rule offered after a payee was renamed: transactions with these bank words get this name from now on.
public struct RenameSuggestion: Identifiable, Sendable, Equatable {
    /// The bank's words as the statement printed them.
    public var bankWords: String
    /// The name the person gave them.
    public var name: String
    /// The transaction that was renamed.
    public var renamedID: UUID

    public init(bankWords: String, name: String, renamedID: UUID) {
        self.bankWords = bankWords; self.name = name; self.renamedID = renamedID
    }

    /// One suggestion per set of bank words: renaming them again replaces it.
    public var id: String { text }
    /// The rule's text: the bank words, as rules hold them.
    public var text: String { PayeeRule.wholeText(bankWords) }
    /// The rule it makes, for those whole bank words. It renames only, so filing keeps to the rules that file.
    public var rule: PayeeRule { PayeeRule(contains: [text], renameTo: name, whole: true) }
}

extension AppData {
    /// Whether the suggestion still makes sense: the payee still has that name, no rule gives those words a name
    /// already, and a rule with the same text, if there is one, is the first that fits them (`ruleToName`).
    public func stillFits(_ s: RenameSuggestion) -> Bool {
        guard let t = transactions.first(where: { $0.id == s.renamedID }), t.payee == s.name else { return false }
        let first = payeeRules.first { $0.matches(s.text, accountID: t.accountID) }
        if first?.renameTo != nil { return false }
        let same = payeeRules.filter { $0.hasSameText(as: [s.text], accountID: nil, whole: true) }
        return same.isEmpty || (same.count == 1 && same[0].id == first?.id)
    }

    /// A whole rule with the suggestion's text that names nothing yet: the suggestion adds the name to it, rather than a
    /// second rule with the same words. Nil when there's none and a new rule is made.
    public func ruleToName(_ s: RenameSuggestion) -> PayeeRule? {
        payeeRules.first { $0.hasSameText(as: [s.text], accountID: nil, whole: true) && $0.renameTo == nil }
    }

    /// Imported transactions, other than the one renamed, that the rule would rename now: those whose bank words are
    /// its text and don't have that name yet. When the name goes on a rule already there, only those that rule
    /// is the first to fit, as an import would name them. Newest first.
    public func renames(for s: RenameSuggestion) -> [Transaction] {
        let rule = s.rule, named = ruleToName(s)
        return transactions.filter { t in
            guard t.id != s.renamedID, !t.isManual, t.payee != s.name, let words = bankDescription(of: t),
                  rule.matches(words, accountID: t.accountID) else { return false }
            guard let named else { return true }
            return payeeRules.first { $0.matches(words, accountID: t.accountID) }?.id == named.id
        }
        .sorted { ($0.date, $0.id.uuidString) > ($1.date, $1.id.uuidString) }
    }

    /// Makes the suggested rule, first in the list so its name wins for those words, or adds the name to the rule
    /// that has them (`ruleToName`), and renames the transactions
    /// picked from `renames(for:)` as an import would: the new name, with the bank's words as the note unless a note of
    /// the person's is there. The renamed one keeps its words too, when its note is empty. Returns how many others it
    /// renamed; nil when it no longer fits.
    @discardableResult
    public mutating func apply(_ s: RenameSuggestion, renaming picked: Set<UUID>) -> Int? {
        guard stillFits(s) else { return nil }
        let others = Set(renames(for: s).map(\.id)).intersection(picked)
        var renamed = 0
        for i in transactions.indices {
            let t = transactions[i]
            if t.id == s.renamedID {
                if t.memo.isEmpty { transactions[i].memo = s.bankWords }
            } else if others.contains(t.id), let words = bankWords(of: t) {
                if t.memo.isEmpty { transactions[i].memo = words }
                transactions[i].payee = s.name
                renamed += 1
            }
        }
        if let named = ruleToName(s), let k = payeeRules.firstIndex(where: { $0.id == named.id }) {
            payeeRules[k].renameTo = s.name
        } else {
            payeeRules.insert(s.rule, at: 0)
        }
        return renamed
    }
}

extension Manual {
    /// After the sheet gave an imported transaction a new name, the rule that would give its bank words that name on
    /// every import. Nil when they're unclear or too short, or a rule already has them (`stillFits`).
    public static func suggestion(from opened: Opened?, in data: AppData) -> RenameSuggestion? {
        guard let was = opened?.transaction, !was.isManual,
              let now = data.transactions.first(where: { $0.id == was.id }), now.payee != was.payee,
              let words = data.bankWords(of: was), words.count >= PayeeRule.shortestText,
              now.payee.lowercased() != words.lowercased() else { return nil }
        let s = RenameSuggestion(bankWords: words, name: now.payee, renamedID: now.id)
        return data.stillFits(s) ? s : nil
    }
}
