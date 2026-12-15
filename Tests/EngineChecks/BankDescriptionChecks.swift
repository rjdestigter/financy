import Foundation
import FinanceCore

/// The bank's own description kept on an imported transaction (`Transaction.bankDescription`): set on import, never
/// changed after, and what learned rules learn from. Made-up payees and amounts.
struct BankDescriptionChecks {
    let groceries = UUID(), gifts = UUID()
    let today = Day(2026, 12, 9)
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 12, 1), importKey: "CHQ-1")

    /// One bank-file row from chequing, imported on Wed 9 Dec 2026 into a household with these rules.
    func imported(_ description: String, _ amount: Cents = -2_400, rules: [PayeeRule] = []) -> AppData {
        var d = AppData(accounts: [chequing], payeeRules: rules)
        let row = ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 5), description: description, amount: amount, index: 0)
        _ = Importer.apply([row], fileName: "december.csv", to: &d, today: today)
        return d
    }

    /// Saves the sheet for the only transaction, with `change` made to what it opened with.
    func saveSheet(_ d: inout AppData, _ change: (inout Manual.Entry) -> Void) -> Manual.Opened? {
        guard let id = d.transactions.first?.id, let opened = Manual.opened(id, in: d) else { expect(false, "it opens"); return nil }
        var e = opened.entry
        change(&e)
        Manual.save(e, from: opened, in: &d)
        return opened
    }

    /// Import keeps the file's description as given, also when a rule renames the payee, and the amount as is.
    func importKeepsIt() {
        let d = imported("  SQ *BRAMBLE 4471 ", rules: [PayeeRule(contains: ["sq *bramble"], renameTo: "Bramble Books")])
        guard let t = d.transactions.first else { expect(false, "imported"); return }
        expect(t.bankDescription == "  SQ *BRAMBLE 4471 " && t.payee == "Bramble Books" && t.amount == -2_400, "\(t)")
        var typed = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 5), payee: "Bakery", amount: -900)
        typed.memo = "typed in"
        expect(typed.bankDescription == nil, "an entry typed in by hand has none")
    }

    /// A payee renamed in an earlier save, its note left empty, learns the bank's words, not the new name; the kept
    /// description stays as imported through both saves.
    func renamedEarlierLearnsBankWords() {
        var d = imported("MAPLE GROCER 12")
        _ = saveSheet(&d) { $0.payee = "Maple Grocer" }
        expect(d.transactions[0].payee == "Maple Grocer" && d.transactions[0].memo.isEmpty, "\(d.transactions[0])")
        let total = d.transactions.reduce(0) { $0 + $1.amount }
        let learned = d.review([d.transactions[0].id], as: .category(groceries), learning: true).learned
        expect(learned.rules.map(\.contains) == [["maple grocer 12"]], "\(learned.rules.map(\.contains))")
        expect(d.transactions[0].bankDescription == "MAPLE GROCER 12", "unchanged by the saves")
        expect(d.transactions.reduce(0) { $0 + $1.amount } == total, "no money moves")
    }

    /// A note the person typed that a rename rule would explain never counts as the bank's words.
    func typedNoteIsNotBankWords() {
        let renaming = PayeeRule(contains: ["sq *bramble"], renameTo: "Bramble Books")
        var d = imported("KIOSK 9 TORONTO", rules: [renaming])
        _ = saveSheet(&d) { $0.payee = "Bramble Books"; $0.memo = "sq *bramble gift card" }
        d.transactions[0].categoryID = gifts
        let learned = d.learnRules(from: [d.transactions[0].id])
        expect(learned.rules.map(\.contains) == [["kiosk 9 toronto"]], "\(learned.rules.map(\.contains))")
        expect(d.transactions[0].memo == "sq *bramble gift card", "the note stays the person's")
    }

    /// The sheet: a new note saved with a new name and category still learns the kept description, not the note.
    func sheetWithNewNoteLearns() {
        var d = imported("MAPLE GROCER 12")
        let opened = saveSheet(&d) { $0.payee = "Maple Grocer"; $0.memo = "for the party"; $0.categoryID = groceries }
        let learned = Manual.learn(from: opened, in: &d)
        expect(learned.rules.map(\.contains) == [["maple grocer 12"]] && d.payeeRules.first?.categoryID == groceries,
               "\(d.payeeRules)")
    }

    /// Accepting a rename suggestion names another imported one with the same bank words, and keeps its note.
    func renameKeepsNote() {
        var d = imported("MAPLE GROCER 12")
        let row = ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 7), description: "MAPLE GROCER 12", amount: -1_100, index: 0)
        _ = Importer.apply([row], fileName: "december-2.csv", to: &d, today: today)
        guard d.transactions.count == 2 else { expect(false, "both imported"); return }
        d.transactions[1].memo = "for the party"
        let s = RenameSuggestion(bankWords: "MAPLE GROCER 12", name: "Maple Grocer", renamedID: d.transactions[0].id)
        d.transactions[0].payee = s.name
        expect(d.renames(for: s).map(\.id) == [d.transactions[1].id], "the other one is offered")
        expect(d.apply(s, renaming: [d.transactions[1].id]) == 1, "it renames the other one")
        expect(d.transactions[1].payee == "Maple Grocer" && d.transactions[1].memo == "for the party", "\(d.transactions[1])")
        expect(d.transactions[0].memo == "MAPLE GROCER 12", "the renamed one, its note empty, gets the bank's words")
    }

    /// A file saved before the description was kept reads as it did: no description, and learning falls back to the
    /// memo a rename rule explains. Nothing is written for it either, so the file stays as an older app wrote it.
    func olderFileReadsTheSame() {
        let renaming = PayeeRule(contains: ["sq *bramble"], renameTo: "Bramble Books")
        let t = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 5), payee: "Bramble Books", amount: -2_400,
                                        memo: "SQ *BRAMBLE 4471", needsReview: true, importHash: "made-up|bramble")
        var old = AppData(accounts: [chequing], payeeRules: [renaming])
        old.transactions = [t]
        do {
            let json = try JSONEncoder().encode(old)
            expect(!(String(data: json, encoding: .utf8) ?? "").contains("bankDescription"), "nothing written for an older one")
            var read = try JSONDecoder.dataFile().decode(AppData.self, from: json)
            expect(read.transactions == old.transactions && read.transactions[0].bankDescription == nil, "reads the same")
            let learned = read.review([t.id], as: .category(groceries), learning: true).learned
            expect(learned.rules.map(\.contains) == [["sq *bramble 4471"]], "\(learned.rules.map(\.contains))")
        } catch { expect(false, "\(error)") }
    }

    /// The description survives a save and reload of the data file, and is kept in it under its own name.
    func survivesSaveAndReload() {
        let d = imported("MAPLE GROCER 12")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bank-description-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = DataFile(url: dir.appendingPathComponent("finances.json"))
        do {
            try file.save(d)
            let text = try String(contentsOf: dir.appendingPathComponent("finances.json"), encoding: .utf8)
            expect(text.contains("\"bankDescription\" : \"MAPLE GROCER 12\""), "kept under its own name")
            let back = try file.load()
            expect(back.transactions == d.transactions && back.transactions[0].bankDescription == "MAPLE GROCER 12", "\(back.transactions)")
        } catch { expect(false, "\(error)") }
    }
}

extension BankDescriptionChecks: CheckList {
    static var checks: [Check] {
        [
            ("importKeepsIt", { BankDescriptionChecks().importKeepsIt() }),
            ("renamedEarlierLearnsBankWords", { BankDescriptionChecks().renamedEarlierLearnsBankWords() }),
            ("typedNoteIsNotBankWords", { BankDescriptionChecks().typedNoteIsNotBankWords() }),
            ("sheetWithNewNoteLearns", { BankDescriptionChecks().sheetWithNewNoteLearns() }),
            ("renameKeepsNote", { BankDescriptionChecks().renameKeepsNote() }),
            ("olderFileReadsTheSame", { BankDescriptionChecks().olderFileReadsTheSame() }),
            ("survivesSaveAndReload", { BankDescriptionChecks().survivesSaveAndReload() }),
        ]
    }
}
