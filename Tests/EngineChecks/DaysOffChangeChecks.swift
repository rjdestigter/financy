import Foundation
import FinanceCore

/// Changing the days off keeps the payments already dealt with for this period: pay on the last business day,
/// received on 31 Dec, is still December's pay once 31 Dec is a day off and the last business day is the 30th (#147).
/// Made-up households only.
struct DaysOffChangeChecks {
    static let at = Date(timeIntervalSince1970: 1_798_000_000)
    let dec30 = Day(2026, 12, 30), dec31 = Day(2026, 12, 31)

    /// Chequing with $1,000.00 as of 20 Dec 2026, and Pay $3,000.00 monthly on the last business day, payroll calendar.
    func household(daysOff: [Day] = []) -> (data: AppData, chequing: UUID, pay: UUID) {
        let c = Account(name: "Chequing", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 20))
        let p = RecurringRule(name: "Pay", direction: .income, amount: .fixed(300_000),
                              schedule: Schedule(.monthly(.lastBusinessDay), calendar: .payroll, start: Day(2026, 1, 1)),
                              accountID: c.id)
        var d = AppData(accounts: [c], rules: [p])
        d.settings.extraDaysOff = daysOff
        return (d, c.id, p.id)
    }

    func forecast(_ d: AppData, _ today: Day) -> Projection { ProjectionEngine.project(d, today: today, months: 3) }

    /// What `name` is expected for through 31 Jan 2027, as "nominal on date".
    func due(_ d: AppData, _ today: Day, _ name: String = "Pay") -> [String] {
        forecast(d, today).items.filter { $0.name == name && $0.date <= Day(2027, 1, 31) }
            .map { "\($0.nominal) on \($0.date)\($0.isLate ? " late" : "")" }
    }

    func markPaid(_ d: inout AppData, rule: UUID, nominal: Day, today: Day) {
        guard let it = forecast(d, today).items.first(where: { $0.source == .rule(rule) && $0.nominal == nominal }),
              let e = Manual.entry(for: it, in: d, today: today) else { expect(false, "nothing to mark paid on \(nominal)"); return }
        Manual.record(e, in: &d, recordedAt: Self.at)
    }

    /// The issue's steps: Pay received on 31 Dec, then 31 Dec is added as a day off. December's stays received.
    func dayOffAfterPay() {
        var (d, chequing, pay) = household()
        markPaid(&d, rule: pay, nominal: dec31, today: dec31)
        expect(due(d, dec31) == ["2027-01-29 on 2027-01-29"], "before: \(due(d, dec31))")
        expect(forecast(d, dec31).balance(chequing, on: Day(2027, 1, 15)) == 400_000)

        // Changed without keeping up, the forecast expects December's pay again: the issue's bug.
        var stale = d
        stale.settings.extraDaysOff = [dec31]
        expect(forecast(stale, dec31).balance(chequing, on: Day(2027, 1, 15)) == 700_000, "the checks reach the bug")

        let moves = d.changeDaysOff(today: dec31) { $0.extraDaysOff.append(dec31) }
        expect(moves == [DaysOffMove(rule: pay, move: SettledMove(kind: .recorded, from: dec31, to: dec30))], "\(moves)")
        expect(d.settings.extraDaysOff == [dec31])
        // The pay itself still came on the 31st; it now stands for the 30th.
        expect(d.transactions.count == 1 && d.transactions[0].date == dec31 && d.transactions[0].fulfills == dec30,
               "\(d.transactions.map { "\($0.date) fulfils \($0.fulfills.map { "\($0)" } ?? "-")" })")
        for today in [dec31, Day(2027, 1, 2)] {
            expect(due(d, today) == ["2027-01-29 on 2027-01-29"], "\(today): \(due(d, today))")
            let jan15 = forecast(d, today).balance(chequing, on: Day(2027, 1, 15))
            expect(jan15 == 400_000, "\(today): chequing on 15 Jan \(jan15 ?? 0)")
        }
        expect(d.text(for: moves) == "December's Pay stays received: the one recorded for Dec 31, 2026 now counts for Dec 30, 2026.",
               d.text(for: moves) ?? "")
        // Nothing changed, nothing moves and there's nothing to say.
        expect(d.changeDaysOff(today: dec31) { $0.lookAheadDays = 30 }.isEmpty && d.text(for: []) == nil)
    }

    /// Taking the day off away again puts the payment back on the 31st.
    func dayOffRemoved() {
        var (d, chequing, pay) = household(daysOff: [dec31])
        markPaid(&d, rule: pay, nominal: dec30, today: dec30)
        expect(d.transactions.map(\.fulfills) == [dec30])

        let moves = d.changeDaysOff(today: dec31) { $0.extraDaysOff.removeAll { $0 == dec31 } }
        expect(moves == [DaysOffMove(rule: pay, move: SettledMove(kind: .recorded, from: dec30, to: dec31))], "\(moves)")
        expect(d.transactions.map(\.fulfills) == [dec31], "\(d.transactions.map(\.fulfills))")
        for today in [dec31, Day(2027, 1, 2)] {
            expect(due(d, today) == ["2027-01-29 on 2027-01-29"], "\(today): \(due(d, today))")
            expect(forecast(d, today).balance(chequing, on: Day(2027, 1, 15)) == 400_000)
        }
    }

    /// A holiday's "No payroll" box is a day off too: Truth and Reconciliation (Wed 30 Sep 2026, Alberta) makes
    /// September's last payroll day the 29th. Unticking it after September's pay keeps the pay received.
    func holidayUnticked() {
        var (d, _, pay) = household()
        d.accounts[0].balanceDate = Day(2026, 9, 20)
        let sep29 = Day(2026, 9, 29), sep30 = Day(2026, 9, 30), oct1 = Day(2026, 10, 1)
        markPaid(&d, rule: pay, nominal: sep29, today: sep29)
        let moves = d.changeDaysOff(today: oct1) { $0.holidayOverrides["truth-reconciliation"] = HolidayOverride(payroll: false) }
        expect(moves == [DaysOffMove(rule: pay, move: SettledMove(kind: .recorded, from: sep29, to: sep30))], "\(moves)")
        expect(due(d, oct1).first == "2026-10-30 on 2026-10-30", "\(due(d, oct1))")
    }

    /// An item on a fixed day only moves its payment for a day off, not the date it stands for, so nothing of its moves.
    /// Rent on the 31st, business day before if needed, paid on the 30th for the 31st, stays the 31st's.
    func fixedDayUnaffected() {
        var (d, chequing, _) = household()
        let rent = RecurringRule(name: "Rent", direction: .expense, amount: .fixed(150_000),
                                 schedule: Schedule(.monthly(.day(31)), shift: .before, start: Day(2026, 1, 1)), accountID: chequing)
        d.rules.append(rent)
        markPaid(&d, rule: rent.id, nominal: dec31, today: dec31)
        let moves = d.changeDaysOff(today: dec31) { $0.extraDaysOff.append(dec31) }
        expect(moves.isEmpty, "\(moves)")
        expect(d.transactions.map(\.fulfills) == [dec31], "\(d.transactions.map(\.fulfills))")
        expect(due(d, dec31, "Rent") == ["2027-01-31 on 2027-01-29"], "\(due(d, dec31, "Rent"))")
    }

    /// Pay that records itself isn't recorded a second time on its new date.
    func recordsItselfOnce() {
        var (d, chequing, pay) = household()
        d.rules[0].autoRecordFrom = Day(2026, 12, 20)
        Manual.recordDue(in: &d, today: dec31, now: Self.at)
        expect(d.transactions.map(\.fulfills) == [dec31], "recorded once on the 31st")

        d.changeDaysOff(today: dec31) { $0.extraDaysOff.append(dec31) }
        expect(d.rule(pay)?.autoRecorded == [dec30], "\(d.rule(pay)?.autoRecorded ?? [])")
        for today in [dec31, Day(2027, 1, 2), Day(2027, 1, 5)] {
            Manual.recordDue(in: &d, today: today, now: Self.at)
        }
        expect(d.transactions.count == 1, "\(d.transactions.count) Pay payments: \(d.transactions.map { "\($0.date)" })")
        expect(forecast(d, Day(2027, 1, 5)).balance(chequing, on: Day(2027, 1, 15)) == 400_000)
    }

    /// A skip left behind a payment recorded for the same date stands for nothing, so new days off don't move it onto
    /// the month's other payment. Pay on the 15th and the last business day: the 15th skipped, then paid anyway.
    func leftoverSkipStays() {
        var (d, _, pay) = household()
        d.rules[0].schedule = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        let dec15 = Day(2026, 12, 15), dec16 = Day(2026, 12, 16)
        d.accounts[0].balanceDate = Day(2026, 12, 10)
        markPaid(&d, rule: pay, nominal: dec15, today: dec15)
        Manual.skip(rule: pay, nominal: dec15, in: &d)
        for change in [{ (s: inout Settings) in s.holidayOverrides["truth-reconciliation"] = HolidayOverride(payroll: false) },
                       { (s: inout Settings) in s.extraDaysOff.append(Day(2026, 12, 31)) }] {
            let moves = d.changeDaysOff(today: dec16, change)
            expect(moves.isEmpty, "\(moves)")
        }
        expect(d.rule(pay)?.skipped == [dec15] && d.transactions.map(\.fulfills) == [dec15],
               "skips \(d.rule(pay)?.skipped ?? []), fulfils \(d.transactions.map(\.fulfills))")
        expect(due(d, dec16).first == "2026-12-30 on 2026-12-30", "the month's last pay is still expected: \(due(d, dec16))")
    }

    /// Pay the app recorded and that was then deleted isn't recorded again on its new date, and Settings says so.
    func deletedStaysDeleted() {
        var (d, _, pay) = household()
        d.rules[0].autoRecordFrom = Day(2026, 12, 20)
        Manual.recordDue(in: &d, today: dec31, now: Self.at)
        d.transactions.removeAll()
        let moves = d.changeDaysOff(today: dec31) { $0.extraDaysOff.append(dec31) }
        expect(moves == [DaysOffMove(rule: pay, move: SettledMove(kind: .notRecorded, from: dec31, to: dec30))], "\(moves)")
        expect(d.rule(pay)?.autoRecorded == [dec30], "\(d.rule(pay)?.autoRecorded ?? [])")
        Manual.recordDue(in: &d, today: Day(2027, 1, 2), now: Self.at)
        expect(d.transactions.isEmpty, "recorded again: \(d.transactions.map(\.fulfills))")
        expect(d.text(for: moves) == "December's Pay isn't recorded again: the one recorded for Dec 31, 2026 and deleted now counts for Dec 30, 2026.",
               d.text(for: moves) ?? "")
    }
}

extension DaysOffChangeChecks: CheckList {
    static var checks: [Check] {
        [
            ("dayOffAfterPay", { DaysOffChangeChecks().dayOffAfterPay() }),
            ("dayOffRemoved", { DaysOffChangeChecks().dayOffRemoved() }),
            ("holidayUnticked", { DaysOffChangeChecks().holidayUnticked() }),
            ("fixedDayUnaffected", { DaysOffChangeChecks().fixedDayUnaffected() }),
            ("recordsItselfOnce", { DaysOffChangeChecks().recordsItselfOnce() }),
            ("leftoverSkipStays", { DaysOffChangeChecks().leftoverSkipStays() }),
            ("deletedStaysDeleted", { DaysOffChangeChecks().deletedStaysDeleted() }),
        ]
    }
}
