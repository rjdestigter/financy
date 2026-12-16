import Foundation
import FinanceCore

/// How the forecast pays credit cards, worked out by hand: a card paid in full each statement, a card paid as you go,
/// statement and due days at month ends, purchases after a statement closes, two cards paid from one account, a card
/// left out, a due date on a weekend or holiday, and credits on a card (`Projection.swift`, "Credit card payments
/// follow each card's habit"). These write down the engine as it is, so the next change here can tell what it moved.
/// Made-up households only, in Alberta.
///
/// How the engine pays a card, which every figure below follows:
/// - Paid in full: what's owed today splits at the last statement. What was owed when it closed, less what's been paid
///   or credited since, is paid on its due date; once that due date itself has gone by, it goes on the next statement.
///   If the due date moved back to a business day that's before today, it's paid today. Purchases recorded since the
///   close, and each purchase or credit still to come, go on the first statement closing on or after its day. Each
///   statement is paid its balance when it closes, less credits that come before it's paid, on the next due date
///   after it (today, if that moved back before today); one in credit carries the credit to the next, and one in
///   credit or at zero isn't paid. A transfer scheduled into a card is a credit. A statement or due day past a month's end is that month's last
///   day, and a due date on a weekend or bank holiday moves to the business day before.
/// - Pay as you go: what's owed today is paid that many days from today, and each purchase that many days after it,
///   moved to the next business day. A balance in credit today, and each credit to come, comes off the next purchases.
/// - A card with no habit, or with nobody paying it, is left out.
/// There's no habit for a fixed amount each month (`CardHabit`), so nothing here checks one.
///
/// Rules already pinned elsewhere, so not copied here: a payment recorded from chequing clearing the card
/// (`ManualTests.cardPaymentClearsCard`), and the habit each card gets in setup (`SetupChecks`).
struct CardForecastChecks {
    /// Chequing with $4,000.00 as of `asOf`.
    func chequing(_ asOf: Day) -> Account {
        Account(name: "Chequing", kind: .chequing, balance: 400_000, balanceDate: asOf)
    }
    /// A card owing `owed` as of `asOf`, paid from `from` by `habit`.
    func card(_ name: String, _ habit: CardHabit?, owed: Cents, asOf: Day, from: Account?) -> Account {
        Account(name: name, kind: .creditCard, balance: -owed, balanceDate: asOf, cardHabit: habit, paidFrom: from?.id)
    }
    /// A purchase still to come, once, on the card.
    func purchase(_ name: String, _ amount: Cents, _ day: Day, on card: Account) -> RecurringRule {
        RecurringRule(name: name, direction: .expense, amount: .fixed(amount), schedule: Schedule(.dates([day]), start: day),
                      accountID: card.id)
    }
    /// A charge or credit on the card each month on `day`, from `start`.
    func monthly(_ name: String, _ amount: Cents, day: Int, from start: Day, on card: Account,
                 _ direction: Direction = .expense) -> RecurringRule {
        RecurringRule(name: name, direction: direction, amount: .fixed(amount),
                      schedule: Schedule(.monthly(.day(day)), start: start), accountID: card.id)
    }
    func household(_ accounts: [Account], rules: [RecurringRule] = [], transactions: [Transaction] = []) -> AppData {
        var d = AppData(accounts: accounts, transactions: transactions, rules: rules)
        d.settings.home = .alberta
        return d
    }

    /// The card's payments in the forecast, by date: "Tue Jun 15 $800.00 Pays the current statement".
    func payments(_ p: Projection, to card: Account) -> [String] {
        p.items.filter { $0.source == .cardPayment(card.id) }
            .sorted { ($0.date, $0.detail) < ($1.date, $1.detail) }
            .map { line($0.date, -$0.amount, $0.detail) }
    }
    func line(_ d: Day, _ amount: Cents, _ detail: String) -> String { "\(d.short) \(Money.format(amount)) \(detail)" }
    func balance(_ p: Projection, _ a: Account, on d: Day) -> Cents? { p.daily[a.id]?.first { $0.day == d }?.balance }

    // MARK: - Paid in full each statement

    /// Today is Thu 27 May 2027. The Visa owes $800.00 from its statement that closed Thu 20 May (statement day 20, due
    /// day 15), with nothing bought since. The statement is due Tue 15 Jun, so $800.00 leaves chequing that day,
    /// $4,000.00 − $800.00 = $3,200.00, and the Visa is at $0.00. Nothing else is paid to it.
    func inFullPaysTheStatement() {
        let today = Day(2027, 5, 27)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 5, 20), from: cheq)
        let p = ProjectionEngine.project(household([cheq, visa]), today: today, months: 3)
        let paid = payments(p, to: visa)
        expect(paid == [line(Day(2027, 6, 15), 80_000, "Pays the current statement")], "\(paid)")
        let item = p.items.first { $0.source == .cardPayment(visa.id) }
        expect(item?.accountID == cheq.id && item?.toAccountID == visa.id && item?.isTransfer == true, "from chequing to the Visa")
        expect(balance(p, cheq, on: Day(2027, 6, 14)) == 400_000 && balance(p, cheq, on: Day(2027, 6, 15)) == 320_000,
               "chequing \(String(describing: balance(p, cheq, on: Day(2027, 6, 15))))")
        expect(balance(p, visa, on: Day(2027, 6, 15)) == 0, "the Visa is paid off")
    }

    /// Today is Mon 3 May 2027 and the Visa owes nothing (statement day 20, due day 15). Purchases to come:
    ///
    /// | Purchase | Day             | Statement     | Due        |
    /// |----------|-----------------|---------------|------------|
    /// | Hardware | Mon 10 May      | Thu 20 May    | Tue 15 Jun |
    /// | Grocer   | Thu 20 May      | Thu 20 May    | Tue 15 Jun |
    /// | Florist  | Fri 21 May      | Sun 20 Jun    | Thu 15 Jul |
    /// | Bakery   | Mon 14 Jun      | Sun 20 Jun    | Thu 15 Jul |
    ///
    /// A purchase on the statement day itself is on that statement; one the day after, or between a statement and its
    /// due date, is on the next. So $120.00 + $80.00 = $200.00 on 15 Jun and $50.00 + $30.00 = $80.00 on 15 Jul.
    func purchasesAfterTheCloseGoOnTheNextStatement() {
        let today = Day(2027, 5, 3)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 0, asOf: today, from: cheq)
        let rules = [purchase("Hardware", 12_000, Day(2027, 5, 10), on: visa), purchase("Grocer", 8_000, Day(2027, 5, 20), on: visa),
                     purchase("Florist", 5_000, Day(2027, 5, 21), on: visa), purchase("Bakery", 3_000, Day(2027, 6, 14), on: visa)]
        let p = ProjectionEngine.project(household([cheq, visa], rules: rules), today: today, months: 3)
        let paid = payments(p, to: visa)
        expect(paid == [line(Day(2027, 6, 15), 20_000, "Pays the statement closing Thu May 20"),
                        line(Day(2027, 7, 15), 8_000, "Pays the statement closing Sun Jun 20")], "\(paid)")
    }

    // MARK: - Pay as you go

    /// Today is Thu 27 May 2027. The Mastercard owes $150.00, paid as you go within 2 days:
    /// - today's balance: Sat 29 May, the next business day Mon 31 May;
    /// - Phone $90.00 on Tue 1 Jun: Thu 3 Jun;
    /// - Bakery $12.00 on Fri 25 Jun: Sun 27 Jun, so Mon 28 Jun;
    /// - Florist $40.00 on Tue 29 Jun: Thu 1 Jul is Canada Day, so Fri 2 Jul.
    func payAsYouGo() {
        let today = Day(2027, 5, 27)
        let cheq = chequing(today)
        let mc = card("Mastercard", .payAsYouGo(lagDays: 2), owed: 15_000, asOf: today, from: cheq)
        let rules = [purchase("Phone", 9_000, Day(2027, 6, 1), on: mc), purchase("Bakery", 1_200, Day(2027, 6, 25), on: mc),
                     purchase("Florist", 4_000, Day(2027, 6, 29), on: mc)]
        let p = ProjectionEngine.project(household([cheq, mc], rules: rules), today: today, months: 3)
        let paid = payments(p, to: mc)
        expect(paid == [line(Day(2027, 5, 31), 15_000, "Pays off today's balance"),
                        line(Day(2027, 6, 3), 9_000, "Covers phone"),
                        line(Day(2027, 6, 28), 1_200, "Covers bakery"),
                        line(Day(2027, 7, 2), 4_000, "Covers florist")], "\(paid)")
        expect(balance(p, mc, on: Day(2027, 7, 2)) == 0, "the Mastercard is paid off")
    }

    // MARK: - Statement and due days

    /// Today is Fri 15 Jan 2027, both cards owing nothing.
    ///
    /// The Visa's statement is on the 31st, due the 25th: the statement closes on each month's last day.
    /// - $100.00 on 20 Jan: statement Sun 31 Jan, due Thu 25 Feb.
    /// - $200.00 on 10 Feb: statement Sun 28 Feb, due Thu 25 Mar.
    /// - $300.00 on 10 Apr: statement Fri 30 Apr, due Tue 25 May.
    ///
    /// The Mastercard's statement is on the 5th, due the 31st: due on each month's last day.
    /// - $40.00 on 20 Jan: statement Fri 5 Feb, due Sun 28 Feb, so Fri 26 Feb.
    /// - $60.00 on 10 Feb: statement Fri 5 Mar, due Wed 31 Mar.
    /// - $80.00 on 10 Apr: statement Wed 5 May, due Mon 31 May.
    func statementAndDueDaysAtMonthEnds() {
        let today = Day(2027, 1, 15)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 31, dueDay: 25), owed: 0, asOf: today, from: cheq)
        let mc = card("Mastercard", .statementInFull(statementDay: 5, dueDay: 31), owed: 0, asOf: today, from: cheq)
        let rules = [purchase("Shoes", 10_000, Day(2027, 1, 20), on: visa), purchase("Tires", 20_000, Day(2027, 2, 10), on: visa),
                     purchase("Bike", 30_000, Day(2027, 4, 10), on: visa),
                     purchase("Books", 4_000, Day(2027, 1, 20), on: mc), purchase("Lamp", 6_000, Day(2027, 2, 10), on: mc),
                     purchase("Rug", 8_000, Day(2027, 4, 10), on: mc)]
        let p = ProjectionEngine.project(household([cheq, visa, mc], rules: rules), today: today, months: 5)
        let visaPaid = payments(p, to: visa)
        expect(visaPaid == [line(Day(2027, 2, 25), 10_000, "Pays the statement closing Sun Jan 31"),
                            line(Day(2027, 3, 25), 20_000, "Pays the statement closing Sun Feb 28"),
                            line(Day(2027, 5, 25), 30_000, "Pays the statement closing Fri Apr 30")], "\(visaPaid)")
        let mcPaid = payments(p, to: mc)
        expect(mcPaid == [line(Day(2027, 2, 26), 4_000, "Pays the statement closing Fri Feb 5"),
                          line(Day(2027, 3, 31), 6_000, "Pays the statement closing Fri Mar 5"),
                          line(Day(2027, 5, 31), 8_000, "Pays the statement closing Wed May 5")], "\(mcPaid)")
    }

    /// Today is Thu 21 Jan 2027. The Visa owes $800.00 from its statement that closed Wed 20 Jan (statement day 20, due
    /// day 15), and $300.00 is bought on Sat 10 Apr.
    /// - The $800.00 is due Mon 15 Feb, Family Day, when banks close in Alberta: paid Fri 12 Feb.
    /// - The $300.00 is on the statement closing Tue 20 Apr, due Sat 15 May: paid Fri 14 May.
    func dueDateOnAWeekendOrHoliday() {
        let today = Day(2027, 1, 21)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 1, 20), from: cheq)
        let rules = [purchase("Patio set", 30_000, Day(2027, 4, 10), on: visa)]
        let p = ProjectionEngine.project(household([cheq, visa], rules: rules), today: today, months: 5)
        let paid = payments(p, to: visa)
        expect(paid == [line(Day(2027, 2, 12), 80_000, "Pays the current statement"),
                        line(Day(2027, 5, 14), 30_000, "Pays the statement closing Tue Apr 20")], "\(paid)")
    }

    /// A statement closing today with its due date moved back before today is paid today.
    ///
    /// Today is Sat 1 May 2027. The Visa (statement day 1, due day 2) owed nothing on 31 Mar; Florist $100.00 was
    /// recorded on Sat 10 Apr. That's on the statement closing today, due Sun 2 May, which moves back to Fri 30 Apr, gone
    /// by. So $100.00 is paid today, and chequing is $3,900.00 at the end of today.
    func statementClosingTodayDueBeforeToday() {
        let today = Day(2027, 5, 1)
        // Chequing's balance as of yesterday: one as of today would already count a payment due today (#416).
        let cheq = chequing(today.adding(days: -1))
        let visa = card("Visa", .statementInFull(statementDay: 1, dueDay: 2), owed: 0, asOf: Day(2027, 3, 31), from: cheq)
        let florist = Transaction(accountID: visa.id, date: Day(2027, 4, 10), payee: "Florist", amount: -10_000)
        let p = ProjectionEngine.project(household([cheq, visa], transactions: [florist]), today: today, months: 2)
        let paid = payments(p, to: visa)
        expect(paid == [line(today, 10_000, "Pays the statement closing Sat May 1")], "\(paid)")
        expect(balance(p, cheq, on: today) == 390_000, "chequing today \(String(describing: balance(p, cheq, on: today)))")
    }

    // MARK: - More than one card

    /// Today is Thu 27 May 2027, and chequing pays both cards.
    /// - The Visa, paid in full (statement day 20, due day 15), owes $800.00 from Thu 20 May: paid Tue 15 Jun. Hardware
    ///   $120.00 on Tue 1 Jun is on the statement closing Sun 20 Jun: paid Thu 15 Jul.
    /// - The Mastercard, paid as you go within 2 days, owes $150.00: paid Mon 31 May. Phone $90.00 on Tue 1 Jun: paid
    ///   Thu 3 Jun.
    /// Each is paid on its own, and chequing ends at $4,000.00 − $800.00 − $120.00 − $150.00 − $90.00 = $2,840.00.
    func twoCardsFromOneAccount() {
        let today = Day(2027, 5, 27)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 5, 20), from: cheq)
        let mc = card("Mastercard", .payAsYouGo(lagDays: 2), owed: 15_000, asOf: today, from: cheq)
        let rules = [purchase("Hardware", 12_000, Day(2027, 6, 1), on: visa), purchase("Phone", 9_000, Day(2027, 6, 1), on: mc)]
        let p = ProjectionEngine.project(household([cheq, visa, mc], rules: rules), today: today, months: 3)
        let visaPaid = payments(p, to: visa)
        expect(visaPaid == [line(Day(2027, 6, 15), 80_000, "Pays the current statement"),
                            line(Day(2027, 7, 15), 12_000, "Pays the statement closing Sun Jun 20")], "\(visaPaid)")
        let mcPaid = payments(p, to: mc)
        expect(mcPaid == [line(Day(2027, 5, 31), 15_000, "Pays off today's balance"),
                          line(Day(2027, 6, 3), 9_000, "Covers phone")], "\(mcPaid)")
        let all = p.items.filter { if case .cardPayment = $0.source { return true } else { return false } }
        expect(all.count == 4 && all.allSatisfy { $0.accountID == cheq.id }, "all four from chequing: \(all.map(\.accountID))")
        let end = p.daily[cheq.id]?.last?.balance
        expect(end == 284_000, "chequing ends at \(end.map { Money.format($0) } ?? "nothing"), should be \(Money.format(284_000))")
        expect(p.daily[visa.id]?.last?.balance == 0 && p.daily[mc.id]?.last?.balance == 0, "both cards end paid off")
    }

    /// Today is Thu 27 May 2027. The Visa owes $500.00 and has no habit set, though chequing pays it; Hardware $120.00
    /// goes on it Tue 1 Jun. The Mastercard owes $150.00 and is paid as you go, but nothing pays it. Neither gets a
    /// payment: chequing stays at $4,000.00, the Visa ends owing $620.00 and the Mastercard $150.00.
    func cardWithNoHabitIsLeftOut() {
        let today = Day(2027, 5, 27)
        let cheq = chequing(today)
        let visa = card("Visa", nil, owed: 50_000, asOf: today, from: cheq)
        let mc = card("Mastercard", .payAsYouGo(lagDays: 2), owed: 15_000, asOf: today, from: nil)
        let rules = [purchase("Hardware", 12_000, Day(2027, 6, 1), on: visa)]
        let p = ProjectionEngine.project(household([cheq, visa, mc], rules: rules), today: today, months: 3)
        expect(payments(p, to: visa).isEmpty && payments(p, to: mc).isEmpty, "\(payments(p, to: visa)) \(payments(p, to: mc))")
        expect(p.daily[cheq.id]?.isEmpty == false && p.daily[cheq.id]?.allSatisfy { $0.balance == 400_000 } == true, "chequing stays at \(Money.format(400_000))")
        expect(p.daily[visa.id]?.last?.balance == -62_000, "Visa \(String(describing: p.daily[visa.id]?.last?.balance))")
        expect(p.daily[mc.id]?.last?.balance == -15_000, "Mastercard \(String(describing: p.daily[mc.id]?.last?.balance))")
    }

    // MARK: - What's on the statement, credits and due dates moved back

    /// Paid in full splits what's owed today at the last statement: purchases made since it closed go on the next one
    /// (#190).
    ///
    /// Today is Tue 12 Jan 2027. The Visa owed nothing on 30 Nov 2026 (statement day 20, due day 15); Grocer $600.00 on
    /// 4 Dec and Hardware $400.00 on 28 Dec are recorded on it. The statement that closed Sun 20 Dec has only the Grocer
    /// purchase, $600.00, due Fri 15 Jan. The Hardware purchase is on the statement closing Wed 20 Jan, $400.00, due
    /// Mon 15 Feb (Family Day), so Fri 12 Feb. Chequing is $4,000.00 − $600.00 = $3,400.00 on 20 Jan.
    ///
    /// Ten days later, Fri 22 Jan, nothing's been paid and Bakery $75.00 is recorded on 21 Jan. The statement closing
    /// 20 Jan now owes $1,000.00, the unpaid $600.00 with it, due Fri 12 Feb. The $75.00 is on the statement closing
    /// Sat 20 Feb, due Mon 15 Mar.
    ///
    /// A payment since the close comes off the current statement: with $600.00 paid on Sun 10 Jan, nothing more is due
    /// on 15 Jan, and the $400.00 is paid Fri 12 Feb.
    func inFullSplitsAtTheLastStatement() {
        let visaHabit = CardHabit.statementInFull(statementDay: 20, dueDay: 15)
        func paid(today: Day, _ more: [Transaction] = []) -> (Projection, Account, [String]) {
            let cheq = chequing(today)
            let visa = card("Visa", visaHabit, owed: 0, asOf: Day(2026, 11, 30), from: cheq)
            let bought = [Transaction(accountID: visa.id, date: Day(2026, 12, 4), payee: "Grocer", amount: -60_000),
                          Transaction(accountID: visa.id, date: Day(2026, 12, 28), payee: "Hardware", amount: -40_000)]
                + more.map { var t = $0; t.accountID = visa.id; return t }
            let p = ProjectionEngine.project(household([cheq, visa], transactions: bought), today: today, months: 2)
            return (p, cheq, payments(p, to: visa))
        }
        let (p, cheq, jan12) = paid(today: Day(2027, 1, 12))
        expect(jan12 == [line(Day(2027, 1, 15), 60_000, "Pays the current statement"),
                         line(Day(2027, 2, 12), 40_000, "Pays the statement closing Wed Jan 20")], "\(jan12)")
        let jan20 = balance(p, cheq, on: Day(2027, 1, 20))
        expect(jan20 == 340_000, "chequing on 20 Jan \(String(describing: jan20)), should be 340000")

        let bakery = Transaction(accountID: UUID(), date: Day(2027, 1, 21), payee: "Bakery", amount: -7_500)
        let (_, _, jan22) = paid(today: Day(2027, 1, 22), [bakery])
        expect(jan22 == [line(Day(2027, 2, 12), 100_000, "Pays the current statement"),
                         line(Day(2027, 3, 15), 7_500, "Pays the statement closing Sat Feb 20")], "\(jan22)")

        let payment = Transaction(accountID: UUID(), date: Day(2027, 1, 10), payee: "Payment", amount: 60_000)
        let (_, _, paidUp) = paid(today: Day(2027, 1, 12), [payment])
        expect(paidUp == [line(Day(2027, 2, 12), 40_000, "Pays the statement closing Wed Jan 20")], "\(paidUp)")
    }

    /// A card's credits come off what the forecast pays it (#191).
    ///
    /// A refund leaves the card in credit. Today is Fri 22 Jan 2027. The Visa owed nothing on 31 Dec 2026 (statement day
    /// 20, due day 15); an airline refund of $300.00 is recorded on 18 Jan, and Streaming is $60.00 on the 25th of each
    /// month from 25 Jan. Six months, through 22 Jul. The $300.00 covers January to May's five charges, so nothing
    /// leaves chequing before the statement closing 20 Jul (June's charge), due in August. The Visa ends owing $60.00.
    ///
    /// Cash back on a card paid as you go. Today is Fri 22 Jan 2027. The Mastercard owes nothing, paid within 2 days;
    /// Phone is $200.00 on the 3rd and $25.00 cash back comes onto the card on the 10th. Three months, through 22 Apr.
    /// Each cash back comes off the next payment. February's phone bill is paid before the first cash back comes on
    /// 10 Feb, so $200.00 on Fri 5 Feb, then $175.00 on Fri 5 Mar and Mon 5 Apr. The card ends $25.00 in credit,
    /// April's cash back, waiting for May's phone bill.
    func creditsReduceWhatsPaid() {
        let today = Day(2027, 1, 22)
        let cheq = chequing(today)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 0, asOf: Day(2026, 12, 31), from: cheq)
        let refund = Transaction(accountID: visa.id, date: Day(2027, 1, 18), payee: "Airline refund", amount: 30_000)
        let streaming = monthly("Streaming", 6_000, day: 25, from: Day(2027, 1, 25), on: visa)
        let p = ProjectionEngine.project(household([cheq, visa], rules: [streaming], transactions: [refund]), today: today, months: 6)
        let paid = payments(p, to: visa)
        expect(paid.isEmpty, "\(paid)")
        let visaEnd: Cents? = p.daily[visa.id]?.last?.balance
        expect(visaEnd == -6_000, "Visa ends at \(String(describing: visaEnd)), should be -6000")
        let cheqEnd: Cents? = p.daily[cheq.id]?.last?.balance
        expect(cheqEnd == 400_000, "chequing ends at \(String(describing: cheqEnd)), should be 400000")

        let mc = card("Mastercard", .payAsYouGo(lagDays: 2), owed: 0, asOf: today, from: cheq)
        let rules = [monthly("Phone", 20_000, day: 3, from: Day(2027, 2, 3), on: mc),
                     monthly("Cash back", 2_500, day: 10, from: Day(2027, 2, 10), on: mc, .income)]
        let q = ProjectionEngine.project(household([cheq, mc], rules: rules), today: today, months: 3)
        let mcPaid = payments(q, to: mc)
        expect(mcPaid == [line(Day(2027, 2, 5), 20_000, "Covers phone"),
                          line(Day(2027, 3, 5), 17_500, "Covers phone, less $25.00 in credit"),
                          line(Day(2027, 4, 5), 17_500, "Covers phone, less $25.00 in credit")], "\(mcPaid)")
        let mcEnd: Cents? = q.daily[mc.id]?.last?.balance
        expect(mcEnd == 2_500, "Mastercard ends at \(String(describing: mcEnd)), should be 2500")
    }

    /// A transfer scheduled into a card is a credit too, on both habits.
    ///
    /// Today is Thu 27 May 2027, both cards owing nothing. $25.00 moves from chequing to each card on Tue 1 Jun, and
    /// Lamp $100.00 goes on each on Thu 3 Jun.
    /// - The Mastercard, paid within 2 days: $75.00 on Sat 5 Jun, so Mon 7 Jun, "less $25.00 in credit".
    /// - The Visa, paid in full (statement day 20, due day 15): both are on the statement closing Sun 20 Jun, $75.00,
    ///   paid Thu 15 Jul.
    /// Each card ends at $0.00, and chequing at $4,000.00 − 2 × ($25.00 + $75.00) = $3,800.00.
    func transferIntoACardIsACredit() {
        let today = Day(2027, 5, 27)
        let cheq = chequing(today)
        let mc = card("Mastercard", .payAsYouGo(lagDays: 2), owed: 0, asOf: today, from: cheq)
        let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 0, asOf: today, from: cheq)
        func toCard(_ c: Account) -> RecurringRule {
            RecurringRule(name: "Top up", direction: .transfer, amount: .fixed(2_500),
                          schedule: Schedule(.dates([Day(2027, 6, 1)]), start: Day(2027, 6, 1)), accountID: cheq.id, toAccountID: c.id)
        }
        let rules = [toCard(mc), toCard(visa), purchase("Lamp", 10_000, Day(2027, 6, 3), on: mc),
                     purchase("Lamp", 10_000, Day(2027, 6, 3), on: visa)]
        let p = ProjectionEngine.project(household([cheq, mc, visa], rules: rules), today: today, months: 3)
        let mcPaid = payments(p, to: mc)
        expect(mcPaid == [line(Day(2027, 6, 7), 7_500, "Covers lamp, less $25.00 in credit")], "\(mcPaid)")
        let visaPaid = payments(p, to: visa)
        expect(visaPaid == [line(Day(2027, 7, 15), 7_500, "Pays the statement closing Sun Jun 20")], "\(visaPaid)")
        expect(p.daily[mc.id]?.last?.balance == 0 && p.daily[visa.id]?.last?.balance == 0, "both cards end at zero")
        let end = p.daily[cheq.id]?.last?.balance
        expect(end == 380_000, "chequing ends at \(String(describing: end)), should be 380000")
    }

    /// A credit after a statement closes and before it's paid comes off that payment, paid in full. Statement day 20,
    /// due day 15.
    /// - Today is Mon 1 Feb 2027 and the Visa owes nothing. Lamp $100.00 on Wed 10 Feb is on the statement closing
    ///   Sat 20 Feb, due Mon 15 Mar. A $30.00 refund on Wed 10 Mar leaves $70.00 to pay on 15 Mar; a $100.00 refund
    ///   leaves nothing. The Visa ends at $0.00 either way.
    /// - Today is Tue 12 Jan 2027 and the Visa owes $600.00 from the statement that closed Sun 20 Dec, due Fri 15 Jan.
    ///   $25.00 cash back on Wed 13 Jan leaves $575.00 to pay on 15 Jan.
    func creditBeforeTheDueDateComesOffThatStatement() {
        let habit = CardHabit.statementInFull(statementDay: 20, dueDay: 15)
        func refunded(_ amount: Cents) -> (paid: [String], end: Cents?) {
            let today = Day(2027, 2, 1)
            let cheq = chequing(today)
            let visa = card("Visa", habit, owed: 0, asOf: today, from: cheq)
            let refund = RecurringRule(name: "Refund", direction: .income, amount: .fixed(amount),
                                       schedule: Schedule(.dates([Day(2027, 3, 10)]), start: Day(2027, 3, 10)), accountID: visa.id)
            let p = ProjectionEngine.project(household([cheq, visa], rules: [purchase("Lamp", 10_000, Day(2027, 2, 10), on: visa), refund]),
                                             today: today, months: 3)
            return (payments(p, to: visa), p.daily[visa.id]?.last?.balance)
        }
        let part = refunded(3_000)
        expect(part.paid == [line(Day(2027, 3, 15), 7_000, "Pays the statement closing Sat Feb 20")] && part.end == 0, "\(part)")
        let whole = refunded(10_000)
        expect(whole.paid.isEmpty && whole.end == 0, "\(whole)")

        let today = Day(2027, 1, 12)
        let cheq = chequing(today)
        let visa = card("Visa", habit, owed: 60_000, asOf: Day(2026, 12, 20), from: cheq)
        let cashBack = RecurringRule(name: "Cash back", direction: .income, amount: .fixed(2_500),
                                     schedule: Schedule(.dates([Day(2027, 1, 13)]), start: Day(2027, 1, 13)), accountID: visa.id)
        let p = ProjectionEngine.project(household([cheq, visa], rules: [cashBack]), today: today, months: 2)
        let paid = payments(p, to: visa)
        expect(paid == [line(Day(2027, 1, 15), 57_500, "Pays the current statement")], "\(paid)")
        expect(p.daily[visa.id]?.last?.balance == 0, "the Visa ends at zero")
    }

    /// When a due date moves back to the business day before a weekend or holiday, and today is between that day and
    /// the due date, the statement is still paid this month, dated today (#192).
    ///
    /// The Visa owes $800.00 from its statement that closed Wed 20 Jan 2027 (statement day 20, due day 15). It's due
    /// Mon 15 Feb, Family Day, so the forecast pays it Fri 12 Feb.
    /// - Today Fri 12 Feb: paid Fri 12 Feb.
    /// - Today Sat 13 Feb, or Mon 15 Feb, the due date itself: the day it moved to has gone by, so it's paid today, as
    ///   other payments whose day has gone by are. Not Mon 15 Mar, the next statement's due date.
    func dueDateMovedBeforeTodayIsPaidToday() {
        func paid(today: Day) -> [String] {
            // Chequing's balance as of yesterday: one as of today would already count a payment due today (#416).
            let cheq = chequing(today.adding(days: -1))
            let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 1, 20), from: cheq)
            return payments(ProjectionEngine.project(household([cheq, visa]), today: today, months: 3), to: visa)
        }
        let friday = paid(today: Day(2027, 2, 12))
        expect(friday == [line(Day(2027, 2, 12), 80_000, "Pays the current statement")], "\(friday)")
        let saturday = paid(today: Day(2027, 2, 13))
        expect(saturday == [line(Day(2027, 2, 13), 80_000, "Pays the current statement")], "\(saturday)")
        let monday = paid(today: Day(2027, 2, 15))
        expect(monday == [line(Day(2027, 2, 15), 80_000, "Pays the current statement")], "\(monday)")
    }

    /// #256: a statement whose due date has gone by unpaid is paid today, late, as other overdue items are, not rolled
    /// into the next statement a month on. The Visa owes $800.00 from its statement that closed Wed 20 Jan 2027 (statement
    /// day 20, due day 15), due Mon 15 Feb, Family Day, so expected Fri 12 Feb; a $100.00 purchase comes Thu 25 Feb.
    /// - Today Tue 16 Feb: $800.00 today, late, expected 12 Feb; the $100.00 with its own statement (20 Mar) on 15 Apr.
    ///   Before, the $800.00 went with the 20 Feb statement, on 15 Mar: Chequing looked $800.00 richer for a month.
    /// - Today Sat 13 Feb (the due date only moved back): paid today, not late (#192).
    /// - Marked paid on 16 Feb, it's recorded on 16 Feb, not 12 Feb, and Chequing ends that day as forecast.
    func overdueStatementIsPaidToday() {
        func forecast(today: Day) -> (Projection, Account, AppData) {
            // Chequing's balance as of yesterday: one as of today would already count a payment due today (#416).
            let cheq = chequing(today.adding(days: -1))
            let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 1, 20), from: cheq)
            let d = household([cheq, visa], rules: [purchase("Hardware", 10_000, Day(2027, 2, 25), on: visa)])
            return (ProjectionEngine.project(d, today: today, months: 3), visa, d)
        }
        let today = Day(2027, 2, 16)
        let (p, visa, d) = forecast(today: today)
        let expected = [line(Day(2027, 2, 16), 80_000, "Pays the current statement"),
                        line(Day(2027, 4, 15), 10_000, "Pays the statement closing Sat Mar 20")]
        expect(payments(p, to: visa) == expected, "\(payments(p, to: visa))")
        let overdue = p.items.first { $0.source == .cardPayment(visa.id) && $0.date == Day(2027, 2, 16) }
        expect(overdue?.isLate == true && overdue?.nominal == Day(2027, 2, 12),
               "late, expected 12 Feb: \(String(describing: overdue?.nominal))")
        guard let overdue, let e = Manual.entry(for: overdue, in: d, today: today) else { return expect(false, "can't be marked") }
        expect(e.date == today, "recorded \(e.date)")
        var paid = d
        _ = Manual.record(e, in: &paid)
        let r = ProjectionEngine.project(paid, today: today, months: 3)
        let cheq = d.accounts[0]
        expect(balance(r, cheq, on: today) == balance(p, cheq, on: today)
               && payments(r, to: visa) == [expected[1]], "after marking it paid: \(payments(r, to: visa))")
        let (q, v, _) = forecast(today: Day(2027, 2, 13))
        let moved = q.items.first { $0.source == .cardPayment(v.id) && $0.date == Day(2027, 2, 13) }
        expect(moved?.isLate == false && moved?.amount == -80_000, "moved back, not late")
    }

    /// Whatever the day, from before the due date to after the next statement closes, the forecast pays the card what it
    /// owes and what comes on it, no more and no less, and it ends at $0.00.
    func overduePaymentsAddUp() {
        var day = Day(2027, 2, 10)
        while day <= Day(2027, 2, 24) {
            // Chequing's balance as of yesterday: one as of today would already count a payment due today (#416).
            let cheq = chequing(day.adding(days: -1))
            let visa = card("Visa", .statementInFull(statementDay: 20, dueDay: 15), owed: 80_000, asOf: Day(2027, 1, 20), from: cheq)
            let d = household([cheq, visa], rules: [purchase("Hardware", 10_000, Day(2027, 2, 25), on: visa)])
            let p = ProjectionEngine.project(d, today: day, months: 3)
            let paid = p.items.filter { $0.source == .cardPayment(visa.id) }.reduce(0) { $0 - $1.amount }
            expect(paid == 90_000 && p.daily[visa.id]?.last?.balance == 0, "\(day): paid \(paid)")
            day = day.adding(days: 1)
        }
    }
}

extension CardForecastChecks: CheckList {
    static var checks: [Check] {
        [
            ("inFullPaysTheStatement", { CardForecastChecks().inFullPaysTheStatement() }),
            ("purchasesAfterTheCloseGoOnTheNextStatement", { CardForecastChecks().purchasesAfterTheCloseGoOnTheNextStatement() }),
            ("payAsYouGo", { CardForecastChecks().payAsYouGo() }),
            ("statementAndDueDaysAtMonthEnds", { CardForecastChecks().statementAndDueDaysAtMonthEnds() }),
            ("dueDateOnAWeekendOrHoliday", { CardForecastChecks().dueDateOnAWeekendOrHoliday() }),
            ("statementClosingTodayDueBeforeToday", { CardForecastChecks().statementClosingTodayDueBeforeToday() }),
            ("twoCardsFromOneAccount", { CardForecastChecks().twoCardsFromOneAccount() }),
            ("cardWithNoHabitIsLeftOut", { CardForecastChecks().cardWithNoHabitIsLeftOut() }),
            ("inFullSplitsAtTheLastStatement", { CardForecastChecks().inFullSplitsAtTheLastStatement() }),
            ("creditsReduceWhatsPaid", { CardForecastChecks().creditsReduceWhatsPaid() }),
            ("transferIntoACardIsACredit", { CardForecastChecks().transferIntoACardIsACredit() }),
            ("creditBeforeTheDueDateComesOffThatStatement", { CardForecastChecks().creditBeforeTheDueDateComesOffThatStatement() }),
            ("dueDateMovedBeforeTodayIsPaidToday", { CardForecastChecks().dueDateMovedBeforeTodayIsPaidToday() }),
            ("overdueStatementIsPaidToday", { CardForecastChecks().overdueStatementIsPaidToday() }),
            ("overduePaymentsAddUp", { CardForecastChecks().overduePaymentsAddUp() }),
        ]
    }
}
