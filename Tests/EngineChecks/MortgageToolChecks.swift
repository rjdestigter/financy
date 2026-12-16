import Foundation
import FinanceCore

/// get_mortgage: the Mortgage screen's figures for an assistant, only with reading on, and in the history.
struct MortgageToolChecks {
    let today = Day(2026, 12, 5)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }
    func ask(_ d: inout AppData) throws -> [String: Any] {
        object(try d.runAssistantTool("get_mortgage", [:], today: today, documents: nil).text)
    }

    /// What's owed, the payment, the payoff dates, the interest saved and the next payments are the screen's, from the
    /// same forecast. Nothing changes.
    func matchesTheScreen() throws {
        var d = allowed()
        let before = d
        let r = try d.runAssistantTool("get_mortgage", [:], today: today, documents: nil)
        expect(d == before, "changed nothing")
        expect(r.looked == "your mortgage" && r.banner == nil, "\(r.looked ?? "-")")
        let o = object(r.text), m = d.mortgage!
        let p = ProjectionEngine.project(d, today: today), plan = p.mortgage!, base = p.mortgageBaseline!

        expect(cents(o["owedToday"]) == p.mortgageOwedToday(m) && p.mortgageOwedToday(m) == 31_864_277, "owed \(o["owedToday"] ?? "-")")
        let last = o["lastBalance"] as? [String: Any] ?? [:]
        expect(cents(last["owed"]) == 31_864_277 && last["asOf"] as? String == "2026-12-01", "\(last)")
        let rate = o["rate"] as? [String: Any] ?? [:]
        let effective = rate["effectiveYearly"] as? Double ?? 0
        expect(rate["yearly"] as? Double == 0.0429 && abs(effective - m.effectiveAnnualRate) < 1e-12, "\(rate)")
        let term = o["term"] as? [String: Any] ?? [:]
        expect(term["name"] as? String == "5-year fixed" && term["renews"] as? String == "2030-06-01"
               && cents(term["originalAmount"]) == 37_200_000, "\(term)")

        let regular = o["regularPayment"] as? [String: Any] ?? [:]
        expect(cents(regular["amount"]) == 214_860 && cents(regular["propertyTax"]) == 31_000
               && regular["frequency"] as? String == "monthly"
               && regular["from"] as? String == d.account(m.payFromAccountID)?.name, "\(regular)")
        let next = regular["next"] as? [String: Any] ?? [:]
        let firstRegular = plan.rows.first { $0.kind == .regular && $0.date > today }!
        expect(next["date"] as? String == "2027-01-01" && firstRegular.date == Day(2027, 1, 1)
               && cents(next["interest"]) == firstRegular.interest
               && cents(next["principal"]) == firstRegular.principal, "\(next)")

        let payoff = o["payoff"] as? [String: Any] ?? [:]
        expect(payoff["date"] as? String == plan.payoffDate?.description
               && payoff["regularPaymentsAlone"] as? String == base.payoffDate?.description,
               "\(payoff)")
        let saved = cents(payoff["interestSavedByExtras"])
        expect(saved == base.totalInterest - plan.totalInterest && saved ?? 0 > 0
               && payoff["beforeRenewal"] as? Bool == false, "\(payoff)")

        let ahead = plan.rows.filter { $0.date > today }
        expect(cents(payoff["interestStillToPay"]) == ahead.reduce(0) { $0 + $1.interest }, "interest still to pay \(payoff)")
        let rows = o["nextPayments"] as? [[String: Any]] ?? []
        let screen = Array(ahead.prefix(12))
        expect(rows.count == 12 && rows.map { $0["date"] as? String ?? "" } == screen.map(\.date.description)
               && rows.map { cents($0["owedAfter"]) ?? -1 } == screen.map(\.balance), "\(rows.map { $0["date"] ?? "" })")

        let extras = o["extraPayments"] as? [[String: Any]] ?? []
        let lump = extras.first ?? [:], toCome = lump["stillToCome"] as? [String: Any] ?? [:]
        expect(extras.count == 1 && lump["name"] as? String == "Year-end lump sum" && cents(lump["amount"]) == 250_000
               && lump["frequency"] as? String == "yearly", "\(lump)")
        let lumps = plan.rows.filter { $0.kind == .extra && $0.date > today }
        expect((toCome["next"] as? [String: Any])?["date"] as? String == "2026-12-18" && toCome["count"] as? Int == lumps.count
               && cents(toCome["total"]) == lumps.reduce(0) { $0 + $1.payment }, "\(toCome)")
        let prepay = o["prepayments"] as? [String: Any] ?? [:]
        expect(prepay["year"] as? Int == 2027 && cents(prepay["extrasPlanned"]) == 250_000 && cents(prepay["limit"]) == 7_440_000
               && prepay["overBy"] == nil, "\(prepay)")
        let years = o["owedAtYearEnd"] as? [[String: Any]] ?? []
        expect(years.first?["year"] as? Int == 2026 && years.last?["year"] as? Int == plan.payoffDate?.year
               && cents(years.last?["owed"]) == 0,
               "\(years.first ?? [:]) … \(years.last ?? [:])")
    }

    /// Money is conserved in the answer: each payment is its interest, principal and property tax, and what's owed
    /// drops by each principal from today's figure on.
    func partsAddUp() throws {
        var d = allowed()
        let o = try ask(&d)
        var owed = cents(o["owedToday"]) ?? 0
        for r in o["nextPayments"] as? [[String: Any]] ?? [] {
            let pay = cents(r["payment"]) ?? 0, interest = cents(r["interest"]) ?? 0, principal = cents(r["principal"]) ?? 0
            expect(pay == interest + principal + (cents(r["propertyTax"]) ?? 0), "\(r)")
            owed -= principal
            expect(cents(r["owedAfter"]) == owed, "\(r["date"] ?? "-"): \(owed)")
        }
    }

    /// A one-time extra is listed with its day and amount, still to come or made, and moves the payoff earlier; one
    /// whose day passed with nothing recorded says so.
    func oneTimeExtra() throws {
        var d = allowed()
        let without = try ask(&d)["payoff"] as? [String: Any] ?? [:]
        let bonus = ExtraPaymentPlan(name: "Bonus", amount: .fixed(1_000_000),
                                     schedule: Schedule(.once(Day(2027, 3, 15)), start: Day(2027, 3, 15)))
        d.mortgage!.extras.append(bonus)
        var o = try ask(&d)
        var once = (o["extraPayments"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "Bonus" } ?? [:]
        let toCome = once["stillToCome"] as? [String: Any] ?? [:]
        expect(once["frequency"] as? String == "once" && once["date"] as? String == "2027-03-15" && cents(once["amount"]) == 1_000_000
               && toCome["count"] as? Int == 1 && cents(toCome["total"]) == 1_000_000 && once["made"] == nil, "\(once)")
        let with = o["payoff"] as? [String: Any] ?? [:]
        expect((with["date"] as? String ?? "") < (without["date"] as? String ?? ""), "\(with["date"] ?? "-") vs \(without["date"] ?? "-")")
        expect(cents((o["prepayments"] as? [String: Any])?["extrasPlanned"]) == 1_250_000, "\(o["prepayments"] ?? "-")")

        // Made: the payment recorded for it, and past its day.
        let later = Day(2027, 4, 1)
        d.transactions.append(Transaction(accountID: d.mortgage!.payFromAccountID, date: Day(2027, 3, 15), payee: "Mortgage prepayment",
                                          amount: -1_000_000, isTransfer: true, ruleID: bonus.id, fulfills: Day(2027, 3, 15)))
        o = object(try d.runAssistantTool("get_mortgage", [:], today: later, documents: nil).text)
        once = (o["extraPayments"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "Bonus" } ?? [:]
        let made = once["made"] as? [[String: Any]] ?? []
        expect(made.count == 1 && made.first?["date"] as? String == "2027-03-15" && cents(made.first?["amount"]) == 1_000_000
               && once["stillToCome"] == nil && once["note"] == nil, "\(once)")

        // Its day passed with nothing recorded.
        d.transactions.removeLast()
        o = object(try d.runAssistantTool("get_mortgage", [:], today: later, documents: nil).text)
        once = (o["extraPayments"] as? [[String: Any]] ?? []).first { $0["name"] as? String == "Bonus" } ?? [:]
        expect((once["note"] as? String ?? "").contains("no payment was recorded") && once["made"] == nil, "\(once)")
    }

    /// Two plans with one name each list only their own payments, and one switched off has none.
    func sameNameExtras() throws {
        var d = allowed()
        d.mortgage!.extras = [
            ExtraPaymentPlan(name: "New schedule", amount: .fixed(100_000), schedule: Schedule(.monthly(.day(15)), start: Day(2027, 1, 15),
                                                                                                end: .on(Day(2027, 3, 15)))),
            ExtraPaymentPlan(name: "New schedule", amount: .fixed(200_000), schedule: Schedule(.monthly(.day(15)), start: Day(2027, 1, 15)),
                             enabled: false),
        ]
        let extras = try ask(&d)["extraPayments"] as? [[String: Any]] ?? []
        let on = extras.first?["stillToCome"] as? [String: Any] ?? [:]
        expect(extras.count == 2 && on["count"] as? Int == 3 && cents(on["total"]) == 300_000
               && extras.last?["stillToCome"] == nil, "\(extras)")
    }

    /// A one-time payment due on a Sunday and moved to Monday is still to come on the Sunday; on the Monday, with nothing
    /// recorded, it's past.
    func oneTimeExtraMovedOffAWeekend() throws {
        var d = allowed()
        let sunday = Day(2027, 3, 14)
        d.mortgage!.extras = [ExtraPaymentPlan(name: "Bonus", amount: .fixed(500_000),
                                               schedule: Schedule(.once(sunday), shift: .after, start: sunday))]
        func bonus(_ day: Day) throws -> [String: Any] {
            let o = object(try d.runAssistantTool("get_mortgage", [:], today: day, documents: nil).text)
            return (o["extraPayments"] as? [[String: Any]])?.first ?? [:]
        }
        let before = try bonus(sunday), on = try bonus(Day(2027, 3, 15))
        let next = (before["stillToCome"] as? [String: Any])?["next"] as? [String: Any] ?? [:]
        expect(next["date"] as? String == "2027-03-15" && before["note"] == nil, "\(before)")
        expect(on["stillToCome"] == nil && (on["note"] as? String ?? "").contains("no payment was recorded"), "\(on)")
    }

    /// A one-time payment moved more than a week by days off is past once its moved day has gone.
    func oneTimeExtraMovedByDaysOff() throws {
        var d = allowed()
        d.settings.extraDaysOff = (15...23).map { Day(2026, 12, $0) }
        let due = Day(2026, 12, 23)
        d.mortgage!.extras = [ExtraPaymentPlan(name: "Bonus", amount: .fixed(10_000),
                                               schedule: Schedule(.once(due), shift: .before, start: due))]
        let o = object(try d.runAssistantTool("get_mortgage", [:], today: Day(2026, 12, 14), documents: nil).text)
        let bonus = (o["extraPayments"] as? [[String: Any]])?.first ?? [:]
        expect((bonus["note"] as? String ?? "").contains("no payment was recorded") && bonus["stillToCome"] == nil, "\(bonus)")
    }

    /// A payment that never pays it off in the years the forecast runs: no interest total, and a note that says so.
    func notPaidOffInTheForecast() throws {
        var d = allowed()
        d.mortgage!.extras = []
        d.mortgage!.payments = [PaymentChange(from: Day(2022, 6, 1), amount: 150_000, taxPortion: 31_000)]
        let payoff = try ask(&d)["payoff"] as? [String: Any] ?? [:]
        expect(payoff["date"] == nil && payoff["interestStillToPay"] == nil
               && (payoff["note"] as? String ?? "").contains("30 years"), "\(payoff)")
    }

    /// Nearly paid off: the last payment is the only one listed, and nothing's owed after it.
    func nearlyPaidOff() throws {
        var d = allowed()
        d.mortgage!.balance = 50_000
        d.mortgage!.extras = []
        let o = try ask(&d)
        let rows = o["nextPayments"] as? [[String: Any]] ?? []
        expect(rows.count == 1 && rows.first?["date"] as? String == "2027-01-01" && cents(rows.first?["owedAfter"]) == 0, "\(rows)")
        expect((o["payoff"] as? [String: Any])?["date"] as? String == "2027-01-01" && o["paidOff"] == nil, "\(o["payoff"] ?? "-")")
        expect((o["extraPayments"] as? [Any])?.isEmpty == true && cents((o["prepayments"] as? [String: Any])?["extrasPlanned"]) == 0)
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        let before = d
        do {
            _ = try d.runAssistantTool("get_mortgage", [:], today: today, documents: nil)
            expect(false, "answered with reading off")
        } catch let off as AssistantSwitchOff {
            expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$"), off.message)
        } catch { expect(false, "\(error)") }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_mortgage") == .sees && AssistantSwitch(tool: "get_mortgage") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        let d = allowed()
        var log: [AssistantActivity] = [], copy = d
        let r = try copy.runAssistantTool("get_mortgage", [:], today: today, documents: nil, client: "Claude")
        log.record("get_mortgage", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        expect(log.count == 1 && log[0].tool == "get_mortgage" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at your mortgage", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_mortgage", date: noon)
        expect(ask.line == "Claude asked to see your mortgage.", ask.line)
    }

    /// No mortgage: it says so plainly rather than failing.
    func noMortgage() throws {
        var d = allowed()
        d.mortgage = nil
        let o = try ask(&d)
        expect(o["mortgage"] is NSNull && (o["note"] as? String ?? "").hasPrefix("No mortgage set up") && o["owedToday"] == nil, "\(o)")
    }
}

extension MortgageToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try MortgageToolChecks().matchesTheScreen() }),
            ("partsAddUp", { try MortgageToolChecks().partsAddUp() }),
            ("oneTimeExtra", { try MortgageToolChecks().oneTimeExtra() }),
            ("sameNameExtras", { try MortgageToolChecks().sameNameExtras() }),
            ("oneTimeExtraMovedOffAWeekend", { try MortgageToolChecks().oneTimeExtraMovedOffAWeekend() }),
            ("oneTimeExtraMovedByDaysOff", { try MortgageToolChecks().oneTimeExtraMovedByDaysOff() }),
            ("notPaidOffInTheForecast", { try MortgageToolChecks().notPaidOffInTheForecast() }),
            ("nearlyPaidOff", { try MortgageToolChecks().nearlyPaidOff() }),
            ("refusedWhileOff", { MortgageToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try MortgageToolChecks().recordedInHistory() }),
            ("noMortgage", { try MortgageToolChecks().noMortgage() }),
        ]
    }
}
