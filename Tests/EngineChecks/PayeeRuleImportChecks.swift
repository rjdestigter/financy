import Foundation
import FinanceCore

/// Payee rules on Import, worked out by hand: how a bank file's new rows are filed by the rules as they come in, and
/// what "Re-apply to uncategorized" does with what's left waiting (`Importer.apply` in `Import.swift`,
/// `AppData.fileWaiting` in `PayeeRules.swift`). These write down the engine as it is, so the next change here can tell
/// what it moved. Made-up payees and amounts only.
///
/// How Import files a new row, which every result below follows:
/// - The first rule in the list whose words appear anywhere in the row's description and that says where it goes wins,
///   ignoring case. A rule kept to one account is passed over for the others, and so is one with nothing chosen yet, as
///   Re-apply passes over it. The winner sets the category and the transfer mark. The first rule that fits gives its new
///   name for the payee, if it has one, with the bank's description kept in the memo.
/// - A transfer has no category. Only when no rule files the row does a synced row's own category count.
/// - The statement's copy of an entry you typed in (same account and amount, within a week) replaces it and keeps how
///   you filed it, a transfer included. The rule fills in only what you left empty.
/// - What's still unfiled is waiting, and counts in the import's "to file".
///
/// Rules already pinned elsewhere, so not copied here: a rule made from a payee, a new rule filing what's waiting,
/// Re-apply's order and accounts with several rules, and that filing changes nothing else (`PayeeRuleChecks`).
struct PayeeRuleImportChecks {
    // MARK: - Household

    let today = Day(2026, 12, 9)
    let groceries = FinanceCore.Category(name: "Groceries", group: "Food")
    let dining = FinanceCore.Category(name: "Dining out", group: "Food")
    let hardware = FinanceCore.Category(name: "Hardware", group: "Home")
    /// Chequing ("CHQ-1" in a bank file) and a Visa card ("VISA-9"), with balances as of Tue 1 Dec 2026.
    let chequing = Account(name: "Chequing", kind: .chequing, balance: 200_000, balanceDate: Day(2026, 12, 1), importKey: "CHQ-1")
    let visa = Account(name: "Visa", kind: .creditCard, balance: -50_000, balanceDate: Day(2026, 12, 1), importKey: "VISA-9")

    /// The household with these rules, in this order, and nothing scheduled, so no row is matched to a payment.
    func household(_ rules: [PayeeRule], typedIn: [FinanceCore.Transaction] = []) -> AppData {
        var d = AppData(accounts: [chequing, visa], categories: [groceries, dining, hardware], payeeRules: rules)
        d.transactions = typedIn
        return d
    }

    /// A bank file's row for a day in December 2026, from chequing unless it says the Visa.
    func row(_ description: String, _ amount: Cents, day: Int, visa onVisa: Bool = false, index: Int = 0) -> ParsedRow {
        ParsedRow(accountText: onVisa ? "VISA-9" : "CHQ-1", date: Day(2026, 12, day), description: description, amount: amount,
                  index: index)
    }

    /// Imports the rows on Wed 9 Dec 2026, numbering them in file order.
    func importing(_ rows: [ParsedRow], into d: inout AppData) -> ImportRecord {
        let numbered = rows.enumerated().map { i, r in var r = r; r.index = i; return r }
        return Importer.apply(numbered, fileName: "december.csv", to: &d, today: today).record
    }

    /// Each transaction as "2026-12-05 Chequing BAKERY 7 −$12.00: Groceries", "…: transfer" or "…: no category,
    /// waiting", by date.
    func filing(_ d: AppData) -> [String] {
        d.transactions.map { t in
            let how = t.isTransfer ? "transfer" : d.category(t.categoryID)?.name ?? "no category"
            return line(t.date.day, d.account(t.accountID)?.name ?? "?", t.payee, t.amount, how + (t.needsReview ? ", waiting" : ""))
        }.sorted()
    }
    func line(_ day: Int, _ account: String, _ payee: String, _ amount: Cents, _ how: String) -> String {
        "\(Day(2026, 12, day)) \(account) \(payee) \(Money.format(amount)): \(how)"
    }

    // MARK: - Import

    /// A rule files a new row as it comes in. "maple grocer" files MAPLE GROCER 123 CALGARY (−$45.60) under Groceries
    /// and renames it Maple Grocer, keeping the bank's words in the memo; "corner hardware" files CORNER HARDWARE 55
    /// (−$23.10) under Hardware. BAKERY 7 (−$12.00) fits no rule and waits: 3 added, 1 to file, none matched to a
    /// payment. The rules stay as they were.
    func importFilesByRule() {
        let rules = [PayeeRule(contains: ["maple grocer"], categoryID: groceries.id, renameTo: "Maple Grocer"),
                     PayeeRule(contains: ["corner hardware"], categoryID: hardware.id)]
        var d = household(rules)
        let record = importing([row("BAKERY 7", -1_200, day: 5), row("CORNER HARDWARE 55", -2_310, day: 4),
                                row("MAPLE GROCER 123 CALGARY", -4_560, day: 3)], into: &d)
        expect(filing(d) == [line(3, "Chequing", "Maple Grocer", -4_560, "Groceries"),
                             line(4, "Chequing", "CORNER HARDWARE 55", -2_310, "Hardware"),
                             line(5, "Chequing", "BAKERY 7", -1_200, "no category, waiting")], "\(filing(d))")
        let maple = d.transactions.first { $0.payee == "Maple Grocer" }
        expect(maple?.memo == "MAPLE GROCER 123 CALGARY", "\(String(describing: maple?.memo))")
        expect(record.added == 3 && record.needsReview == 1 && record.matched == 0, "\(record)")
        expect(d.payeeRules == rules)
    }

    /// The first rule that fits wins. With "corner store" (Groceries) above "corner" (Hardware), CORNER STORE 12 is
    /// Groceries and CORNER HARDWARE 55 Hardware. With the two the other way round, "corner" takes both.
    func importFirstMatchWins() {
        let store = PayeeRule(contains: ["corner store"], categoryID: groceries.id)
        let corner = PayeeRule(contains: ["corner"], categoryID: hardware.id)
        let rows = [row("CORNER STORE 12", -2_000, day: 5), row("CORNER HARDWARE 55", -2_310, day: 6)]

        var d = household([store, corner])
        let record = importing(rows, into: &d)
        expect(filing(d) == [line(5, "Chequing", "CORNER STORE 12", -2_000, "Groceries"),
                             line(6, "Chequing", "CORNER HARDWARE 55", -2_310, "Hardware")], "\(filing(d))")
        expect(record.needsReview == 0, "\(record.needsReview)")

        var reversed = household([corner, store])
        _ = importing(rows, into: &reversed)
        expect(filing(reversed) == [line(5, "Chequing", "CORNER STORE 12", -2_000, "Hardware"),
                                    line(6, "Chequing", "CORNER HARDWARE 55", -2_310, "Hardware")], "\(filing(reversed))")
    }

    /// A rule kept to one account is passed over for the others, and the next rule that fits gets its turn. "bakery"
    /// kept to the Visa files the Visa's BAKERY 7 (−$12.00) under Groceries; chequing's BAKERY 7 goes on to "bakery" for
    /// any account, Dining out. With only the Visa's rule, chequing's waits.
    func importRuleKeptToOneAccount() {
        let visaOnly = PayeeRule(contains: ["bakery"], categoryID: groceries.id, accountID: visa.id)
        let anyAccount = PayeeRule(contains: ["bakery"], categoryID: dining.id)
        let rows = [row("BAKERY 7", -1_200, day: 5), row("BAKERY 7", -1_200, day: 5, visa: true)]

        var d = household([visaOnly, anyAccount])
        _ = importing(rows, into: &d)
        expect(filing(d) == [line(5, "Chequing", "BAKERY 7", -1_200, "Dining out"),
                             line(5, "Visa", "BAKERY 7", -1_200, "Groceries")], "\(filing(d))")

        var alone = household([visaOnly])
        let record = importing(rows, into: &alone)
        expect(filing(alone) == [line(5, "Chequing", "BAKERY 7", -1_200, "no category, waiting"),
                                 line(5, "Visa", "BAKERY 7", -1_200, "Groceries")], "\(filing(alone))")
        expect(record.added == 2 && record.needsReview == 1, "\(record)")
    }

    /// A rule's words can be anywhere in the description, in any case, and any one of them will do. "pho" or "ramen"
    /// files PHO HOA 88 and Sunny Ramen under Dining out. As coded, the words aren't kept to whole words: "pho" also
    /// catches LONDON DRUGS PHOTO and SAPPHO BOOKS, which most likely aren't meals. MAPLE GROCER 9 fits neither.
    func importMatchesAnyPartOfTheDescription() {
        var d = household([PayeeRule(contains: ["pho", "ramen"], categoryID: dining.id)])
        let record = importing([row("PHO HOA 88", -1_850, day: 1), row("Sunny Ramen", -2_200, day: 2),
                                row("LONDON DRUGS PHOTO", -999, day: 3), row("SAPPHO BOOKS", -3_000, day: 4),
                                row("MAPLE GROCER 9", -1_800, day: 5)], into: &d)
        expect(filing(d) == [line(1, "Chequing", "PHO HOA 88", -1_850, "Dining out"),
                             line(2, "Chequing", "Sunny Ramen", -2_200, "Dining out"),
                             line(3, "Chequing", "LONDON DRUGS PHOTO", -999, "Dining out"),
                             line(4, "Chequing", "SAPPHO BOOKS", -3_000, "Dining out"),
                             line(5, "Chequing", "MAPLE GROCER 9", -1_800, "no category, waiting")], "\(filing(d))")
        expect(record.needsReview == 1, "\(record.needsReview)")
    }

    /// A rule that marks a transfer leaves it with no category, even on a synced row that came with one. "card
    /// payment" makes VISA CARD PAYMENT (−$500.00) and the synced ONLINE CARD PAYMENT (−$250.00, sent as Groceries)
    /// transfers. A synced row no rule fits keeps the category it came with: PHO HOA 88, Dining out.
    func importTransferHasNoCategory() {
        var d = household([PayeeRule(contains: ["card payment"], isTransfer: true)])
        var synced = row("ONLINE CARD PAYMENT", -25_000, day: 7)
        synced.accountID = chequing.id; synced.categoryID = groceries.id
        var meal = row("PHO HOA 88", -1_850, day: 8)
        meal.accountID = chequing.id; meal.categoryID = dining.id
        let record = importing([row("VISA CARD PAYMENT", -50_000, day: 6), synced, meal], into: &d)
        expect(filing(d) == [line(6, "Chequing", "VISA CARD PAYMENT", -50_000, "transfer"),
                             line(7, "Chequing", "ONLINE CARD PAYMENT", -25_000, "transfer"),
                             line(8, "Chequing", "PHO HOA 88", -1_850, "Dining out")], "\(filing(d))")
        expect(d.transactions.filter(\.isTransfer).allSatisfy { $0.categoryID == nil }, "a transfer has no category")
        expect(record.needsReview == 0, "\(record.needsReview)")
    }

    /// The statement's copy replaces an entry you typed in and keeps how you filed it, over what a rule says. You typed
    /// in Farmers market on Thu 3 Dec, −$30.00, as Dining out with the memo "berries"; the statement's FARMERS MKT 4410
    /// on the 5th, −$30.00, stays Dining out with that memo, though "farmers" says Groceries. You typed in Corner store
    /// on the 4th, −$18.00, with no category; its copy, CORNER STORE 12 on the 6th, takes "corner": Hardware. Two added,
    /// both replacing what you typed, none to file.
    func importTypedInEntryKeepsItsFiling() {
        var market = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 3), payee: "Farmers market",
                                             amount: -3_000, categoryID: dining.id, memo: "berries")
        market.recordedAt = Date(timeIntervalSince1970: 1_796_000_000)
        let corner = FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 4), payee: "Corner store", amount: -1_800)
        var d = household([PayeeRule(contains: ["farmers"], categoryID: groceries.id),
                           PayeeRule(contains: ["corner"], categoryID: hardware.id)], typedIn: [market, corner])
        let record = importing([row("FARMERS MKT 4410", -3_000, day: 5), row("CORNER STORE 12", -1_800, day: 6)], into: &d)
        expect(filing(d) == [line(5, "Chequing", "FARMERS MKT 4410", -3_000, "Dining out"),
                             line(6, "Chequing", "CORNER STORE 12", -1_800, "Hardware")], "\(filing(d))")
        let copy = d.transactions.first { $0.payee == "FARMERS MKT 4410" }
        expect(copy?.memo == "berries" && copy?.recordedAt == market.recordedAt && copy?.isManual == false,
               "\(String(describing: copy))")
        expect(record.added == 2 && record.replacedManual == 2 && record.needsReview == 0, "\(record)")
    }

    // MARK: - Re-apply to uncategorized

    /// What an import leaves waiting, Re-apply files by the rules added since. With no rules, MAPLE GROCER 123 (−$45.60),
    /// VISA CARD PAYMENT (−$500.00) and BAKERY 7 (−$12.00) all wait; you file BAKERY 7 under Dining out yourself. Then
    /// with "maple grocer" (Groceries), "card payment" (transfer) and "bakery" (Groceries), Re-apply files 2: the grocer
    /// under Groceries, the payment as a transfer. BAKERY 7 wasn't waiting, so it stays Dining out.
    func reapplyFilesWhatImportLeft() {
        var d = household([])
        let record = importing([row("MAPLE GROCER 123", -4_560, day: 3), row("VISA CARD PAYMENT", -50_000, day: 4),
                                row("BAKERY 7", -1_200, day: 5)], into: &d)
        expect(record.needsReview == 3, "\(record.needsReview)")
        if let bakery = d.transactions.first(where: { $0.payee == "BAKERY 7" }) { d.file(bakery.id, under: dining.id) }
        d.payeeRules = [PayeeRule(contains: ["maple grocer"], categoryID: groceries.id),
                        PayeeRule(contains: ["card payment"], isTransfer: true),
                        PayeeRule(contains: ["bakery"], categoryID: groceries.id)]
        let filed = d.fileWaiting()
        expect(filed == 2, "\(filed)")
        expect(filing(d) == [line(3, "Chequing", "MAPLE GROCER 123", -4_560, "Groceries"),
                             line(4, "Chequing", "VISA CARD PAYMENT", -50_000, "transfer"),
                             line(5, "Chequing", "BAKERY 7", -1_200, "Dining out")], "\(filing(d))")
    }

    /// A rule with nothing chosen yet is passed over on Import, as Re-apply passes over it (#209). Rules "corner" with
    /// nothing chosen (as Add a rule makes one), then "corner store" as Groceries. Importing CORNER STORE 12 (−$20.00)
    /// files it under Groceries, with nothing to file, and Re-apply straight after has nothing left to do.
    func importPassesOverARuleWithNothingChosen() {
        var d = household([PayeeRule(contains: ["corner"]), PayeeRule(contains: ["corner store"], categoryID: groceries.id)])
        let record = importing([row("CORNER STORE 12", -2_000, day: 5)], into: &d)
        expect(filing(d) == [line(5, "Chequing", "CORNER STORE 12", -2_000, "Groceries")], "\(filing(d))")
        expect(record.needsReview == 0, "\(record.needsReview)")
        let filed = d.fileWaiting()
        expect(filed == 0, "\(filed)")
        expect(filing(d) == [line(5, "Chequing", "CORNER STORE 12", -2_000, "Groceries")], "\(filing(d))")
    }

    /// You typed in a transfer of $150.00 from chequing to the Visa on Thu 3 Dec: both sides are transfers with no
    /// category. The statement's E-TRANSFER 4410 on the 4th, −$150.00, replaces chequing's side and keeps how you filed
    /// it, a transfer with no category, though "e-transfer" says Dining out: the Budget doesn't count it as spending
    /// (#210). The Visa's side is untouched.
    ///
    /// The other way round too: Gift on the 5th, −$40.00, typed in as Dining out, stays Dining out and isn't made a
    /// transfer by "transfer" (a transfer rule) when its copy E-TRANSFER GIFT comes in on the 6th.
    func importTypedInTransferKeepsItsFiling() {
        var d = household([PayeeRule(contains: ["transfer gift"], isTransfer: true),
                           PayeeRule(contains: ["e-transfer"], categoryID: dining.id)])
        _ = Manual.record(Manual.Entry(kind: .transfer, accountID: chequing.id, toAccountID: visa.id, amount: 15_000,
                                       date: Day(2026, 12, 3), payee: "To the Visa"), in: &d)
        d.transactions.append(FinanceCore.Transaction(accountID: chequing.id, date: Day(2026, 12, 5), payee: "Gift",
                                                      amount: -4_000, categoryID: dining.id))
        expect(filing(d) == [line(3, "Chequing", "To the Visa", -15_000, "transfer"),
                             line(3, "Visa", "To the Visa", 15_000, "transfer"),
                             line(5, "Chequing", "Gift", -4_000, "Dining out")], "\(filing(d))")
        let record = importing([row("E-TRANSFER 4410", -15_000, day: 4), row("E-TRANSFER GIFT", -4_000, day: 6)], into: &d)
        expect(record.replacedManual == 2 && record.needsReview == 0, "\(record)")
        expect(filing(d) == [line(3, "Visa", "To the Visa", 15_000, "transfer"),
                             line(4, "Chequing", "E-TRANSFER 4410", -15_000, "transfer"),
                             line(6, "Chequing", "E-TRANSFER GIFT", -4_000, "Dining out")], "\(filing(d))")
        let copy = d.transactions.first { $0.payee == "E-TRANSFER 4410" }
        expect(copy?.isTransfer == true && copy?.categoryID == nil, "\(String(describing: copy))")
        let gift = d.transactions.first { $0.payee == "E-TRANSFER GIFT" }
        expect(gift?.isTransfer == false && gift?.categoryID == dining.id, "\(String(describing: gift))")
    }
}

extension PayeeRuleImportChecks: CheckList {
    static var checks: [Check] {
        [
            ("importFilesByRule", { PayeeRuleImportChecks().importFilesByRule() }),
            ("importFirstMatchWins", { PayeeRuleImportChecks().importFirstMatchWins() }),
            ("importRuleKeptToOneAccount", { PayeeRuleImportChecks().importRuleKeptToOneAccount() }),
            ("importMatchesAnyPartOfTheDescription", { PayeeRuleImportChecks().importMatchesAnyPartOfTheDescription() }),
            ("importTransferHasNoCategory", { PayeeRuleImportChecks().importTransferHasNoCategory() }),
            ("importTypedInEntryKeepsItsFiling", { PayeeRuleImportChecks().importTypedInEntryKeepsItsFiling() }),
            ("reapplyFilesWhatImportLeft", { PayeeRuleImportChecks().reapplyFilesWhatImportLeft() }),
            ("importPassesOverARuleWithNothingChosen", { PayeeRuleImportChecks().importPassesOverARuleWithNothingChosen() }),
            ("importTypedInTransferKeepsItsFiling", { PayeeRuleImportChecks().importTypedInTransferKeepsItsFiling() }),
        ]
    }
}
