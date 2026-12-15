import Foundation
import FinanceCore

/// One card payment moved to another day, just that once (#378): a pay-as-you-go payment known by the charge it covers,
/// a statement's by its closing day. The amount stays as worked out; only the day moves. Made-up households only.
struct CardPaymentMoveChecks {
    static let at = Date(timeIntervalSince1970: 1_796_000_000)
    let today = Day(2026, 12, 7)
    let dec15 = Day(2026, 12, 15), dec18 = Day(2026, 12, 18)

    struct Household {
        var data: AppData
        var chequing: UUID
        /// Paid as you go, the same day; Hydro, $120.00 monthly on the 15th, is charged to it.
        var mastercard: UUID
        /// Paid in full: its statement closes on the 18th and is due on the 12th. It owes $800.00 today; Internet,
        /// $75.00 monthly on the 10th, is charged to it.
        var visa: UUID
        var hydro: UUID
        var internet: UUID
        var groceries: UUID
    }

    /// Chequing with $4,000.00 as of 6 Dec 2026 pays both cards; Groceries, a $150.00 weekly estimate on the Mastercard.
    func household() -> Household {
        let asOf = Day(2026, 12, 6)
        let c = Account(name: "Chequing", kind: .chequing, balance: 400_000, balanceDate: asOf)
        let mc = Account(name: "Cashback Mastercard", kind: .creditCard, balance: 0, balanceDate: asOf,
                         cardHabit: .payAsYouGo(lagDays: 0), paidFrom: c.id)
        let visa = Account(name: "Rewards Visa", kind: .creditCard, balance: -80_000, balanceDate: asOf,
                           cardHabit: .statementInFull(statementDay: 18, dueDay: 12), paidFrom: c.id)
        let h = RecurringRule(name: "Hydro", direction: .expense, amount: .fixed(12_000),
                              schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 15)), accountID: mc.id)
        let i = RecurringRule(name: "Internet", direction: .expense, amount: .fixed(7_500),
                              schedule: Schedule(.monthly(.day(10)), start: Day(2026, 1, 10)), accountID: visa.id)
        let g = RecurringRule(name: "Groceries", direction: .expense, amount: .fixed(15_000),
                              schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 1, 2)), start: Day(2026, 1, 2)), accountID: mc.id,
                              isEstimate: true)
        var d = AppData(accounts: [c, mc, visa], rules: [h, i, g])
        d.settings.claudeActs = true
        return Household(data: d, chequing: c.id, mastercard: mc.id, visa: visa.id, hydro: h.id, internet: i.id, groceries: g.id)
    }

    func forecast(_ d: AppData, _ today: Day, months: Int = 3) -> Projection { ProjectionEngine.project(d, today: today, months: months) }

    /// The card's payments through 28 Feb 2027, as "amount on date", with "moved" or "late"; not those covering groceries.
    func payments(_ d: AppData, _ card: UUID, _ today: Day) -> [String] {
        forecast(d, today).items
            .filter { $0.source == .cardPayment(card) && $0.date <= Day(2027, 2, 28) && $0.detail != "Covers groceries" }
            .map { "\(Money.format(-$0.amount)) on \($0.date)\($0.moved != nil ? " moved" : "")\($0.isLate ? " late" : "")" }
    }

    func payment(_ d: AppData, _ card: UUID, _ key: CardPaymentKey, _ today: Day) -> ProjectedItem? {
        forecast(d, today).items.first { $0.source == .cardPayment(card) && $0.cardSlot?.key == key }
    }

    func move(_ d: inout AppData, _ card: UUID, _ key: CardPaymentKey, to day: Day, today: Day) -> MoveRefusal? {
        if case .failure(let why) = d.moveCardPayment(card: card, key: key, to: day, today: today) { return why }
        return nil
    }

    /// The issue's example: Hydro is charged to a card paid the same day, on the 15th; this once it's paid on the 18th.
    /// January's stays on the 15th. Chequing dips three days later and ends December the same. It's still on the 18th
    /// the next day, and once the charge is on the card, out of what's owed today.
    func payAsYouGoCharge() {
        let h = household()
        var d = h.data
        let key = CardPaymentKey.charge(rule: h.hydro, nominal: dec15)
        let before = forecast(d, today)
        expect(payments(d, h.mastercard, today).prefix(2) == ["$120.00 on 2026-12-15", "$120.00 on 2027-01-15"],
               "\(payments(d, h.mastercard, today))")
        expect(move(&d, h.mastercard, key, to: dec18, today: today) == nil)
        expect(d.account(h.mastercard)?.movedCardPayments == [CardPaymentMove(key, to: dec18)])
        expect(payments(d, h.mastercard, today).prefix(2) == ["$120.00 on 2026-12-18 moved", "$120.00 on 2027-01-15"],
               "\(payments(d, h.mastercard, today))")
        let p = forecast(d, today)
        func gap(_ day: Day) -> Cents { (p.balance(h.chequing, on: day) ?? 0) - (before.balance(h.chequing, on: day) ?? 0) }
        expect(gap(Day(2026, 12, 14)) == 0 && gap(dec15) == 12_000 && gap(Day(2026, 12, 17)) == 12_000 && gap(dec18) == 0
               && gap(Day(2026, 12, 31)) == 0, "\(gap(dec15)) \(gap(dec18))")
        let moved = payment(d, h.mastercard, key, today)
        expect(moved?.moved == MovedPayment(planned: dec15, to: dec18) && moved?.movedReason == "You moved this from Tue Dec 15",
               "\(String(describing: moved?.movedReason))")
        // The next day.
        expect(payments(d, h.mastercard, Day(2026, 12, 8)).first == "$120.00 on 2026-12-18 moved")
        // The charge posts on the 15th: on the 16th, what's owed today is paid on the 18th, not today.
        var posted = d
        _ = Manual.record(Manual.Entry(kind: .spending, accountID: h.mastercard, amount: 12_000, date: dec15, payee: "HYDRO",
                                       fulfils: .init(key: h.hydro, nominal: dec15)), in: &posted, recordedAt: Self.at)
        let dec16 = Day(2026, 12, 16)
        expect(payments(posted, h.mastercard, dec16).prefix(2) == ["$120.00 on 2026-12-18 moved", "$120.00 on 2027-01-15"],
               "\(payments(posted, h.mastercard, dec16))")
        expect(payment(posted, h.mastercard, key, dec16)?.detail == "Covers hydro")
        // Without the move it's paid off today.
        var unmoved = h.data
        _ = Manual.record(Manual.Entry(kind: .spending, accountID: h.mastercard, amount: 12_000, date: dec15, payee: "HYDRO",
                                       fulfils: .init(key: h.hydro, nominal: dec15)), in: &unmoved, recordedAt: Self.at)
        expect(payments(unmoved, h.mastercard, dec16).first == "$120.00 on 2026-12-16", "\(payments(unmoved, h.mastercard, dec16))")
        // Once the 18th has gone by unpaid, it's what's owed today again.
        let dec21 = Day(2026, 12, 21)
        expect(payments(posted, h.mastercard, dec21).first == "$120.00 on 2026-12-21", "\(payments(posted, h.mastercard, dec21))")
    }

    /// A statement's payment, by its closing day: the one closing Dec 18 (Hydro is not on this card; Internet's $75.00 of
    /// Dec 10 is), due Jan 12, paid on Jan 8 instead; and the current statement's $800.00, due Dec 11, paid on Dec 9.
    func statementPayment() {
        let h = household()
        var d = h.data
        expect(payments(d, h.visa, today).prefix(2) == ["$800.00 on 2026-12-11", "$75.00 on 2027-01-12"], "\(payments(d, h.visa, today))")
        let current = CardPaymentKey.statement(closing: Day(2026, 11, 18)), next = CardPaymentKey.statement(closing: dec18)
        expect(move(&d, h.visa, next, to: Day(2027, 1, 8), today: today) == nil)
        expect(move(&d, h.visa, current, to: Day(2026, 12, 9), today: today) == nil)
        expect(payments(d, h.visa, today).prefix(3)
               == ["$800.00 on 2026-12-09 moved", "$75.00 on 2027-01-08 moved", "$75.00 on 2027-02-12"], "\(payments(d, h.visa, today))")
        // The next day, both stay put.
        expect(payments(d, h.visa, Day(2026, 12, 8)).prefix(2) == ["$800.00 on 2026-12-09 moved", "$75.00 on 2027-01-08 moved"],
               "\(payments(d, h.visa, Day(2026, 12, 8)))")
        // A late statement can go up to the day before the next statement closes, and stays there the next day.
        var late = h.data
        let dec14 = Day(2026, 12, 14), dec17 = Day(2026, 12, 17)
        expect(payments(late, h.visa, dec14).first == "$800.00 on 2026-12-14 late")
        expect(move(&late, h.visa, current, to: dec17, today: dec14) == nil)
        expect(payments(late, h.visa, dec14).first == "$800.00 on 2026-12-17 moved late", "\(payments(late, h.visa, dec14))")
        expect(payments(late, h.visa, Day(2026, 12, 15)).first == "$800.00 on 2026-12-17 moved late")
        expect(payment(late, h.visa, current, dec14)?.expectedOn == dec17)
    }

    /// Refused, with nothing changed: into the past, before the charge or the close, past the due date, onto or past the
    /// next payment, a spending estimate's charge, and a payment there isn't.
    func refusals() {
        let h = household()
        func refused(_ card: UUID, _ key: CardPaymentKey, _ day: Day, today: Day? = nil) -> MoveRefusal? {
            var copy = h.data
            let why = move(&copy, card, key, to: day, today: today ?? self.today)
            expect(why == nil || copy == h.data, "refused but changed: \(key) to \(day)")
            return why
        }
        let hydro = CardPaymentKey.charge(rule: h.hydro, nominal: dec15)
        expect(refused(h.mastercard, hydro, Day(2026, 12, 6)) == .past)
        expect(refused(h.mastercard, hydro, Day(2026, 12, 14)) == .beforeCharge(dec15))
        expect(refused(h.mastercard, hydro, Day(2027, 1, 15)) == .notBefore(Day(2027, 1, 15)))
        expect(refused(h.mastercard, hydro, Day(2027, 1, 14)) == nil, "the day before the next one is allowed")
        let next = CardPaymentKey.statement(closing: dec18)
        expect(refused(h.visa, next, Day(2026, 12, 17)) == .beforeStatement(dec18))
        expect(refused(h.visa, next, Day(2027, 1, 13)) == .pastDue(Day(2027, 1, 12)))
        expect(refused(h.visa, next, dec18) == nil, "the closing day is allowed")
        let current = CardPaymentKey.statement(closing: Day(2026, 11, 18))
        expect(refused(h.visa, current, Day(2026, 12, 12)) == .pastDue(Day(2026, 12, 11)))
        expect(refused(h.visa, current, dec18, today: Day(2026, 12, 14)) == .beforeNextStatement(dec18),
               "late: up to the day before the next statement closes")
        let estimate = forecast(h.data, today).items.first { $0.source == .cardPayment(h.mastercard) && $0.detail == "Covers groceries" }
        if let key = estimate?.cardSlot?.key {
            expect(refused(h.mastercard, key, Day(2026, 12, 10)) == .notMovable)
            expect(estimate.map(h.data.cardMoveRange) == .some(nil), "no Move this one… on an estimate's")
        } else { expect(false, "no groceries payment") }
        expect(refused(h.mastercard, .charge(rule: h.hydro, nominal: Day(2026, 12, 16)), dec18) == .noPayment)
        expect(refused(h.chequing, hydro, dec18) == .notMovable)
    }

    /// Totals are kept: Hydro's December payment and the Visa's December statement, moved to each day they may go on,
    /// leave the card payments through January the same in number and dollars, and chequing at its end the same.
    func totalsKept() {
        let h = household()
        let end = Day(2027, 1, 31)
        func span(_ d: AppData) -> (count: Int, total: Cents, last: Cents?) {
            let p = forecast(d, today)
            let its = p.items.filter { $0.date <= end && $0.source.isCardPayment }
            return (its.count, its.reduce(0) { $0 + $1.amount }, p.balance(h.chequing, on: end))
        }
        let base = span(h.data)
        var tried = 0
        for (card, key) in [(h.mastercard, CardPaymentKey.charge(rule: h.hydro, nominal: dec15)), (h.visa, .statement(closing: dec18)),
                            (h.visa, .statement(closing: Day(2026, 11, 18)))] {
            guard let it = payment(h.data, card, key, today), let r = h.data.cardMoveRange(it) else { expect(false, "\(key)"); continue }
            var day = r.earliest(today: today)
            while day <= min(r.latest, end) {
                var d = h.data
                expect(move(&d, card, key, to: day, today: today) == nil, "\(key) to \(day)")
                let s = span(d)
                expect(s.count == base.count && s.total == base.total && s.last == base.last, "\(key) to \(day): \(s.count) \(s.total)")
                tried += 1
                day = day.adding(days: 1)
            }
        }
        expect(tried > 40, "\(tried) moves tried")
    }

    /// Undo and putting back: moving to its usual day takes the move off, leaving the household as it was; a move whose day
    /// has gone by is dropped at the next one; changing how the card's paid drops what no longer fits.
    func putBackAndHabit() {
        let h = household()
        var d = h.data
        let key = CardPaymentKey.charge(rule: h.hydro, nominal: dec15)
        expect(move(&d, h.mastercard, key, to: dec18, today: today) == nil)
        expect(move(&d, h.mastercard, key, to: dec15, today: today) == nil && d == h.data, "put back")
        // A stale move is dropped when the next one is saved.
        expect(move(&d, h.mastercard, key, to: dec18, today: today) == nil)
        let jan = CardPaymentKey.charge(rule: h.hydro, nominal: Day(2027, 1, 15))
        expect(move(&d, h.mastercard, jan, to: Day(2027, 1, 20), today: Day(2026, 12, 20)) == nil)
        expect(d.account(h.mastercard)?.movedCardPayments == [CardPaymentMove(jan, to: Day(2027, 1, 20))])
        // A new lag keeps a charge's move; a statement habit drops it.
        var lag = d
        lag.accounts[1].cardHabit = .payAsYouGo(lagDays: 2)
        expect(lag.account(h.mastercard)?.movedCardPayments?.count == 1)
        lag.accounts[1].cardHabit = .statementInFull(statementDay: 18, dueDay: 12)
        expect(lag.account(h.mastercard)?.movedCardPayments == nil)
        // A new due day keeps a statement's move; a new closing day drops it.
        var visa = h.data
        expect(move(&visa, h.visa, .statement(closing: dec18), to: Day(2027, 1, 8), today: today) == nil)
        visa.accounts[2].cardHabit = .statementInFull(statementDay: 18, dueDay: 10)
        expect(visa.account(h.visa)?.movedCardPayments?.count == 1)
        visa.accounts[2].cardHabit = .statementInFull(statementDay: 20, dueDay: 10)
        expect(visa.account(h.visa)?.movedCardPayments == nil)
    }

    /// The saved field: kept through saving and opening; an older app that drops it, or a file from before it, pays on the
    /// usual day; an entry with no key this version knows is ignored.
    func savedField() throws {
        let h = household()
        var d = h.data
        let key = CardPaymentKey.charge(rule: h.hydro, nominal: dec15)
        expect(move(&d, h.mastercard, key, to: dec18, today: today) == nil)
        expect(move(&d, h.visa, .statement(closing: dec18), to: Day(2027, 1, 8), today: today) == nil)
        let data = try JSONEncoder().encode(d)
        let opened = try JSONDecoder.dataFile().decode(AppData.self, from: data)
        expect(opened == d && payments(opened, h.mastercard, today).first == "$120.00 on 2026-12-18 moved")
        var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let saved = (json["accounts"] as! [[String: Any]])[1]["movedCardPayments"] as? [[String: Any]]
        expect(saved?.first?["charge"] as? String == "2026-12-15" && saved?.first?["to"] as? String == "2026-12-18", "\(saved ?? [])")
        json["accounts"] = (json["accounts"] as! [[String: Any]]).map { a in a.filter { $0.key != "movedCardPayments" } }
        let older = try JSONDecoder.dataFile().decode(AppData.self, from: JSONSerialization.data(withJSONObject: json))
        expect(older == h.data, "a file without it reads as before")
        expect(payments(older, h.mastercard, today) == payments(h.data, h.mastercard, today))
        expect(CardPaymentMove(key, to: dec18).key == key)
        var both = CardPaymentMove(key, to: dec18)
        both.statement = dec18
        expect(both.key == nil, "both keys: ignored")
    }

    /// Review fixes: a move can't pass the item's payment before it, as that one falls with its own move; one moved into
    /// the forecast from past its end is kept; two posted charges of an item paid out of today's balance stay apart; and
    /// a card payment moved into the next month says nothing about that month's budget.
    func neighboursAndEnds() {
        let h = household()
        var d = h.data
        d.accounts[1].cardHabit = .payAsYouGo(lagDays: 2)
        let dec = CardPaymentKey.charge(rule: h.hydro, nominal: dec15)
        let jan = CardPaymentKey.charge(rule: h.hydro, nominal: Day(2027, 1, 15))
        // Dec's payment (usually Dec 17) to Jan 16; then January's (usually Jan 18) can't go on or before it.
        expect(move(&d, h.mastercard, dec, to: Day(2027, 1, 16), today: today) == nil)
        var copy = d
        expect(move(&copy, h.mastercard, jan, to: Day(2027, 1, 15), today: today) == .notAfter(Day(2027, 1, 16)) && copy == d)
        expect(payment(d, h.mastercard, jan, today).flatMap(d.cardMoveRange)?.earliest(today: today) == Day(2027, 1, 17))
        expect(payments(d, h.mastercard, today).prefix(2) == ["$120.00 on 2027-01-16 moved", "$120.00 on 2027-01-18"],
               "\(payments(d, h.mastercard, today))")
        // Paid ten days after, the Dec 15 charge is usually paid after Dec 20; moved to Dec 18, it's in payments through Dec 20.
        var e = h.data
        e.accounts[1].cardHabit = .payAsYouGo(lagDays: 10)
        expect(move(&e, h.mastercard, dec, to: dec18, today: today) == nil)
        let card = e.account(h.mastercard)!
        let paid = CardPayments.payments(card: card, balance: 0, moves: CardPayments.moves(onto: card.id, in: forecast(e, today).items),
                                         recorded: [], today: today, calendar: BusinessCalendar(years: 2026...2027, settings: e.settings),
                                         through: Day(2026, 12, 20))
        expect(paid.contains { $0.date == dec18 && $0.detail == "Covers hydro" }, "\(paid.map(\.date))")
        // Parking, $20.00 each Friday on the card paid two days after: Dec 11's moved to Dec 19 and Dec 18's to Dec 22, both
        // posted. On Dec 18 each is paid on its day out of what's owed, with an id of its own.
        var two = h.data
        two.accounts[1].cardHabit = .payAsYouGo(lagDays: 2)
        let parking = RecurringRule(name: "Parking", direction: .expense, amount: .fixed(2_000),
                                    schedule: Schedule(.weekly(weeks: 1, anchor: Day(2026, 1, 2)), start: Day(2026, 1, 2)),
                                    accountID: h.mastercard)
        two.rules.append(parking)
        let dec11 = Day(2026, 12, 11)
        expect(move(&two, h.mastercard, .charge(rule: parking.id, nominal: dec11), to: Day(2026, 12, 19), today: today) == nil)
        expect(move(&two, h.mastercard, .charge(rule: parking.id, nominal: dec18), to: Day(2026, 12, 22), today: today) == nil)
        for n in [dec11, dec18] {
            _ = Manual.record(Manual.Entry(kind: .spending, accountID: h.mastercard, amount: 2_000, date: n, payee: "PARKING",
                                           fulfils: .init(key: parking.id, nominal: n)), in: &two, recordedAt: Self.at)
        }
        let posted = forecast(two, dec18).items.filter { $0.source == .cardPayment(h.mastercard) && $0.detail == "Covers parking" }
            .filter { $0.date <= Day(2026, 12, 22) }
        expect(posted.map(\.date) == [Day(2026, 12, 19), Day(2026, 12, 22)] && Set(posted.map(\.id)).count == 2, "\(posted.map(\.id))")
        // The banner says where it went, and nothing about January's budget.
        var b = h.data
        guard case .success(let m) = b.moveCardPayment(card: h.mastercard, key: dec, to: Day(2027, 1, 2), today: today) else {
            return expect(false)
        }
        expect(m.text == "Moved Cashback Mastercard payment to Jan 2, 2027, from Dec 15, 2026.", m.text)
        expect(payment(h.data, h.mastercard, dec, today).flatMap(h.data.cardMoveRange)?.countsInBudget == false)
    }

    /// Review round 2: moving one payment never resets its neighbour, nor does putting one back; two charges of an item
    /// on one date can't be moved, since they can't be told apart.
    func neighboursHoldAndSharedDates() {
        let h = household()
        var d = h.data
        d.accounts[1].cardHabit = .payAsYouGo(lagDays: 10)
        let weekly = RecurringRule(name: "Lessons", direction: .expense, amount: .fixed(4_000),
                                   schedule: Schedule(.weekly(weeks: 1, anchor: Day(2027, 1, 1)), start: Day(2027, 1, 8)),
                                   accountID: h.mastercard)
        d.rules.append(weekly)
        let jan8 = CardPaymentKey.charge(rule: weekly.id, nominal: Day(2027, 1, 8))
        let jan15 = CardPaymentKey.charge(rule: weekly.id, nominal: Day(2027, 1, 15))
        // Usually paid Jan 18 and Jan 25; moved to Jan 9 and Jan 16. The first can't now go past Jan 15, nor back to Jan 18.
        expect(move(&d, h.mastercard, jan8, to: Day(2027, 1, 9), today: today) == nil)
        expect(move(&d, h.mastercard, jan15, to: Day(2027, 1, 16), today: today) == nil)
        var copy = d
        expect(move(&copy, h.mastercard, jan8, to: Day(2027, 1, 17), today: today) == .notBefore(Day(2027, 1, 16)) && copy == d)
        expect(move(&copy, h.mastercard, jan8, to: Day(2027, 1, 18), today: today) == .notBefore(Day(2027, 1, 16)) && copy == d)
        let first = payment(d, h.mastercard, jan8, today).flatMap(d.cardMoveRange)
        expect(first?.canPutBack == false && first?.latest == Day(2027, 1, 15), "\(String(describing: first))")
        let lessons = forecast(d, today).items.filter { $0.source == .cardPayment(h.mastercard) && $0.detail == "Covers lessons" }
        expect(lessons.prefix(2).map(\.date) == [Day(2027, 1, 9), Day(2027, 1, 16)], "\(lessons.prefix(2).map(\.date))")
        // Twice a month on the 30th and the last day: two charges on Apr 30, so neither moves.
        var twice = h.data
        let rent = RecurringRule(name: "Storage", direction: .expense, amount: .fixed(5_000),
                                 schedule: Schedule(.twiceMonthly(.day(30), .last), start: Day(2026, 1, 30)), accountID: h.mastercard)
        twice.rules.append(rent)
        let apr30 = CardPaymentKey.charge(rule: rent.id, nominal: Day(2027, 4, 30))
        expect(move(&twice, h.mastercard, apr30, to: Day(2027, 5, 3), today: today) == .sharedDate)
        let april = forecast(twice, today, months: 6).items
            .filter { $0.source == .cardPayment(h.mastercard) && $0.detail == "Covers storage" }
            .filter { $0.date >= Day(2027, 4, 30) && $0.date <= Day(2027, 5, 3) }
        expect(april.count == 2 && april.allSatisfy { $0.cardSlot == nil }, "\(april.map(\.date))")
    }

    /// The assistant names a card payment by the card and its charge or statement, and says where to move it.
    func assistantNames() {
        let h = household()
        var d = h.data
        let it = forecast(d, today).items.first { $0.source == .cardPayment(h.mastercard) && $0.detail == "Covers hydro" }!
        expect(d.cardPaymentName(it) == "the Cashback Mastercard payment covering Hydro of Dec 15, 2026", d.cardPaymentName(it) ?? "")
        let st = forecast(d, today).items.first { $0.source == .cardPayment(h.visa) && $0.cardSlot?.key == .statement(closing: dec18) }!
        expect(d.cardPaymentName(st) == "the Rewards Visa payment for the statement closing Dec 18, 2026", d.cardPaymentName(st) ?? "")
        do {
            _ = try d.runAssistantTool("skip_occurrence", ["id": it.id], today: today, documents: nil)
            expect(false, "a card payment skipped")
        } catch {
            let text = (error as? AssistantError)?.message ?? "\(error)"
            expect(text.contains("The Cashback Mastercard payment covering Hydro") && text.contains("Move this one"), text)
            expect(d == h.data)
        }
    }
}

extension ProjectedItem.Source {
    var isCardPayment: Bool { if case .cardPayment = self { true } else { false } }
}

extension CardPaymentMoveChecks: CheckList {
    static var checks: [Check] {
        [
            ("payAsYouGoCharge", { CardPaymentMoveChecks().payAsYouGoCharge() }),
            ("statementPayment", { CardPaymentMoveChecks().statementPayment() }),
            ("refusals", { CardPaymentMoveChecks().refusals() }),
            ("totalsKept", { CardPaymentMoveChecks().totalsKept() }),
            ("putBackAndHabit", { CardPaymentMoveChecks().putBackAndHabit() }),
            ("savedField", { try CardPaymentMoveChecks().savedField() }),
            ("neighboursAndEnds", { CardPaymentMoveChecks().neighboursAndEnds() }),
            ("neighboursHoldAndSharedDates", { CardPaymentMoveChecks().neighboursHoldAndSharedDates() }),
            ("assistantNames", { CardPaymentMoveChecks().assistantNames() }),
        ]
    }
}
