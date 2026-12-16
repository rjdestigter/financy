import Foundation
import FinanceCore

/// Finding a transaction by payee, note, line name or amount, in every account (`TransactionSearch`). Made-up figures.
struct TransactionSearchChecks {
    let english = Locale(identifier: "en_CA"), french = Locale(identifier: "fr_CA")
    let chequing = UUID(), visa = UUID(), oldSavings = UUID()

    var cafe: Transaction { Transaction(accountID: chequing, date: Day(2026, 11, 3), payee: "Café Olé", amount: -4_500) }
    var grocery: Transaction {
        var t = Transaction(accountID: visa, date: Day(2026, 11, 20), payee: "Fresh Market", amount: -8_734, memo: "Birthday dinner")
        t.lines = [LineItem(name: "Crème fraîche", amount: 4_217), LineItem(name: "Bread", amount: 4_517)]
        return t
    }
    var refund: Transaction { Transaction(accountID: visa, date: Day(2026, 12, 1), payee: "Fresh Market", amount: 4_217) }
    /// In an account that's no longer counted in cash, as an old one is.
    var interest: Transaction {
        Transaction(accountID: oldSavings, date: Day(2025, 2, 28), payee: "Interest", amount: 4_599, bankDescription: "INT PAID 2402")
    }
    var all: [Transaction] { [cafe, grocery, refund, interest] }

    func payees(_ q: String, locale: Locale? = nil) -> [String] {
        TransactionSearch.find(q, in: all, locale: locale ?? english).map(\.transaction.payee)
    }

    /// "45" and "45.00" both find $45.00, and "45" also finds $45.99; "45.00" finds only $45.00. Money in or out.
    func wholeAndExactAmounts() {
        expect(payees("45") == ["Fresh Market", "Café Olé", "Interest"], "45: \(payees("45"))")
        expect(payees("45.00") == ["Café Olé"], "45.00: \(payees("45.00"))")
        expect(payees("$45") == payees("45") && payees("-45.00") == payees("45.00"), "a dollar sign and a minus are left out")
        expect(payees("45,00", locale: french) == ["Café Olé"], "45,00 in French")
        expect(payees("45,00 $", locale: french) == ["Café Olé"] && payees("$ 45.00") == ["Café Olé"], "a dollar sign on its own")
        expect(payees("45.99") == ["Interest"], "45.99: \(payees("45.99"))")
        expect(payees("4") == ["Interest"], "4 is in the bank's text, and no amount is $4: \(payees("4"))")
    }

    /// An amount finds the purchase whose line is that amount and the refund that is, newest first, with the line.
    func amountFindsLines() {
        let hits = TransactionSearch.find("42.17", in: all, locale: english)
        expect(hits.map(\.transaction.amount) == [4_217, -8_734], "refund then purchase: \(hits.map(\.transaction.amount))")
        expect(hits.first?.line == nil, "the refund matched itself")
        expect(hits.last?.line?.name == "Crème fraîche" && hits.last?.line?.amount == 4_217, "the purchase matched its line")
        expect(TransactionSearch.find("87.34", in: all, locale: english).first?.line == nil, "the purchase's own total, no line")
    }

    func capitalsAndAccents() {
        for q in ["cafe", "CAFÉ", "olé", "Cafe OLE"] { expect(payees(q) == ["Café Olé"], "\(q): \(payees(q))") }
        expect(payees("creme fraiche") == ["Fresh Market"], "a line's name")
        expect(payees("BIRTHDAY") == ["Fresh Market"], "the note")
        expect(payees("int paid") == ["Interest"], "the bank's text, in an account outside cash")
        expect(payees("fresh bread") == ["Fresh Market"], "every word, from the payee and a line")
    }

    /// French writes a space between thousands: "2 100,50" is one amount, not "2" and "100,50".
    func spacedThousands() {
        let rent = Transaction(accountID: chequing, date: Day(2026, 12, 1), payee: "Loyer", amount: -210_050)
        let bike = Transaction(accountID: visa, date: Day(2026, 11, 2), payee: "Vélo 2", amount: -10_050)
        for q in ["2 100,50", "2\u{00A0}100,50", "2 100", "$2 100,50", "−$2 100,50", "+$2 100,50", "2 100,50$"] {
            let got = TransactionSearch.find(q, in: [rent, bike], locale: french).map(\.transaction.payee)
            expect(got == ["Loyer"], "\(q): \(got)")
        }
        expect(TransactionSearch.terms("1 234 567,89 loyer", locale: french) == ["1 234 567,89", "loyer"], "a million")
        expect(TransactionSearch.terms("2 100,50", locale: english) == ["2", "100,50"], "English puts commas between thousands")
        expect(TransactionSearch.terms("vélo 2 100", locale: french) == ["vélo", "2 100"], "after a word")
    }

    func noMatch() {
        expect(payees("pizza").isEmpty && payees("12.34").isEmpty && payees("cafe 87").isEmpty, "nothing")
        expect(payees("").isEmpty && payees("   ").isEmpty, "a blank search lists nothing")
        expect(TransactionSearch.find("cafe", in: [], locale: english).isEmpty, "no transactions")
    }

    /// Every account, newest first, and each transaction once however many words or lines match.
    func everyAccountNewestFirst() {
        let hits = TransactionSearch.find("e", in: all, locale: english)
        expect(Set(hits.map(\.transaction.accountID)) == [chequing, visa, oldSavings], "three accounts")
        expect(hits.map(\.transaction.date) == hits.map(\.transaction.date).sorted(by: >), "newest first")
        expect(Set(hits.map(\.id)).count == hits.count, "once each")
        let sameDay = [cafe, Transaction(accountID: visa, date: cafe.date, payee: "Café Two", amount: -100)]
        expect(TransactionSearch.find("cafe", in: sameDay, locale: english).map(\.transaction.payee) == ["Café Two", "Café Olé"],
               "the later one recorded on the same day first")
    }

    /// 5,000 transactions with lines are searched in well under a keystroke.
    func fiveThousand() {
        let many = (0..<5_000).map { i in
            var t = Transaction(accountID: chequing, date: Day(2022, 1, 1).adding(days: i % 1_800), payee: "Shop \(i)", amount: -i)
            t.lines = [LineItem(name: "Thing \(i)", amount: i)]
            return t
        }
        let start = Date()
        let hits = TransactionSearch.find("thing 12.34", in: many, locale: english)
        let took = Date().timeIntervalSince(start)
        expect(hits.map(\.transaction.payee) == ["Shop 1234"], "one: \(hits.count)")
        expect(took < 0.5, "took \(took) s")
        print("    5,000 transactions searched in \(Int(took * 1000)) ms")
    }
}

extension TransactionSearchChecks: CheckList {
    static var checks: [Check] {
        [
            ("wholeAndExactAmounts", { TransactionSearchChecks().wholeAndExactAmounts() }),
            ("amountFindsLines", { TransactionSearchChecks().amountFindsLines() }),
            ("capitalsAndAccents", { TransactionSearchChecks().capitalsAndAccents() }),
            ("spacedThousands", { TransactionSearchChecks().spacedThousands() }),
            ("noMatch", { TransactionSearchChecks().noMatch() }),
            ("everyAccountNewestFirst", { TransactionSearchChecks().everyAccountNewestFirst() }),
            ("fiveThousand", { TransactionSearchChecks().fiveThousand() }),
        ]
    }
}
