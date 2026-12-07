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

    /// One line of tax, with CPP and EI as the calculator makes them for a first pay of the year.
    func statement(employer: String, taxOff: Cents = 5_000, eiOff: Cents = 0) -> [String: Any] {
        let c = PayrollEngine.statutory(gross: 300_000, benefits: 0, insurable: 0, rrsp: 0, ytd: PayYearToDate(), periods: 24,
                                        tables: .year(payDate.year))
        let tax = c.tax + taxOff, ei = c.ei + eiOff
        func dollars(_ cents: Cents) -> Double { Double(cents) / 100 }
        return ["employer": employer, "payDate": payDate.description, "net": dollars(300_000 - tax - c.cpp - ei),
                "items": [["name": "Regular", "kind": "earning", "amount": 3000.00],
                          ["name": "Federal Tax", "kind": "incomeTax", "amount": dollars(tax)],
                          ["name": "CPP", "kind": "cpp", "amount": dollars(c.cpp)],
                          ["name": "EI", "kind": "ei", "amount": dollars(ei)]]]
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

        // Nothing here can be held against the calculator, and the answer says so instead of calling it wrong.
        expect(d.payChecks(for: s).isEmpty)
        expect(r.text.contains("wasn't compared") && r.text.contains("Quebec") && !r.text.contains("differs") && !r.text.contains("agrees"), r.text)
        expect(r.text.contains("Next pay") && r.text.contains("Alberta's rules for now") && r.text.contains("QPP"), "the next pay comes with the warning: \(r.text)")

        // The pays ahead keep QPIP at what it was, so the forecast isn't short a deduction.
        let ahead = d.pays(of: d.jobs[0], through: payDate.adding(days: 45)).values.filter { !$0.isStatement && $0.pay.payDate > payDate }.map(\.pay)
        expect(!ahead.isEmpty && ahead.allSatisfy { $0.total(.qpip) == 1_482 && $0.computedNet == $0.net }, "\(ahead.map { $0.total(.qpip) })")
        expect(ahead.allSatisfy { $0.items.first { $0.kind == .qpip }?.name == "RQAP" })

        let back = try JSONDecoder().decode(AppData.self, from: JSONEncoder().encode(d))
        expect(back.payroll?.statements.first?.items.contains { $0.kind == .qpip } == true, "kept in the file")
    }

    /// Outside Alberta and Quebec, CPP and EI are compared and income tax isn't: the calculator has Alberta's.
    func otherProvinces() throws {
        var d = household(.ontario, employer: "Harbour Design")
        var r = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design"), today: today, documents: nil)
        expect(r.text.contains("agrees with its CPP and EI to the cent"), r.text)
        expect(r.text.contains("Income tax wasn't compared") && r.text.contains("the rates and credits in Ontario differ"), r.text)
        expect(!r.text.contains("differs: Income tax"), "its tax isn't called wrong")
        expect(r.text.contains("Ontario's own tax rates and credits aren't built yet"), "the next pay comes with the warning")
        // EI that's off is still said.
        r = try d.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", eiOff: 3), today: today, documents: nil)
        expect(r.text.contains("The pay calculator differs: EI") && !r.text.contains("Income tax $") && r.text.contains("replacing the copy"), r.text)
        expect(r.text.contains("Income tax wasn't compared"))

        // In a territory the sentence still reads.
        var north = household(.northwestTerritories, employer: "Harbour Design")
        r = try north.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design"), today: today, documents: nil)
        expect(r.text.contains("the rates and credits in the Northwest Territories differ"), r.text)

        // Alberta is as it was: all of it compared, and no warning.
        var home = household(.alberta, employer: "Harbour Design")
        r = try home.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design", taxOff: 0), today: today, documents: nil)
        expect(r.text.contains("agrees with its income tax, CPP and EI to the cent") && !r.text.contains("Alberta's rules"), r.text)
        r = try home.runAssistantTool("add_pay_statement", statement(employer: "Harbour Design"), today: today, documents: nil)
        expect(r.text.contains("The pay calculator differs: Income tax"), r.text)
        expect(Province.alberta.payChecks == [.incomeTax, .cpp, .cpp2, .ei] && Province.manitoba.payChecks == [.cpp, .cpp2, .ei] && Province.quebec.payChecks.isEmpty)
    }

    /// Someone who lives in Ontario and works in Quebec gets a Quebec statement: QPIP on it says so.
    func worksInQuebec() throws {
        var d = household(.ontario, employer: "Atelier Nord")
        let r = try d.runAssistantTool("add_pay_statement", quebecStatement, today: today, documents: nil)
        expect(d.payChecks(for: d.payroll!.statements[0]).isEmpty)
        expect(r.text.contains("wasn't compared") && !r.text.contains("differs"), r.text)
        expect(r.text.contains("Quebec's own aren't built yet"), "the next pay's warning is about Quebec, not Ontario: \(r.text)")
    }

    /// The assistant is told which province it is, and nothing in the pay tool assumes Alberta.
    func provinceInContext() throws {
        var d = household(.manitoba, employer: "Harbour Design")
        var province = object(try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text)["province"] as? [String: Any]
        expect(province?["name"] as? String == "Manitoba" && province?["code"] as? String == "MB" && province?["payAndTaxRulesBuilt"] as? Bool == false, "\(province ?? [:])")
        expect((province?["note"] as? String)?.contains("Alberta's rules") == true)
        d.settings.home = .alberta
        province = object(try d.runAssistantTool("get_finance_context", [:], today: today, documents: nil).text)["province"] as? [String: Any]
        expect(province?["name"] as? String == "Alberta" && province?["payAndTaxRulesBuilt"] as? Bool == true && province?["note"] == nil)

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
}
