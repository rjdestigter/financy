import Foundation
import FinanceCore

/// get_pay: the Pay screen's figures for an assistant, only with reading on, and in the history.
struct PayToolChecks {
    let today = Day(2026, 12, 5)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }
    func ask(_ d: inout AppData, on day: Day? = nil) throws -> [String: Any] {
        object(try d.runAssistantTool("get_pay", [:], today: day ?? today, documents: nil).text)
    }
    func firstJob(_ o: [String: Any]) -> [String: Any] { (o["jobs"] as? [[String: Any]])?.first ?? [:] }

    /// The schedule, the gross, the next pays and the newest statement are the screen's, from the same coming pays
    /// and statements. Nothing changes.
    func matchesTheScreen() throws {
        var d = allowed()
        let before = d
        let r = try d.runAssistantTool("get_pay", [:], today: today, documents: nil)
        expect(d == before, "changed nothing")
        expect(r.looked == "your pay" && r.banner == nil, "\(r.looked ?? "-")")
        let job = firstJob(object(r.text)), p = d.payroll!
        expect(job["employer"] as? String == "Prairie Ridge Engineering" && job["pensionPlan"] as? String == "CPP"
               && job["workedOutFrom"] as? String == "its pay statements", "\(job["employer"] ?? "-")")

        let schedule = job["paySchedule"] as? [String: Any] ?? [:]
        let rule = d.rule(p.ruleID)!
        expect(schedule["paysAYear"] as? Int == 24 && schedule["depositedBy"] as? String == rule.name
               && schedule["into"] as? String == d.account(rule.accountID)?.name
               && (schedule["howOften"] as? String ?? "").hasPrefix("twice a month, the 15th and the last business day.")
               && (schedule["howOften"] as? String ?? "").contains("business day before") && schedule["startsOn"] == nil, "\(schedule)")

        let coming = d.comingPays(of: p, today: today)
        expect(cents(job["grossAPay"]) == 395_833 && coming.first?.pay.gross == 395_833
               && cents(job["grossAYear"]) == 395_833 * 24, "gross \(job["grossAPay"] ?? "-")")
        let rows = job["nextPays"] as? [[String: Any]] ?? []
        let screen = Array(coming.prefix(10))
        expect(rows.count == 10 && rows.map { $0["date"] as? String ?? "" } == screen.map(\.pay.payDate.description)
               && rows.first?["date"] as? String == "2026-12-15", "\(rows.map { $0["date"] ?? "" })")
        expect(rows.map { cents($0["net"]) ?? -1 } == screen.map(\.pay.net)
               && rows.map { cents($0["incomeTax"]) ?? -1 } == screen.map { $0.pay.total(.incomeTax) }
               && rows.map { cents($0["pension"]) ?? -1 } == screen.map(\.pay.pension)
               && rows.map { cents($0["other"]) ?? -1 } == screen.map(\.pay.otherDeductions), "next pays' figures")
        expect(rows.map { $0["note"] as? String } == screen.map(\.note)
               && rows.contains { ($0["note"] as? String ?? "").hasPrefix("New year") }, "\(rows.map { $0["note"] ?? "-" })")

        let newest = p.statements.max { $0.payDate < $1.payDate }!
        let s = job["latestStatement"] as? [String: Any] ?? [:]
        expect(s["payDate"] as? String == "2026-11-30" && newest.payDate == Day(2026, 11, 30)
               && s["periodFrom"] as? String == "2026-11-16" && s["periodTo"] as? String == "2026-11-30", "\(s["payDate"] ?? "-")")
        expect(cents(s["gross"]) == newest.gross && cents(s["net"]) == newest.net && cents(s["takenOff"]) == newest.deductions
               && cents(s["incomeTax"]) == newest.total(.incomeTax) && cents(s["taxableBenefits"]) == newest.benefits
               && newest.gross == 395_833, "\(s)")
        let lines = s["lines"] as? [[String: Any]] ?? []
        expect(lines.map { $0["name"] as? String ?? "" } == newest.shownItems.map(\.name)
               && lines.map { cents($0["amount"]) ?? -1 } == newest.shownItems.map(\.amount)
               && lines.contains { $0["name"] as? String == "Group RRSP" && $0["kind"] as? String == "RRSP" }, "\(lines)")

        let thisYear = p.statements.filter { $0.payDate.year == 2026 }
        let deposited = job["depositedThisYear"] as? [String: Any] ?? [:]
        expect(deposited["statements"] as? Int == thisYear.count && thisYear.count == 22
               && cents(deposited["total"]) == thisYear.reduce(0) { $0 + $1.net }, "\(deposited)")
        let rrsp = job["rrspFromEachPay"] as? [String: Any] ?? [:]
        expect((rrsp["yoursPercent"] as? NSNumber)?.doubleValue == 4 && (rrsp["employerMatchPercent"] as? NSNumber)?.doubleValue == 4,
               "\(rrsp)")
        // The demo's raise each year, 2.5% in January, and the first coming pay with it.
        let raises = job["raises"] as? [String: Any] ?? [:], yearly = raises["eachYear"] as? [String: Any] ?? [:]
        let next = raises["nextInForecast"] as? [String: Any] ?? [:]
        let raised = coming.first { $0.pay.regularGross > 395_833 }!
        expect((yearly["percent"] as? NSNumber)?.doubleValue == 2.5 && yearly["month"] as? Int == 1 && raises["recorded"] == nil
               && next["date"] as? String == "2027-01-15" && raised.pay.payDate == Day(2027, 1, 15)
               && cents(next["grossAPay"]) == 405_729 && raised.pay.regularGross == 405_729, "\(raises)")
    }

    /// Money is conserved in the answer: each pay's net is its gross less what's taken off, and a statement's lines
    /// add up to its gross and what's taken off.
    func partsAddUp() throws {
        var d = allowed()
        let job = firstJob(try ask(&d))
        let s = job["latestStatement"] as? [String: Any] ?? [:]
        for r in (job["nextPays"] as? [[String: Any]] ?? []) + [s] {
            let off = ["incomeTax", "pension", "ei", "other"].reduce(0) { $0 + (cents(r[$1]) ?? 0) }
            expect(cents(r["gross"]).map { $0 - off } == cents(r["net"]), "\(r["date"] ?? r["payDate"] ?? "-")")
        }
        let lines = s["lines"] as? [[String: Any]] ?? []
        func sum(_ kinds: Set<String>) -> Cents {
            lines.filter { kinds.contains($0["kind"] as? String ?? "") }.reduce(0) { $0 + (cents($1["amount"]) ?? 0) }
        }
        let takenOff = Set(PayItemKind.allCases.filter(\.isDeduction).map(\.label))
        expect(sum(["Pay"]) == cents(s["gross"]) && sum(takenOff) == cents(s["takenOff"])
               && sum(["Taxable benefit"]) == cents(s["taxableBenefits"]), "\(lines)")
        expect(cents(s["gross"]).map { $0 - sum(takenOff) } == cents(s["net"]), "net")
    }

    /// A raise recorded after the newest statement is listed with how much more it is, and the forecast's first pay
    /// at it; the raise expected each year is listed with its month.
    func raiseRecorded() throws {
        var d = allowed()
        expect(d.payroll!.recordRaise(from: Day(2027, 3, 1), gross: 420_000), "recorded")
        d.payroll!.yearlyRaise = 0.025
        d.payroll!.raiseMonth = 4
        let raises = firstJob(try ask(&d))["raises"] as? [String: Any] ?? [:]
        let recorded = (raises["recorded"] as? [[String: Any]])?.first ?? [:]
        expect((raises["recorded"] as? [Any])?.count == 1 && recorded["from"] as? String == "2027-03-01"
               && cents(recorded["grossAPay"]) == 420_000 && (recorded["percentMore"] as? NSNumber)?.doubleValue == 6.1, "\(recorded)")
        let yearly = raises["eachYear"] as? [String: Any] ?? [:]
        expect((yearly["percent"] as? NSNumber)?.doubleValue == 2.5 && yearly["month"] as? Int == 4, "\(yearly)")
        let first = d.comingPays(of: d.payroll!, today: today).first { $0.pay.payDate >= Day(2027, 3, 1) }!
        let next = raises["nextInForecast"] as? [String: Any] ?? [:]
        expect(next["date"] as? String == first.pay.payDate.description && first.pay.payDate == Day(2027, 3, 15)
               && cents(next["grossAPay"]) == 420_000 && raises["note"] == nil, "\(next)")
    }

    /// The next raise is against the pay before it: on the first coming pay of a job without statements, and not
    /// again for a raise the forecast has already paid before today.
    func nextRaiseAgainstThePayBefore() throws {
        var d = allowed()
        d.payroll!.statements = []
        d.payroll!.yearlyRaise = nil
        d.payroll!.salary = [SalaryStep(from: Day(2025, 1, 1), gross: 400_000)]
        expect(d.payroll!.recordRaise(from: Day(2026, 12, 10), gross: 420_000), "recorded")
        var next = (firstJob(try ask(&d))["raises"] as? [String: Any])?["nextInForecast"] as? [String: Any] ?? [:]
        expect(next["date"] as? String == "2026-12-15" && cents(next["grossAPay"]) == 420_000, "first coming pay: \(next)")

        // A raise from Dec 1 after the Nov 30 statement, already in the Dec 15 pay: the next raise is January's yearly one.
        var e = allowed()
        expect(e.payroll!.recordRaise(from: Day(2026, 12, 1), gross: 420_000), "recorded")
        next = (firstJob(try ask(&e, on: Day(2026, 12, 20)))["raises"] as? [String: Any])?["nextInForecast"] as? [String: Any] ?? [:]
        expect(next["date"] as? String == "2027-01-15" && (cents(next["grossAPay"]) ?? 0) > 420_000, "already paid: \(next)")

        // Today's pay day already has its statement at the raise: the Dec 31 pay at the same gross isn't a raise.
        var f = allowed()
        f.payroll!.yearlyRaise = nil
        expect(f.payroll!.recordRaise(from: Day(2026, 12, 1), gross: 420_000), "recorded")
        var stub = PayStatement(payDate: Day(2026, 12, 15), items: [PayItem(name: "Regular", kind: .earning, amount: 420_000),
                                                                    PayItem(name: "Income tax", kind: .incomeTax, amount: 80_000)], net: 0)
        stub.net = stub.computedNet
        f.payroll!.statements.append(stub)
        let job = firstJob(try ask(&f, on: Day(2026, 12, 15)))
        let rows = job["nextPays"] as? [[String: Any]] ?? []
        expect(rows.first?["date"] as? String == "2026-12-31" && cents(rows.first?["gross"]) == 420_000
               && (job["raises"] as? [String: Any])?["nextInForecast"] == nil, "statement today: \(job["raises"] ?? "-")")
    }

    /// Today a pay day: that pay is still listed first, as the screen lists it.
    func todayIsPayDay() throws {
        var d = allowed()
        let rows = firstJob(try ask(&d, on: Day(2026, 12, 15)))["nextPays"] as? [[String: Any]] ?? []
        expect(rows.first?["date"] as? String == "2026-12-15", "\(rows.first ?? [:])")
    }

    /// A job without statements: a plain answer that says so, with pays worked out from the gross set for it.
    func noStatements() throws {
        var d = allowed()
        d.payroll!.statements = []
        let job = firstJob(try ask(&d))
        expect(job["latestStatement"] is NSNull && job["depositedThisYear"] == nil && job["statements"] == nil
               && (job["statementsNote"] as? String ?? "").hasPrefix("No pay statements for this job yet")
               && job["workedOutFrom"] as? String == "the gross pay set for the job", "\(job["statementsNote"] ?? "-")")
        let rows = job["nextPays"] as? [[String: Any]] ?? []
        expect(rows.count == 10 && cents(job["grossAPay"]) == d.payroll!.gross(on: today), "\(rows.count)")
    }

    /// A second job with no deposit item yet: listed after the main one, with no pays and a note saying why.
    func secondJobWithoutItem() throws {
        var d = allowed()
        d.otherJobs = [PayrollProfile(employer: "Weekend Bakery", periodsPerYear: 26, salary: [SalaryStep(from: Day(2026, 1, 1), gross: 40_000)])]
        let jobs = try ask(&d)["jobs"] as? [[String: Any]] ?? []
        let bakery = jobs.last ?? [:], schedule = bakery["paySchedule"] as? [String: Any] ?? [:]
        expect(jobs.count == 2 && bakery["employer"] as? String == "Weekend Bakery" && (bakery["nextPays"] as? [Any])?.isEmpty == true
               && (schedule["note"] as? String ?? "").hasPrefix("No scheduled item deposits this pay") && cents(bakery["grossAPay"]) == 40_000,
               "\(bakery)")
    }

    /// No raise recorded and none each year: it says so.
    func noRaise() throws {
        var d = allowed()
        d.payroll!.yearlyRaise = nil
        let raises = firstJob(try ask(&d))["raises"] as? [String: Any] ?? [:]
        expect(raises.count == 1 && raises["note"] as? String == "No raise recorded and none expected each year.", "\(raises)")
    }

    /// No job at all: it says so plainly rather than failing.
    func noJob() throws {
        var d = allowed()
        d.payroll = nil
        d.otherJobs = nil
        let o = try ask(&d)
        expect((o["jobs"] as? [Any])?.isEmpty == true && (o["note"] as? String ?? "").hasPrefix("No job set up yet"), "\(o)")
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        let before = d
        do {
            _ = try d.runAssistantTool("get_pay", [:], today: today, documents: nil)
            expect(false, "answered with reading off")
        } catch let off as AssistantSwitchOff {
            expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$"), off.message)
        } catch { expect(false, "\(error)") }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_pay") == .sees && AssistantSwitch(tool: "get_pay") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        let d = allowed()
        var log: [AssistantActivity] = [], copy = d
        let r = try copy.runAssistantTool("get_pay", [:], today: today, documents: nil, client: "Claude")
        log.record("get_pay", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        expect(log.count == 1 && log[0].tool == "get_pay" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at your pay", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_pay", date: noon)
        expect(ask.line == "Claude asked to see your pay.", ask.line)
    }
}

extension PayToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try PayToolChecks().matchesTheScreen() }),
            ("partsAddUp", { try PayToolChecks().partsAddUp() }),
            ("raiseRecorded", { try PayToolChecks().raiseRecorded() }),
            ("nextRaiseAgainstThePayBefore", { try PayToolChecks().nextRaiseAgainstThePayBefore() }),
            ("todayIsPayDay", { try PayToolChecks().todayIsPayDay() }),
            ("noStatements", { try PayToolChecks().noStatements() }),
            ("secondJobWithoutItem", { try PayToolChecks().secondJobWithoutItem() }),
            ("noRaise", { try PayToolChecks().noRaise() }),
            ("noJob", { try PayToolChecks().noJob() }),
            ("refusedWhileOff", { PayToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try PayToolChecks().recordedInHistory() }),
        ]
    }
}
