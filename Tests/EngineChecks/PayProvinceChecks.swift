import Foundation
import FinanceCore

/// Pay statements from any province through an assistant: Quebec's own lines have somewhere to go, and the answer
/// is straight about what the pay calculator can be held against.
struct PayProvinceChecks {
    let today = Day(2026, 12, 7)
    let payDate = Day(2026, 11, 30)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }

    /// A household in a province, with a chequing account and a pay that comes twice a month.
    func household(_ province: Province, employer: String) -> AppData {
        var d = Seed.blank(today: today)
        d.settings.home = province
        d.accounts[0].balance = 300_000
        d.rules.append(RecurringRule(name: employer, direction: .income, amount: .fixed(200_000),
                                     schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id))
        return d
    }

    /// A made-up Quebec statement, in French as they often are: two tax lines, RRQ, AE and RQAP.
    var quebecStatement: [String: Any] {
        ["employer": "Atelier Nord", "payDate": payDate.description, "net": 2020.88,
         "items": [["name": "Salaire régulier", "kind": "earning", "amount": 3000.00],
                   ["name": "Impôt fédéral", "kind": "incomeTax", "amount": 310.00],
                   ["name": "Impôt du Québec", "kind": "incomeTax", "amount": 390.00],
                   ["name": "RRQ", "kind": "cpp", "amount": 180.00],
                   ["name": "AE", "kind": "ei", "amount": 39.30],
                   ["name": "RQAP", "kind": "qpip", "amount": 14.82],
                   ["name": "Assurance collective", "kind": "deduction", "amount": 45.00]]]
    }

    /// One line of tax, with CPP and EI as the calculator makes them for a first pay of the year in `province`.
    /// With `qpip`, a QPIP line of that many cents too, as a Quebec employer's statement has.
    func statement(employer: String, taxOff: Cents = 5_000, eiOff: Cents = 0, cppOff: Cents = 0, province: Province = .alberta,
                   qpip: Cents = 0) -> [String: Any] {
        let c = PayrollEngine.statutory(gross: 300_000, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24,
                                        tables: .withholding(on: payDate, province))
        let tax = c.tax + taxOff, ei = c.ei + eiOff, cpp = c.cpp + cppOff
        func dollars(_ cents: Cents) -> Double { Double(cents) / 100 }
        var items: [[String: Any]] = [["name": "Regular", "kind": "earning", "amount": 3000.00],
                                      ["name": "Federal Tax", "kind": "incomeTax", "amount": dollars(tax)],
                                      ["name": "CPP", "kind": "cpp", "amount": dollars(cpp)],
                                      ["name": "EI", "kind": "ei", "amount": dollars(ei)]]
        if qpip > 0 { items.append(["name": "RQAP", "kind": "qpip", "amount": dollars(qpip)]) }
        return ["employer": employer, "payDate": payDate.description, "net": dollars(300_000 - tax - cpp - ei - qpip), "items": items]
    }

    /// A Quebec statement files whole: both taxes, QPP as the pension line, and QPIP as its own kind.
    func quebecLinesFit() throws {
        var d = household(.quebec, employer: "Atelier Nord")
        let account = d.accounts[0].id
        d.transactions.append(Transaction(accountID: account, date: payDate, payee: "ATELIER NORD PAIE", amount: 202_088, importHash: "made-up|pay"))
        let r = try d.runAssistantTool("add_pay_statement", quebecStatement, today: today, documents: nil)
        guard let s = d.payroll?.statements.first else { return expect(false, "filed") }
        expect(s.total(.incomeTax) == 70_000 && s.total(.cpp) == 18_000 && s.total(.qpip) == 1_482, "the two taxes add up, QPIP is its own")
        expect(s.statutory == 70_000 + 18_000 + 3_930 + 1_482 && s.computedNet == 202_088, "QPIP is one of the statutory ones")
        expect(s.items.map(\.name).contains("Impôt du Québec") && s.items.map(\.name).contains("RQAP"), "names as printed")

        // Its deposit is split, QPIP filed with EI and both taxes under income tax.
        guard let lines = d.transactions.first?.lines else { return expect(false, "the deposit is split") }
        expect(lines.reduce(0) { $0 + $1.amount } == 202_088 && lines.count == 7, "\(lines.count) lines")
        expect(lines.first { $0.name == "RQAP" }?.categoryID == d.categoryID(role: .ei) && d.categoryID(role: .ei) != nil, "QPIP sits with EI")
        expect(lines.filter { $0.categoryID == d.categoryID(role: .incomeTax) }.map(\.amount).sorted() == [-39_000, -31_000])
        expect(r.text.contains("Its deposit is split"), r.text)

        // QPP, QPP2 and EI are held against the calculator; income tax and QPIP aren't, and the answer says so.
        expect(d.payChecks(for: s) == [.cpp, .cpp2, .ei])
        expect(r.text.contains("Income tax wasn't compared") && r.text.contains("in Quebec") && r.text.contains("QPIP wasn't compared"), r.text)
        expect(r.text.contains("Next pay") && r.text.contains("Alberta's rules for now") && r.text.contains("QPP"), "the next pay comes with the warning: \(r.text)")

        // The pays ahead keep QPIP at what it was, so the forecast isn't short a deduction.
        let ahead = d.pays(of: d.jobs[0], through: payDate.adding(days: 45)).values.filter { !$0.isStatement && $0.pay.payDate > payDate }.map(\.pay)
        expect(!ahead.isEmpty && ahead.allSatisfy { $0.total(.qpip) == 1_482 && $0.computedNet == $0.net }, "\(ahead.map { $0.total(.qpip) })")
        expect(ahead.allSatisfy { $0.items.first { $0.kind == .qpip }?.name == "RQAP" })

        let back = try JSONDecoder.dataFile().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.payroll?.statements.first?.items.contains { $0.kind == .qpip } == true, "kept in the file")
    }

    /// QPIP goes by the newest statement of all, not the last mid-month or month-end one: once the year's maximum
    /// is reached it's off every pay until January, when it starts again.
    func qpipStopsAtItsMaximum() throws {
        var d = household(.quebec, employer: "Atelier Nord")
        var mid = quebecStatement
        mid["payDate"] = "2026-11-13"
        _ = try d.runAssistantTool("add_pay_statement", mid, today: today, documents: nil)
        func ahead(_ d: AppData) -> [PayStatement] {
            d.pays(of: d.jobs[0], through: Day(2027, 1, 31)).values.filter { !$0.isStatement && $0.pay.payDate > Day(2026, 11, 13) }
                .map(\.pay).sorted { $0.payDate < $1.payDate }
        }
        expect(ahead(d).filter { $0.payDate.year == 2026 }.allSatisfy { $0.total(.qpip) == 1_482 }, "carried while it's still coming off")

        // The month-end statement has reached the maximum: no QPIP line, and that much more deposited.
        var end = quebecStatement
        end["net"] = 2035.70
        end["items"] = (end["items"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String != "qpip" }
        _ = try d.runAssistantTool("add_pay_statement", end, today: today, documents: nil)
        let pays = ahead(d).filter { $0.payDate > payDate }
        let december = pays.filter { $0.payDate.year == 2026 }, january = pays.filter { $0.payDate.year == 2027 }
        expect(december.count == 2 && december.allSatisfy { $0.total(.qpip) == 0 }, "none on either December pay: \(december.map { $0.total(.qpip) })")
        expect(january.count == 2 && january.allSatisfy { $0.total(.qpip) == 1_482 && $0.items.contains { $0.name == "RQAP" } },
               "back in January: \(january.map { $0.total(.qpip) })")
        expect(pays.allSatisfy { $0.computedNet == $0.net })
        // Pays earlier in the year, before the maximum, have it as the statements from then did.
        let earlier = d.pays(of: d.jobs[0], through: payDate).values.filter { !$0.isStatement && $0.pay.payDate < Day(2026, 11, 13) }
        expect(!earlier.isEmpty && earlier.allSatisfy { $0.pay.total(.qpip) == 1_482 }, "earlier pays: \(Set(earlier.map { $0.pay.total(.qpip) }))")
    }

    /// An employer's match on a statement in French is still the employer's RRSP: learned as a rate, counted with
    /// the RRSP that comes off taxable income, and insurable.
    func employerMatchInFrench() throws {
        let match = PayItem(name: "Cotisation REER employeur", kind: .benefit, amount: 9_000)
        expect(match.isEmployerRRSP && match.isInsurable, "REER is RRSP")
        expect(!PayItem(name: "Assurance vie", kind: .benefit, amount: 1_000).isEmployerRRSP)
        expect(!PayItem(name: "Career development", kind: .benefit, amount: 1_000).isEmployerRRSP, "REER inside another word doesn't count")
        expect(PayItem(name: "REER-employeur", kind: .benefit, amount: 1_000).isEmployerRRSP && PayItem(name: "Er Rrsp", kind: .benefit, amount: 1_000).isEmployerRRSP)
        expect(!PayItem(name: "REER", kind: .rrsp, amount: 9_000).isEmployerRRSP, "your own contribution isn't the employer's")

        var d = household(.quebec, employer: "Atelier Nord")
        var s = quebecStatement
        s["items"] = (s["items"] as? [[String: Any]] ?? []) + [["name": "Cotisation REER employeur", "kind": "benefit", "amount": 90.00]]
        _ = try d.runAssistantTool("add_pay_statement", s, today: today, documents: nil)
        expect(abs((d.payroll?.employerRRSPRate ?? 0) - 0.03) < 0.000_001, "3% of 3,000: \(d.payroll?.employerRRSPRate ?? 0)")
        let next = d.pays(of: d.jobs[0], through: payDate.adding(days: 20)).values.first { !$0.isStatement && $0.pay.payDate > payDate }?.pay
        expect(next?.items.first { $0.kind == .benefit }?.name == "Cotisation REER employeur" && next?.total(.benefit) == 9_000, "the match is on the next pay")
        // Outside Quebec, where EI is compared, the match counts as insurable there too.
        var on = household(.ontario, employer: "Harbour Design")
        let c = PayrollEngine.statutory(gross: 300_000, benefits: 9_000, insurable: 9_000, rrsp: 9_000, ytd: PayYearToDate(), periods: 24,
                                        tables: .withholding(on: payDate, .ontario))
        func dollars(_ cents: Cents) -> Double { Double(cents) / 100 }
        let args: [String: Any] = ["employer": "Harbour Design", "payDate": payDate.description, "net": dollars(300_000 - c.tax - c.cpp - c.ei),
                                   "items": [["name": "Salaire", "kind": "earning", "amount": 3000.00],
                                             ["name": "Impôt", "kind": "incomeTax", "amount": dollars(c.tax)],
                                             ["name": "RPC", "kind": "cpp", "amount": dollars(c.cpp)],
                                             ["name": "AE", "kind": "ei", "amount": dollars(c.ei)],
                                             ["name": "Cotisation REER employeur", "kind": "benefit", "amount": 90.00]]]
        let r = try on.runAssistantTool("add_pay_statement", args, today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent"), r.text)
    }

    /// Outside Quebec, income tax is held against the calculator too, with the province's own rates and credits.
    func otherProvinces() throws {
        var d = household(.ontario, employer: "Harbour Design")
        var r = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0, province: .ontario), today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent") && !r.text.contains("Alberta"), r.text)
        expect(r.text.contains("Next pay") && !r.text.contains("aren't built"), "no warning on the next pay: \(r.text)")
        // Alberta's tax on an Ontario statement is off.
        r = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0), today: today, documents: nil)
        expect(r.text.contains("The pay calculator differs: Income tax"), r.text)
        // EI that's off is said on its own.
        r = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0, eiOff: 3, province: .ontario), today: today, documents: nil)
        expect(r.text.contains("The pay calculator differs: EI") && !r.text.contains("Income tax $") && r.text.contains("replacing the copy"), r.text)

        // In a territory too.
        var north = household(.northwestTerritories, employer: "Harbour Design")
        r = try north.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0, province: .northwestTerritories), today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent"), r.text)

        // Alberta is as it was: all of it compared, and no warning.
        var home = household(.alberta, employer: "Harbour Design")
        r = try home.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0), today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent") && !r.text.contains("Alberta's rules"), r.text)
        r = try home.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design"), today: today, documents: nil)
        expect(r.text.contains("The pay calculator differs: Income tax"), r.text)
        expect(Province.alberta.payChecks == [.incomeTax, .cpp, .cpp2, .ei] && Province.manitoba.payChecks == Province.alberta.payChecks && Province.quebec.payChecks == [.cpp, .cpp2, .ei])
    }

    /// Someone who lives in Ontario and works in Quebec gets a Quebec statement: QPIP on it says so.
    func worksInQuebec() throws {
        var d = household(.ontario, employer: "Atelier Nord")
        let r = try d.runAssistantTool("add_pay_statement", quebecStatement, today: today, documents: nil)
        expect(d.payChecks(for: d.payroll!.statements[0]) == [.cpp, .cpp2, .ei], "Quebec's: no income tax")
        expect(r.text.contains("Income tax wasn't compared") && r.text.contains("in Quebec"), r.text)
        expect(r.text.contains("Quebec's own tax return isn't built yet"), "the next pay's warning is about Quebec, not Ontario: \(r.text)")
        // And the pays ahead are withheld as a Quebec employer would, which is Alberta's rules for now, not Ontario's.
        let job = d.payroll!, day = Day(2027, 1, 15)
        func tax(_ p: PayrollProfile, _ home: Province) -> Cents {
            PayrollEngine.forecast(p, payDate: day, ytd: PayYearToDate(), province: home).total(.incomeTax)
        }
        expect(job.employment(.ontario) == .quebec && tax(job, .ontario) == tax(job, .alberta), "\(tax(job, .ontario)) for \(tax(job, .alberta))")
        var ontarian = job
        ontarian.statements = job.statements.map { var s = $0; s.items.removeAll { $0.kind == .qpip }; return s }
        expect(ontarian.employment(.ontario) == .ontario && tax(ontarian, .ontario) != tax(ontarian, .alberta), "an Ontario employer's pay")
    }

    /// #292: a Quebec statement's QPP, QPP2 and EI are held against the calculator's, at Quebec's rates: from a Quebec
    /// household, and from a Quebec employer (QPIP) of an Ontario household. Income tax and QPIP aren't compared.
    /// A first pay of $3,000.00: QPP 6.3% of (3,000 − 3,500 ÷ 24), EI at Quebec's rate.
    func quebecComparedWithQPP() throws {
        let tables = PayrollTables.withholding(on: payDate, .quebec)
        let c = PayrollEngine.statutory(gross: 300_000, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24, tables: tables)
        expect(c.cpp == PayrollEngine.c(tables.cppRate * (3_000 - tables.cppExemption / 24)) && c.ei == PayrollEngine.c(tables.eiRate * 3_000),
               "Quebec's QPP \(c.cpp) and EI \(c.ei)")
        for (home, qpip) in [(Province.quebec, Cents(0)), (.ontario, 1_482)] {
            var d = household(home, employer: "Atelier Nord")
            var r = try d.runAssistantTool("add_pay_statement", statement(employer: "Atelier Nord", taxOff: 0, province: .quebec, qpip: qpip),
                                           today: today, documents: nil)
            let s = d.payroll!.statements[0]
            let check = Dictionary(uniqueKeysWithValues: d.calculatorCheck(s).map { ($0.item, $0.calculator) })
            expect(check[.cpp] == c.cpp && check[.cpp2] == 0 && check[.ei] == c.ei, "\(home.name): \(check)")
            expect(r.text.contains("agrees with its QPP and EI to the cent") && r.text.contains("Income tax wasn't compared"), "\(home.name): \(r.text)")
            expect(r.text.contains("QPIP wasn't compared") == (qpip > 0), "\(home.name): \(r.text)")
            // Off by a cent each: named QPP, not CPP.
            d = household(home, employer: "Atelier Nord")
            r = try d.runAssistantTool("add_pay_statement", statement(employer: "Atelier Nord", taxOff: 0, eiOff: 1, cppOff: 1, province: .quebec, qpip: qpip),
                                       today: today, documents: nil)
            expect(r.text.contains("differs: QPP \(Money.format(c.cpp + 1)) on the statement, \(Money.format(c.cpp)) calculated; EI \(Money.format(c.ei + 1))"),
                   "\(home.name): \(r.text)")
        }
        // An Ontario statement in the same household is still held to Ontario's CPP, EI and income tax.
        var on = household(.ontario, employer: "Harbour Design")
        let r = try on.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0, province: .ontario), today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent"), r.text)
    }

    /// The assistant is told which province it is, and nothing in the pay tool assumes Alberta.
    func provinceInContext() throws {
        var d = household(.manitoba, employer: "Harbour Design")
        var province = object(try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text)["province"] as? [String: Any]
        expect(province?["name"] as? String == "Manitoba" && province?["code"] as? String == "MB" && province?["payAndTaxRulesBuilt"] as? Bool == true
               && province?["retirementPlanRulesBuilt"] as? Bool == true && province?["note"] == nil, "\(province ?? [:])")
        d.settings.home = .quebec
        province = object(try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text)["province"] as? [String: Any]
        expect(province?["retirementPlanRulesBuilt"] as? Bool == false && (province?["note"] as? String)?.contains("retirement plan") == true)
        d.settings.home = .alberta
        province = object(try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text)["province"] as? [String: Any]
        expect(province?["name"] as? String == "Alberta" && province?["payAndTaxRulesBuilt"] as? Bool == true
               && province?["retirementPlanRulesBuilt"] as? Bool == true && province?["note"] == nil)

        guard let tool = AssistantTools.list.first(where: { $0["name"] as? String == "add_pay_statement" }),
              let raw = try? JSONSerialization.data(withJSONObject: tool), let text = String(data: raw, encoding: .utf8) else { return expect(false, "the tool") }
        expect(!text.contains("Alberta"), "no province is assumed")
        for word in ["qpip", "QPP", "RQAP", "Quebec", "any province"] { expect(text.contains(word), word) }
        // A kind the app doesn't know is refused with the list, QPIP in it.
        var bad = statement(employer: "Harbour Design")
        bad["items"] = [["name": "Regular", "kind": "earning", "amount": 3000.00], ["name": "RQAP", "kind": "parental", "amount": 10.00]]
        do { _ = try d.runAssistantTool("add_pay_statement", bad, today: today, documents: nil); expect(false, "an unknown kind was taken") }
        catch { expect(error.localizedDescription.contains("qpip"), error.localizedDescription) }
    }

    /// The year-end estimate names whose tax it is: the household's, or Alberta's for Quebec, whose isn't built.
    func taxEstimateByProvince() throws {
        for (home, taxedBy) in [(Province.ontario, Province.ontario), (.yukon, .yukon), (.quebec, .alberta)] {
            var d = household(home, employer: "Harbour Design")
            _ = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0, province: home), today: today, documents: nil)
            guard let e = d.taxEstimate(year: 2027) else { expect(false, "an estimate for \(home.name)"); continue }
            expect(e.province == taxedBy && e.provincial > 0 && e.payable == e.federal + e.provincial, "\(home.name): \(e.province.name) \(e.provincial)")
        }
    }

    /// #204: the calculator check counts the year so far as the forecast has it. Maple Widgets pays $8,000 twice a
    /// month since January; the first statement filed is for 30 Oct, with CPP, CPP2 and EI at none, the year's
    /// maximums reached. Both with its year-to-date figures and without them (the pays before it with no statement
    /// count), the calculator has no CPP, CPP2 or EI either, and income tax on the same footing.
    func calculatorCheckCountsTheYearSoFar() throws {
        let oct30 = Day(2026, 10, 30)
        func statement(ytd: Bool) -> [String: Any] {
            func item(_ name: String, _ kind: String, _ amount: Double, _ toDate: Double) -> [String: Any] {
                var o: [String: Any] = ["name": name, "kind": kind, "amount": amount]
                if ytd { o["yearToDate"] = toDate }
                return o
            }
            return ["employer": "Maple Widgets", "payDate": oct30.description, "net": 6_000.0,
                    "items": [item("Regular", "earning", 8_000, 160_000), item("Income Tax", "incomeTax", 2_000, 40_000),
                              item("CPP", "cpp", 0, 4_230.45), item("CPP2", "cpp2", 0, 416.00), item("EI", "ei", 0, 1_123.07)]]
        }
        var maxed = PayYearToDate()
        maxed.cpp = 423_045; maxed.cpp2 = 41_600; maxed.ei = 112_307; maxed.pensionable = 15_200_000
        let tax = PayrollEngine.statutory(gross: 800_000, benefits: 0, insurable: 0, rrsp: 0, ytd: maxed, periods: 24,
                                          tables: .withholding(on: oct30, .alberta)).tax
        for ytd in [true, false] {
            var d = household(.alberta, employer: "Maple Widgets")
            let r = try d.runAssistantTool("add_pay_statement", statement(ytd: ytd), today: Day(2026, 11, 2), documents: nil)
            let c = d.calculatorCheck(d.payroll!.statements[0])
            let calc = Dictionary(uniqueKeysWithValues: c.map { ($0.item, $0.calculator) })
            expect(calc[.cpp] == 0 && calc[.cpp2] == 0 && calc[.ei] == 0, "with year-to-date figures \(ytd): \(r.text)")
            // The same as the forecast has for the pay days either side of it.
            let around = d.pays(through: Day(2026, 11, 15)).filter { [Day(2026, 10, 15), Day(2026, 11, 15)].contains($0.key) }.map(\.value.pay)
            expect(around.count == 2 && around.allSatisfy { $0.total(.cpp) + $0.total(.cpp2) + $0.total(.ei) == 0 }, "the forecast's CPP and EI then")
            expect(calc[.incomeTax] == tax, "income tax \(Money.format(calc[.incomeTax] ?? 0)), \(Money.format(tax)) with the maximums reached")
        }
    }
}

extension PayProvinceChecks: CheckList {
    static var checks: [Check] {
        [
            ("quebecLinesFit", { try PayProvinceChecks().quebecLinesFit() }),
            ("qpipStopsAtItsMaximum", { try PayProvinceChecks().qpipStopsAtItsMaximum() }),
            ("employerMatchInFrench", { try PayProvinceChecks().employerMatchInFrench() }),
            ("otherProvinces", { try PayProvinceChecks().otherProvinces() }),
            ("worksInQuebec", { try PayProvinceChecks().worksInQuebec() }),
            ("quebecComparedWithQPP", { try PayProvinceChecks().quebecComparedWithQPP() }),
            ("provinceInContext", { try PayProvinceChecks().provinceInContext() }),
            ("taxEstimateByProvince", { try PayProvinceChecks().taxEstimateByProvince() }),
            ("calculatorCheckCountsTheYearSoFar", { try PayProvinceChecks().calculatorCheckCountsTheYearSoFar() }),
        ]
    }
}
