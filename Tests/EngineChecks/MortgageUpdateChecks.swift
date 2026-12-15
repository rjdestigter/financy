import Foundation
import FinanceCore

/// update_mortgage (`AssistantMortgageUpdate.swift`): a renewal's balance and rate, a new regular payment from a day on,
/// and extra schedules, changed as the Mortgage screen changes them. Refusals change nothing. Made-up figures on the
/// demo household: $318,642.77 owed as of 1 Dec 2026 at 4.29%, $2,148.60 on the 1st with $310.00 of property tax.
struct MortgageUpdateChecks {
    let today = Day(2026, 12, 10)

    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("update_mortgage", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try call(&copy, args); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }

    /// Renewed at 3.99% with $310,000.00 owed on 5 Dec: held as of the 1st, the payment day before, and the mortgage's
    /// account shows the same (invariant: account balance = −what's owed, same day). Term and renewal date change too.
    func renewal() throws {
        var d = allowed()
        let r = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 3.99, "termName": "5-year fixed, renewed",
                              "renewalDate": "2031-12-01"])
        let m = d.mortgage!
        let account = d.accounts.first { $0.id == m.accountID }!
        expect(m.balance == 31_000_000 && m.balanceDate == Day(2026, 12, 1) && abs(m.annualRate - 0.0399) < 1e-12, "\(m.balance) \(m.balanceDate) \(m.annualRate)")
        expect(account.balance == -m.balance && account.balanceDate == m.balanceDate, "account matches: \(account.balance) \(account.balanceDate)")
        expect(m.termName == "5-year fixed, renewed" && m.renewalDate == Day(2031, 12, 1), "\(m.termName) \(String(describing: m.renewalDate))")
        expect(r.text.contains("balance $310,000.00 as of Dec 5, 2026") && r.text.contains("rate 3.99%") && r.banner != nil, r.text)
    }

    /// A new payment of $2,200.00 starts on the next payment day (1 Jan 2027) and keeps its $310.00 tax part. The same
    /// again changes nothing; $2,250.00 from that same day corrects it in place.
    func newPayment() throws {
        var d = allowed()
        let count = d.mortgage!.payments.count
        let r = try call(&d, ["payment": 2_200.0])
        let p = d.mortgage!.payments.first { $0.from == Day(2027, 1, 1) }
        expect(p?.amount == 220_000 && p?.taxPortion == 31_000 && d.mortgage!.payments.count == count + 1, "\(String(describing: p))")
        expect(r.text.contains("payment $2,200.00 from Jan 1, 2027") && !r.text.contains("310"), r.text)
        let same = try call(&d, ["payment": 2_200.0, "paymentFrom": "2027-01-01"])
        expect(same.banner == nil && same.text.contains("already"), same.text)
        _ = try call(&d, ["payment": 2_250.0, "paymentFrom": "2027-01-01", "propertyTax": 320.0])
        let fixed = d.mortgage!.payments.first { $0.from == Day(2027, 1, 1) }
        expect(fixed?.amount == 225_000 && fixed?.taxPortion == 32_000 && d.mortgage!.payments.count == count + 1, "\(String(describing: fixed))")
    }

    /// A new one-off extra gets the screen's match text; the demo's year-end lump sum, named in other capitals, is
    /// switched off and given a new amount, keeping its own match text and schedule.
    func extras() throws {
        var d = allowed()
        let count = d.mortgage!.extras.count
        _ = try call(&d, ["extra": ["name": "Bonus", "amount": 5_000.0, "frequency": "once", "startDate": "2027-03-15"]])
        let bonus = d.mortgage!.extras.first { $0.name == "Bonus" }
        expect(bonus?.amount == .fixed(500_000) && bonus?.schedule.recurrence == .once(Day(2027, 3, 15)) && bonus?.enabled == true
               && bonus?.matchText == ExtraPaymentPlan.usualMatchText && d.mortgage!.extras.count == count + 1, "\(String(describing: bonus))")
        let was = d.mortgage!.extras.first { $0.name == "Year-end lump sum" }!
        let r = try call(&d, ["extra": ["name": "year-end LUMP SUM", "amount": 3_000.0, "enabled": false]])
        let now = d.mortgage!.extras.first { $0.id == was.id }!
        expect(!now.enabled && now.amount == .fixed(300_000) && now.matchText == was.matchText && now.schedule == was.schedule
               && d.mortgage!.extras.count == count + 1, "\(now)")
        expect(r.text.contains("switched off") && r.text.contains("$3,000.00"), r.text)
    }

    /// A payment that doesn't cover its interest is refused. With a balance it sent, the interest is told; with only a
    /// payment, it isn't, as it would give away the balance the app holds. The app's own payment is named with reading on.
    func interestGuard() throws {
        let d = allowed()
        let only = refusal(d, ["payment": 500.0]) ?? "went through"
        expect(only.contains("doesn't cover it") && !only.contains("of interest in it") && only.contains("Nothing was changed"), only)
        let args: [String: Any] = ["balance": 900_000.0, "asOf": "2026-12-05", "rate": 4.29]
        let withBalance = refusal(d, args) ?? "went through"
        expect(withBalance.contains("of interest in it") && withBalance.contains("a regular payment the app has") && !withBalance.contains("$2,148.60"), withBalance)
        var reading = d
        reading.settings.claudeReads = true
        let told = refusal(reading, args) ?? "went through"
        expect(told.contains("$2,148.60"), told)
    }

    /// Undo puts the data back as it was.
    func undoTakesItBack() throws {
        let before = allowed()
        var d = before
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 3.99, "payment": 2_100.0, "extra": ["name": "Bonus", "amount": 1_000.0]])
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && undo.before == before, "Undo takes it back")
    }

    /// A balance imported as of 3 Dec is older than a statement's as of 5 Dec, though that one is held as of the 1st.
    func midMonthBalance() throws {
        var d = allowed()
        d.mortgage!.balanceDate = Day(2026, 12, 3)
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        expect(d.mortgage!.balance == 31_000_000 && d.mortgage!.balanceDate == Day(2026, 12, 1), "\(d.mortgage!.balance) \(d.mortgage!.balanceDate)")
    }

    /// $310,000.00 known on 5 Dec is held as of the 1st and remembers the 5th: $320,000.00 known on 3 Dec is older and
    /// refused, a correction for the 5th still goes through, and so does a later day.
    func knownDayIsKept() throws {
        var d = allowed()
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        expect(d.mortgage!.balanceDate == Day(2026, 12, 1) && d.mortgage!.balanceKnown == Day(2026, 12, 5), "\(d.mortgage!)")
        let older = refusal(d, ["balance": 320_000.0, "asOf": "2026-12-03"])
        expect(older?.contains("newer balance") == true, older ?? "went through")
        _ = try call(&d, ["balance": 312_000.0, "asOf": "2026-12-05"])
        expect(d.mortgage!.balance == 31_200_000, "a correction for the same day")
        // The Mortgage screen's Balance alone corrects the amount for the day it was known.
        d.setMortgageBalance(31_250_000, known: d.mortgageBalanceKnown(d.mortgage!))
        expect(d.mortgage!.balanceKnown == Day(2026, 12, 5) && refusal(d, ["balance": 320_000.0, "asOf": "2026-12-03"]) != nil,
               "still known on the 5th")
        let later = try call(&d, ["balance": 312_500.0, "asOf": "2026-12-08"])
        expect(later.banner != nil && d.mortgage!.balanceKnown == Day(2026, 12, 8), later.text)
    }

    /// A file without the day goes by the payment day, as before; one dated since by something else goes by that date.
    func knownDayWithoutTheField() throws {
        var d = allowed()
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        let saved = try JSONEncoder().encode(d.mortgage!)
        expect(String(decoding: saved, as: UTF8.self).contains("balanceKnown"), "written when known")
        var old = d
        old.mortgage!.balanceKnown = nil
        let without = try JSONEncoder().encode(old.mortgage!)
        let read = try JSONDecoder().decode(MortgageConfig.self, from: without)
        expect(!String(decoding: without, as: UTF8.self).contains("balanceKnown") && read == old.mortgage!, "absent when not known")
        _ = try call(&old, ["balance": 320_000.0, "asOf": "2026-12-03"])
        expect(old.mortgage!.balance == 32_000_000, "an older file takes the 3rd, as it did")
        var imported = d
        imported.mortgage!.balanceDate = Day(2026, 12, 3)
        expect(imported.mortgageBalanceKnown(imported.mortgage!) == Day(2026, 12, 3), "a stale day is ignored")
    }

    /// A downloaded file's balance for the mortgage's account from 3 Dec doesn't replace $310,000.00 known on 5 Dec; one
    /// from 8 Dec does, and the mortgage then knows the 8th (#365).
    func knownDayAndAFile() throws {
        var d = allowed()
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        let id = d.mortgage!.accountID
        func file(_ day: Int, owed: Cents) -> [ParsedRow] {
            var row = ParsedRow(accountText: "Mortgage", date: Day(2026, 12, day), description: "Interest", amount: -100, balance: -owed)
            row.accountID = id
            return [row]
        }
        _ = Importer.apply(file(3, owed: 32_000_000), fileName: "old.csv", to: &d, today: today)
        expect(d.mortgage!.balance == 31_000_000 && d.account(id)?.balance == -31_000_000, "\(d.mortgage!.balance)")
        _ = Importer.apply(file(8, owed: 30_900_000), fileName: "new.csv", to: &d, today: today)
        expect(d.mortgage!.balance == 30_900_000 && d.mortgageBalanceKnown(d.mortgage!) == Day(2026, 12, 8)
               && d.account(id)?.balance == -30_900_000, "\(d.mortgage!.balance) \(d.mortgage!.balanceDate)")
    }

    /// Balances given in any order: each goes through when it's known on or after the newest that went through, and the
    /// app then knows that day.
    func knownDayInvariant() throws {
        var d = allowed()
        var newest = d.mortgage!.balanceDate
        for (i, n) in [5, 3, 5, 9, 2, 9, 10, 4, 10].enumerated() {
            let day = Day(2026, 12, n)
            let args: [String: Any] = ["balance": Double(310_000 + i * 100), "asOf": String(format: "2026-12-%02d", n)]
            if day >= newest { _ = try call(&d, args); newest = day } else { expect(refusal(d, args) != nil, "\(day) refused") }
            expect(d.mortgageBalanceKnown(d.mortgage!) == newest, "\(day): \(d.mortgageBalanceKnown(d.mortgage!)) not \(newest)")
        }
    }

    /// The same balance twice: the second changes nothing, and the account keeps the time it was set.
    func sameBalanceTwice() throws {
        var d = allowed()
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        let set = d.accounts.first { $0.id == d.mortgage!.accountID }!.balanceSetAt
        let again = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05"])
        expect(again.banner == nil && again.text.contains("already"), again.text)
        expect(d.accounts.first { $0.id == d.mortgage!.accountID }!.balanceSetAt == set, "balanceSetAt kept")
    }

    /// Paid a day early when the 1st is a holiday: the new payment starts on 31 Dec, the day the 1 Jan payment is made,
    /// so that payment is the new amount (invariant: the amount in force on the day paid is the one sent).
    func holidayShift() throws {
        for from: String? in [nil, "2027-01-01"] {
            var d = allowed()
            d.mortgage!.paymentSchedule.shift = .before
            var args: [String: Any] = ["payment": 2_200.0]
            if let from { args["paymentFrom"] = from }
            _ = try call(&d, args)
            let cal = BusinessCalendar(years: 2026...2027, settings: d.settings)
            let jan = d.mortgage!.paymentSchedule.occurrences(from: Day(2026, 12, 15), through: Day(2027, 1, 15), calendar: cal).first { $0.nominal == Day(2027, 1, 1) }
            expect(jan.map { d.mortgage!.payment(on: $0.actual)?.amount == 220_000 } == true, "\(String(describing: from)): \(String(describing: jan)) \(d.mortgage!.payments)")
        }
    }

    /// Renewed at 9% on $310,000.00 with $3,000.00 from the next payment on: the old $2,148.60, already counted in the
    /// balance, isn't held against it.
    func renewalWithNewPayment() throws {
        var d = allowed()
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 9.0, "payment": 3_000.0, "paymentFrom": "2027-01-01"])
        expect(d.mortgage!.annualRate == 0.09 && d.mortgage!.payments.contains { $0.amount == 300_000 }, "\(d.mortgage!.payments)")
    }

    /// A property tax part of $400.00 from 1 Dec: the payment recorded that day is split again with it.
    func recordedPaymentSplitAgain() throws {
        var d = allowed()
        let m = d.mortgage!
        guard let i = d.transactions.firstIndex(where: { $0.ruleID == m.paymentRuleID && $0.date == Day(2026, 12, 1) }) else {
            return expect(false, "the demo recorded the 1 Dec payment")
        }
        expect(d.transactions[i].lines?.contains { abs($0.amount) == 40_000 } != true, "no $400.00 line yet")
        _ = try call(&d, ["payment": 2_148.60, "propertyTax": 400.0, "paymentFrom": "2026-12-01"])
        expect(d.transactions[i].lines?.contains { abs($0.amount) == 40_000 } == true, "split again: \(String(describing: d.transactions[i].lines))")
    }

    /// Two changes from 1 Jan, $2,250.00 then $2,300.00: the payment goes by the last, and so does a correction.
    func sameDayChanges() throws {
        var d = allowed()
        let jan = Day(2027, 1, 1)
        d.mortgage!.payments += [PaymentChange(from: jan, amount: 225_000, taxPortion: 31_000), PaymentChange(from: jan, amount: 230_000, taxPortion: 31_000)]
        let same = try call(&d, ["payment": 2_300.0, "paymentFrom": "2027-01-01"])
        expect(same.banner == nil, same.text)
        _ = try call(&d, ["payment": 2_400.0, "paymentFrom": "2027-01-01"])
        expect(d.mortgage!.payment(on: jan)?.amount == 240_000, "\(d.mortgage!.payments)")
    }

    /// The screen's $2,250.00 from 1 Jan, a holiday paid on 31 Dec, corrected to $2,300.00: February goes by it too.
    func shiftedCorrection() throws {
        var d = allowed()
        d.mortgage!.paymentSchedule.shift = .before
        d.mortgage!.payments.append(PaymentChange(from: Day(2027, 1, 1), amount: 225_000, taxPortion: 31_000))
        _ = try call(&d, ["payment": 2_300.0, "paymentFrom": "2027-01-01"])
        let m = d.mortgage!
        expect(m.payment(on: Day(2026, 12, 31))?.amount == 230_000 && m.payment(on: Day(2027, 2, 1))?.amount == 230_000, "\(m.payments)")
    }

    /// A $500.00 change from 2 Feb, replaced by $2,200.00 from 3 Feb before any payment uses it: a renewal at 3.99% isn't
    /// held against it.
    func unusedChange() throws {
        var d = allowed()
        d.mortgage!.payments += [PaymentChange(from: Day(2027, 2, 2), amount: 50_000, taxPortion: 0), PaymentChange(from: Day(2027, 2, 3), amount: 220_000, taxPortion: 31_000)]
        _ = try call(&d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 3.99])
        expect(d.mortgage!.balance == 31_000_000, "renewed")
    }

    /// Each refusal says why and changes nothing.
    func refusals() throws {
        var d = allowed()
        d.mortgage!.extras.append(ExtraPaymentPlan(name: "Year-end lump sum", amount: .fixed(10_000), schedule: Schedule(.once(Day(2027, 6, 1)), start: Day(2027, 6, 1))))
        var none = allowed()
        none.mortgage = nil
        d.mortgage!.extras.append(ExtraPaymentPlan(name: "Summer", amount: .fixed(20_000), schedule: Schedule(.monthly(.day(15)), start: Day(2027, 6, 15),
                                                                                                     end: .on(Day(2027, 8, 31)))))
        let cases: [(AppData, [String: Any], String)] = [
            (none, ["termName": "5-year"], "No mortgage is set up"),
            (d, ["rate": 3.99], "needs the `balance` and `asOf`"),
            (d, ["balance": 310_000.0], "go together"),
            (d, ["balance": 310_000.0, "asOf": "2026-12-11"], "after today"),
            (d, ["balance": 320_000.0, "asOf": "2026-11-20"], "newer balance"),
            (d, ["balance": 320_000.0, "asOf": "2019-12-01"], "newer balance"),
            (d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 0.1], "doesn't look like a mortgage's"),
            (d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": 30.0], "doesn't look like a mortgage's"),
            (d, ["balance": 310_000.0, "asOf": "2026-12-05", "rate": true], "`rate` should be the yearly rate"),
            (d, ["balance": true, "asOf": "2026-12-05"], "`balance` should be in dollars"),
            (d, ["renewalDate": "2026-11-01"], "comes after the balance's date"),
            (d, ["paymentFrom": "2027-01-01"], "go with `payment`"),
            (d, ["payment": 2_200.0, "paymentFrom": "2026-11-01"], "before the balance's date"),
            (d, ["payment": 2_200.0, "propertyTax": 2_200.0], "less than the payment"),
            (d, ["frequency": "weekly"], "stay as they are"),
            (d, ["payFrom": "High-Interest Savings"], "stay as they are"),
            (d, ["delete": "Year-end lump sum"], "isn't deleted"),
            (d, ["extra": "Bonus"], "should be an object"),
            (d, ["extra": ["amount": 100.0]], "needs a `name`"),
            (d, ["extra": ["name": "Bonus"]], "needs its `amount`"),
            (d, ["extra": ["name": "Bonus", "amount": 100.0, "frequency": "daily"]], "`extra.frequency` should be"),
            (d, ["extra": ["name": "Year-end lump sum", "enabled": false]], "2 extra schedules are called"),
            (d, ["extra": ["name": "Bonus", "amount": 100.0, "enabled": "no"]], "`extra.enabled` should be true or false"),
            (d, ["extra": ["name": "Bonus", "amount": 100.0, "startDate": "2027-03-01", "endDate": "2027-02-01"]], "before its start"),
            (d, ["extra": ["name": "Summer", "frequency": "monthly", "startDate": "2027-09-15"]], "before its new start"),
            (d, ["extra": ["name": "Summer", "frequency": "yearly"]], "give `frequency` with `startDate`")
        ]
        for (data, args, says) in cases {
            let m = refusal(data, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
        // set_up_mortgage reads its rate with the same reader: true isn't 1%.
        let read = (try? AppData.readMortgage(["balance": 300_000.0, "balanceDate": "2026-12-01", "interestRate": true, "payment": 2_000.0,
                                                "frequency": "monthly", "paymentDate": "2026-12-01"], today: today)) == nil
        expect(read, "set_up_mortgage refuses interestRate: true")
    }

    /// The Mortgage screen's Balance and As of (#331): $305,000.00 typed in keeps Dec 1 and shows on the account; Dec 10
    /// picked is held as of Dec 1, the payment day before, with the note saying so; Jan 1 is a payment day, so it stays.
    func screenFields() {
        var d = Demo.make(today: today)
        func account() -> Account { d.accounts.first { $0.id == d.mortgage!.accountID }! }
        expect(d.setMortgageBalance(30_500_000, known: d.mortgage!.balanceDate) == Day(2026, 12, 1), "the balance keeps its day")
        expect(account().balance == -30_500_000 && account().balanceDate == Day(2026, 12, 1), "\(account().balance)")
        expect(d.setMortgageBalance(d.mortgage!.balance, known: Day(2026, 12, 10)) == Day(2026, 12, 1), "held as of Dec 1")
        let note = AppData.mortgageHeldNote(Day(2026, 12, 1))
        expect(note == "Dated Dec 1, 2026, your last payment day. Your balance hasn't changed since then.", note)
        expect(d.setMortgageBalance(d.mortgage!.balance, known: Day(2027, 1, 1)) == Day(2027, 1, 1), "a payment day stays")
        expect(account().balanceDate == Day(2027, 1, 1) && d.mortgage!.balance == 30_500_000, "\(account().balanceDate)")
    }

    /// An extra payment between the regular one and the day picked is in the balance already (Copilot on #354): the
    /// demo's $2,500 lump sum, moved from Sun Dec 20 to Fri Dec 18. $305,000.00 as of Dec 20 is held as of Dec 18, so
    /// the forecast doesn't take the lump sum off again: its first payment is Jan 1, from $305,000.00.
    func extraPaymentIsInTheBalance() {
        var d = Demo.make(today: today)
        expect(d.setMortgageBalance(30_500_000, known: Day(2026, 12, 20)) == Day(2026, 12, 18), "\(d.mortgage!.balanceDate)")
        let rows = MortgageEngine.project(d.mortgage!, calendar: BusinessCalendar(years: 2026...2060)).rows
        expect(rows.first?.date == Day(2027, 1, 1) && rows.first.map { $0.balance + $0.principal } == 30_500_000,
               "\(String(describing: rows.first))")
        // A one-off extra on Sun Dec 20, paid the Friday before: its first payment is before its own start.
        var once = Demo.make(today: today)
        for i in once.mortgage!.extras.indices { once.mortgage!.extras[i].enabled = false }
        once.saveMortgageExtra(ExtraPaymentPlan(name: "One-off", amount: .fixed(100_000),
                                                schedule: Schedule(.once(Day(2026, 12, 20)), shift: .before, start: Day(2026, 12, 20))))
        expect(once.setMortgageBalance(30_500_000, known: Day(2026, 12, 20)) == Day(2026, 12, 18), "\(once.mortgage!.balanceDate)")
        var off = Demo.make(today: today)
        for i in off.mortgage!.extras.indices { off.mortgage!.extras[i].enabled = false }
        expect(off.setMortgageBalance(30_500_000, known: Day(2026, 12, 20)) == Day(2026, 12, 1), "an extra turned off isn't paid")
    }

    /// $305,000.00 owed known on 20 Dec is held as of the 18th, the year-end lump sum's day. Jan 1 still pays the
    /// interest since Dec 1: the same row as from $307,500.00 owed on Dec 1 with the lump sum still to come.
    func heldOnAnExtraPaysTheInterestSinceTheRegular() {
        var held = Demo.make(today: today)
        held.setMortgageBalance(30_500_000, known: Day(2026, 12, 20))
        var before = Demo.make(today: today).mortgage!
        before.balance = 30_750_000
        before.balanceDate = Day(2026, 12, 1)
        let m = held.mortgage!
        let a = firstRegular(m), b = firstRegular(before)
        expect(a?.date == Day(2027, 1, 1) && a?.interest == b?.interest && a?.balance == b?.balance,
               "\(String(describing: a)) vs \(String(describing: b))")
        // 31 days on $305,000.00 and 17 more on the $2,500.00 paid on the 18th: not only the 14 days since.
        expect(a?.interest == Int((m.dailyRate * (30_500_000 * 31 + 250_000 * 17)).rounded()), "\(String(describing: a))")
    }

    /// An extra on the regular payment's day, two in one month, and a balance from the day the loan was made.
    func heldInterestEdges() {
        func mortgage(_ extras: [ExtraPaymentPlan], known: Day) -> MortgageConfig {
            var d = Demo.make(today: today)
            d.mortgage!.extras = extras
            d.setMortgageBalance(30_000_000, known: known)
            return d.mortgage!
        }
        let monthly = ExtraPaymentPlan(name: "With the payment", amount: .fixed(100_000), schedule: Schedule(.monthly(.day(1)),
                                                                                                          start: Day(2026, 1, 1)))
        let same = mortgage([monthly], known: Day(2026, 12, 10))
        expect(same.balanceDate == Day(2026, 12, 1) && same.interestOwedAtBalance(calendar: calendar) == 0, "\(same.balanceDate)")
        expect(firstRegular(same)?.interest == Int((same.dailyRate * 30_000_000 * 31).rounded()), "same day")

        func once(_ day: Day, _ amount: Cents) -> ExtraPaymentPlan {
            ExtraPaymentPlan(name: "Once", amount: .fixed(amount), schedule: Schedule(.once(day), start: day))
        }
        let two = mortgage([once(Day(2026, 12, 8), 100_000), once(Day(2026, 12, 15), 200_000)], known: Day(2026, 12, 16))
        let owed = two.dailyRate * Double(30_000_000 * 14 + 100_000 * 7 + 200_000 * 14)
        expect(two.balanceDate == Day(2026, 12, 15) && abs(two.interestOwedAtBalance(calendar: calendar) - owed) < 0.001,
               "\(two.balanceDate) \(two.interestOwedAtBalance(calendar: calendar)) \(owed)")
        var fromDec1 = two
        fromDec1.balance = 30_300_000
        fromDec1.balanceDate = Day(2026, 12, 1)
        expect(firstRegular(two)?.interest == firstRegular(fromDec1)?.interest, "two extras")

        var made = mortgage([], known: Day(2026, 12, 7))
        made.paymentSchedule = Schedule(.monthly(.day(1)), start: Day(2027, 1, 1))
        made.balanceDate = Day(2026, 12, 7)
        expect(made.interestOwedAtBalance(calendar: calendar) == 0
               && firstRegular(made)?.interest == Int((made.dailyRate * 30_000_000 * 25).rounded()), "made on Dec 7")
    }

    /// Starting the forecast from what's owed on any day gives the same payments after it as starting from Dec 1: each
    /// one's interest and the balance after it, to the cent, whether that day is a regular payment's, an extra's or neither.
    /// The demo's, with a mid-month extra too, and a small one whose last extra is short of what's owed plus interest:
    /// it pays the interest, so a balance after it owes none from before it.
    func heldInterestInvariant() {
        var m = Demo.make(today: today).mortgage!
        m.extras.append(ExtraPaymentPlan(name: "Mid-month", amount: .fixed(50_000),
                                         schedule: Schedule(.monthly(.day(15)), shift: .before, start: Day(2027, 1, 1))))
        restartsMatch(m, days: 480)
        let small = MortgageChecks()
        restartsMatch(small.household(owed: 500_000, payment: 100_000, tax: 10_000,
                                      extras: [small.extra("Some", 300_000, on: [Day(2027, 2, 10)]),
                                               small.extra("Most", 22_900, on: [Day(2027, 3, 20)])]).config, days: 120)
    }

    func restartsMatch(_ m: MortgageConfig, days: Int) {
        let all = MortgageEngine.project(m, calendar: calendar).rows
        for offset in 0...days {
            let day = m.balanceDate.adding(days: offset)
            var from = m
            from.balance = all.last { $0.date <= day }?.balance ?? m.balance
            from.balanceDate = day
            let want = all.filter { $0.date > day }.prefix(12), got = MortgageEngine.project(from, calendar: calendar).rows.prefix(12)
            let same = want.count == got.count && zip(want, got).allSatisfy {
                $0.date == $1.date && $0.kind == $1.kind && abs($0.interest - $1.interest) <= 1 && abs($0.balance - $1.balance) <= 1
            }
            expect(same, "from \(day): \(String(describing: want.first)) vs \(String(describing: got.first))")
        }
    }

    var calendar: BusinessCalendar { BusinessCalendar(years: 2025...2060) }
    func firstRegular(_ m: MortgageConfig) -> MortgageRow? {
        MortgageEngine.project(m, calendar: calendar).rows.first { $0.kind == .regular }
    }

    /// For any amount and day picked: the account shows what's owed on the mortgage's day, that day is never after the
    /// one picked, and picking the day it was held as of keeps it there.
    func screenFieldsAgree() {
        var d = Demo.make(today: today)
        for (i, offset) in stride(from: -40, through: 120, by: 7).enumerated() {
            let picked = today.adding(days: offset), owed = Cents(31_000_000 - i * 12_345)
            guard let held = d.setMortgageBalance(owed, known: picked) else { return expect(false, "a mortgage") }
            let m = d.mortgage!, a = d.accounts.first { $0.id == m.accountID }!
            expect(a.balance == -owed && a.balanceDate == held && m.balance == owed && m.balanceDate == held && held <= picked,
                   "\(picked): \(held) \(a.balance) \(a.balanceDate)")
            expect(d.setMortgageBalance(owed, known: held) == held, "\(held) is its own payment day")
        }
    }

    // MARK: - One-time extra payments

    func extra(_ d: AppData, _ name: String) -> ExtraPaymentPlan? { d.mortgage!.extras.first { $0.name == name } }
    func extraRows(_ d: AppData) -> [MortgageRow] {
        MortgageEngine.project(d.mortgage!, calendar: BusinessCalendar(years: 2026...2060, settings: d.settings)).rows.filter { $0.kind == .extra }
    }

    /// A one-time extra of $1,500.00 today, Thu 10 Dec, without a name: named by its day, and a second one that day gets
    /// a number rather than changing the first. With a name, it's called that. Each is on the forecast, from chequing
    /// to the mortgage, and the payoff takes the whole amount off what's owed (invariant: payment = principal).
    func oneTimeToday() throws {
        var d = allowed()
        _ = try call(&d, ["extra": ["amount": 1_500.0, "frequency": "once", "startDate": "2026-12-10"]])
        let first = extra(d, "Extra payment, Dec 10, 2026")
        expect(first?.amount == .fixed(150_000) && first?.schedule.recurrence == .once(today) && first?.enabled == true
               && first?.matchText == ExtraPaymentPlan.usualMatchText, "\(d.mortgage!.extras.map(\.name))")
        _ = try call(&d, ["extra": ["amount": 500.0, "frequency": "once", "startDate": "2026-12-10"]])
        expect(first == extra(d, "Extra payment, Dec 10, 2026") && extra(d, "Extra payment, Dec 10, 2026 (2)")?.amount == .fixed(50_000),
               "\(d.mortgage!.extras.map(\.name))")
        _ = try call(&d, ["extra": ["name": "Bonus", "amount": 250.0, "frequency": "once", "startDate": "2026-12-10"]])
        expect(extra(d, "Bonus")?.schedule.recurrence == .once(today), "\(d.mortgage!.extras.map(\.name))")

        // Chequing's balance is as of today, so today's payments show as in it, as any extra's would.
        let p = ProjectionEngine.project(d, today: today, months: 1)
        let due = (p.items + p.inBalance).filter {
            if case .mortgageExtra = $0.source { $0.date == today } else { false }
        }
        expect(due.map(\.amount).sorted() == [-150_000, -50_000, -25_000] && due.allSatisfy {
            $0.accountID == d.mortgage!.payFromAccountID && $0.toAccountID == d.mortgage!.accountID
        }, "\(due.map { "\($0.date) \($0.amount)" })")
        let rows = extraRows(d).filter { $0.date == today }
        expect(rows.map(\.payment).sorted() == [25_000, 50_000, 150_000] && rows.allSatisfy { $0.principal == $0.payment && $0.interest == 0 },
               "\(rows.map { "\($0.payment) \($0.principal)" })")
    }

    /// A one-time extra the bank took today matches the payment when the statement comes in.
    func oneTimeMatchesTheBank() throws {
        var d = allowed()
        _ = try call(&d, ["extra": ["amount": 1_500.0, "frequency": "once", "startDate": "2026-12-10"]])
        let plan = extra(d, "Extra payment, Dec 10, 2026")!
        var row = ParsedRow(accountText: "Chequing", date: today, description: "MTG PREPAYMENT", amount: -150_000, balance: nil)
        row.accountID = d.mortgage!.payFromAccountID
        _ = Importer.apply([row], fileName: "dec.csv", to: &d, today: today)
        let t = d.transactions.first { $0.date == today && $0.amount == -150_000 }
        expect(t?.ruleID == plan.id && t?.fulfills == today, "\(String(describing: t))")
    }

    /// Earlier days: on Mon 7 Dec, after the balance's day (the 1st), it comes off what's owed; on 20 Nov, before it,
    /// the balance already counts it, so the payoff stays the same, and the answer says so.
    func oneTimeInThePast() throws {
        var d = allowed()
        func seen(_ d: AppData) -> [String] { extraRows(d).map { "\($0.date) \($0.principal)" } }
        let before = seen(d)
        let r = try call(&d, ["extra": ["amount": 1_000.0, "frequency": "once", "startDate": "2026-11-20"]])
        expect(extra(d, "Extra payment, Nov 20, 2026")?.schedule.recurrence == .once(Day(2026, 11, 20)) && seen(d) == before
               && r.text.contains("already counts it"), r.text)
        let r2 = try call(&d, ["extra": ["amount": 1_000.0, "frequency": "once", "startDate": "2026-12-07"]])
        let dec7 = extraRows(d).filter { $0.date == Day(2026, 12, 7) }
        expect(dec7.map(\.principal) == [100_000] && !r2.text.contains("already counts it"), "\(dec7.map(\.principal)) \(r2.text)")
    }

    /// What the answer and the banner say for a new one-time extra, a new repeating one, and a change with others.
    func oneTimeWording() throws {
        var d = allowed()
        let r = try call(&d, ["extra": ["amount": 1_500.0, "frequency": "once", "startDate": "2026-12-10"]])
        expect(r.text == "Added a one-time extra payment of $1,500.00 on Thu Dec 10, 2026, straight to principal, called “Extra payment, Dec 10, 2026”."
               + " The Mortgage screen and the forecast go by it now.", r.text)
        expect(r.banner == "added a one-time extra payment of $1,500.00 on Thu Dec 10, 2026, straight to principal, called “Extra payment, Dec 10, 2026”.",
               r.banner ?? "no banner")
        let monthly = try call(&d, ["extra": ["name": "Monthly top-up", "amount": 200.0, "startDate": "2027-01-15"]])
        expect(monthly.text.hasPrefix("Added an extra payment of $200.00 monthly from Fri Jan 15, 2027, straight to principal"), monthly.text)
        let both = try call(&d, ["termName": "5-year fixed, renewed", "extra": ["amount": 100.0, "frequency": "once", "startDate": "2027-02-01"]])
        expect(both.text.hasPrefix("Changed the mortgage: term “5-year fixed, renewed”, added a one-time extra payment of $100.00"), both.text)
        // Sun Dec 20 is paid Fri Dec 18; with the balance as of the 18th, it already counts it (Copilot on #455).
        var later = allowed()
        later.mortgage!.balanceDate = Day(2026, 12, 18)
        let sunday = try call(&later, ["extra": ["amount": 100.0, "frequency": "once", "startDate": "2026-12-20"]])
        expect(sunday.text.hasPrefix("Added a one-time extra payment of $100.00 on Fri Dec 18, 2026 (the business day before Sun Dec 20),")
               && sunday.text.contains("called “Extra payment, Dec 20, 2026”; the balance, as of Dec 18, 2026, already counts it"), sunday.text)
        // Days off from Dec 15 to 23: a one-time Dec 23 is paid Mon Dec 14, more than a week before (Copilot on #455).
        var off = allowed()
        off.settings.extraDaysOff = (15...23).map { Day(2026, 12, $0) }
        off.mortgage!.balanceDate = Day(2026, 12, 14)
        let long = try call(&off, ["extra": ["amount": 100.0, "frequency": "once", "startDate": "2026-12-23"]])
        expect(long.text.contains("on Mon Dec 14, 2026 (the business day before Wed Dec 23)") && long.text.contains("already counts it"), long.text)
        let unnamed = refusal(d, ["extra": ["amount": 100.0, "frequency": "monthly"]]) ?? "went through"
        expect(unnamed.contains("needs a `name`, unless it's a one-time extra payment"), unnamed)
    }

    /// The tool listing says plainly that `extra` takes a one-time payment.
    func listingSaysOneTime() {
        let tool = AssistantTools.list.first { $0["name"] as? String == "update_mortgage" }!
        let schema = tool["inputSchema"] as! [String: Any]
        let extra = (schema["properties"] as! [String: Any])["extra"] as! [String: Any]
        let fields = extra["properties"] as! [String: Any]
        expect((tool["description"] as! String).contains("one-time extra payment") && (extra["description"] as! String).contains("one-time")
               && ((fields["frequency"] as! [String: Any])["description"] as! String).contains("\"once\" for a one-time")
               && extra["required"] == nil, "\(tool["description"]!)")
    }

    /// get_finance_context lists the extras by name, with how often and when, and no amounts: the demo's yearly lump sum
    /// (next on Fri 18 Dec, as the 20th is a Sunday) and a one-time one just added.
    func contextListsExtras() throws {
        var d = allowed()
        _ = try call(&d, ["extra": ["amount": 1_500.0, "frequency": "once", "startDate": "2026-12-10"]])
        let text = try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text
        let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
        let extras = (json["mortgage"] as? [String: Any])?["extraPayments"] as? [[String: Any]] ?? []
        let lump = extras.first { $0["name"] as? String == "Year-end lump sum" }
        let once = extras.first { $0["name"] as? String == "Extra payment, Dec 10, 2026" }
        expect(lump?["frequency"] as? String == "yearly" && lump?["nextDue"] as? String == "2026-12-18" && lump?["enabled"] as? Bool == true
               && once?["frequency"] as? String == "once" && once?["date"] as? String == "2026-12-10"
               && extras.allSatisfy { $0["amount"] == nil }, "\(extras)")
        var none = d
        none.mortgage = nil
        let plain = try none.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text
        let without = try JSONSerialization.jsonObject(with: Data(plain.utf8)) as! [String: Any]
        expect(without["mortgage"] == nil, "no mortgage, no list")
    }
}

extension MortgageUpdateChecks: CheckList {
    static var checks: [Check] {
        [
            ("renewal", { try MortgageUpdateChecks().renewal() }),
            ("newPayment", { try MortgageUpdateChecks().newPayment() }),
            ("extras", { try MortgageUpdateChecks().extras() }),
            ("interestGuard", { try MortgageUpdateChecks().interestGuard() }),
            ("undoTakesItBack", { try MortgageUpdateChecks().undoTakesItBack() }),
            ("refusals", { try MortgageUpdateChecks().refusals() }),
            ("unusedChange", { try MortgageUpdateChecks().unusedChange() }),
            ("shiftedCorrection", { try MortgageUpdateChecks().shiftedCorrection() }),
            ("sameDayChanges", { try MortgageUpdateChecks().sameDayChanges() }),
            ("recordedPaymentSplitAgain", { try MortgageUpdateChecks().recordedPaymentSplitAgain() }),
            ("renewalWithNewPayment", { try MortgageUpdateChecks().renewalWithNewPayment() }),
            ("holidayShift", { try MortgageUpdateChecks().holidayShift() }),
            ("sameBalanceTwice", { try MortgageUpdateChecks().sameBalanceTwice() }),
            ("midMonthBalance", { try MortgageUpdateChecks().midMonthBalance() }),
            ("screenFields", { MortgageUpdateChecks().screenFields() }),
            ("screenFieldsAgree", { MortgageUpdateChecks().screenFieldsAgree() }),
            ("extraPaymentIsInTheBalance", { MortgageUpdateChecks().extraPaymentIsInTheBalance() }),
            ("knownDayIsKept", { try MortgageUpdateChecks().knownDayIsKept() }),
            ("knownDayWithoutTheField", { try MortgageUpdateChecks().knownDayWithoutTheField() }),
            ("knownDayInvariant", { try MortgageUpdateChecks().knownDayInvariant() }),
            ("knownDayAndAFile", { try MortgageUpdateChecks().knownDayAndAFile() }),
            ("heldOnAnExtraPaysTheInterestSinceTheRegular", { MortgageUpdateChecks().heldOnAnExtraPaysTheInterestSinceTheRegular() }),
            ("heldInterestEdges", { MortgageUpdateChecks().heldInterestEdges() }),
            ("heldInterestInvariant", { MortgageUpdateChecks().heldInterestInvariant() }),
            ("oneTimeToday", { try MortgageUpdateChecks().oneTimeToday() }),
            ("oneTimeMatchesTheBank", { try MortgageUpdateChecks().oneTimeMatchesTheBank() }),
            ("oneTimeInThePast", { try MortgageUpdateChecks().oneTimeInThePast() }),
            ("oneTimeWording", { try MortgageUpdateChecks().oneTimeWording() }),
            ("listingSaysOneTime", { MortgageUpdateChecks().listingSaysOneTime() }),
            ("contextListsExtras", { try MortgageUpdateChecks().contextListsExtras() }),
        ]
    }
}
