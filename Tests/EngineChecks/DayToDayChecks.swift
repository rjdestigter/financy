import Foundation
import FinanceCore

/// The Overview's "Day-to-day spending" figure, a month.
struct DayToDayChecks {
    func c(_ d: Double) -> Cents { Money.cents(d) }

    /// Only repeating spending estimates in effect today count, each at its monthly rate.
    func onlySpendingInEffectToday() {
        let today = Day(2026, 12, 5)
        var d = Sample.make()
        let base = d.dayToDayPerMonth(today: today)
        expect(base == c(350) * 52 / 12, "the sample's $350 a week is \(base)")

        let from = d.accounts[0].id, to = d.accounts[1].id
        let past = Day(2026, 1, 1)
        func estimate(_ name: String, _ dir: Direction, _ amount: AmountRule, _ s: Schedule) -> RecurringRule {
            RecurringRule(name: name, direction: dir, amount: amount, schedule: s, accountID: from,
                          toAccountID: dir == .transfer ? to : nil, isEstimate: true)
        }
        // None of these is today's day-to-day spending.
        d.rules += [
            estimate("Moving to savings", .transfer, .fixed(c(500)), Schedule(.monthly(.day(1)), start: past)),
            estimate("Side income", .income, .fixed(c(800)), Schedule(.monthly(.day(15)), start: past)),
            estimate("One big shop", .expense, .fixed(c(2_000)), Schedule(.once(Day(2027, 1, 10)), start: today)),
            estimate("A few repairs", .expense, .fixed(c(900)), Schedule(.dates([Day(2027, 2, 1), Day(2027, 3, 1)]), start: today)),
            estimate("Extra spending in retirement", .expense, .fixed(c(3_000)), Schedule(.monthly(.day(1)), start: Day(2049, 5, 1))),
            estimate("Old weekly guess", .expense, .fixed(c(200)), Schedule(.weekly(weeks: 1, anchor: past), start: past, end: .on(Day(2026, 6, 30)))),
            estimate("Six months of lunches", .expense, .fixed(c(60)), Schedule(.monthly(.day(3)), start: Day(2026, 1, 3), end: .after(count: 6))),
        ]
        var off = d.rules.last!; off.name = "Switched off"; off.id = UUID(); off.schedule.end = .never; off.isActive = false
        d.rules.append(off)
        expect(d.dayToDayPerMonth(today: today) == base, "got \(d.dayToDayPerMonth(today: today))")

        // These are, each at a month's worth: every two weeks, today's step, a yearly one, and one ending later.
        d.rules += [
            estimate("Gas", .expense, .fixed(c(120)), Schedule(.weekly(weeks: 2, anchor: past), start: past)),
            estimate("Groceries", .expense, .steps([AmountStep(from: past, amount: c(400)), AmountStep(from: Day(2027, 6, 1), amount: c(450))]),
                     Schedule(.monthly(.day(1)), start: past)),
            estimate("Gifts", .expense, .fixed(c(1_200)), Schedule(.yearly(month: 12, .day(15)), start: past)),
            estimate("A year of lunches", .expense, .fixed(c(60)), Schedule(.monthly(.day(3)), start: Day(2026, 1, 3), end: .after(count: 13))),
        ]
        let want = base + c(120) * 26 / 12 + c(400) + c(100) + c(60)
        expect(d.dayToDayPerMonth(today: today) == want, "got \(d.dayToDayPerMonth(today: today)), want \(want)")
    }

    /// One that ends after a number of payments runs through the day the last is actually made.
    func endsOnItsLastPaymentDay() {
        let id = Sample.make().accounts[0].id
        func estimate(_ s: Schedule) -> RecurringRule {
            RecurringRule(name: "Estimate", direction: .expense, amount: .fixed(c(100)), schedule: s, accountID: id, isEstimate: true)
        }
        // Due Saturday November 7, made the Monday after.
        let moved = estimate(Schedule(.monthly(.day(7)), shift: .after, start: Day(2026, 11, 1), end: .after(count: 1)))
        expect(moved.runs(on: Day(2026, 11, 8)) && moved.runs(on: Day(2026, 11, 9)), "still to be paid on the 9th")
        expect(!moved.runs(on: Day(2026, 11, 10)), "paid on the 9th")
        // The last business day of December, with December 31 a day off in this household: paid December 30.
        let last = estimate(Schedule(.monthly(.lastBusinessDay), start: Day(2026, 12, 1), end: .after(count: 1)))
        var settings = Settings(); settings.extraDaysOff = [Day(2026, 12, 31)]
        expect(last.runs(on: Day(2026, 12, 30), settings: settings), "paid on the 30th")
        expect(!last.runs(on: Day(2026, 12, 31), settings: settings), "the household's day off moves it to the 30th")
        expect(last.runs(on: Day(2026, 12, 31)), "without that day off it's paid on the 31st")
        var d = Sample.make(); d.settings = settings
        let base = d.dayToDayPerMonth(today: Day(2026, 12, 31))
        d.rules.append(last)
        expect(d.dayToDayPerMonth(today: Day(2026, 12, 31)) == base, "the figure uses the household's days off")
    }

    /// The demo's only day-to-day estimate is $520 a week; its retirement plan's extra spending starts years from now.
    func demoIsItsWeeklyEstimate() {
        let today = Day(2026, 12, 9)
        // As the app has it once it's opened the file.
        var d = Demo.make(today: today)
        d.refreshBillEstimates()
        if d.version < AppData.currentVersion { d.migrate() }
        expect(d.rules.contains { $0.isEstimate && $0.direction == .expense && $0.schedule.start > today },
               "the demo should still have estimates that start later, or this checks nothing")
        let got = d.dayToDayPerMonth(today: today)
        expect(got == c(520) * 52 / 12, "the demo shows \(Money.format(got)) a month")
    }

    /// Scheduled's "In each month" and "Out each month" leave out jobs and items that have ended (issue #55), and
    /// still count ones that start later.
    func scheduledTotalsLeaveOutEnded() {
        let today = Day(2026, 12, 10)
        func totals(_ d: AppData) -> (income: Cents, out: Cents) {
            d.scheduledPerMonth(ProjectionEngine.project(d, today: today, months: 2), today: today)
        }
        let demo = Demo.make(today: today)
        guard let pay = demo.payrollRule, let i = demo.rules.firstIndex(where: { $0.id == pay.id }) else {
            expect(false, "the demo should have a job"); return
        }

        // A job that ended in June counts the same as one turned off.
        var ended = demo, off = demo
        ended.rules[i].schedule.end = .on(Day(2026, 6, 30))
        off.rules[i].isActive = false
        expect(totals(off).income < totals(demo).income, "turning the job off should take its pay out, or this checks nothing")
        expect(totals(ended).income == totals(off).income,
               "ended job: \(Money.format(totals(ended).income)) vs \(Money.format(totals(off).income))")

        // Items that have ended, by date or after a number of payments, add nothing in or out.
        let base = totals(demo)
        var d = demo
        let past = Day(2025, 1, 1)
        d.rules += [
            RecurringRule(name: "Old side contract", direction: .income, amount: .fixed(c(1_000)),
                          schedule: Schedule(.monthly(.day(1)), start: past, end: .on(Day(2025, 12, 31))), accountID: pay.accountID),
            RecurringRule(name: "Old gym", direction: .expense, amount: .fixed(c(45)),
                          schedule: Schedule(.monthly(.day(5)), start: past, end: .on(Day(2026, 3, 31))), accountID: pay.accountID),
            RecurringRule(name: "Paid-off loan", direction: .expense, amount: .fixed(c(250)),
                          schedule: Schedule(.monthly(.day(20)), start: past, end: .after(count: 12)), accountID: pay.accountID),
        ]
        let got = totals(d)
        expect(got.income == base.income, "ended income: \(Money.format(got.income)) vs \(Money.format(base.income))")
        expect(got.out == base.out, "ended expenses: \(Money.format(got.out)) vs \(Money.format(base.out))")

        // One that starts next month still counts, as before.
        var later = demo
        later.rules.append(RecurringRule(name: "New lease", direction: .expense, amount: .fixed(c(300)),
                                         schedule: Schedule(.monthly(.day(1)), start: Day(2027, 1, 1)), accountID: pay.accountID))
        expect(totals(later).out == base.out + c(300), "an item that starts later: \(Money.format(totals(later).out))")
    }
}

extension DayToDayChecks {
    /// The Budget's plans stand in for repeating spending estimates only: not one-time, specific-dates, income or transfers.
    func budgetReplacesRepeatingSpendingOnly() {
        let d = Sample.make(), past = Day(2026, 1, 1), today = Day(2026, 12, 5)
        func rule(_ dir: Direction, _ s: Schedule) -> RecurringRule {
            RecurringRule(name: "Estimate", direction: dir, amount: .fixed(c(100)), schedule: s, accountID: d.accounts[0].id,
                          toAccountID: dir == .transfer ? d.accounts[1].id : nil, isEstimate: true)
        }
        expect(rule(.expense, Schedule(.weekly(weeks: 1, anchor: past), start: past)).budgetPlansCanReplace)
        expect(rule(.expense, Schedule(.yearly(month: 12, .day(15)), start: past)).budgetPlansCanReplace)
        expect(!rule(.expense, Schedule(.once(Day(2027, 1, 10)), start: today)).budgetPlansCanReplace)
        expect(!rule(.expense, Schedule(.dates([Day(2027, 2, 1), Day(2027, 3, 1)]), start: today)).budgetPlansCanReplace)
        expect(!rule(.income, Schedule(.monthly(.day(15)), start: past)).budgetPlansCanReplace)
        expect(!rule(.transfer, Schedule(.monthly(.day(1)), start: past)).budgetPlansCanReplace)
    }
}

extension DayToDayChecks: CheckList {
    static var checks: [Check] {
        [
            ("onlySpendingInEffectToday", { DayToDayChecks().onlySpendingInEffectToday() }),
            ("endsOnItsLastPaymentDay", { DayToDayChecks().endsOnItsLastPaymentDay() }),
            ("demoIsItsWeeklyEstimate", { DayToDayChecks().demoIsItsWeeklyEstimate() }),
            ("scheduledTotalsLeaveOutEnded", { DayToDayChecks().scheduledTotalsLeaveOutEnded() }),
            ("budgetReplacesRepeatingSpendingOnly", { DayToDayChecks().budgetReplacesRepeatingSpendingOnly() }),
        ]
    }
}
