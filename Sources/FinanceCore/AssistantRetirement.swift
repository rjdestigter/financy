import Foundation

// get_retirement: the retirement plan as the Retirement screen shows it, for an assistant asked to review it. It reads
// the same forecast and `retirementForecast` as the screen, in each set of returns, and changes nothing.

extension AssistantTools {
    nonisolated(unsafe) static let retirementTool: [String: Any] = [
        "name": "get_retirement",
        "description": "The retirement plan as the app's Retirement screen shows it, to review it or to answer \"will we have enough to retire?\": whether the money lasts to the age the plan runs to, counting every account, with the chosen returns and with conservative and optimistic ones; what the plan is based on (age, when work ends, CPP and OAS start ages and amounts, workplace pensions and other retirement income, the accounts saved for retirement and what each would hold on the day work ends, the everyday account, selling the home, a partner); and each year from now to the end of the plan: what's spent, what comes in (pay, CPP, OAS, pensions, seniors' benefits), tax, what's taken from savings and from which accounts, and all the money left. Amounts are in today's dollars, except the few the answer's notes name as scheduled. \(needsSwitch)",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    /// The forecast the Retirement screen reads `plan` from in a scenario: the app's own when it handed one over.
    func retirementProjection(_ plan: RetirementPlan, _ s: RateScenario, _ f: AssistantForecast, today: Day) -> Projection {
        f.retirement?(plan, s) ?? ProjectionEngine.project(self, today: today, months: retirementProjectionMonths(plan, today: today), scenario: s)
    }

    func assistantRetirement(_ f: AssistantForecast, today: Day) -> AssistantResult {
        let looked = "your retirement plan"
        guard let plan = resolvedRetirement else {
            return AssistantResult(text: AppData.json([
                "today": today.description, "plan": NSNull(),
                "note": "There's no retirement plan yet. The person sets one up on Financy's Retirement screen."
            ] as [String: Any]), looked: looked)
        }
        let chosen = settings.rateScenario ?? .expected
        func forecast(_ s: RateScenario) -> RetirementForecast {
            retirementForecast(plan, today: today, projection: retirementProjection(plan, s, f, today: today), scenario: s)
        }
        let r = forecast(chosen)
        let others = RateScenario.allCases.filter { $0 != chosen }.map(forecast)
        let usd = AppData.dollars
        func name(_ id: UUID?) -> String? { account(id)?.name }

        func lasting(_ o: RetirementForecast) -> [String: Any] {
            var out: [String: Any] = ["rates": o.scenario.rawValue, "lasts": o.runsOut == nil, "leftAtEnd": usd(o.leftAtEnd)]
            if let d = o.runsOut, let age = o.runsOutAt { out["runsOutAt"] = age; out["runsOutIn"] = AppData.monthKey(d) }
            if let back = o.backAt { out["moneyBackAt"] = back }
            return out
        }
        var onTrack = lasting(r)
        onTrack["answer"] = r.answer
        if let peak = r.peak { onTrack["most"] = ["age": peak.age, "allMoney": usd(peak.money)] as [String: Any] }
        onTrack["otherRates"] = others.map(lasting)

        func income(_ i: RetirementIncome) -> [String: Any] {
            var o: [String: Any] = ["name": i.name, "perYear": usd(i.annual), "fromAge": i.fromAge, "risesWithInflation": i.indexation,
                                    "taxed": i.taxable, "countsAsPension": i.isPension]
            if let to = i.toAge { o["toAge"] = to }
            if let s = i.source { o["source"] = s }
            return o
        }
        // Each person's own CPP and OAS from their start age; `years` holds the household's together.
        let mine = retirementBenefits(plan, today: today)
        let cpp: [String: Any] = ["startAge": plan.cppStartAge, "perYearAt65": usd(r.cppAt65),
                                  "perYearFromStart": usd(Money.cents(mine.cppFromStart)),
                                  "from": r.cppIsEstimate ? "an estimate from pay" : "the person's CPP statement"]
        let oas: [String: Any] = ["startAge": plan.oasStartAge, "yearsInCanada": plan.yearsInCanada,
                                  "perYearFromStart": usd(Money.cents(mine.oas(plan.oasStartAge)))]

        var inputs: [String: Any] = [
            "age": plan.age(on: today), "workEndsAtAge": plan.retireAge, "retiredFrom": plan.retireDay.description,
            "planRunsToAge": plan.lifeExpectancy, "inflation": plan.inflation,
            "cpp": cpp, "oas": oas, "pensionsAndOtherIncome": plan.pensions.map(income),
            "accounts": r.pots.map { pot -> [String: Any] in
                var o: [String: Any] = ["name": pot.name, "today": usd(pot.today), "yearlyRate": pot.rate,
                                        "goingInUntilRetired": usd(pot.goingIn), "takenOutUntilRetired": usd(pot.takenOut),
                                        "growthUntilRetired": usd(pot.growth), "atRetirementAsScheduled": usd(pot.nominalAtRetirement),
                                        "atRetirement": usd(pot.atRetirement)]
                if let reg = pot.registration { o["registration"] = reg.label }
                if let d = pot.balanceDate { o["balanceAsOf"] = d.description }
                return o
            },
            "atRetirement": usd(r.atRetirement)
        ]
        if let d = lastDayOfWork { inputs["lastDayOfWork"] = d.description }
        if let t = r.takeHome { inputs["takeHomePayPerYear"] = usd(t) }
        if let e = r.everyday ?? everydayAccount(plan)?.name { inputs["everydayAccount"] = e }
        if let m = plan.moves {
            inputs["comfortableAmount"] = usd(m.cushion)
            if let x = name(extraAccount(plan)?.id) { inputs["extraGoesInto"] = x }
        }
        if let hs = plan.homeSale, let o = r.homeSale {
            var sale: [String: Any] = ["home": name(hs.homeAccountID) ?? "?", "date": o.date.description, "age": plan.age(on: o.date),
                                       "price": usd(o.price), "sellingCosts": usd(o.costs), "mortgageLeft": usd(o.mortgageLeft),
                                       "proceeds": usd(o.proceeds), "proceedsInTodaysDollars": usd(o.proceedsToday)]
            if let into = name(o.intoAccountID) { sale["into"] = into }
            if hs.rentMonthly > 0 { sale["rentMonthly"] = usd(hs.rentMonthly) }
            inputs["homeSale"] = sale
        }
        if let p = plan.partner {
            var o: [String: Any] = ["name": plan.partnerName, "age": p.age(on: today), "cppStartAge": p.cppStartAge,
                                    "oasStartAge": p.oasStartAge, "yearsInCanada": p.yearsInCanada,
                                    "pensionsAndOtherIncome": p.pensions.map(income), "pensionSplit": plan.splitPension ?? true]
            if let c = p.cppAt65 { o["cppPerYearAt65"] = usd(c) }
            if let b = partnerBenefits(plan, today: today) {
                o["cppPerYearFromStart"] = usd(Money.cents(b.cppFromStart))
                o["oasPerYearFromStart"] = usd(Money.cents(b.oas(p.oasStartAge)))
            }
            inputs["partner"] = o
        }

        // In the order the screen lists where money's taken from.
        let order = moveCandidates(plan).map(\.id)
        let years: [[String: Any]] = r.years.map { y in
            var o: [String: Any] = ["age": y.age, "year": y.year, "spending": usd(y.spending),
                                    "comesIn": usd(y.work + y.cpp + y.oas + y.pensions + y.supplements), "tax": usd(y.tax),
                                    "fromSavings": usd(y.savings), "retirementSavings": usd(y.balance), "everydayAccounts": usd(y.cash),
                                    "allMoney": usd(y.money)]
            for (key, v) in [("pay", y.work), ("cppPaid", y.cpp), ("oasPaid", y.oas), ("pensions", y.pensions),
                             ("seniorsBenefits", y.supplements), ("rent", y.rent), ("putAway", y.putAway)] where v != 0 {
                o[key] = usd(v)
            }
            let from = y.taken.filter { $0.value > 0 }.keys
                .sorted { (order.firstIndex(of: $0) ?? order.count) < (order.firstIndex(of: $1) ?? order.count) }
            if !from.isEmpty { o["takenFrom"] = from.map { name($0) ?? "an account" } }
            return o
        }

        var out: [String: Any] = ["today": today.description, "rates": chosen.rawValue, "onTrack": onTrack, "plan": inputs, "years": years]
        var checks: [String] = r.payrollGaps.map {
            "\($0.name) gets contributions through payroll, but nothing scheduled puts them in, so this forecast leaves them out."
        }
        for job in rules where jobRuleIDs.contains(job.id) && job.isActive && job.schedule.repeats && job.schedule.end == .never {
            checks.append("\(job.name) has no last day set on Pay, so its pay carries on to the end of the plan.")
        }
        if !checks.isEmpty { out["toCheck"] = checks }
        out["notes"] = [
            "Amounts are in today's dollars, at \(String(format: "%g", plan.inflation * 100))% inflation a year, so a figure decades out means what it would buy now. Except, as scheduled in the dollars of their own day: each account's goingInUntilRetired, takenOutUntilRetired, growthUntilRetired and atRetirementAsScheduled, and the home sale's price, sellingCosts, mortgageLeft and proceeds (proceedsInTodaysDollars is that in today's dollars).",
            "`onTrack` counts every account, retirement savings and everyday ones; `leftAtEnd` is all the money at the start of the last year planned to. `otherRates` is the same plan with the other returns.",
            "Each year: `comesIn` is before tax (pay, CPP, OAS, pensions and seniors' benefits, which aren't taxed); `fromSavings` is what's taken from savings before tax; `allMoney` is at the start of the year."
                + (takeHomePayIDs.isEmpty ? "" : " Pay that's only a bank deposit, with no job on the Pay screen, is take-home: its tax is off already, so it's in `pay` after tax and not in `tax`."),
            "It's the app's forecast, an estimate rather than advice: the person changes the plan on Financy's Retirement screen."
        ]
        return AssistantResult(text: AppData.json(out), looked: looked)
    }
}
