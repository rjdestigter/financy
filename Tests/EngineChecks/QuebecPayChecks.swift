import Foundation
import FinanceCore

/// A Quebec job's coming pays take QPP and Quebec's EI premium, at the published rates and up to the published
/// maximums; a job anywhere else keeps CPP's and the rest of Canada's. Made-up jobs and pays throughout.
struct QuebecPayChecks {
    let today = Day(2026, 12, 5)

    /// An Ontario household with one job, paid twice a month from a November statement; with `qpip`, the statement
    /// has a QPIP line, so the employer is in Quebec.
    func household(gross: Cents, qpip: Bool) -> AppData {
        var d = Seed.blank(today: today)
        d.settings.home = .ontario
        let rule = RecurringRule(name: "Atelier Nord", direction: .income, amount: .fixed(200_000),
                                 schedule: Schedule(.twiceMonthly(.day(15), .last), start: Day(2026, 1, 1)), accountID: d.accounts[0].id)
        d.rules.append(rule)
        var items = [PayItem(name: "Salaire régulier", kind: .earning, amount: gross),
                     PayItem(name: "Impôt fédéral", kind: .incomeTax, amount: 31_000),
                     PayItem(name: "RRQ", kind: .cpp, amount: 18_000),
                     PayItem(name: "AE", kind: .ei, amount: 3_930)]
        if qpip { items.append(PayItem(name: "RQAP", kind: .qpip, amount: 1_482)) }
        var s = PayStatement(payDate: Day(2026, 11, 30), items: items, net: 0)
        s.net = s.computedNet
        var job = PayrollProfile(employer: "Atelier Nord", ruleID: rule.id, periodsPerYear: 24, statements: [s])
        job.learn()
        d.addJob(job)
        return d
    }

    func pays(_ d: AppData, in year: Int) -> [PayStatement] {
        d.allPays(of: d.payroll!, through: Day(year, 12, 31)).filter { !$0.isStatement && $0.pay.payDate.year == year }.map(\.pay)
            .sorted { $0.payDate < $1.payDate }
            .sorted { $0.payDate < $1.payDate }
    }

    /// The year's first pay, $3,000: QPP is 6.3% (5.3% base, 1% enhanced) of the pay less $3,500 ÷ 24, and EI is
    /// $1.29 per $100 of it, Retraite Québec's and the EI Commission's figures for 2027.
    func takesQPPAndQuebecEI() {
        let d = household(gross: 300_000, qpip: true)
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15)) else { return expect(false, "a stub") }
        expect(w.employment == .quebec)
        expect(w.pay.total(.cpp) == PayrollEngine.c(0.063 * (3_000 - 3_500.0 / 24)) && w.pay.total(.cpp) == 17_981, "QPP \(w.pay.total(.cpp))")
        expect(w.pay.total(.ei) == PayrollEngine.c(0.0129 * 3_000) && w.pay.total(.ei) == 3_870, "EI \(w.pay.total(.ei))")
        expect(w.pay.total(.cpp2) == 0, "nothing past the YMPE on the first pay")
        let s = w.statutory
        expect(s.cppRate == 0.063 && s.cppBaseRate == 0.053 && s.cppMax == 4_611.60 && s.cpp2Max == 428, "QPP's figures")
        expect(s.eiRate == 0.0129 && s.eiMax == 913.32, "Quebec's EI figures")
        // Income tax deducts the enhanced part: 1 of the 6.3 points.
        expect(abs(s.enhancedCPP - 179.81 / 6.3) < 0.005, "enhanced part \(s.enhancedCPP)")
        let notes = w.lines.filter { [.cpp, .ei].contains($0.kind) }.map(\.rate)
        expect(notes == ["6.3%", "1.29%"], "the stub's rates: \(notes)")
    }

    /// In 2026 too: 6.3% and $1.30 per $100.
    func takesThe2026Figures() {
        let d = household(gross: 300_000, qpip: true)
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2026, 12, 15)) else { return expect(false, "a stub") }
        expect(w.statutory.cppRate == 0.063 && w.statutory.cppMax == 4_479.30 && w.statutory.cpp2Max == 416, "QPP 2026")
        expect(w.statutory.eiRate == 0.013 && w.statutory.eiMax == 895.70, "EI 2026")
    }

    /// A year of pays: QPP, QPP2 and EI each add up to the year's maximum and stop there, at a high pay; under it at a
    /// middling one, where only EI's lower ceiling is reached.
    func stopsAtQuebecsMaximums() {
        let high = pays(household(gross: 900_000, qpip: true), in: 2027)
        expect(high.count == 24, "\(high.count) pays")
        let total = { (ps: [PayStatement], k: PayItemKind) in ps.reduce(0) { $0 + $1.total(k) } }
        expect(total(high, .cpp) == 461_160 && total(high, .cpp2) == 42_800 && total(high, .ei) == 91_332,
               "\(total(high, .cpp)) \(total(high, .cpp2)) \(total(high, .ei))")
        expect(high.last.map { $0.total(.cpp) + $0.total(.cpp2) + $0.total(.ei) } == 0, "none on December's last pay")
        let middling = pays(household(gross: 300_000, qpip: true), in: 2027)
        expect(total(middling, .cpp) == 24 * 17_981 && total(middling, .cpp2) == 0, "QPP under its maximum: \(total(middling, .cpp))")
        expect(total(middling, .ei) == 91_332, "EI stops at Quebec's maximum, $70,800 × 1.29%: \(total(middling, .ei))")
        expect(middling.allSatisfy { $0.computedNet == $0.net }, "every pay adds up")
    }

    /// The year-end estimate holds a Quebec job to QPP's and Quebec's EI maximums, so a full year at them isn't
    /// counted as paid twice over and refunded.
    func estimateHoldsToQuebecsMaximums() {
        let d = household(gross: 900_000, qpip: true)
        guard let e = d.taxEstimate(year: 2027) else { return expect(false, "an estimate") }
        expect(e.overpaid == 0 && e.cpp == 461_160 && e.cpp2 == 42_800 && e.ei == 91_332, "\(e.overpaid) \(e.cpp) \(e.ei)")
        expect(e.cppDeduction == PayrollEngine.c(4_611.60 / 6.3) + 42_800, "enhanced QPP and QPP2 deducted: \(e.cppDeduction)")
        // Ontario's tax, crediting QPP's whole base part ($3,879.60), not clipped to CPP's ($3,477): 14% of the
        // $402.60 between them less federal tax.
        let on = PayrollTables.year(2027, .ontario)
        let clipped = on.annualTax(taxable: PayrollEngine.d(e.taxable), cppBase: 3_879.60, ei: 913.32, employment: PayrollEngine.d(e.employment))
        expect(e.province == .ontario && on.cppBaseMax == 3_477, "Ontario's brackets")
        expect(abs(PayrollEngine.c(clipped.federal) - e.federal - 5_636) <= 1, "federal \(e.federal) vs \(PayrollEngine.c(clipped.federal))")
    }

    /// The same job without QPIP is in Ontario: CPP at 5.75% and EI at $1.64 per $100, as before; every province but
    /// Quebec keeps the CPP and EI figures.
    func elsewhereKeepsCPP() {
        let d = household(gross: 300_000, qpip: false)
        guard let w = d.payWorking(of: d.payroll!, scheduled: Day(2027, 1, 15)) else { return expect(false, "a stub") }
        expect(w.employment == .ontario)
        expect(w.pay.total(.cpp) == PayrollEngine.c(0.0575 * (3_000 - 3_500.0 / 24)) && w.pay.total(.ei) == PayrollEngine.c(0.0164 * 3_000),
               "\(w.pay.total(.cpp)) \(w.pay.total(.ei))")
        for y in [2026, 2027, 2028] {
            let ab = PayrollTables.year(y, .alberta)
            for p in Province.allCases where p != .quebec {
                let t = PayrollTables.year(y, p)
                expect([t.cppRate, t.cppBaseRate, t.cppMax, t.cppBaseMax, t.cpp2Rate, t.cpp2Max, t.eiRate, t.eiMax]
                       == [ab.cppRate, ab.cppBaseRate, ab.cppMax, ab.cppBaseMax, ab.cpp2Rate, ab.cpp2Max, ab.eiRate, ab.eiMax], "\(p.name) \(y)")
            }
        }
        expect(PayrollTables.year(2026, .ontario).cppRate == 0.0595 && PayrollTables.year(2026, .ontario).eiMax == 1_123.07, "CPP and EI 2026")
        let rest = pays(d, in: 2027)
        expect(rest.reduce(0) { $0 + $1.total(.ei) } == PayrollEngine.c(1_161.12), "EI to the rest of Canada's maximum")
    }

    /// A Quebec household's job whose statements have no QPIP line is in Quebec because the household is: the Pay screen's
    /// coming pays say QPP, not CPP, in their notes and column. An Ontario household's says CPP. (Wording check.)
    func quebecHomeSaysQPP() {
        var d = household(gross: 900_000, qpip: false)
        d.settings.home = .quebec
        let job = d.payroll!
        expect(job.employment(d.settings.home).pension == "QPP" && Province.ontario.pension == "CPP", "the job's plan")
        let notes = { (d: AppData) -> [String] in
            let ps = pays(d, in: 2027), dec = d.payroll!.statements.max { $0.payDate < $1.payDate }
            return zip([dec] + ps.dropLast().map(Optional.some), ps).compactMap {
                PayrollEngine.comingNote(from: $0, to: $1, pension: d.payroll!.employment(d.settings.home).pension)
            }
        }
        let quebec = notes(d)
        expect(quebec.contains("New year: QPP and EI start again") && quebec.contains("QPP maxed out")
               && quebec.contains("QPP2 maxed out") && !quebec.contains { $0.contains("CPP") }, "\(quebec)")
        d.settings.home = .ontario
        let ontario = notes(d)
        expect(ontario.contains("New year: CPP and EI start again") && ontario.contains("CPP maxed out")
               && !ontario.contains { $0.contains("QPP") }, "\(ontario)")
    }
}

extension QuebecPayChecks: CheckList {
    static var checks: [Check] {
        [
            ("takesQPPAndQuebecEI", { QuebecPayChecks().takesQPPAndQuebecEI() }),
            ("takesThe2026Figures", { QuebecPayChecks().takesThe2026Figures() }),
            ("stopsAtQuebecsMaximums", { QuebecPayChecks().stopsAtQuebecsMaximums() }),
            ("estimateHoldsToQuebecsMaximums", { QuebecPayChecks().estimateHoldsToQuebecsMaximums() }),
            ("elsewhereKeepsCPP", { QuebecPayChecks().elsewhereKeepsCPP() }),
            ("quebecHomeSaysQPP", { QuebecPayChecks().quebecHomeSaysQPP() }),
        ]
    }
}
