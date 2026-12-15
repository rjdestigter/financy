import Foundation
import FinanceCore

/// Rules made from a payee's bank words match the whole description (`PayeeRule.whole`): learned and suggested rules.
/// Rules typed by hand still match part of it, and a file without the field reads as before. Made-up payees and amounts.
struct WholeRuleChecks {
    let groceries = UUID(), hardware = UUID()
    let today = Day(2026, 12, 9)
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 12, 1), importKey: "CHQ-1")

    func household(_ rules: [PayeeRule]) -> AppData { AppData(accounts: [chequing], payeeRules: rules) }

    /// Imports these descriptions from chequing on Wed 9 Dec 2026, $24.00 out each, oldest first.
    func importing(_ descriptions: [String], into d: inout AppData) {
        let rows = descriptions.enumerated().map { i, text in
            ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 1 + i), description: text, amount: -2_400, index: i)
        }
        _ = Importer.apply(rows, fileName: "december.csv", to: &d, today: today)
    }
    func filed(_ d: AppData, _ payee: String) -> UUID? { d.transactions.first { $0.payee == payee }?.categoryID }

    /// Picking Groceries for INDIGO learns a whole rule, which on the next import files INDIGO (and the bank's padded
    /// "  Indigo   ") but leaves INDIGO PARKING waiting. Amounts don't change.
    func learnedRuleIsWhole() {
        var d = household([])
        importing(["INDIGO"], into: &d)
        let learned = d.review([d.transactions[0].id], as: .category(groceries), learning: true).learned
        expect(learned.rules.count == 1 && learned.rules[0].isWhole && learned.rules[0].contains == ["indigo"], "\(learned.rules)")
        importing(["INDIGO PARKING", "  Indigo   "], into: &d)
        expect(d.transactions.count == 3, "\(d.transactions.map(\.payee))")
        expect(filed(d, "INDIGO PARKING") == nil && d.transactions.first { $0.payee == "INDIGO PARKING" }?.needsReview == true,
               "a longer, different payee waits")
        expect(filed(d, "  Indigo   ") == groceries, "the same words, padded, are filed")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == -7_200, "no money moves")
    }

    /// A rule typed by hand still files any description its words are part of, and writes no new field.
    func typedRuleUnchanged() {
        let typed = PayeeRule(contains: ["indigo"], categoryID: hardware)
        var d = household([typed])
        importing(["INDIGO PARKING", "INDIGO"], into: &d)
        expect(filed(d, "INDIGO PARKING") == hardware && filed(d, "INDIGO") == hardware, "\(d.transactions)")
        expect(typed.whole == nil && !typed.isWhole, "part, as before")
        let json = (try? JSONEncoder().encode(typed)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        expect(!json.contains("whole"), json)
    }

    /// A rule saved before the field existed reads as a part match, and is the same rule an older app would see.
    func olderFileReadsAsPart() {
        let json = #"{"id":"7D7C2E7A-1C5B-4E4B-9C38-3A1D2F0B9E11","contains":["indigo"],"isTransfer":false}"#
        do {
            let rule = try JSONDecoder.dataFile().decode(PayeeRule.self, from: Data(json.utf8))
            expect(rule.whole == nil && rule.matches("INDIGO PARKING", accountID: chequing.id), "\(rule)")
            expect(rule == PayeeRule(id: rule.id, contains: ["indigo"]), "the same rule as one typed today")
        } catch { expect(false, "\(error)") }
    }

    /// A whole rule survives a save and reload of the data file, kept as `"whole" : true`.
    func survivesSaveAndReload() {
        let d = household([PayeeRule(contains: ["indigo"], categoryID: groceries, whole: true)])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("whole-rule-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"whole\" : true"), "kept under its own name")
            let back = try file.load()
            expect(back.payeeRules == d.payeeRules && back.payeeRules[0].isWhole, "\(back.payeeRules)")
        } catch { expect(false, "\(error)") }
    }

    /// Re-apply holds a whole rule to the bank's words, so it still files one a rule renamed since import.
    func reapplyUsesBankWords() {
        var d = household([PayeeRule(contains: ["sq *bramble 4471"], renameTo: "Bramble Books", whole: true)])
        importing(["SQ *BRAMBLE 4471", "SQ *BRAMBLE 4471 TIP"], into: &d)
        expect(d.transactions.map(\.payee).sorted() == ["Bramble Books", "SQ *BRAMBLE 4471 TIP"], "renamed only when whole")
        d.payeeRules[0].categoryID = hardware
        expect(d.fileWaiting() == 1 && filed(d, "Bramble Books") == hardware && filed(d, "SQ *BRAMBLE 4471 TIP") == nil,
               "\(d.transactions)")
    }

    /// Next to a part rule with the same text that only names the payee, learning makes its own whole rule and leaves
    /// that one as it was, so INDIGO PARKING isn't filed by it.
    func learningBesidePartNamingRule() {
        let naming = PayeeRule(contains: ["indigo"], renameTo: "Indigo")
        var d = household([naming])
        importing(["INDIGO"], into: &d)
        let learned = d.review([d.transactions[0].id], as: .category(groceries), learning: true).learned
        expect(d.payeeRules.count == 2 && d.payeeRules[0] == naming, "\(d.payeeRules)")
        expect(learned.rules.map(\.isWhole) == [true] && d.payeeRules[1].categoryID == groceries, "\(learned.rules)")
        importing(["INDIGO PARKING"], into: &d)
        expect(d.transactions.first { $0.memo == "INDIGO PARKING" }?.categoryID == nil, "named, not filed")
    }

    /// The rule a rename suggests is whole, and offers to rename only the others with the same bank words.
    func suggestedRuleIsWhole() {
        var d = household([])
        importing(["MAPLE GROCER", "MAPLE GROCER 12", "maple  grocer"], into: &d)
        let first = d.transactions.first { $0.payee == "MAPLE GROCER" }!
        let s = RenameSuggestion(bankWords: "MAPLE GROCER", name: "Maple Grocer", renamedID: first.id)
        expect(s.rule.isWhole, "\(s.rule)")
        expect(d.renames(for: s).map(\.payee) == ["maple  grocer"], "\(d.renames(for: s).map(\.payee))")
    }

    /// Rules ahead are held to the bank's words as printed, double spaces and all, as an import holds them; only the
    /// whole rule's own text is tidied. One imported before its words were kept, with a memo no rule explains, isn't
    /// filed by a whole rule on Re-apply.
    func printedWordsKept() {
        var d = household([PayeeRule(contains: ["maple grocer"], categoryID: hardware)])
        importing(["MAPLE  GROCER", "MAPLE  GROCER"], into: &d)
        expect(d.transactions.allSatisfy { $0.needsReview }, "the typed rule doesn't fit the doubled space")
        let learned = d.review([d.transactions[0].id], as: .category(groceries), learning: true).learned
        expect(learned.rules.map(\.contains) == [["maple grocer"]] && learned.filed == 1 && filed(d, "MAPLE  GROCER") == groceries,
               "\(learned)")

        var e = household([PayeeRule(contains: ["maple  grocer"], renameTo: "Maple", whole: true)])
        importing(["MAPLE GROCER", "MAPLE GROCER"], into: &e)
        let named = e.review([e.transactions[0].id], as: .category(groceries), learning: true).learned
        expect(named.rules.count == 1 && named.filed == 1 && e.transactions.allSatisfy { $0.categoryID == groceries },
               "the naming rule, with the same words, files the other: \(named)")

        // A filing rule spaced otherwise keeps what it files: the naming rule ahead of it isn't given a category.
        let naming = PayeeRule(contains: ["maple grocer"], renameTo: "Maple", whole: true)
        let spaced = PayeeRule(contains: ["maple  grocer"], categoryID: hardware)
        var h = household([naming, spaced])
        importing(["MAPLE GROCER"], into: &h)
        _ = h.review([h.transactions[0].id], as: .category(groceries), learning: true)
        expect(h.payeeRules == [naming, spaced], "\(h.payeeRules)")

        var f = household([PayeeRule(contains: ["maple  grocer"], renameTo: "Maple")])
        importing(["MAPLE  GROCER"], into: &f)
        f.transactions[0].payee = "Maple Grocer"
        let s = RenameSuggestion(bankWords: "MAPLE  GROCER", name: "Maple Grocer", renamedID: f.transactions[0].id)
        expect(!f.stillFits(s), "a rule names those printed words already")

        let older = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 5), payee: "Indigo", amount: -2_400,
                                            memo: "INDIGO PARKING", needsReview: true, importHash: "made-up|indigo-parking")
        var g = household([PayeeRule(contains: ["indigo"], categoryID: groceries, whole: true)])
        g.transactions = [older]
        expect(g.fileWaiting() == 0 && g.transactions[0].needsReview, "its bank words are unclear: it waits")
    }
}

extension WholeRuleChecks: CheckList {
    static var checks: [Check] {
        [
            ("learnedRuleIsWhole", { WholeRuleChecks().learnedRuleIsWhole() }),
            ("typedRuleUnchanged", { WholeRuleChecks().typedRuleUnchanged() }),
            ("olderFileReadsAsPart", { WholeRuleChecks().olderFileReadsAsPart() }),
            ("survivesSaveAndReload", { WholeRuleChecks().survivesSaveAndReload() }),
            ("reapplyUsesBankWords", { WholeRuleChecks().reapplyUsesBankWords() }),
            ("learningBesidePartNamingRule", { WholeRuleChecks().learningBesidePartNamingRule() }),
            ("suggestedRuleIsWhole", { WholeRuleChecks().suggestedRuleIsWhole() }),
            ("printedWordsKept", { WholeRuleChecks().printedWordsKept() }),
        ]
    }
}
