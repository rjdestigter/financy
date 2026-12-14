import Foundation

// add_pay_statement: an assistant reads a pay statement (PDF) and files it here.

extension AssistantTools {
    nonisolated(unsafe) static let payItemKinds = PayItemKind.allCases.map(\.rawValue)

    nonisolated(unsafe) static let payStatementSchema: [String: Any] = [
        "type": "object",
        "required": ["employer", "payDate", "items", "net"],
        "properties": [
            "employer": ["type": "string", "description": "As printed, e.g. “Acme Robotics Inc.”."],
            "payDate": day,
            "from": ["type": "string", "description": "Start of the pay period, yyyy-mm-dd."],
            "to": ["type": "string", "description": "End of the pay period, yyyy-mm-dd."],
            "items": [
                "type": "array",
                "description": "Every line on the statement: earnings, deductions (statutory and others) and taxable benefits, including ones with only a year-to-date figure this time (amount 0). Statements from any province or territory work, in English or French.",
                "items": [
                    "type": "object",
                    "required": ["name", "kind", "amount"],
                    "properties": [
                        "name": ["type": "string", "description": "As printed, in the statement's own language, e.g. “Regular”, “Federal Tax”, “Impôt provincial”, “EE RRSP $”, “Ltd”, “Er Rrsp”."],
                        "kind": ["type": "string", "enum": payItemKinds, "description":
                            "earning: pay (regular, vacation, sabbatical, overtime, cash bonus). incomeTax: income tax withheld. Most statements have one line, federal and provincial together, often just called “Federal Tax”; a Quebec statement has two, federal and Quebec's own, and each is its own item of this kind. cpp: Canada Pension Plan, or the Quebec Pension Plan (QPP, RRQ) on a Quebec statement. cpp2: the second, additional contribution (CPP2, QPP2). ei: Employment Insurance (AE). qpip: Quebec Parental Insurance Plan (RQAP), on Quebec statements only. rrsp: your own RRSP (REER) contribution taken off. deduction: anything else taken off (benefit premiums, union dues, co-pay, LTD, a territory's payroll tax). benefit: a taxable benefit you don't get as cash (employer RRSP match, life insurance, gift cards)."],
                        "amount": ["type": "number", "description": "This pay, in dollars, positive (also for deductions), except an earning printed negative (unpaid leave, pay taken back), which stays negative. 0 when only a year-to-date figure is shown."],
                        "yearToDate": ["type": "number", "description": "The year-to-date figure, in dollars, positive, except a negative earning's."],
                        "hours": ["type": "number"]
                    ]
                ]
            ],
            "net": ["type": "number", "description": "Net pay deposited, in dollars. Earnings less deductions must equal it to the cent."],
            "deposit": ["type": "string", "description": "The scheduled item the pay is deposited by, if its name isn't in the employer's name. Only needed for the first statement."],
            "document": document
        ]
    ]

    nonisolated(unsafe) static let payTool: [String: Any] = [
        "name": "add_pay_statement",
        "description": "Adds a pay statement from any province or territory. Its deposit is split into gross pay and what came off it (income tax, CPP or QPP, EI, RRSP, benefit premiums), each under its category, and the PDF is kept with it. The pay calculator learns the salary and RRSP rates from it; the answer says what the next pay is expected to be and, where the calculator has the province's rules (get_finance_context gives the province), whether it agrees with the statement's tax, CPP and EI. A statement with the same pay date replaces the earlier copy.",
        "inputSchema": payStatementSchema
    ]
}

extension AppData {
    /// A number an assistant sent. JSON's true and false come as numbers too, and aren't one.
    static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, String(cString: n.objCType) != "c" else { return nil }
        return n.doubleValue
    }

    static func cents(_ v: Any?) -> Cents? {
        // Past `Money.largestDollars` it isn't a figure the app can hold, so it's refused like one that isn't a number.
        if v is NSNumber { return number(v).flatMap(Money.cents(checking:)) }
        if let s = v as? String, let d = Double(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")) {
            return Money.cents(checking: d)
        }
        return nil
    }

    /// A dollar figure the arguments may leave out: nil when it's absent or null, refused when it's given but isn't
    /// one the app can hold, so a figure that can't be read is never taken as one that wasn't given.
    static func optionalCents(_ v: Any?, _ field: String) throws -> Cents? {
        guard let v, !(v is NSNull) else { return nil }
        guard let c = cents(v) else { throw AssistantError("`\(field)` should be in dollars, e.g. 1250.00. Nothing was changed.") }
        return c
    }

    /// Reads add_pay_statement's arguments.
    public static func payStatement(_ args: [String: Any]) throws -> (employer: String, statement: PayStatement, deposit: String?) {
        guard let employer = (args["employer"] as? String)?.trimmingCharacters(in: .whitespaces), !employer.isEmpty else {
            throw AssistantError("It needs the employer.")
        }
        // A date that doesn't exist (2026-11-31) is refused, not taken as another day.
        guard let d = try assistantDay(args["payDate"], "payDate") else { throw AssistantError("payDate should be yyyy-mm-dd.") }
        let from = try assistantDay(args["from"], "from"), to = try assistantDay(args["to"], "to")
        guard let net = cents(args["net"]) else { throw AssistantError("It needs the net pay.") }
        guard let raw = args["items"] as? [[String: Any]], !raw.isEmpty else { throw AssistantError("It has no items.") }
        var items: [PayItem] = []
        var problems: [String] = []
        for (n, x) in raw.enumerated() {
            let name = (x["name"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !name.isEmpty else { problems.append("Item \(n + 1) has no name."); continue }
            guard let kind = (x["kind"] as? String).flatMap(PayItemKind.init(rawValue:)) else {
                problems.append("“\(name)” needs a kind: one of \(AssistantTools.payItemKinds.joined(separator: ", ")).")
                continue
            }
            // The amount is required (0 when only a year-to-date figure is shown); the year-to-date figure isn't.
            let unread = "“\(name)” needs its amount in dollars, e.g. 1250.00."
            let toDate: Cents?
            do { toDate = try optionalCents(x["yearToDate"], "yearToDate") } catch { problems.append(unread); continue }
            guard let amount = cents(x["amount"]) else { problems.append(unread); continue }
            // An earning keeps its sign: a negative one is pay taken back (unpaid leave). Anything else is taken as positive.
            let sign: (Cents) -> Cents = kind == .earning ? { $0 } : { abs($0) }
            items.append(PayItem(name: name, kind: kind, amount: sign(amount), yearToDate: toDate.map(sign),
                                 hours: (x["hours"] as? NSNumber)?.doubleValue))
        }
        if !problems.isEmpty { throw AssistantError(problems.joined(separator: " ")) }
        let s = PayStatement(payDate: d, from: from, to: to, items: items, net: net)
        if s.gross <= 0 && s.items.contains(where: { $0.kind == .earning && $0.amount < 0 }) {
            throw AssistantError("Its earnings come to \(Money.format(s.gross)), so there's no pay to file. A correction that only takes "
                                 + "pay back can't be filed on its own: give its lines with the pay statement they adjust.")
        }
        if s.gross <= 0 { throw AssistantError("It has no earnings.") }
        // A deposit that's money going out can't be split into the pay's lines, so it isn't filed.
        if net < 0 {
            throw AssistantError("Its net pay is \(Money.format(net)): a pay that takes money back can't be filed. Give its lines with the "
                                 + "pay statement they adjust.")
        }
        if s.computedNet != net {
            throw AssistantError("Its earnings (\(Money.format(s.gross))) less deductions (\(Money.format(s.deductions))) come to \(Money.format(s.computedNet)), not the net pay of \(Money.format(net)). Check each item's kind and amount.")
        }
        return (employer, s, (args["deposit"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }

    /// The income item a pay is deposited by: named in `deposit`, or whose name is in the employer's (or the other way round).
    func payRule(employer: String, deposit: String?) -> RecurringRule? {
        let income = rules.filter { $0.direction == .income && $0.isActive }
        if let deposit {
            let k = Catalog.key(deposit)
            return income.first { Catalog.key($0.name) == k }
        }
        let e = Catalog.key(employer)
        let near = income.filter { let k = Catalog.key($0.name); return !k.isEmpty && (e.contains(k) || k.contains(e)) }
        return near.count == 1 ? near[0] : nil
    }

    /// The job a statement belongs to, by its deposit item or employer: where in `jobs`, or nil for none of them.
    func jobIndex(employer: String, deposit: String?) -> Int? {
        let all = jobs
        if let deposit, let r = payRule(employer: employer, deposit: deposit), let i = all.firstIndex(where: { $0.ruleID == r.id }) { return i }
        let e = Catalog.key(employer)
        if let i = all.firstIndex(where: { Catalog.key($0.employer) == e }) { return i }
        let near = all.indices.filter { let k = Catalog.key(all[$0].employer); return !k.isEmpty && !e.isEmpty && (e.contains(k) || k.contains(e)) }
        if near.count == 1 { return near[0] }
        if let r = payRule(employer: employer, deposit: deposit), let i = all.firstIndex(where: { $0.ruleID == r.id }) { return i }
        return nil
    }

    /// Files a pay statement: on its job (made on the first one, or when it's from a new employer), its deposit split,
    /// the calculator refitted. Returns the job too.
    @discardableResult
    public mutating func filePayStatement(_ s: PayStatement, employer: String, deposit: String? = nil) throws -> (replaced: Bool, linked: Bool, job: Int) {
        var j: Int
        if let found = jobIndex(employer: employer, deposit: deposit) {
            j = found
        } else if let r = payRule(employer: employer, deposit: deposit), !jobRuleIDs.contains(r.id) {
            j = addJob(PayrollProfile(employer: employer, ruleID: r.id, periodsPerYear: r.schedule.recurrence.perYear ?? 24))
        } else if payroll != nil && otherJobs == nil {
            j = 0 // one job: it's that one, as before
        } else {
            let names = rules.filter { $0.direction == .income && $0.isActive && !jobRuleIDs.contains($0.id) }.map(\.name)
            throw AssistantError("No job or scheduled income item matches “\(employer)”. Say which one the pay is deposited by in `deposit`" + (names.isEmpty ? "." : ": \(names.joined(separator: ", ")).") )
        }
        if jobs[j].ruleID == nil, let r = payRule(employer: employer, deposit: deposit) { updateJob(j) { $0.ruleID = r.id } }
        var s = s
        var replaced = false
        updateJob(j) { p in
            var recorded = p.raises
            if let old = p.statements.firstIndex(where: { $0.payDate == s.payDate }) {
                replaced = true
                let was = p.statements[old]
                s.id = was.id
                // Put right as only a bonus or back pay: the salary learned from it as regular pay goes.
                if s.isOnlyOneTime { p.salary.removeAll { $0.from == was.payDate && $0.gross == was.regularGross } }
                if s.document == nil { s.document = was.document }
                p.statements[old] = s
                // A regular statement put right as only a bonus no longer says what the salary is: raises it had taken
                // over from count again, after the regular statements left.
                if s.isOnlyOneTime { recorded = p.raises }
            } else {
                p.statements.append(s)
                p.statements.sort { $0.payDate < $1.payDate }
            }
            p.learn(keeping: recorded)
        }
        applyPayStatements()
        let ruleID = jobs[j].ruleID
        let linked = transactions.contains { $0.ruleID == ruleID && abs($0.date.days(until: s.payDate)) <= 4 && $0.amount == s.net && $0.isSplit }
        return (replaced, linked, j)
    }

    /// What the calculator makes of a filed statement's own pay: its tax, CPP, CPP2 and EI against the statement's.
    public func calculatorCheck(_ s: PayStatement, job: Int = 0) -> [(item: PayItemKind, statement: Cents, calculator: Cents)] {
        let all = jobs
        guard all.indices.contains(job) else { return [] }
        let p = all[job]
        // The year so far as the forecast has it (`pays`): the statements before this one and the pays before it
        // with none, which count too. Without a scheduled deposit item there are only the statements.
        let paid = allPays(of: p, through: s.payDate).map(\.pay)
        let earlier = (paid.isEmpty ? p.statements : paid)
            .filter { $0.id != s.id && $0.payDate.year == s.payDate.year && $0.payDate < s.payDate }
        var ytd = PayYearToDate()
        for x in earlier.sorted(by: { $0.payDate < $1.payDate }) { ytd.add(x) }
        // The statement's own year-to-date figures win, as they do there: what came before it is them less this pay.
        var through = ytd
        through.add(s)
        ytd.cpp = through.cpp - s.total(.cpp)
        ytd.cpp2 = through.cpp2 - s.total(.cpp2)
        ytd.ei = through.ei - s.total(.ei)
        ytd.pensionable = through.pensionable - (s.gross + s.benefits)
        let benefits = s.items.filter { $0.kind == .benefit }
        let rrsp = s.total(.rrsp) + benefits.filter(\.isEmployerRRSP).reduce(0) { $0 + $1.amount }
        let c = PayrollEngine.statutory(gross: s.gross, benefits: s.benefits, insurable: benefits.filter(\.isInsurable).reduce(0) { $0 + $1.amount },
                                        rrsp: rrsp, ytd: ytd, periods: p.periodsPerYear,
                                        tables: .withholding(on: s.payDate, employment(of: s, job: job)))
        return [(.incomeTax, s.total(.incomeTax), c.tax), (.cpp, s.total(.cpp), c.cpp), (.cpp2, s.total(.cpp2), c.cpp2), (.ei, s.total(.ei), c.ei)]
    }

    /// Where this statement's pay was withheld: Quebec when it has QPIP or its job is in Quebec, otherwise at home.
    public func employment(of s: PayStatement, job: Int = 0) -> Province {
        s.hasQPIP ? .quebec : jobs.indices.contains(job) ? jobs[job].employment(settings.home) : settings.home
    }

    /// What the calculator can be held against on this statement: what its province allows (`Province.payChecks`).
    public func payChecks(for s: PayStatement, job: Int = 0) -> [PayItemKind] { employment(of: s, job: job).payChecks }

    /// The line of add_pay_statement's answer on how the calculator compares, saying what wasn't compared and why.
    func calculatorLine(_ s: PayStatement, job: Int) -> String {
        let at = employment(of: s, job: job)
        let kinds = at.payChecks, pension = at.pension
        let names = kinds.contains(.incomeTax) ? "income tax, \(pension) and EI" : "\(pension) and EI"
        func label(_ k: PayItemKind) -> String { k == .cpp ? pension : k == .cpp2 ? pension + "2" : k.label }
        let differs = calculatorCheck(s, job: job).filter { kinds.contains($0.item) && $0.statement != $0.calculator }
        var line = differs.isEmpty ? "The pay calculator agrees with its \(names) to the cent."
            : "The pay calculator differs: " + differs.map { "\(label($0.item)) \(Money.format($0.statement)) on the statement, \(Money.format($0.calculator)) calculated" }.joined(separator: "; ") + "."
        if !kinds.contains(.incomeTax) {
            line += " Income tax wasn't compared: the calculator doesn't have the rates and credits in \(at.nameInASentence) yet."
        }
        if s.hasQPIP { line += " QPIP wasn't compared: it isn't worked out yet." }
        return line
    }

    mutating func assistantAddPayStatement(_ args: [String: Any], documents: BillDocuments?) throws -> AssistantResult {
        var (employer, s, deposit) = try AppData.payStatement(args)
        if let path = args["document"] as? String, !path.isEmpty, let documents {
            s.document = try documents.store(URL(fileURLWithPath: (path as NSString).expandingTildeInPath), biller: "pay statements", date: s.payDate)
        }
        let f = try filePayStatement(s, employer: employer, deposit: deposit)
        let job = jobs[f.job]
        let ruleName = rule(job.ruleID)?.name ?? "the pay"
        var text = "Filed the pay statement for \(s.payDate.medium): \(Money.format(s.gross)) gross, \(Money.format(s.net)) deposited\(f.replaced ? ", replacing the copy with that date" : "")."
        if s.document != nil { text += " Kept the PDF with it." }
        text += f.linked ? "\nIts deposit is split into pay and deductions." : "\nIts deposit isn't in the app yet (\(ruleName), \(Money.format(s.net))); it will be split when it's imported or marked as received."
        text += "\n" + calculatorLine(s, job: f.job)
        if let next = pays(of: job, through: s.payDate.adding(days: 45)).values.filter({ !$0.isStatement && $0.pay.payDate > s.payDate })
            .min(by: { $0.pay.payDate < $1.pay.payDate })?.pay {
            let at = employment(of: s, job: f.job)
            text += "\nNext pay (\(next.payDate.medium)) is expected to be \(Money.format(next.net)): income tax \(Money.format(next.total(.incomeTax)))" +
                (next.total(.cpp) + next.total(.ei) > 0 ? ", \(at.pension) \(Money.format(next.total(.cpp))), EI \(Money.format(next.total(.ei)))" : "") + "."
            // Said to the person as the app says it elsewhere, so the assistant can pass it on.
            if let notice = at.rulesNotice { text += " " + notice }
        }
        return AssistantResult(text: text, banner: "filed your pay statement for \(s.payDate.medium) (\(Money.format(s.net)) deposited).")
    }
}

extension AssistantTools {
    nonisolated(unsafe) static let taxTool: [String: Any] = [
        "name": "set_tax_details",
        "description": "Sets what the year-end tax estimate on the Pay screen needs beyond pay statements, e.g. from a notice of assessment or last year's return: other income expected for the year (interest, dividends), RRSP contributions made outside payroll, and the RRSP deduction limit. Only the fields given change. Needs pay statements first.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "otherIncome": ["type": "number", "description": "Dollars expected this year outside the job (interest, dividends)."],
                "extraRRSP": ["type": "number", "description": "Dollars of RRSP contributions made outside payroll, deducted this year."],
                "rrspRoom": ["type": "number", "description": "RRSP deduction limit, in dollars, from the notice of assessment."],
                "rrspRoomYear": ["type": "integer", "description": "The year that limit is for."]
            ]
        ] as [String: Any]
    ]
}

extension AppData {
    mutating func assistantSetTaxDetails(_ args: [String: Any]) throws -> AssistantResult {
        guard payroll != nil else { throw AssistantError("There are no pay statements yet; add one with add_pay_statement first.") }
        // All read before any is set, so one that can't be read leaves the others unchanged too.
        let otherIncome = try AppData.optionalCents(args["otherIncome"], "otherIncome")
        let extraRRSP = try AppData.optionalCents(args["extraRRSP"], "extraRRSP")
        let rrspRoom = try AppData.optionalCents(args["rrspRoom"], "rrspRoom")
        var changed: [String] = []
        if let v = otherIncome { payroll!.otherIncome = v; changed.append("other income \(Money.format(v))") }
        if let v = extraRRSP { payroll!.extraRRSP = v; changed.append("RRSP outside payroll \(Money.format(v))") }
        if let v = rrspRoom {
            payroll!.rrspRoom = v
            payroll!.rrspRoomYear = (args["rrspRoomYear"] as? NSNumber)?.intValue ?? payroll!.rrspRoomYear
            changed.append("RRSP limit \(Money.format(v, decimals: false))" + (payroll!.rrspRoomYear.map { " for \($0)" } ?? ""))
        }
        guard !changed.isEmpty else { throw AssistantError("Nothing to set: give otherIncome, extraRRSP or rrspRoom.") }
        var text = "Set " + changed.joined(separator: ", ") + "."
        let year = payroll!.statements.map(\.payDate.year).max() ?? 0
        if let e = taxEstimate(year: year) {
            text += " \(year) estimate: tax \(Money.format(e.payable)), withheld \(Money.format(e.withheld)), so " +
                (e.refund >= 0 ? "a refund of about \(Money.format(e.refund, decimals: false))." : "about \(Money.format(-e.refund, decimals: false)) owing.")
        }
        return AssistantResult(text: text, banner: "updated your tax details: " + changed.joined(separator: ", ") + ".")
    }
}
