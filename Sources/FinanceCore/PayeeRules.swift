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

    /// The same text (ignoring capitals and order) on the same account: a second one would add nothing.
    public func hasSameText(as words: [String], accountID acct: UUID?) -> Bool {
        Set(contains.map { $0.lowercased() }) == Set(words.map { $0.lowercased() }) && accountID == acct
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

    private mutating func fileWaiting(by rules: [PayeeRule]) -> Int {
        var filed = 0
        for i in transactions.indices where transactions[i].needsReview {
            let t = transactions[i]
            guard let rule = rules.first(where: { $0.matches(t.payee, accountID: t.accountID) }) else { continue }
            transactions[i].categoryID = rule.categoryID
            transactions[i].isTransfer = rule.isTransfer
            transactions[i].needsReview = false
            filed += 1
        }
        return filed
    }
}
