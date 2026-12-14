import Foundation
import FinanceCore

/// record_raise (`AssistantRaise.swift`): a raise an assistant records before a statement shows it, as a gross a pay,
/// a salary or a percent, and the raise each year. Made-up figures on the demo household: Prairie Ridge Engineering,
/// 24 pays a year at $3,958.33, statements through yesterday, 2.5% each January.
struct RaiseToolChecks {
    let today = Day(2026, 12, 7)
    let april = Day(2027, 4, 1)
    let employer = "Prairie Ridge Engineering"

    func allowed(reads: Bool = false) -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeActs = true
        if reads { d.settings.claudeReads = true }
        return d
    }
    func call(_ d: inout AppData, _ args: [String: Any]) throws -> AssistantResult {
        try d.runAssistantTool("record_raise", args, today: today, documents: nil)
    }
    func refusal(_ d: AppData, _ args: [String: Any]) -> String? {
        var copy = d
        do { _ = try copy.runAssistantTool("record_raise", args, today: today, documents: nil); return nil } catch {
            expect(copy == d, "refused but changed something: \(args)")
            return error.localizedDescription
        }
    }
    /// Only the job's salary and raises changed: everything else is as it was.
    func onlyTheJob(_ before: AppData, _ after: AppData) {
        var back = after
        back.payroll = before.payroll
        expect(back == before, "only the job changed")
    }

    /// $4,100 a pay from 1 Apr 2027: recorded, forecast from that day, and yearly raises said to go on after it.
    func grossFromADate() throws {
        let before = allowed()
        var d = before
        let r = try call(&d, ["from": "2027-04-01", "gross": 4_100])
        expect(d.payroll!.raises == [SalaryStep(from: april, gross: 410_000)], "recorded: \(d.payroll!.raises)")
        expect(d.payroll!.forecastGross(on: Day(2027, 4, 15)) == 410_000 && d.payroll!.forecastGross(on: Day(2028, 1, 15)) == 420_250,
               "from that day, then 2.5% the next January: \(d.payroll!.forecastGross(on: Day(2028, 1, 15)))")
        expect(r.text.contains("$4,100.00 a pay before tax, from Apr 1, 2027") && r.text.contains("next in Jan 2028"), r.text)
        expect(r.text.components(separatedBy: "$").count == 2, "with reading off, only the amount sent: \(r.text)")
        expect(r.banner == "recorded a raise for \(employer): $4,100.00 a pay from Apr 1, 2027.", r.banner ?? "no banner")
        onlyTheJob(before, d)
    }

    /// $98,400 a year over 24 pays is $4,100 a pay; 3% more than $3,958.33 is $4,077.08, said only with reading on.
    func salaryAndPercent() throws {
        var d = allowed()
        let r = try call(&d, ["from": "2027-04-01", "annualSalary": 98_400])
        expect(d.payroll!.raises.last?.gross == 410_000 && r.text.contains("$98,400.00 a year over 24 pays is $4,100.00 a pay"), r.text)

        var off = allowed()
        let p = try call(&off, ["from": "2027-04-01", "percent": 3])
        expect(off.payroll!.raises.last?.gross == 407_708, "3% more: \(off.payroll!.raises)")
        expect(p.text.contains("3% more than the pay before, from Apr 1, 2027") && !p.text.contains("$"),
               "the pay before isn't given away: \(p.text)")
        expect(p.banner?.contains("$4,077.08") == true, "the banner says it: \(p.banner ?? "")")
        var on = allowed(reads: true)
        expect(try call(&on, ["from": "2027-04-01", "percent": 3]).text.contains("$4,077.08 a pay"), "said with reading on")

        var cut = allowed()
        let c = try call(&cut, ["from": "2027-04-01", "percent": -5])
        expect(cut.payroll!.raises.last?.gross == 376_041 && c.text.contains("pay cut") && c.text.contains("a cut of 5%"), c.text)
    }

    /// A raise from a day that already has one replaces it, the old amount said only with reading on; the same one
    /// again changes nothing.
    func replacesTheSameDay() throws {
        for reads in [false, true] {
            var d = allowed(reads: reads)
            _ = try call(&d, ["from": "2027-04-01", "gross": 4_100])
            let r = try call(&d, ["from": "2027-04-01", "gross": 4_200])
            expect(d.payroll!.raises == [SalaryStep(from: april, gross: 420_000)], "replaced: \(d.payroll!.raises)")
            expect(r.text.contains("replaces the raise already recorded from that day") && r.text.contains("$4,100.00") == reads, r.text)
            let again = d
            let same = try call(&d, ["from": "2027-04-01", "gross": 4_200])
            expect(d == again && same.banner == nil && same.text.contains("already recorded") && same.text.contains("Nothing changed"),
                   same.text)
        }
    }

    /// The raise each year and its month, stored as the Pay screen stores them; with a raise in one call, one change.
    func yearly() throws {
        var d = allowed()
        let r = try call(&d, ["yearly": 3, "month": 4])
        expect(d.payroll!.yearlyRaise == 0.03 && d.payroll!.raiseMonth == 4 && r.text.contains("3% each year in Apr"), r.text)
        _ = try call(&d, ["month": 1])
        expect(d.payroll!.raiseMonth == nil && d.payroll!.yearlyRaise == 0.03, "January stored as nil, the rate kept")
        let off = try call(&d, ["yearly": 0])
        expect(d.payroll!.yearlyRaise == nil && off.text.contains("no raise each year"), off.text)

        let before = allowed()
        var both = before
        let b = try call(&both, ["from": "2027-03-01", "percent": 4, "yearly": 2, "month": 3])
        expect(both.payroll!.raises.count == 1 && both.payroll!.yearlyRaise == 0.02 && both.payroll!.raiseMonth == 3, "both parts")
        expect(b.banner?.contains("; set \(employer)'s raise to 2% each year in Mar") == true, b.banner ?? "")
        let undo = DataUndo(before: before, after: both)
        expect(undo.isSafe(on: both) && undo.before == before, "one Undo takes back both")
    }

    /// Review of #338: two jobs of one name are refused; the next yearly raise counts from when the job starts; a month
    /// alone doesn't give the rate away with reading off; and a yearly raise past 20% is refused.
    func reviewCases() throws {
        var two = allowed()
        two.addJob(PayrollProfile(employer: employer, salary: [SalaryStep(from: Day(2026, 1, 1), gross: 50_000)]))
        let m = refusal(two, ["job": employer, "from": "2027-04-01", "gross": 4_100]) ?? "went through"
        expect(m.contains("2 jobs are called") && m.contains("Nothing was changed"), m)

        var later = allowed()
        let pay = later.rules.firstIndex { $0.id == later.payroll!.ruleID }!
        later.rules[pay].schedule.start = Day(2030, 9, 1)
        let r = try call(&later, ["from": "2027-04-01", "gross": 4_100])
        expect(r.text.contains("next in Jan 2031") && later.payroll!.nextYearlyRaise(after: april) == Day(2028, 1, 1), r.text)

        var off = allowed()
        let month = try call(&off, ["month": 4])
        expect(!month.text.contains("%") && month.text.contains("a raise each year in Apr") && month.banner?.contains("2.5%") == true,
               month.text)
        var on = allowed(reads: true)
        expect(try call(&on, ["month": 4]).text.contains("2.5% each year in Apr"), "said with reading on")
        expect(refusal(allowed(), ["yearly": 21])?.contains("from 0 to 20%") == true, "past 20%")
        // Second review: JSON's true and false aren't numbers.
        for (args, says) in [(["from": "2027-04-01", "percent": true], "should be a number"), (["yearly": false], "should be a percent"),
                             (["yearly": 2, "month": true], "1 to 12")] as [([String: Any], String)] {
            let m = refusal(allowed(), args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
    }

    func refusals() throws {
        let d = allowed()
        func refused(_ data: AppData, _ args: [String: Any], _ says: String) {
            let m = refusal(data, args) ?? "went through"
            expect(m.contains(says) && m.contains("Nothing was changed"), "\(args): \(m)")
        }
        let raise: [String: Any] = ["from": "2027-04-01", "gross": 4_100]
        var none = d; none.payroll = nil
        refused(none, raise, "no job in the app")
        var two = d
        two.addJob(PayrollProfile(employer: "Lakeside Tutoring", salary: [SalaryStep(from: Day(2026, 1, 1), gross: 50_000)]))
        refused(two, raise, "Lakeside Tutoring")
        refused(d, raise.merging(["job": "Northwind"]) { $1 }, "No job is called")
        refused(d, ["from": "2027-04-01", "gross": 4_100, "percent": 3], "not 2")
        refused(d, [:], "It needs the raise")
        refused(d, ["gross": 4_100], "It needs `from`")
        refused(d, ["from": "2027-4-1", "gross": 4_100], "a date like")
        refused(d, ["from": d.payroll!.salaryKnownOn!.description, "gross": 4_100], "already says the pay then")
        refused(d, ["from": "2077-04-01", "gross": 4_100], "more than 50 years")
        refused(d, ["from": "2027-04-01", "gross": 0], "Removing a raise is done on the Pay screen")
        refused(d, ["from": "2027-04-01", "gross": 10_000_001], "isn't forecast")
        refused(d, ["from": "2027-04-01", "percent": 0], "0% changes nothing")
        refused(d, ["from": "2027-04-01", "percent": -100], "A cut of all the pay")
        refused(d, ["from": "2027-04-01", "percent": "three"], "should be a number")
        refused(d, ["yearly": -1], "from 0 to 20%")
        refused(d, ["yearly": 21], "from 0 to 20%")
        refused(d, ["month": 13], "1 to 12")
        refused(d, ["yearly": 2, "month": 2.5], "1 to 12")
        refused(d, ["yearly": 0, "month": 4], "no yearly raise")
        // A refused part refuses the whole call: the raise isn't recorded either.
        refused(d, ["from": "2027-04-01", "gross": 4_100, "yearly": 101], "from 0 to 20%")
        var unpaid = d
        unpaid.payroll = PayrollProfile(employer: employer)
        refused(unpaid, raise, "no gross a pay yet")
        var bonus = d
        var s = PayStatement(payDate: Day(2026, 12, 15), items: [PayItem(name: "Bonus", kind: .earning, amount: 420_000),
                                                                 PayItem(name: "Income tax", kind: .incomeTax, amount: 120_000)], net: 0)
        s.net = s.computedNet
        _ = try bonus.filePayStatement(s, employer: employer)
        refused(bonus, ["from": "2026-12-15", "gross": 4_200], "bonus pay is this much")
    }

    /// Undo puts the job back as it was.
    func undo() throws {
        let before = allowed()
        var d = before
        _ = try call(&d, ["from": "2027-04-01", "gross": 4_100])
        let undo = DataUndo(before: before, after: d)
        expect(undo.isSafe(on: d) && undo.before.payroll == before.payroll && undo.before.payroll?.raises.isEmpty == true,
               "Undo takes it back")
    }
}

extension RaiseToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("grossFromADate", { try RaiseToolChecks().grossFromADate() }),
            ("salaryAndPercent", { try RaiseToolChecks().salaryAndPercent() }),
            ("replacesTheSameDay", { try RaiseToolChecks().replacesTheSameDay() }),
            ("yearly", { try RaiseToolChecks().yearly() }),
            ("refusals", { try RaiseToolChecks().refusals() }),
            ("reviewCases", { try RaiseToolChecks().reviewCases() }),
            ("undo", { try RaiseToolChecks().undo() }),
        ]
    }
}
