import Foundation
import FinanceCore

/// A bonus or back pay on a pay statement counts in the year, but isn't taken for the regular pay. Made-up job: $3,000
/// twice a month since January 2026, with 4% to an RRSP, matched, and $50 of premiums.
struct OneTimePayChecks {
    let opened = Day(2026, 12, 10)

    func pay(_ day: Day, _ earnings: [(String, Cents)], tax: Cents, rrsp: Cents = 12_000, premiums: Cents = 5_000) -> PayStatement {
        var items = earnings.map { PayItem(name: $0.0, kind: .earning, amount: $0.1) }
        items.append(PayItem(name: "Income tax", kind: .incomeTax, amount: tax))
        if rrsp > 0 {
            items += [PayItem(name: "RRSP", kind: .rrsp, amount: rrsp), PayItem(name: "Employer RRSP", kind: .benefit, amount: rrsp)]
        }
        if premiums > 0 { items.append(PayItem(name: "Health & dental", kind: .deduction, amount: premiums)) }
        return PayStatement(payDate: day, items: items, net: earnings.reduce(0) { $0 + $1.1 } - tax - rrsp - premiums)
    }

    func household() -> AppData {
        var d = Sample.make()
        let i = d.rules.firstIndex { $0.direction == .income }!
        d.rules[i].schedule = Schedule(.twiceMonthly(.day(15), .lastBusinessDay), shift: .before, calendar: .payroll, start: Day(2026, 1, 1))
        return d
    }

    func file(_ s: PayStatement, in d: inout AppData) throws {
        try d.filePayStatement(s, employer: "Maple Widgets", deposit: d.rules.first { $0.direction == .income }!.name)
    }

    /// With October's two pays filed.
    func filed() throws -> AppData {
        var d = household()
        for day in [Day(2026, 10, 15), Day(2026, 10, 30)] { try file(pay(day, [("Regular", 300_000)], tax: 60_000), in: &d) }
        return d
    }

    func coming(_ d: AppData, after day: Day) -> [PayStatement] {
        d.pays(through: Day(2026, 12, 31)).values.filter { !$0.isStatement && $0.pay.payDate > day }.map(\.pay).sorted { $0.payDate < $1.payDate }
    }

    func expectRegular(_ d: AppData, after day: Day, _ what: String) {
        let next = coming(d, after: day)
        expect(!next.isEmpty && next.allSatisfy { $0.gross == 300_000 }, "\(what): gross \(next.map { Money.format($0.gross) })")
        expect(next.allSatisfy { $0.total(.rrsp) == 12_000 && $0.total(.benefit) == 12_000 },
               "\(what): RRSP \(next.map { Money.format($0.total(.rrsp)) })")
        expect(next.allSatisfy { $0.total(.deduction) == 5_000 && $0.items.first { $0.kind == .earning }?.name == "Regular" },
               "\(what): premiums \(next.map { Money.format($0.total(.deduction)) }), \(next.first?.items.first?.name ?? "")")
    }

    /// Beside the regular pay, listed first or last, or on a statement of its own: the pays to come stay as they were,
    /// and the bonus is in the year once.
    func bonusIsNotSalary() throws {
        let before = try filed()
        let year = before.taxEstimate(year: 2026)!.employment
        // `match`: how much more of the employer's RRSP match the statement has than the pay forecast for that day.
        let cases: [(what: String, statement: PayStatement, match: Cents)] = [
            ("beside", pay(Day(2026, 11, 13), [("Regular", 300_000), ("Bonus", 1_000_000)], tax: 450_000), 0),
            ("listed first", pay(Day(2026, 11, 13), [("Bonus", 1_000_000), ("Regular", 300_000)], tax: 450_000), 0),
            ("with RRSP taken off it too", pay(Day(2026, 11, 13), [("Regular", 300_000), ("Bonus", 1_000_000)], tax: 450_000, rrsp: 52_000), 40_000),
            ("on its own", pay(Day(2026, 11, 6), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0), 0)
        ]
        for (what, s, match) in cases {
            var d = before
            try file(s, in: &d)
            expectRegular(d, after: s.payDate, what)
            expect(d.payroll!.gross(on: s.payDate) == 300_000, "\(what): salary \(d.payroll!.salary)")
            let more = d.taxEstimate(year: 2026)!.employment - year
            expect(more == 1_000_000 + match, "\(what): the year went up by \(Money.format(more))")
        }
    }

    /// A bonus on a run of its own, Fri 11 Dec 2026, four days before the Tue 15 Dec pay day, whose statement isn't in
    /// yet, with the statements for 15 and 30 Oct and 13 and 30 Nov filed (#203). It's a statement between pay days: 15 Dec
    /// is still forecast as a regular pay, the year has the bonus's $10,000.00 on top of what it had, one more statement
    /// and as many pays forecast. The forecast from Sat 12 Dec has the regular pay's deposit on 15 Dec.
    ///
    /// The bonus's deposit, +$6,000.00 on 11 Dec from the bank's statement, is split into the bonus's lines and kept with
    /// the pay, but takes no pay day, so the forecast still has 15 Dec's regular pay.
    func bonusOnItsOwnBeforeAPayDay() throws {
        var d = try filed()
        for day in [Day(2026, 11, 13), Day(2026, 11, 30)] { try file(pay(day, [("Regular", 300_000)], tax: 60_000), in: &d) }
        let before = d.taxEstimate(year: 2026)!
        let regular = d.pays(through: Day(2026, 12, 31))[Day(2026, 12, 15)]
        let bonus = pay(Day(2026, 12, 11), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0)
        try file(bonus, in: &d)
        let dec15 = d.pays(through: Day(2026, 12, 31))[Day(2026, 12, 15)]
        expect(dec15?.isStatement == false && dec15?.pay.gross == 300_000 && regular?.pay.gross == 300_000,
               "15 Dec: \(dec15.map { Money.format($0.pay.gross) } ?? "none"), statement \(dec15?.isStatement ?? false)")
        expectRegular(d, after: Day(2026, 12, 11), "after the bonus")
        let after = d.taxEstimate(year: 2026)!
        expect(after.employment - before.employment == 1_000_000 && after.paysCounted == before.paysCounted + 1
               && after.paysForecast == before.paysForecast,
               "employment \(Money.format(before.employment)) -> \(Money.format(after.employment)), counted \(after.paysCounted), forecast \(after.paysForecast)")
        expect(deposit(d, on: Day(2026, 12, 15)) == dec15?.pay.net, "15 Dec in the forecast: \(deposit(d, on: Day(2026, 12, 15)).map { Money.format($0) } ?? "none")")

        let row = ParsedRow(accountText: "cheq-0", date: Day(2026, 12, 11), description: "ACME ROBOTICS PAYROLL", amount: bonus.net, index: 0)
        _ = Importer.apply([row], fileName: "chq.csv", to: &d, today: Day(2026, 12, 12))
        let paid = d.transactions.first { $0.payee == "ACME ROBOTICS PAYROLL" }
        expect(paid?.ruleID == d.rules.first { $0.direction == .income }!.id && paid?.fulfills == nil && paid?.lines?.isEmpty == false,
               "the bonus's deposit: \(String(describing: paid?.fulfills)), \(paid?.lines?.count ?? 0) lines")
        expect(deposit(d, on: Day(2026, 12, 15)) == dec15?.pay.net, "15 Dec after the deposit: \(deposit(d, on: Day(2026, 12, 15)).map { Money.format($0) } ?? "none")")
    }

    /// The same household with a smaller bonus on its own on Fri 11 Dec: Bonus $3,000.00, income tax $700.00, $2,300.00
    /// deposited, close to a regular pay's net. Its deposit from the bank's statement on 11 Dec is still no pay day's, so
    /// the forecast from Sat 12 Dec keeps 15 Dec's regular pay.
    ///
    /// Then with the pay set to record itself from 1 Dec: on Tue 15 Dec the app records that day's regular pay from the
    /// forecast. It keeps the regular pay's amount, rather than taking the 11 Dec bonus's, four days away.
    func bonusDepositNearTheRegularPay() throws {
        var d = try filed()
        for day in [Day(2026, 11, 13), Day(2026, 11, 30)] { try file(pay(day, [("Regular", 300_000)], tax: 60_000), in: &d) }
        let small = pay(Day(2026, 12, 11), [("Bonus", 300_000)], tax: 70_000, rrsp: 0, premiums: 0)
        try file(small, in: &d)
        let regular = d.pays(through: Day(2026, 12, 31))[Day(2026, 12, 15)]?.pay.net
        let row = ParsedRow(accountText: "cheq-0", date: Day(2026, 12, 11), description: "ACME ROBOTICS PAYROLL", amount: small.net, index: 0)
        _ = Importer.apply([row], fileName: "chq.csv", to: &d, today: Day(2026, 12, 12))
        let paid = d.transactions.first { $0.payee == "ACME ROBOTICS PAYROLL" }
        expect(paid?.fulfills == nil && paid?.lines?.isEmpty == false, "the bonus's deposit: \(String(describing: paid?.fulfills))")
        expect(regular != nil && deposit(d, on: Day(2026, 12, 15)) == regular, "15 Dec: \(deposit(d, on: Day(2026, 12, 15)).map { Money.format($0) } ?? "none")")

        var auto = try filed()
        for day in [Day(2026, 11, 13), Day(2026, 11, 30)] { try file(pay(day, [("Regular", 300_000)], tax: 60_000), in: &auto) }
        try file(pay(Day(2026, 12, 11), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0), in: &auto)
        let i = auto.rules.firstIndex { $0.direction == .income }!
        let expected = auto.pays(through: Day(2026, 12, 31))[Day(2026, 12, 15)]?.pay.net
        auto.rules[i].autoRecordFrom = Day(2026, 12, 1)
        Manual.recordDue(in: &auto, today: Day(2026, 12, 15))
        auto.applyPayStatements()
        let recorded = auto.transactions.first { $0.memo == "Recorded automatically" && $0.fulfills == Day(2026, 12, 15) }
        expect(expected != nil && recorded?.amount == expected, "recorded 15 Dec: \(recorded.map { Money.format($0.amount) } ?? "none") for \(expected.map { Money.format($0) } ?? "none")")
    }

    /// The pay's deposit in the forecast from Sat 12 Dec 2026 on `day`.
    func deposit(_ d: AppData, on day: Day) -> Cents? {
        let rule = d.rules.first { $0.direction == .income }!.id
        return ProjectionEngine.project(d, today: Day(2026, 12, 12), months: 1).items.first { $0.source == .rule(rule) && $0.date == day }?.amount
    }

    /// Which names are one-time, in English and French, whatever the case and accents; the rest is regular pay.
    func goesByTheName() throws {
        func learned(_ name: String) throws -> Cents {
            var d = try filed()
            try file(pay(Day(2026, 11, 13), [("Regular", 250_000), (name, 100_000)], tax: 60_000), in: &d)
            return d.payroll!.gross(on: Day(2026, 11, 13))
        }
        for name in ["Bonus", "ANNUAL BONUS", "Sign-on bonus", "Back pay", "Back-Pay", "Backpay", "Retro pay", "Retroactive pay",
                     "Boni", "BONI ANNUEL", "Prime", "Prime de rendement", "Prime de fin d’année", "PRIME DE FIN D'ANNEE", "Rétro",
                     "Paie rétroactive", "Salaire retroactif", "Rappel de salaire", "Arriérés de salaire"] {
            let got = try learned(name)
            expect(got == 250_000, "“\(name)” is one-time: learned \(Money.format(got))")
        }
        // Sabbatical and vacation take the place of regular pay. Shift premiums and call-back pay ("prime de quart",
        // "rappel au travail") come again, and so do overtime and commission.
        for name in ["Sabbatical", "Vacation", "Vacances", "Overtime", "Temps supplémentaire", "Commission", "Spot award", "Feedback payment",
                     "Prime de quart", "Prime de nuit", "Rappel au travail", "Call-back pay", "Call back pay"] {
            let got = try learned(name)
            expect(got == 350_000, "“\(name)” is regular: learned \(Money.format(got))")
        }
        // A raise is still learned, and from a statement that has back pay for it too.
        var d = try filed()
        try file(pay(Day(2026, 11, 13), [("Regular", 320_000), ("Retro pay", 40_000)], tax: 80_000, rrsp: 12_800), in: &d)
        expect(coming(d, after: Day(2026, 11, 13)).allSatisfy { $0.gross == 320_000 }, "the raise without the back pay")
        // EI counts the same benefits as before.
        expect(PayItem(name: "Bonus points", kind: .benefit, amount: 1).isInsurable && !PayItem(name: "Prime", kind: .benefit, amount: 1).isInsurable)
    }

    /// A job whose only statement is a bonus has no regular pay to go by. Its deposits stay at the item's own amount, or
    /// at the gross and rates set by hand.
    func onlyABonus() throws {
        var d = household()
        let r = d.rules.first { $0.direction == .income }!
        let own = r.amount.amount(on: Day(2026, 12, 15))
        let bonus = pay(Day(2026, 11, 6), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0)
        try file(bonus, in: &d)
        let net = d.netPay(ofRule: r, from: Day(2026, 12, 1))
        expect(net == nil, "net \(net.map { Money.format($0) } ?? "none")")
        let item = ProjectionEngine.project(d, today: opened).items.first { $0.source == .rule(r.id) }
        expect(item?.amount == own, "the forecast has \(item.map { Money.format($0.amount) } ?? "no pay") for \(Money.format(own))")

        var set = household()
        set.addJob(PayrollProfile(employer: "Maple Widgets", ruleID: r.id, salary: [SalaryStep(from: Day(2026, 11, 20), gross: 310_000)],
                                  rrspRate: 0.05, employerRRSPRate: 0.02))
        let job = set.payroll!
        try file(bonus, in: &set)
        _ = set.bringUpToDate(today: opened)
        let p = set.payroll!
        expect(p.salary == job.salary && p.rrspRate == 0.05 && p.employerRRSPRate == 0.02, "\(p.salary) \(p.rrspRate) \(p.employerRRSPRate)")
    }

    /// A bonus on its own has QPIP on the bonus, which isn't what a regular pay has. One without any has reached the
    /// year's maximum, so there's none until January.
    func bonusAndQPIP() throws {
        func with(_ s: PayStatement, qpip: Cents) -> PayStatement {
            var s = s
            s.items.append(PayItem(name: "RQAP", kind: .qpip, amount: qpip))
            s.net = s.computedNet
            return s
        }
        var d = household()
        try file(with(pay(Day(2026, 10, 30), [("Regular", 300_000)], tax: 60_000), qpip: 1_290), in: &d)
        let day = Day(2026, 11, 6)
        let bonus = pay(day, [("Boni", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0)
        var more = d
        try file(with(bonus, qpip: 4_300), in: &more)
        expect(coming(more, after: day).allSatisfy { $0.total(.qpip) == 1_290 }, "\(coming(more, after: day).map { $0.total(.qpip) })")
        try file(bonus, in: &d)
        expect(coming(d, after: day).allSatisfy { $0.total(.qpip) == 0 }, "\(coming(d, after: day).map { $0.total(.qpip) })")
        let january = d.pays(through: Day(2027, 1, 31)).values.map(\.pay).filter { $0.payDate.year == 2027 }
        expect(!january.isEmpty && january.allSatisfy { $0.total(.qpip) == 1_290 }, "\(january.map { $0.total(.qpip) })")
    }

    /// A statement filed as regular pay, then again as a bonus, takes back the salary it was learned from.
    func refiledAsABonus() throws {
        let day = Day(2026, 11, 6)
        var d = try filed()
        try file(pay(day, [("Regular", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0), in: &d)
        expect(coming(d, after: day).first?.gross == 1_000_000, "taken for a raise first")
        try file(pay(day, [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0), in: &d)
        expectRegular(d, after: day, "refiled")
        expect(d.payroll!.statements.count == 3, "\(d.payroll!.statements.count) statements")
    }

    /// A file saved when a bonus was still taken for salary is put right when it's opened, once.
    func correctedOnOpening() throws {
        // As it was saved then: a salary step of the whole gross on the pay day, and rates out of that gross.
        func old(_ data: AppData, _ s: PayStatement) -> AppData {
            var d = data
            d.updateJob(0) { p in
                p.salary.removeAll { $0.from >= s.payDate }
                p.salary.append(SalaryStep(from: s.payDate, gross: s.gross))
                p.rrspRate = Double(s.total(.rrsp)) / Double(s.gross)
                p.employerRRSPRate = p.rrspRate
            }
            return d
        }
        let beside = pay(Day(2026, 11, 13), [("Regular", 300_000), ("Bonus", 1_000_000)], tax: 450_000)
        let alone = pay(Day(2026, 11, 6), [("Bonus", 1_000_000)], tax: 400_000, rrsp: 0, premiums: 0)
        for (what, s) in [("beside", beside), ("on its own", alone)] {
            var right = try filed()
            try file(s, in: &right)
            var d = old(right, s)
            expect(coming(d, after: s.payDate).first?.gross == s.gross, "\(what): set up as it was saved")
            let changed = d.bringUpToDate(today: opened)
            expect(changed, "\(what): saved again")
            expectRegular(d, after: s.payDate, "\(what), opened")
            expect(d.payroll!.salary == right.payroll!.salary, "\(what): \(d.payroll!.salary)")
            let again = d.bringUpToDate(today: opened)
            expect(!again, "\(what): nothing left to do the next time")
        }
        // The first statement had the bonus: its regular pay is the salary from then. A later one's raise is kept.
        var first = household()
        try file(beside, in: &first)
        first = old(first, beside)
        first.updateJob(0) { p in
            p.statements.append(pay(Day(2026, 11, 30), [("Regular", 320_000)], tax: 70_000, rrsp: 12_800))
            p.salary.append(SalaryStep(from: Day(2026, 11, 30), gross: 320_000))
        }
        _ = first.bringUpToDate(today: opened)
        expect(first.payroll!.salary == [SalaryStep(from: Day(2026, 11, 13), gross: 300_000), SalaryStep(from: Day(2026, 11, 30), gross: 320_000)],
               "\(first.payroll!.salary)")
        // Only a bonus filed: the salary might have been set by hand, for the same day and amount, so it stays.
        var only = household()
        let r = only.rules.first { $0.direction == .income }!
        only.addJob(PayrollProfile(employer: "Maple Widgets", ruleID: r.id, salary: [SalaryStep(from: alone.payDate, gross: alone.gross)], rrspRate: 0.05))
        let set = only.payroll!
        try file(alone, in: &only)
        _ = only.bringUpToDate(today: opened)
        expect(only.payroll!.salary == set.salary && only.payroll!.rrspRate == 0.05, "\(only.payroll!.salary) \(only.payroll!.rrspRate)")
        // A job without one-time pay is left as it is, whatever its figures, and a second job is put right too.
        var two = try filed()
        two.updateJob(0) { $0.rrspRate = 0.07; $0.salary.append(SalaryStep(from: Day(2026, 12, 1), gross: 333_300)) }
        let main = two.payroll!
        _ = two.bringUpToDate(today: opened)
        expect(two.payroll == main, "no one-time pay, nothing changed")
        var second = main
        second.ruleID = nil
        second.statements.append(beside)
        second.salary = [SalaryStep(from: Day(2026, 10, 15), gross: 300_000), SalaryStep(from: beside.payDate, gross: beside.gross)]
        two.addJob(second)
        _ = two.bringUpToDate(today: opened)
        expect(two.payroll == main && two.jobs[1].gross(on: opened) == 300_000, "\(two.jobs[1].salary)")
    }
}

extension OneTimePayChecks: CheckList {
    static var checks: [Check] {
        [
            ("bonusIsNotSalary", { try OneTimePayChecks().bonusIsNotSalary() }),
            ("bonusOnItsOwnBeforeAPayDay", { try OneTimePayChecks().bonusOnItsOwnBeforeAPayDay() }),
            ("bonusDepositNearTheRegularPay", { try OneTimePayChecks().bonusDepositNearTheRegularPay() }),
            ("goesByTheName", { try OneTimePayChecks().goesByTheName() }),
            ("onlyABonus", { try OneTimePayChecks().onlyABonus() }),
            ("bonusAndQPIP", { try OneTimePayChecks().bonusAndQPIP() }),
            ("refiledAsABonus", { try OneTimePayChecks().refiledAsABonus() }),
            ("correctedOnOpening", { try OneTimePayChecks().correctedOnOpening() }),
        ]
    }
}
