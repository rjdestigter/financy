import Foundation

// get_mortgage: the mortgage as the Mortgage screen shows it, for an assistant asked how it's going. It reads the same
// forecast's schedule (`Projection.mortgage` and `mortgageBaseline`) as the screen, and changes nothing.

extension AssistantTools {
    /// How many of the payments after today the answer lists, as the screen's schedule does before "Show all".
    static let mortgageNextPayments = 12

    nonisolated(unsafe) static let getMortgageTool: [String: Any] = [
        "name": "get_mortgage",
        "description": "The mortgage as the app's Mortgage screen shows it, to answer \"how's my mortgage?\" or \"when will it be paid off?\": what's owed today and on the last statement, the interest rate and how it compounds, the term and when it renews, the regular payment (with its property tax part) and how often it's made, the next payments split into interest and principal, the payoff date with the extra payments and with regular payments alone and the interest the extras save, what's owed at the end of each year, and each extra payment, one-time or repeating: its amount, when it's due, the ones already made and those still to come, with next year's extras against the prepayment limit. \(needsSwitch)",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    func assistantMortgage(_ f: AssistantForecast, today: Day) -> AssistantResult {
        let looked = "your mortgage"
        guard let m = mortgage else {
            return AssistantResult(text: AppData.json([
                "today": today.description, "mortgage": NSNull(),
                "note": "No mortgage set up. An assistant can set one up from the mortgage statement with set_up_mortgage."
            ] as [String: Any]), looked: looked)
        }
        let usd = AppData.dollars
        let plan = f.near.mortgage, base = f.near.mortgageBaseline
        let cal = BusinessCalendar(years: (today.year - 1)...(today.year + 2), settings: settings)
        let rows = plan?.rows ?? []
        let ahead = rows.filter { $0.date > today }

        func row(_ r: MortgageRow) -> [String: Any] {
            var o: [String: Any] = ["date": r.date.description, "kind": r.kind == .extra ? "extra" : "regular", "payment": usd(r.payment),
                                    "interest": usd(r.interest), "principal": usd(r.principal), "owedAfter": usd(r.balance)]
            if r.tax != 0 { o["propertyTax"] = usd(r.tax) }
            if let n = r.planName { o["extraPayment"] = n }
            if let why = r.movedReason { o["moved"] = why }
            return o
        }

        var regular: [String: Any] = [
            "from": account(m.payFromAccountID)?.name ?? "an account",
            "frequency": HowOften(m.paymentSchedule.recurrence)?.rawValue ?? m.paymentSchedule.recurrence.label,
            "changes": m.payments.sorted { $0.from < $1.from }.map { p -> [String: Any] in
                var o: [String: Any] = ["from": p.from.description, "amount": usd(p.amount), "propertyTax": usd(p.taxPortion)]
                if !p.note.isEmpty { o["note"] = p.note }
                return o
            }
        ]
        if let p = m.currentPayment { regular["amount"] = usd(p.amount); regular["propertyTax"] = usd(p.taxPortion) }
        if let next = ahead.first(where: { $0.kind == .regular }) { regular["next"] = row(next) }

        var payoff: [String: Any] = [:]
        if let d = plan?.payoffDate {
            payoff["date"] = d.description
            if let r = m.renewalDate { payoff["beforeRenewal"] = d <= r }
        }
        if let b = base?.payoffDate {
            payoff["regularPaymentsAlone"] = b.description
            if let d = plan?.payoffDate { payoff["monthsEarly"] = max(0, monthsBetween(d, b)) }
        }
        if let saved = f.near.mortgageInterestSaved { payoff["interestSavedByExtras"] = usd(saved) }
        if plan?.payoffDate != nil {
            payoff["interestStillToPay"] = usd(ahead.reduce(0) { $0 + $1.interest })
        } else if plan != nil {
            payoff["note"] = "Not paid off within the \(MortgageEngine.forecastYears) years the forecast runs, at this payment."
        }

        // What's owed at the end of each year to the payoff, from the schedule's last payment that year.
        var yearEnds: [[String: Any]] = []
        if let last = rows.last?.date.year, last >= today.year {
            for y in today.year...last {
                guard let r = rows.last(where: { $0.date.year == y }) else { continue }
                yearEnds.append(["year": y, "owed": usd(r.balance)])
            }
        }

        let extras: [[String: Any]] = m.extras.map { p in
            var o = mortgageExtraContext(p, today: today, calendar: cal)
            o["amount"] = usd(p.amount.typical)
            // Made: recorded payments the app matched to this plan.
            let made = transactions
                .filter { $0.accountID == m.payFromAccountID && $0.ruleID == p.id && $0.fulfills != nil && $0.amount < 0 }
                .sorted { $0.date < $1.date }
            if !made.isEmpty { o["made"] = made.map { ["date": $0.date.description, "amount": usd(-$0.amount)] as [String: Any] } }
            let toCome = ahead.filter { $0.kind == .extra && $0.planID == p.id }
            if !toCome.isEmpty {
                o["stillToCome"] = ["count": toCome.count, "total": usd(toCome.reduce(0) { $0 + $1.payment }),
                                    "next": row(toCome[0])] as [String: Any]
            }
            // A one-time payment is due on its day as moved off a weekend or holiday, as the forecast has it.
            if case .once(let day) = p.schedule.recurrence, made.isEmpty,
               cal.adjust(day, p.schedule.shift, p.schedule.calendar) <= today {
                o["note"] = "Its day has passed and no payment was recorded for it."
            }
            return o
        }

        let nextYear = today.year + 1, planned = plan?.extrasByYear[nextYear] ?? 0
        let limitFrom = m.prepaymentLimitPerYear == nil ? "the usual 20% of the original amount" : "the agreement"
        var prepay: [String: Any] = ["year": nextYear, "extrasPlanned": usd(planned), "limit": usd(m.prepaymentCap), "limitFrom": limitFrom]
        if planned > m.prepaymentCap { prepay["overBy"] = usd(planned - m.prepaymentCap) }

        var term: [String: Any] = ["name": m.termName, "originalAmount": usd(m.originalAmount)]
        if let s = m.termStart { term["start"] = s.description }
        if let r = m.renewalDate { term["renews"] = r.description }

        var out: [String: Any] = [
            "today": today.description, "account": account(m.accountID)?.name ?? "Mortgage",
            "owedToday": usd(f.near.mortgageOwedToday(m)),
            "lastBalance": ["owed": usd(m.balance), "asOf": m.balanceDate.description] as [String: Any],
            "rate": ["yearly": m.annualRate, "effectiveYearly": m.effectiveAnnualRate, "compounding": m.compounding.label] as [String: Any],
            "term": term, "regularPayment": regular, "payoff": payoff, "owedAtYearEnd": yearEnds,
            "nextPayments": ahead.prefix(AssistantTools.mortgageNextPayments).map(row),
            "extraPayments": extras, "prepayments": prepay
        ]
        if plan?.payoffDate.map({ $0 <= today }) == true { out["paidOff"] = true }
        out["notes"] = [
            "Rates are fractions: 0.0429 is 4.29%. Each regular payment includes its property tax part, which goes to the property tax account, not the mortgage.",
            "Interest builds up daily and is charged with each regular payment; extra payments go straight to principal. Figures after today are the app's forecast from the last balance, an estimate rather than the lender's numbers.",
            "The person changes the mortgage on Financy's Mortgage screen, or an assistant with update_mortgage."
        ]
        return AssistantResult(text: AppData.json(out), looked: looked)
    }
}
