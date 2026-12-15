import Foundation

// Filing what's waiting for a category (`Transaction.needsReview`) with the rules on Import.

extension PayeeRule {
    /// A rule for payees like this one: those with its first two words in them, in that order.
    public init(like payee: String, categoryID: UUID?, isTransfer: Bool) {
        self.init(contains: [payee.split(separator: " ").prefix(2).joined(separator: " ").lowercased()],
                  categoryID: categoryID, isTransfer: isTransfer)
    }

    /// The fewest letters a rule's text may have: shorter would file payees nobody meant.
    public static let shortestText = 3

    /// The same text (ignoring capitals and order) on the same account, matched the same way: a second one would add
    /// nothing. A whole rule and a part rule with the same text fit different descriptions, so they aren't the same.
    public func hasSameText(as words: [String], accountID acct: UUID?, whole: Bool = false) -> Bool {
        func key(_ s: String) -> String { whole ? PayeeRule.wholeText(s) : s.lowercased() }
        return isWhole == whole && Set(contains.map(key)) == Set(words.map(key)) && accountID == acct
    }

    /// Says where what it fits goes: a category, or a transfer. One with nothing chosen yet files nothing.
    public var files: Bool { categoryID != nil || isTransfer }
}

extension Transaction {
    /// Off Needs a category once it's filed, by a category or by lines that each have one.
    public mutating func stopReviewIfFiled() { needsReview = needsReview && !isFiled }
}

extension AppData {
    /// Puts a rule ahead of the others and files everything waiting that it fits. Returns how many it filed.
    public mutating func addPayeeRule(_ rule: PayeeRule) -> Int {
        payeeRules.insert(rule, at: 0)
        return fileWaiting(by: [rule])
    }

    /// Files everything waiting by the first rule that fits it and says where it goes. Returns how many it filed.
    public mutating func fileWaiting() -> Int {
        fileWaiting(by: payeeRules.filter(\.files))
    }

    /// A whole rule is held to an imported one's bank words, since a rule may have renamed the payee since; one whose
    /// words are unclear is left to the other rules.
    private mutating func fileWaiting(by rules: [PayeeRule]) -> Int {
        var filed = 0
        for i in transactions.indices where transactions[i].needsReview {
            let t = transactions[i], words = t.isManual ? t.payee : bankWords(of: t)
            guard let rule = rules.first(where: { r in
                r.isWhole ? words.map { r.matches($0, accountID: t.accountID) } ?? false : r.matches(t.payee, accountID: t.accountID)
            }) else { continue }
            transactions[i].categoryID = rule.categoryID
            transactions[i].isTransfer = rule.isTransfer
            transactions[i].needsReview = false
            filed += 1
        }
        return filed
    }
}
