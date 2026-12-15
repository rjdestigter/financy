import Foundation
import FinanceCore

/// What a payee rule filed on import waits on To review for a look (`Transaction.awaitingReview`), next to what needs a
/// category; older files, without the field, read as looked at. Made-up payees and amounts.
struct ReviewedStateChecks {
    let today = Day(2026, 12, 9)
    let groceries = FinanceCore.Category(name: "Groceries", group: "Food")
    let dining = FinanceCore.Category(name: "Dining out", group: "Food")
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 12, 1), importKey: "CHQ-1")
    var rules: [PayeeRule] { [PayeeRule(contains: ["maple grocer"], categoryID: groceries.id)] }

    /// The household with the Maple Grocer rule, after a December file with one row it files and one it can't.
    func imported(typedIn: [FinanceCore.Transaction] = []) -> AppData {
        var d = AppData(accounts: [chequing], categories: [groceries, dining], payeeRules: rules)
        d.transactions = typedIn
        let rows = [ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 5), description: "MAPLE GROCER 12", amount: -4_560, index: 0),
                    ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 6), description: "KIOSK 9", amount: -1_200, index: 1)]
        _ = Importer.apply(rows, fileName: "december.csv", to: &d, today: today)
        return d
    }

    func the(_ payee: String, in d: AppData) -> FinanceCore.Transaction? { d.transactions.first { $0.payee == payee } }

    /// An import puts the rule's filing on the queue with its category, after what needs one; both count.
    func ruleFiledImportWaits() {
        let d = imported()
        guard let grocer = the("MAPLE GROCER 12", in: d), let kiosk = the("KIOSK 9", in: d) else { return expect(false, "imported") }
        expect(grocer.categoryID == groceries.id && grocer.awaitingReview == true && !grocer.needsReview, "\(grocer)")
        expect(kiosk.needsReview && kiosk.awaitingReview == nil, "what needs a category waits as before: \(kiosk)")
        expect(d.toReview.map(\.payee) == ["KIOSK 9", "MAPLE GROCER 12"], "needs a category first: \(d.toReview.map(\.payee))")
        expect(d.toReviewCount == 2 && d.filedByRulesToReview == 1, "\(d.toReviewCount) \(d.filedByRulesToReview)")
        expect(d.toReviewSummary == "New from your imports. 1 needs a category. 1 was filed by your rules: check it's right.",
               d.toReviewSummary ?? "nil")
    }

    /// Leaving it as is keeps the rule's category and takes it off; a category picked replaces it. Nothing learns from a
    /// rule's row, and no money moves.
    func reviewingKeepsOrChanges() {
        var d = imported()
        guard let grocer = the("MAPLE GROCER 12", in: d) else { return expect(false, "imported") }
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        var kept = d
        expect(kept.review([grocer.id], as: .leaveAsIs) == 1, "taken off")
        let after = the("MAPLE GROCER 12", in: kept)
        expect(after?.categoryID == groceries.id && after?.awaitingReview == nil && kept.toReviewCount == 1, "\(String(describing: after))")
        let (taken, learned) = d.review([grocer.id], as: .category(dining.id), learning: true)
        expect(taken == 1 && learned.rules.isEmpty && d.payeeRules.count == 1, "no second rule: \(learned.rules)")
        expect(the("MAPLE GROCER 12", in: d)?.categoryID == dining.id && d.filedByRulesToReview == 0, "changed and off")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total && kept.transactions.reduce(0) { $0 + $1.amount } == total,
               "no money moves")
    }

    /// Saving it in the transaction's sheet, or the assistant filing it (even under the rule's own category), counts as
    /// a look.
    func otherEditsMarkItReviewed() throws {
        var d = imported()
        guard let grocer = the("MAPLE GROCER 12", in: d), let opened = Manual.opened(grocer.id, in: d) else {
            return expect(false, "it opens")
        }
        Manual.save(opened.entry, from: opened, in: &d)
        expect(the("MAPLE GROCER 12", in: d)?.awaitingReview == nil && d.filedByRulesToReview == 0, "the sheet")
        var a = imported()
        a.settings.claudeActs = true
        guard let theirs = the("MAPLE GROCER 12", in: a) else { return expect(false, "imported") }
        _ = try a.runAssistantTool("categorize_transaction", ["id": theirs.id.uuidString, "category": "Dining out"],
                                   today: today, documents: nil)
        expect(the("MAPLE GROCER 12", in: a)?.awaitingReview == nil && a.filedByRulesToReview == 0, "the assistant")
        var same = imported()
        same.settings.claudeActs = true
        guard let row = the("MAPLE GROCER 12", in: same) else { return expect(false, "imported") }
        let r = try same.runAssistantTool("categorize_transaction", ["id": row.id.uuidString, "category": "Groceries"],
                                          today: today, documents: nil)
        expect(the("MAPLE GROCER 12", in: same)?.categoryID == groceries.id && same.filedByRulesToReview == 0 && r.banner != nil,
               "the assistant saying the rule's category is right: \(r.text)")
    }

    /// One you filed when you typed it in, by a category or by lines that cover it, keeps your filing and isn't asked
    /// about again; one you left unfiled that the rule files is.
    func typedInFilingStaysReviewed() {
        let mine = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 4), payee: "Maple Grocer", amount: -4_560,
                                           categoryID: dining.id)
        let d = imported(typedIn: [mine])
        expect(the("MAPLE GROCER 12", in: d)?.categoryID == dining.id && d.filedByRulesToReview == 0, "\(d.transactions)")
        let unfiled = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 4), payee: "Maple Grocer", amount: -4_560)
        let e = imported(typedIn: [unfiled])
        expect(the("MAPLE GROCER 12", in: e)?.categoryID == groceries.id && e.filedByRulesToReview == 1, "\(e.transactions)")
        var split = unfiled
        split.lines = [LineItem(name: "Bread", amount: 1_560, categoryID: groceries.id),
                       LineItem(name: "Cake", amount: 3_000, categoryID: dining.id)]
        let f = imported(typedIn: [split])
        expect(f.filedByRulesToReview == 0 && the("MAPLE GROCER 12", in: f)?.lines == split.lines,
               "your split stays yours: \(f.transactions)")
    }

    /// A rule-filed row a receipt split keeps its lines: a category picked in the queue passes it over, leaving it as is
    /// takes it off.
    func ruleFiledSplitKeepsItsLines() {
        var d = imported()
        guard let k = d.transactions.firstIndex(where: { $0.payee == "MAPLE GROCER 12" }) else { return expect(false, "imported") }
        let lines = [LineItem(name: "Bread", amount: 1_560, categoryID: groceries.id),
                     LineItem(name: "Cake", amount: 3_000, categoryID: dining.id)]
        d.transactions[k].lines = lines
        let id = d.transactions[k].id
        expect(d.review([id], as: .category(dining.id)) == 0 && d.transactions[k].isFiledByRuleToReview, "passed over")
        expect(d.review([id], as: .leaveAsIs) == 1 && d.transactions[k].lines == lines && d.filedByRulesToReview == 0, "kept")
    }

    /// The other side of a scheduled transfer, filed by a payee rule as it comes in, was settled when it was scheduled,
    /// so it isn't asked about.
    func scheduledTransferOtherSideStaysReviewed() {
        let savings = Account(name: "Savings", kind: .savings, balance: 100_000, balanceDate: Day(2026, 12, 1), importKey: "SAV-1")
        let move = RecurringRule(name: "To savings", direction: .transfer, amount: .fixed(20_000),
                                 schedule: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), accountID: chequing.id,
                                 toAccountID: savings.id)
        var d = AppData(accounts: [chequing, savings], categories: [groceries, dining], rules: [move],
                        payeeRules: [PayeeRule(contains: ["transfer"], isTransfer: true)])
        let rows = [ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 5), description: "TRANSFER TO SAV", amount: -20_000, index: 0),
                    ParsedRow(accountText: "SAV-1", date: Day(2026, 12, 5), description: "TRANSFER FROM CHQ", amount: 20_000, index: 1)]
        _ = Importer.apply(rows, fileName: "december.csv", to: &d, today: today)
        let paid = d.transactions.first { $0.accountID == chequing.id }, other = d.transactions.first { $0.accountID == savings.id }
        expect(paid?.ruleID == move.id && other?.isTransfer == true, "\(d.transactions)")
        expect(d.toReviewCount == 0, "\(d.toReview)")
    }

    /// A file written before the field reads as it did, with nothing new on the queue, and writes nothing for it; a
    /// reviewed row writes nothing either, so an older app sees the same file.
    func olderFileHasEmptyQueue() {
        let old = Demo.make(today: today)
        do {
            let json = try JSONEncoder().encode(old)
            expect(!(String(data: json, encoding: .utf8) ?? "").contains("awaitingReview"), "nothing written")
            let read = try JSONDecoder.dataFile().decode(AppData.self, from: json)
            expect(read.transactions == old.transactions && read.toReviewCount == 0, "\(read.toReviewCount) to review")
            var d = imported()
            _ = d.review(Set(d.transactions.map(\.id)), as: .leaveAsIs)
            let after = String(data: try JSONEncoder().encode(d), encoding: .utf8) ?? ""
            expect(!after.contains("awaitingReview"), "a looked-at row writes nothing")
        } catch { expect(false, "\(error)") }
    }

    /// Waiting for a look survives a save and reload of the data file.
    func survivesSaveAndReload() {
        let d = imported()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reviewed-state-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"awaitingReview\" : true"), "kept under its own name")
            let back = try file.load()
            expect(back.transactions == d.transactions && back.filedByRulesToReview == 1, "\(back.filedByRulesToReview)")
        } catch { expect(false, "\(error)") }
    }

    /// The queue's words in each case, and none when it's empty.
    func summaryWording() {
        expect(ReviewQueue.summary(needCategory: 0, filedByRules: 0) == nil, "nothing")
        expect(ReviewQueue.summary(needCategory: 4, filedByRules: 0) == "New from your imports. 4 need a category.", "category only")
        expect(ReviewQueue.summary(needCategory: 0, filedByRules: 12)
               == "New from your imports. 12 were filed by your rules: check they're right.", "rules only")
    }
}

extension ReviewedStateChecks: CheckList {
    static var checks: [Check] {
        [
            ("ruleFiledImportWaits", { ReviewedStateChecks().ruleFiledImportWaits() }),
            ("reviewingKeepsOrChanges", { ReviewedStateChecks().reviewingKeepsOrChanges() }),
            ("otherEditsMarkItReviewed", { try ReviewedStateChecks().otherEditsMarkItReviewed() }),
            ("typedInFilingStaysReviewed", { ReviewedStateChecks().typedInFilingStaysReviewed() }),
            ("ruleFiledSplitKeepsItsLines", { ReviewedStateChecks().ruleFiledSplitKeepsItsLines() }),
            ("scheduledTransferOtherSideStaysReviewed", { ReviewedStateChecks().scheduledTransferOtherSideStaysReviewed() }),
            ("olderFileHasEmptyQueue", { ReviewedStateChecks().olderFileHasEmptyQueue() }),
            ("survivesSaveAndReload", { ReviewedStateChecks().survivesSaveAndReload() }),
            ("summaryWording", { ReviewedStateChecks().summaryWording() }),
        ]
    }
}
