import Foundation

// update_mortgage: after a renewal, a new payment or a decision to pay extra. It changes the mortgage set_up_mortgage
// made, as the Mortgage screen does (`setMortgageBalance`, `setMortgagePayment`, `saveMortgageExtra`). The app holds
// one rate, so a new one comes with the balance it starts from.

extension AssistantTools {
    nonisolated(unsafe) static let updateMortgageTool: [String: Any] = [
        "name": "update_mortgage",
        "description": "Changes the mortgage that's set up, as the app's Mortgage screen does: after a renewal (`rate` with the `balance` and `asOf` it starts from, `termName`, `renewalDate`), a new regular payment from a day on (`payment`, `paymentFrom`, `propertyTax`), the yearly prepayment limit, or an extra payment straight to principal (`extra`): a one-time extra payment (`frequency` \"once\", `startDate` the day it's paid, today or earlier too; `name` can be left out) or a repeating one. An `extra` with the name of one already there changes it (get_finance_context lists them); `enabled` false switches it off. How often the payment is made and the account it comes from stay as they are. Refused when a payment wouldn't cover its interest. \(undoAndSwitch)",
        "inputSchema": ["type": "object",
                        "properties": [
                            "balance": ["type": "number", "description": "What's owed, dollars, as of `asOf`."],
                            "asOf": ["type": "string", "description": "yyyy-mm-dd the balance is as of, today or earlier."],
                            "rate": ["type": "number", "description": "Yearly rate in percent, 4.29 for 4.29%. Only with `balance` and `asOf`."],
                            "termName": ["type": "string", "description": "e.g. \"5-year fixed\"."],
                            "renewalDate": ["type": "string", "description": "yyyy-mm-dd the term ends."],
                            "prepaymentLimit": ["type": "number", "description": "Dollars a year that can be paid extra without a penalty."],
                            "payment": ["type": "number", "description": "The whole regular payment leaving the bank account, property tax included."],
                            "paymentFrom": ["type": "string", "description": "yyyy-mm-dd of the first payment of that amount; the next payment day if left out."],
                            "propertyTax": ["type": "number", "description": "With `payment`: the part of it that goes to property tax."],
                            "extra": ["type": "object",
                                      "description": "An extra payment straight to principal: one-time (`frequency` \"once\") or repeating.",
                                      "properties": [
                                        "name": ["type": "string", "description": "Needed for a repeating one. A one-time one without it is called \"\(extraNameStart), <its day>\"."],
                                        "amount": ["type": "number", "description": "Dollars each time; needed for a new one."],
                                        "frequency": ["type": "string", "enum": ["once"] + scheduleFrequencies.map(\.rawValue),
                                                      "description": "\"once\" for a one-time extra payment; monthly if left out."],
                                        "startDate": ["type": "string", "description": "yyyy-mm-dd of the first one, or of the one-time one: today or earlier is fine."],
                                        "endDate": ["type": "string", "description": "yyyy-mm-dd of the last one."],
                                        "enabled": ["type": "boolean", "description": "false switches it off; it isn't deleted."]]]]]
    ]

    /// How a one-time extra payment's name starts when the assistant gives none; its day follows.
    static let extraNameStart = "Extra payment"
}

extension AppData {
    mutating func assistantUpdateMortgage(_ args: [String: Any], today: Day) throws -> AssistantResult {
        // On a copy, so a refusal part way through leaves nothing changed.
        var copy = self
        do {
            let r = try copy.updateMortgage(args, today: today)
            self = copy
            return r
        } catch let e as AssistantError { throw e.nothingChanged }
    }

    private mutating func updateMortgage(_ args: [String: Any], today: Day) throws -> AssistantResult {
        guard let was = mortgage else { throw AssistantError("No mortgage is set up yet; set_up_mortgage makes it from a statement.") }
        if ["frequency", "paymentDate", "payFrom", "account"].contains(where: { args[$0] != nil }) {
            throw AssistantError("How often the payment is made and the account it comes from stay as they are: the Mortgage screen doesn't change them either.")
        }
        if args["delete"] != nil || args["remove"] != nil {
            throw AssistantError("An extra schedule isn't deleted here; give it `enabled` false to switch it off.")
        }
        let balance = try AppData.optionalCents(args["balance"], "balance")
        let known = try AppData.assistantDay(args["asOf"], "asOf")
        let percent = try AppData.assistantPercent(args["rate"], "rate")
        guard (balance == nil) == (known == nil) else { throw AssistantError("`balance` and `asOf` go together: what's owed, and the day it's as of.") }
        if let balance, balance <= 0 { throw AssistantError("`balance` should be dollars, more than zero.") }
        if let known, known > today { throw AssistantError("`asOf` is after today; a new balance or rate is given once it's in force.") }
        if percent != nil, balance == nil {
            throw AssistantError("A new rate needs the `balance` and `asOf` it starts from: the app holds one rate, and it would otherwise apply to the past.")
        }
        if let percent, !ReadMortgage.ratePercents.contains(percent) {
            throw AssistantError("A rate of \(percent)% doesn't look like a mortgage's. Give it in percent as printed: 4.29 for 4.29%.")
        }
        let termName = try AppData.assistantText(args["termName"], "termName")
        let renewal = try AppData.assistantDay(args["renewalDate"], "renewalDate")
        let limit = try AppData.optionalCents(args["prepaymentLimit"], "prepaymentLimit")
        if let limit, limit < 0 { throw AssistantError("`prepaymentLimit` should be dollars, zero or more.") }
        let payment = try AppData.optionalCents(args["payment"], "payment")
        let paymentFrom = try AppData.assistantDay(args["paymentFrom"], "paymentFrom")
        let tax = try AppData.optionalCents(args["propertyTax"], "propertyTax")
        if payment == nil, paymentFrom != nil || tax != nil { throw AssistantError("`paymentFrom` and `propertyTax` go with `payment`.") }
        if let payment, payment <= 0 { throw AssistantError("`payment` should be dollars, more than zero.") }
        if let payment, let tax, tax < 0 || tax >= payment {
            throw AssistantError("`propertyTax` is the part of each payment that goes to property tax: zero or more, and less than the payment.")
        }

        var changes: [String] = []
        if let balance, let known {
            // By the day it's known, not the payment day it's held as of: a balance imported mid-month is older than a
            // statement after it, though that statement is held as of an earlier payment day.
            guard known >= mortgageBalanceKnown(was) else {
                throw AssistantError("The app has a newer balance than \(known.medium) already. Give one as of then or later.")
            }
            let account = accounts.first { $0.id == was.accountID }
            setMortgageBalance(balance, known: known)
            if mortgage!.balance != was.balance || mortgage!.balanceDate != was.balanceDate || mortgage!.balanceKnown != was.balanceKnown
                || mortgage!.balanceInterest != was.balanceInterest
                || accounts.first(where: { $0.id == was.accountID }) != account {
                changes.append("balance \(Money.format(balance)) as of \(known.medium)")
            }
        }
        if let percent, percent / 100 != was.annualRate {
            mortgage!.annualRate = percent / 100
            changes.append("rate \(percent)%")
        }
        let start = mortgage!.balanceDate
        if let termName, termName != was.termName { mortgage!.termName = termName; changes.append("term “\(termName)”") }
        if let renewal {
            guard renewal > start else { throw AssistantError("`renewalDate` is the day the term ends, so it comes after the balance's date (\(start.medium)).") }
            if renewal != was.renewalDate { mortgage!.renewalDate = renewal; changes.append("renews \(renewal.medium)") }
        }
        if let limit, limit != was.prepaymentLimitPerYear { mortgage!.prepaymentLimitPerYear = limit; changes.append("prepayment limit \(Money.format(limit)) a year") }
        var setFrom: Day?
        if let payment {
            let from = try paymentFrom.map(mortgagePaymentStart) ?? nextMortgagePayment(onOrAfter: today)
            guard from >= start else {
                throw AssistantError("`paymentFrom` (\(from.medium)) is before the balance's date (\(start.medium)), which already counts every payment up to then.")
            }
            let taxPart = tax ?? mortgage!.payment(on: from)?.taxPortion ?? 0
            guard taxPart < payment else { throw AssistantError("The payment is less than its property tax part; give `propertyTax` too.") }
            // A change the screen made from the due day moves to the day it's paid, so it doesn't win again later.
            if let asked = paymentFrom, asked != from, let i = mortgage!.payments.lastIndex(where: { $0.from == asked }) {
                mortgage!.payments[i].from = from
            }
            setFrom = from
            let same = mortgage!.payments.last { $0.from == from }
            if same?.amount != payment || same?.taxPortion != taxPart {
                setMortgagePayment(payment, taxPortion: taxPart, from: from)
                changes.append("payment \(Money.format(payment)) from \(from.medium)\(tax.map { " (property tax \(Money.format($0)))" } ?? "")")
            }
        }
        var added: String?
        if let given = args["extra"], !(given is NSNull) {
            guard let extra = given as? [String: Any] else { throw AssistantError("`extra` should be an object, with a `name` for a repeating one.") }
            if let said = try updateExtra(extra, today: today) {
                changes.append(said.text)
                if said.added { added = said.text }
            }
        }

        // A payment that doesn't cover its interest never pays anything off: a figure was misread.
        if balance != nil || percent != nil || payment != nil, let m = mortgage, let interest = m.interestPerPayment,
           let short = mortgagePaymentsAhead(m).first(where: { $0.amount - $0.taxPortion <= interest }) {
            // The interest is told only when it comes from a balance the assistant sent.
            let figure = balance != nil ? ": each payment has about \(Money.format(interest)) of interest in it" : ""
            // A payment the app holds is named only when reading is on, or when it's the one just sent.
            let named = settings.claudeReads == true || (short.from == setFrom && short.amount == payment)
            let which = named ? "the payment of \(Money.format(short.amount)) from \(short.from.medium)" : "a regular payment the app has"
            throw AssistantError("It doesn't work out\(figure), and \(which) doesn't cover it, so nothing would be paid off. Check the rate, the balance and the payment.")
        }
        guard !changes.isEmpty else { return AssistantResult(text: "The mortgage already is as asked. Nothing changed.") }
        // Payments already recorded are split again by the mortgage as it is now, as setting it up and importing do.
        splitMortgagePayments()
        let list = changes.joined(separator: ", ")
        if let added, changes.count == 1 {
            let sentence = added.prefix(1).uppercased() + added.dropFirst()
            return AssistantResult(text: "\(sentence). The Mortgage screen and the forecast go by it now.", banner: "\(added).")
        }
        return AssistantResult(text: "Changed the mortgage: \(list). The Mortgage screen and the forecast go by it now.", banner: "updated the mortgage: \(list).")
    }

    /// The first regular payment day on or after `day`.
    private func nextMortgagePayment(onOrAfter day: Day) throws -> Day {
        guard let s = mortgage?.paymentSchedule else { return day }
        let calendar = BusinessCalendar(years: (day.year - 1)...(day.year + 1), settings: settings)
        guard let next = s.occurrences(from: day, through: day.adding(months: 2), calendar: calendar).first else {
            throw AssistantError("The payment has no day coming up to start from; give `paymentFrom`.")
        }
        return min(next.nominal, next.actual)
    }

    /// The day a new payment starts for the one due on `day`: a payment moved earlier for a holiday is made, and counted,
    /// on the earlier day.
    private func mortgagePaymentStart(_ day: Day) -> Day {
        guard let s = mortgage?.paymentSchedule else { return day }
        let calendar = BusinessCalendar(years: (day.year - 1)...(day.year + 1), settings: settings)
        let o = s.occurrences(from: day.adding(months: -1), through: day.adding(months: 1), calendar: calendar).first { $0.nominal == day }
        return o.map { min($0.nominal, $0.actual) } ?? day
    }

    /// Adds the extra payment, or changes the one with its name in what's given. Says what changed, and whether it's new;
    /// nil when nothing did.
    private mutating func updateExtra(_ e: [String: Any], today: Day) throws -> (text: String, added: Bool)? {
        let given = try AppData.assistantText(e["name"], "extra.name")
        let often = try AppData.assistantText(e["frequency"], "extra.frequency")?.lowercased()
        let start = try AppData.assistantDay(e["startDate"], "extra.startDate")
        guard given != nil || often == "once" else {
            throw AssistantError("`extra` needs a `name`, unless it's a one-time extra payment (`frequency` \"once\"), which is named by its day.")
        }
        let name = given ?? unusedExtraName(on: start ?? AppData.usualExtraStart(today))
        let same = given == nil ? [] : mortgage!.extras.filter { $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame }
        guard same.count < 2 else { throw AssistantError("\(same.count) extra schedules are called “\(name)”. The user tells them apart on the Mortgage screen.") }
        let amount = try AppData.optionalCents(e["amount"], "extra.amount")
        if let amount, amount <= 0 { throw AssistantError("`extra.amount` should be dollars, more than zero.") }
        let how = often.flatMap(HowOften.init(rawValue:))
        if let often, often != "once", how.map(AssistantTools.scheduleFrequencies.contains) != true {
            throw AssistantError("`extra.frequency` should be once or \(HowOften.list(AssistantTools.scheduleFrequencies)).")
        }
        let end = try AppData.assistantDay(e["endDate"], "extra.endDate")
        let enabled = try AppData.assistantFlag(e["enabled"], "extra.enabled")

        var plan: ExtraPaymentPlan
        var said: [String] = []
        if let found = same.first {
            plan = found
            // Both together: a schedule's start isn't always the day it's paid on.
            if (start == nil) != (often == nil) { throw AssistantError("To change when “\(found.name)” is paid, give `frequency` with `startDate`.") }
            if let often {
                let first = start ?? found.schedule.start
                plan.schedule.recurrence = often == "once" ? .once(first) : how!.recurrence(from: first)
                plan.schedule.start = first
                said.append("\(often) from \(first.medium)")
            }
        } else {
            guard let amount else { throw AssistantError("A new extra payment needs its `amount`.") }
            let first = start ?? AppData.usualExtraStart(today)
            let recurrence: Recurrence = often == "once" ? .once(first) : (how ?? .monthly).recurrence(from: first)
            plan = ExtraPaymentPlan(name: name, amount: .fixed(amount), schedule: Schedule(recurrence, shift: .before, start: first),
                                    matchText: ExtraPaymentPlan.usualMatchText)
            // Said by the day it's paid: a weekend or holiday moves it to the business day before.
            let paid = firstPaidDay(plan.schedule)
            let when = "\(paid.short), \(paid.year)" + (paid == first ? "" : " (the business day before \(first.short))")
            said.append(often == "once" ? "added a one-time extra payment of \(Money.format(amount)) on \(when)"
                                        : "added an extra payment of \(Money.format(amount)) \(often ?? "monthly") from \(when)")
        }
        if let amount, plan.amount != .fixed(amount), same.first != nil { plan.amount = .fixed(amount); said.insert(Money.format(amount), at: 0) }
        if let end {
            guard end >= plan.schedule.start else { throw AssistantError("`extra.endDate` is before its start (\(plan.schedule.start.medium)).") }
            if plan.schedule.end != .on(end) { plan.schedule.end = .on(end); said.append("until \(end.medium)") }
        }
        if case .on(let last) = plan.schedule.end, last < plan.schedule.start {
            throw AssistantError("“\(plan.name)” ends \(last.medium), before its new start (\(plan.schedule.start.medium)). Give `endDate` too.")
        }
        if let enabled, enabled != plan.enabled { plan.enabled = enabled; said.append(enabled ? "switched on" : "switched off") }
        guard plan != same.first else { return nil }
        saveMortgageExtra(plan)
        guard same.isEmpty else { return ("extra “\(plan.name)”: \(said.joined(separator: ", "))", false) }
        // A payment before the balance's day is already in what's owed, so it changes nothing ahead.
        let counted = firstPaidDay(plan.schedule) <= mortgage!.balanceDate
            ? "; the balance, as of \(mortgage!.balanceDate.medium), already counts it" : ""
        return ("\(said.joined(separator: ", ")), straight to principal, called “\(plan.name)”\(counted)", true)
    }

    /// The day a schedule's first payment is made, moved for a weekend or holiday as the forecast moves it.
    private func firstPaidDay(_ s: Schedule) -> Day {
        let calendar = BusinessCalendar(years: (s.start.year - 1)...(s.start.year + 1), settings: settings)
        let first = s.occurrences(from: s.start.adding(days: -ExtraPaymentPlan.moveDays), through: s.start.adding(months: 1), calendar: calendar).first
        return first?.actual ?? s.start
    }

    /// The day a new extra payment is made when none is given: the usual day of next month.
    private static func usualExtraStart(_ today: Day) -> Day {
        today.firstOfMonth.adding(months: 1).adding(days: ExtraPaymentPlan.usualDay - 1)
    }

    /// A one-time extra payment's name when none is given: its day, and a number when another already has that name.
    private func unusedExtraName(on day: Day) -> String {
        let taken = Set(mortgage!.extras.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() })
        let base = "\(AssistantTools.extraNameStart), \(day.medium)"
        var name = base, n = 1
        while taken.contains(name.lowercased()) { n += 1; name = "\(base) (\(n))" }
        return name
    }
}
