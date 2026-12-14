import Foundation
import FinanceCore

/// Changing a scheduled item's dates keeps the payments already dealt with for this period: rent paid on the 1st is
/// still this month's rent once it's due on the 5th (#144). Made-up households only.
struct ScheduleChangeChecks {
    static let at = Date(timeIntervalSince1970: 1_796_000_000)

    /// Chequing with $5,000.00 as of 28 Nov 2026, and Rent $1,800.00 monthly on the 1st.
    func household() -> (data: AppData, chequing: UUID, rent: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 500_000, balanceDate: Day(2026, 11, 28))
        let r = RecurringRule(name: "Rent", direction: .expense, amount: .fixed(180_000),
                              schedule: Schedule(.monthly(.day(1)), start: Day(2026, 1, 1)), accountID: c.id)
        return (AppData(accounts: [c], rules: [r]), c.id, r.id)
    }

    func forecast(_ d: AppData, _ today: Day) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }

    /// Rent expected through 31 Jan 2027, as "nominal on date".
    func rentDue(_ d: AppData, _ today: Day) -> [String] {
        forecast(d, today).items.filter { $0.name == "Rent" && $0.date <= Day(2027, 1, 31) }
            .map { "\($0.nominal) on \($0.date)\($0.isLate ? " late" : "")" }
    }

    func markPaid(_ d: inout AppData, rule: UUID, nominal: Day, today: Day) {
        guard let it = forecast(d, today).items.first(where: { $0.source == .rule(rule) && $0.nominal == nominal }),
              let e = Manual.entry(for: it, in: d, today: today) else { expect(false, "nothing to mark paid on \(nominal)"); return }
        Manual.record(e, in: &d, recordedAt: Self.at)
    }

    /// The issue's steps: Rent paid on 1 Dec, its day changed to the 5th on 2 Dec. December's stays paid.
    func dayChangedAfterPaying() {
        var (d, chequing, rent) = household()
        let dec1 = Day(2026, 12, 1), dec5 = Day(2026, 12, 5)
        markPaid(&d, rule: rent, nominal: dec1, today: dec1)
        expect(rentDue(d, dec1) == ["2027-01-01 on 2027-01-01"], "before: \(rentDue(d, dec1))")
        expect(forecast(d, dec1).balance(chequing, on: Day(2026, 12, 31)) == 320_000)

        let moves = d.changeSchedule(of: rent, to: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), today: Day(2026, 12, 2))
        expect(moves == [SettledMove(kind: .recorded, from: dec1, to: dec5)], "\(moves)")
        expect(d.rule(rent)?.schedule.recurrence == .monthly(.day(5)))
        // The payment itself still happened on the 1st; it now stands for the 5th.
        expect(d.transactions.count == 1 && d.transactions[0].date == dec1 && d.transactions[0].fulfills == dec5,
               "\(d.transactions.map { "\($0.date) fulfils \($0.fulfills.map { "\($0)" } ?? "-")" })")
        for today in [Day(2026, 12, 2), Day(2026, 12, 5), Day(2026, 12, 7)] {
            expect(rentDue(d, today) == ["2027-01-05 on 2027-01-05"], "\(today): \(rentDue(d, today))")
            let dec31 = forecast(d, today).balance(chequing, on: Day(2026, 12, 31))
            expect(dec31 == 320_000, "\(today): chequing on 31 Dec \(dec31 ?? 0)")
        }
        expect(moves.first?.text(for: d.rule(rent)!) == "December's payment stays paid: the one recorded for Dec 1, 2026 now counts for Dec 5, 2026.",
               moves.first?.text(for: d.rule(rent)!) ?? "")
        // Changing it back puts the payment back on the 1st.
        d.changeSchedule(of: rent, to: Schedule(.monthly(.day(1)), start: Day(2026, 1, 1)), today: Day(2026, 12, 2))
        expect(d.transactions[0].fulfills == dec1 && rentDue(d, Day(2026, 12, 2)) == ["2027-01-01 on 2027-01-01"])
    }

    /// An item that records itself doesn't record December a second time on the new date.
    func recordsItselfOnce() {
        var (d, chequing, rent) = household()
        d.rules[0].autoRecordFrom = Day(2026, 11, 28)
        Manual.recordDue(in: &d, today: Day(2026, 12, 1), now: Self.at)
        expect(d.transactions.count == 1 && d.transactions[0].fulfills == Day(2026, 12, 1), "recorded once on the 1st")

        d.changeSchedule(of: rent, to: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), today: Day(2026, 12, 2))
        expect(d.rule(rent)?.autoRecorded == [Day(2026, 12, 5)], "\(d.rule(rent)?.autoRecorded ?? [])")
        for today in [Day(2026, 12, 2), Day(2026, 12, 5), Day(2026, 12, 7)] {
            Manual.recordDue(in: &d, today: today, now: Self.at)
        }
        expect(d.transactions.count == 1, "\(d.transactions.count) Rent payments: \(d.transactions.map { "\($0.date)" })")
        expect(forecast(d, Day(2026, 12, 7)).balance(chequing, on: Day(2026, 12, 31)) == 320_000)
        // January's is recorded once, on the 5th.
        Manual.recordDue(in: &d, today: Day(2027, 1, 5), now: Self.at)
        expect(d.transactions.map(\.fulfills) == [Day(2026, 12, 5), Day(2027, 1, 5)], "\(d.transactions.map(\.fulfills))")
    }

    /// A skip moves with its payment, and a payment from before this period stays on its own date.
    func skipsMoveOldPaymentsStay() {
        var (d, _, rent) = household()
        d.accounts[0].balanceDate = Day(2026, 8, 28)
        let sep1 = Day(2026, 9, 1)
        markPaid(&d, rule: rent, nominal: sep1, today: sep1)
        d.accounts[0].balanceDate = Day(2026, 11, 28)
        Manual.skip(rule: rent, nominal: Day(2026, 12, 1), in: &d)
        let moves = d.changeSchedule(of: rent, to: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), today: Day(2026, 11, 30))
        expect(moves == [SettledMove(kind: .skipped, from: Day(2026, 12, 1), to: Day(2026, 12, 5))], "\(moves)")
        expect(d.rule(rent)?.skipped == [Day(2026, 12, 5)])
        expect(d.transactions.first?.fulfills == sep1, "September's payment stays September 1st's")
        let p = forecast(d, Day(2026, 11, 30))
        expect(p.skipped.map(\.nominal) == [Day(2026, 12, 5)] && !p.items.contains { $0.name == "Rent" && $0.nominal == Day(2026, 12, 5) })
    }

    /// Twice a month: the first payment moves to the new first date, and the second is still expected.
    func twiceAMonthKeepsWhichOne() {
        var (d, _, rent) = household()
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(1), .day(15)), start: Day(2026, 1, 1))
        d.rules[0].amount = .fixed(90_000)
        markPaid(&d, rule: rent, nominal: Day(2026, 12, 1), today: Day(2026, 12, 1))
        let moves = d.changeSchedule(of: rent, to: Schedule(.twiceMonthly(.day(3), .day(17)), start: Day(2026, 1, 1)),
                                     today: Day(2026, 12, 2))
        expect(moves.map(\.to) == [Day(2026, 12, 3)], "\(moves)")
        let due = forecast(d, Day(2026, 12, 2)).items.filter { $0.name == "Rent" && $0.date < Day(2027, 1, 1) }.map(\.nominal)
        expect(due == [Day(2026, 12, 17)], "\(due)")
    }

    /// A new date something already stands for keeps its own: nothing is moved onto it.
    func nothingDoublesUp() {
        var (d, _, rent) = household()
        markPaid(&d, rule: rent, nominal: Day(2026, 12, 1), today: Day(2026, 12, 1))
        // A second payment recorded for the 5th by hand, as if the day had already been changed once and back.
        Manual.record(.init(kind: .spending, accountID: d.accounts[0].id, amount: 180_000, date: Day(2026, 12, 1), payee: "Rent",
                            fulfils: .init(key: rent, nominal: Day(2026, 12, 5))), in: &d, recordedAt: Self.at)
        let moves = d.changeSchedule(of: rent, to: Schedule(.monthly(.day(5)), start: Day(2026, 1, 1)), today: Day(2026, 12, 2))
        expect(moves.isEmpty && d.transactions.map(\.fulfills) == [Day(2026, 12, 1), Day(2026, 12, 5)], "\(moves)")
    }

    /// Two payments on one date move one by one: twice a month on the 30th and the last day pays twice on 30 Nov.
    func twoOnOneDateMoveOneByOne() {
        func paidBoth() -> (AppData, UUID) {
            var (d, _, rent) = household()
            d.rules[0].schedule = Schedule(.twiceMonthly(.day(30), .last), start: Day(2026, 1, 1))
            d.rules[0].amount = .fixed(90_000)
            markPaid(&d, rule: rent, nominal: Day(2026, 11, 30), today: Day(2026, 11, 30))
            markPaid(&d, rule: rent, nominal: Day(2026, 11, 30), today: Day(2026, 11, 30))
            return (d, rent)
        }
        func lateInNovember(_ d: AppData) -> [Day] {
            forecast(d, Day(2026, 12, 1)).items.filter { $0.name == "Rent" && $0.nominal.month == 11 }.map(\.nominal)
        }
        // The first moves to the 28th; the other stays on the 30th, which the new schedule still has once.
        var (d, rent) = paidBoth()
        var moves = d.changeSchedule(of: rent, to: Schedule(.twiceMonthly(.day(28), .last), start: Day(2026, 1, 1)), today: Day(2026, 12, 1))
        expect(moves.map(\.to) == [Day(2026, 11, 28)], "\(moves)")
        expect(d.transactions.compactMap(\.fulfills).sorted() == [Day(2026, 11, 28), Day(2026, 11, 30)])
        expect(lateInNovember(d).isEmpty, "\(lateInNovember(d))")
        // Both dates new: one each.
        (d, rent) = paidBoth()
        moves = d.changeSchedule(of: rent, to: Schedule(.twiceMonthly(.day(14), .day(28)), start: Day(2026, 1, 1)), today: Day(2026, 12, 1))
        expect(moves.map(\.to) == [Day(2026, 11, 14), Day(2026, 11, 28)], "\(moves)")
        expect(lateInNovember(d).isEmpty, "\(lateInNovember(d))")
    }

    /// Twice a month looks at the whole month: the first payment moves late in the month, and to a date weeks away.
    func twiceAMonthWholeMonth() {
        var (d, _, rent) = household()
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(1), .last), start: Day(2026, 1, 1))
        d.rules[0].amount = .fixed(90_000)
        markPaid(&d, rule: rent, nominal: Day(2026, 12, 1), today: Day(2026, 12, 1))
        var moves = d.changeSchedule(of: rent, to: Schedule(.twiceMonthly(.day(28), .last), start: Day(2026, 1, 1)), today: Day(2026, 12, 2))
        expect(moves.map(\.to) == [Day(2026, 12, 28)], "1 Dec to the 28th: \(moves)")
        // (November's last-day payment was never paid in this household, so it's left out here.)
        var due = forecast(d, Day(2026, 12, 2)).items.filter { $0.name == "Rent" && $0.nominal.month == 12 }.map(\.nominal)
        expect(due == [Day(2026, 12, 31)], "\(due)")

        // Both of December's paid, then changed on the 28th: the 1st's payment is still in reach.
        (d, _, rent) = household()
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(1), .day(15)), start: Day(2026, 1, 1))
        d.rules[0].amount = .fixed(90_000)
        markPaid(&d, rule: rent, nominal: Day(2026, 12, 1), today: Day(2026, 12, 1))
        markPaid(&d, rule: rent, nominal: Day(2026, 12, 15), today: Day(2026, 12, 15))
        moves = d.changeSchedule(of: rent, to: Schedule(.twiceMonthly(.day(5), .day(25)), start: Day(2026, 1, 1)), today: Day(2026, 12, 28))
        expect(moves.map(\.to) == [Day(2026, 12, 5), Day(2026, 12, 25)], "\(moves)")
        due = forecast(d, Day(2026, 12, 28)).items.filter { $0.name == "Rent" && $0.nominal.month == 12 }.map(\.nominal)
        expect(due.isEmpty, "nothing late in December: \(due)")
    }

    /// Pay on the 15th and the last business day, the 15th skipped and then received anyway (#167). The file holds a
    /// payment and a skip for the 15th; only the payment counts. Pay moved to the 16th: the payment moves with it, the
    /// skip left behind stays on the 15th, and the month's last pay is still expected.
    func leftoverSkipStays() {
        var (d, chequing, pay) = twiceAMonthPay()
        let dec15 = Day(2026, 12, 15), dec16 = Day(2026, 12, 16)
        let before = forecast(d, dec16).balance(chequing, on: Day(2026, 12, 31))
        let moves = d.changeSchedule(of: pay, to: Schedule(.twiceMonthly(.day(16), .lastBusinessDay), shift: .before,
                                                           calendar: .payroll, start: Day(2026, 1, 1)), today: dec16)
        expect(moves == [SettledMove(kind: .recorded, from: dec15, to: dec16)], "\(moves)")
        expect(d.rule(pay)?.skipped == [dec15] && d.transactions.map(\.fulfills) == [dec16],
               "skips \(d.rule(pay)?.skipped ?? []), fulfils \(d.transactions.map(\.fulfills))")
        let due = forecast(d, dec16).items.filter { $0.source == .rule(pay) && $0.nominal.month == 12 }.map(\.nominal)
        expect(due == [Day(2026, 12, 31)], "the month's last pay is still expected: \(due)")
        expect(forecast(d, dec16).balance(chequing, on: Day(2026, 12, 31)) == before, "December's pay adds up as before")
        // Changed back to the 15th: the payment goes back to the 15th, beside the skip, not on to the 31st.
        d.changeSchedule(of: pay, to: Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll,
                                               start: Day(2026, 1, 1)), today: dec16)
        expect(d.rule(pay)?.skipped == [dec15] && d.transactions.map(\.fulfills) == [dec15],
               "back: skips \(d.rule(pay)?.skipped ?? []), fulfils \(d.transactions.map(\.fulfills))")
        expect(forecast(d, dec16).balance(chequing, on: Day(2026, 12, 31)) == before, "back: December's pay adds up as before")
    }

    /// However the dates of that pay change within December, and when they're changed back, a skip left behind a
    /// payment stands for nothing: December still has one pay received and one to come, so the balance at the end of
    /// December stays as it was.
    func leftoverSkipKeepsTheMonthsPay() {
        let dec16 = Day(2026, 12, 16), end = Day(2026, 12, 31)
        for (a, b) in [(MonthDay.day(16), MonthDay.lastBusinessDay), (.day(7), .lastBusinessDay), (.day(14), .day(28)),
                       (.day(16), .day(30))] {
            var (d, chequing, pay) = twiceAMonthPay()
            let before = forecast(d, dec16).balance(chequing, on: end)
            d.changeSchedule(of: pay, to: Schedule(.twiceMonthly(a, b), shift: .before, calendar: .payroll,
                                                   start: Day(2026, 1, 1)), today: dec16)
            let after = forecast(d, dec16).balance(chequing, on: end)
            expect(after == before, "\(a), \(b): \(after ?? 0), was \(before ?? 0)")
            d.changeSchedule(of: pay, to: Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before,
                                                   calendar: .payroll, start: Day(2026, 1, 1)), today: dec16)
            let back = forecast(d, dec16).balance(chequing, on: end)
            expect(back == before, "\(a), \(b) and back: \(back ?? 0), was \(before ?? 0)")
        }
    }

    /// Chequing with $1,000.00 as of 10 Dec 2026, and Pay $2,000.00 on the 15th and the last business day, the 15th
    /// received and also skipped.
    func twiceAMonthPay() -> (data: AppData, chequing: UUID, pay: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 10))
        let p = RecurringRule(name: "Pay", direction: .income, amount: .fixed(200_000),
                              schedule: Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before,
                                                 calendar: .payroll, start: Day(2026, 1, 1)), accountID: c.id)
        var d = AppData(accounts: [c], rules: [p])
        let dec15 = Day(2026, 12, 15)
        markPaid(&d, rule: p.id, nominal: dec15, today: dec15)
        Manual.skip(rule: p.id, nominal: dec15, in: &d)
        return (d, c.id, p.id)
    }
}

extension ScheduleChangeChecks: CheckList {
    static var checks: [Check] {
        [
            ("dayChangedAfterPaying", { ScheduleChangeChecks().dayChangedAfterPaying() }),
            ("recordsItselfOnce", { ScheduleChangeChecks().recordsItselfOnce() }),
            ("skipsMoveOldPaymentsStay", { ScheduleChangeChecks().skipsMoveOldPaymentsStay() }),
            ("twiceAMonthKeepsWhichOne", { ScheduleChangeChecks().twiceAMonthKeepsWhichOne() }),
            ("nothingDoublesUp", { ScheduleChangeChecks().nothingDoublesUp() }),
            ("twoOnOneDateMoveOneByOne", { ScheduleChangeChecks().twoOnOneDateMoveOneByOne() }),
            ("twiceAMonthWholeMonth", { ScheduleChangeChecks().twiceAMonthWholeMonth() }),
            ("leftoverSkipStays", { ScheduleChangeChecks().leftoverSkipStays() }),
            ("leftoverSkipKeepsTheMonthsPay", { ScheduleChangeChecks().leftoverSkipKeepsTheMonthsPay() }),
        ]
    }
}
