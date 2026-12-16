import Foundation

// get_pay: each job's pay as the Pay screen shows it, for an assistant asked about pay day or a pay statement. It reads
// the same coming pays (`comingPays`) and statements as the screen, and changes nothing.

extension AssistantTools {
    nonisolated(unsafe) static let getPayTool: [String: Any] = [
        "name": "get_pay",
        "description": "Each job's pay as the app's Pay screen shows it, to answer \"when do I get paid next?\", \"what was taken off my last pay?\" or \"is a raise coming?\": when pay comes and into which account, the gross a pay and a year, the next pays with what's taken off each (income tax, CPP or QPP, EI and the rest) and what's deposited, the newest pay statement line by line (gross, each deduction and taxable benefit, net), what was deposited this year, and any raise recorded or expected each year. \(needsSwitch)",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    func assistantPay(today: Day) -> AssistantResult {
        let looked = "your pay"
        guard !jobs.isEmpty else {
            return AssistantResult(text: AppData.json([
                "today": today.description, "jobs": [Any](),
                "note": "No job set up yet. The person adds one on Financy's Pay screen, or an assistant adds their pay statements with add_pay_statement and the job is set up from them."
            ] as [String: Any]), looked: looked)
        }
        var out: [String: Any] = ["today": today.description, "jobs": jobs.map { assistantJobPay($0, today: today) }]
        out["notes"] = [
            "Pays after today are the app's estimate, worked out the way payroll does it with this year's tax tables (later years use the latest ones). Statements are as printed.",
            "On a statement every amount is positive as printed, also what's taken off; only pay taken back (unpaid leave) is negative. Taxable benefits aren't paid to the person: they're taxed as income.",
            "The person changes a job, its raises and its statements on Financy's Pay screen; an assistant adds a statement with add_pay_statement and a raise with record_raise."
        ]
        return AssistantResult(text: AppData.json(out), looked: looked)
    }

    func assistantJobPay(_ p: PayrollProfile, today: Day) -> [String: Any] {
        let usd = AppData.dollars
        let r = rule(p.ruleID), starts = jobStarts(p, today: today)
        let coming = comingPays(of: p, today: today)
        let plan = p.employment(settings.home).pension

        func pay(_ s: PayStatement) -> [String: Any] {
            ["gross": usd(s.gross), "incomeTax": usd(s.total(.incomeTax)), "pension": usd(s.pension), "ei": usd(s.insurance),
             "other": usd(s.otherDeductions), "net": usd(s.net)]
        }

        var schedule: [String: Any] = ["paysAYear": p.periodsPerYear]
        if let r {
            schedule["depositedBy"] = r.name
            schedule["into"] = account(r.accountID)?.name ?? "an account"
            schedule["howOften"] = r.schedule.howOftenInWords + "." + r.schedule.shiftInWords
            if case .on(let last) = r.schedule.end { schedule["lastDay"] = last.description }
        } else {
            schedule["note"] = "No scheduled item deposits this pay yet, so no pays are forecast. The person picks one on the Pay screen."
        }
        if let starts { schedule["startsOn"] = starts.description }

        let grossAPay = coming.first?.pay.gross ?? p.gross(on: today)
        var job: [String: Any] = [
            "employer": p.employer, "paySchedule": schedule, "pensionPlan": plan,
            "grossAPay": usd(grossAPay), "grossAYear": usd(grossAPay * p.periodsPerYear),
            "workedOutFrom": p.statements.isEmpty ? "the gross pay set for the job" : "its pay statements",
            "nextPays": coming.prefix(PayrollProfile.comingShown).map { c -> [String: Any] in
                var o = pay(c.pay)
                o["date"] = c.pay.payDate.description
                if let n = c.note { o["note"] = n }
                return o
            }
        ]
        if p.rrspRate + p.employerRRSPRate > 0 {
            job["rrspFromEachPay"] = ["yoursPercent": AppData.percent(p.rrspRate, decimals: 2),
                                      "employerMatchPercent": AppData.percent(p.employerRRSPRate, decimals: 2)] as [String: Any]
        }

        let thisYear = p.statements.filter { $0.payDate.year == today.year }
        if !thisYear.isEmpty {
            job["depositedThisYear"] = ["total": usd(thisYear.reduce(0) { $0 + $1.net }), "statements": thisYear.count] as [String: Any]
        }
        if let s = p.statements.max(by: { $0.payDate < $1.payDate }) {
            var o = pay(s)
            o["payDate"] = s.payDate.description
            if let f = s.from { o["periodFrom"] = f.description }
            if let t = s.to { o["periodTo"] = t.description }
            o["takenOff"] = usd(s.deductions)
            if s.benefits != 0 { o["taxableBenefits"] = usd(s.benefits) }
            o["lines"] = s.shownItems.map { i -> [String: Any] in
                var l: [String: Any] = ["name": i.name, "kind": i.kind.label, "amount": usd(i.amount)]
                if let y = i.yearToDate { l["yearToDate"] = usd(y) }
                if let h = i.hours { l["hours"] = h }
                return l
            }
            if !s.note.isEmpty { o["note"] = s.note }
            job["latestStatement"] = o
            job["statements"] = p.statements.count
        } else {
            job["latestStatement"] = NSNull()
            job["statementsNote"] = "No pay statements for this job yet: its pays are worked out from the gross pay set for it. An assistant can add them (PDFs from the payroll portal) with add_pay_statement."
        }

        var raises: [String: Any] = [:]
        let recorded = p.raises
        if !recorded.isEmpty {
            raises["recorded"] = recorded.map { s -> [String: Any] in
                var o: [String: Any] = ["from": s.from.description, "grossAPay": usd(s.gross)]
                let before = p.gross(on: s.from.adding(days: -1))
                if before > 0 { o["percentMore"] = AppData.percent(Double(s.gross) / Double(before) - 1) }
                return o
            }
        }
        if let y = p.yearlyRaise, y != 0 {
            raises["eachYear"] = ["percent": AppData.percent(y, decimals: 2), "month": p.raiseMonthNumber] as [String: Any]
        }
        if let replaced = p.replacedRaise {
            raises["replacedByStatement"] = "The \(replaced.statement.payDate.description) statement shows \(Money.format(replaced.statement.regularGross)) a pay, not the \(Money.format(replaced.raise.gross)) raise recorded from \(replaced.raise.from.description). Coming pays follow the statement."
        }
        // The first coming pay with more regular pay than the pay before it (or than today's salary, with none before
        // it): where the forecast puts the next raise.
        var prior = payBefore(p, scheduled: coming.first?.day ?? today.adding(days: 1))?.regularGross ?? p.gross(on: today)
        for c in coming {
            if c.pay.regularGross > prior {
                raises["nextInForecast"] = ["date": c.pay.payDate.description, "grossAPay": usd(c.pay.regularGross)] as [String: Any]
                break
            }
            prior = c.pay.regularGross
        }
        if raises.isEmpty { raises["note"] = "No raise recorded and none expected each year." }
        job["raises"] = raises
        return job
    }
}
