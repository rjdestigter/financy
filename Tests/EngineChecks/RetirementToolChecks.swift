import Foundation
import FinanceCore

/// get_retirement: the Retirement screen's figures for an assistant, only with reading on, and in the history.
struct RetirementToolChecks {
    let today = Day(2026, 12, 5)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func cents(_ v: Any?) -> Cents? { (v as? NSNumber).map { Int(($0.doubleValue * 100).rounded()) } }
    func allowed() -> AppData {
        var d = Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }

    /// What the Retirement screen works out: its plan, run on the forecast to the end of the plan, in a scenario.
    func screen(_ d: AppData, _ s: RateScenario) -> RetirementForecast {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: s)
        return d.retirementForecast(plan, today: today, projection: p, scenario: s)
    }

    /// The answer, the accounts and every year are the screen's, with the chosen returns and the other two. Nothing
    /// changes.
    func matchesTheScreen() throws {
        for chosen in [RateScenario.expected, .conservative] {
            var d = allowed()
            d.settings.rateScenario = chosen == .expected ? nil : chosen
            let before = d
            let r = try d.runAssistantTool("get_retirement", [:], today: today, documents: nil)
            expect(d == before, "changed nothing")
            expect(r.looked == "your retirement plan" && r.banner == nil, "\(r.looked ?? "-")")
            let o = object(r.text), f = screen(d, chosen)
            let track = o["onTrack"] as? [String: Any] ?? [:]
            expect(o["rates"] as? String == chosen.rawValue && track["answer"] as? String == f.answer, "\(track)")
            expect(track["lasts"] as? Bool == (f.runsOut == nil) && cents(track["leftAtEnd"]) == f.leftAtEnd
                   && track["runsOutAt"] as? Int == f.runsOutAt, "\(chosen): \(track) vs \(f.leftAtEnd) \(f.runsOutAt ?? -1)")
            let others = track["otherRates"] as? [[String: Any]] ?? []
            expect(others.count == 2, "\(others.count) other rates")
            for other in others {
                guard let s = (other["rates"] as? String).flatMap(RateScenario.init(rawValue:)), s != chosen else { expect(false, "\(other)"); continue }
                let g = screen(d, s)
                expect(cents(other["leftAtEnd"]) == g.leftAtEnd && other["runsOutAt"] as? Int == g.runsOutAt, "\(s): \(other)")
            }

            let plan = o["plan"] as? [String: Any] ?? [:]
            expect(plan["age"] as? Int == 39 && plan["workEndsAtAge"] as? Int == f.plan.retireAge && plan["planRunsToAge"] as? Int == 92,
                   "\(plan["age"] ?? "-") \(plan["workEndsAtAge"] ?? "-")")
            expect(cents(plan["atRetirement"]) == f.atRetirement && f.atRetirement > 0, "at retirement \(plan["atRetirement"] ?? "-")")
            let accounts = plan["accounts"] as? [[String: Any]] ?? []
            expect(accounts.map { $0["name"] as? String ?? "" } == f.pots.map(\.name)
                   && accounts.map { cents($0["atRetirement"]) ?? -1 } == f.pots.map(\.atRetirement), "\(accounts.map { $0["name"] ?? "" })")
            let cpp = plan["cpp"] as? [String: Any] ?? [:], oas = plan["oas"] as? [String: Any] ?? [:]
            expect(cents(cpp["perYearFromStart"]) == f.years.first { $0.age == 65 }?.cpp && cpp["startAge"] as? Int == 65, "\(cpp)")
            expect(cents(oas["perYearFromStart"]) == f.years.first { $0.age == 67 }?.oas && oas["startAge"] as? Int == 67, "\(oas)")
            let pensions = plan["pensionsAndOtherIncome"] as? [[String: Any]] ?? []
            expect(pensions.count == 1 && cents(pensions.first?["perYear"]) == 648_000 && pensions.first?["fromAge"] as? Int == 62, "\(pensions)")
            let sale = plan["homeSale"] as? [String: Any] ?? [:]
            expect(sale["age"] as? Int == 82 && cents(sale["proceeds"]) == f.homeSale?.proceeds && cents(sale["rentMonthly"]) == 380_000, "\(sale)")

            let years = o["years"] as? [[String: Any]] ?? []
            expect(years.count == f.years.count && !years.isEmpty, "\(years.count) years, the screen has \(f.years.count)")
            for (y, s) in zip(years, f.years) {
                expect(y["age"] as? Int == s.age && cents(y["allMoney"]) == s.money && cents(y["spending"]) == s.spending
                       && cents(y["tax"]) == s.tax && cents(y["fromSavings"]) == s.savings
                       && cents(y["comesIn"]) == s.work + s.cpp + s.oas + s.pensions + s.supplements, "age \(s.age): \(y)")
            }
        }
    }

    /// Money is conserved in the answer: each year's parts add up to what comes in and to all the money, and the
    /// accounts add up to what's saved on the day work ends.
    func partsAddUp() throws {
        var d = allowed()
        let o = object(try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        for y in o["years"] as? [[String: Any]] ?? [] {
            let parts = ["pay", "cppPaid", "oasPaid", "pensions", "seniorsBenefits"].reduce(0) { $0 + (cents(y[$1]) ?? 0) }
            expect(parts == cents(y["comesIn"]), "age \(y["age"] ?? "-"): parts \(parts)")
            expect((cents(y["retirementSavings"]) ?? 0) + (cents(y["everydayAccounts"]) ?? 0) == cents(y["allMoney"]), "age \(y["age"] ?? "-")")
        }
        let plan = o["plan"] as? [String: Any] ?? [:]
        let pots = (plan["accounts"] as? [[String: Any]] ?? []).reduce(0) { $0 + (cents($1["atRetirement"]) ?? 0) }
        expect(pots == cents(plan["atRetirement"]), "accounts \(pots)")
    }

    /// With the app's own forecast handed over, the answer is the same as one worked out here.
    func appForecastGivesTheSame() throws {
        var d = allowed()
        let own = try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text
        var asked: [RateScenario] = []
        let data = d
        let handed = AssistantForecast(near: ProjectionEngine.project(d, today: today), far: { ProjectionEngine.project(data, today: today) },
                                       retirement: { plan, s in
                                           asked.append(s)
                                           return ProjectionEngine.project(data, today: today, months: data.retirementProjectionMonths(plan, today: today), scenario: s)
                                       })
        let theirs = try d.runAssistantTool("get_retirement", [:], today: today, documents: nil, forecast: handed).text
        expect(own == theirs && Set(asked) == Set(RateScenario.allCases), "\(asked)")
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        let before = d
        do {
            _ = try d.runAssistantTool("get_retirement", [:], today: today, documents: nil)
            expect(false, "answered with reading off")
        } catch let off as AssistantSwitchOff {
            expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$"), off.message)
        } catch { expect(false, "\(error)") }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_retirement") == .sees && AssistantSwitch(tool: "get_retirement") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        var d = allowed(), log: [AssistantActivity] = []
        var copy = d
        let r = try copy.runAssistantTool("get_retirement", [:], today: today, documents: nil, client: "Claude")
        log.record("get_retirement", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        d = copy
        expect(log.count == 1 && log[0].tool == "get_retirement" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at your retirement plan", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_retirement", date: noon)
        expect(ask.line == "Claude asked to see your retirement plan.", ask.line)
    }

    /// With a partner already getting CPP and OAS, the plan's CPP and OAS are each person's own, while `years` adds
    /// the household's. A job with no last day is named in `toCheck`; one with an end, or turned off, isn't.
    func partnerAndJobs() throws {
        var d = allowed()
        d.retirement?.partner = Partner(name: "Sam", birth: Day(1958, 6, 1), cppAt65: 1_200_000, cppStartAge: 65, oasStartAge: 65)
        var o = object(try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        let plan = d.resolvedRetirement!
        let mine = d.retirementBenefits(plan, today: today), theirs = d.partnerBenefits(plan, today: today)!
        let inputs = o["plan"] as? [String: Any] ?? [:]
        let cpp = inputs["cpp"] as? [String: Any] ?? [:], oas = inputs["oas"] as? [String: Any] ?? [:]
        let partner = inputs["partner"] as? [String: Any] ?? [:]
        expect(cents(cpp["perYearFromStart"]) == Money.cents(mine.cppFromStart) && cents(oas["perYearFromStart"]) == Money.cents(mine.oas(67)),
               "\(cpp) \(oas)")
        expect(cents(partner["cppPerYearFromStart"]) == Money.cents(theirs.cppFromStart) && cents(partner["cppPerYearFromStart"]) ?? 0 > 0
               && cents(partner["oasPerYearFromStart"]) == Money.cents(theirs.oas(65)) && partner["age"] as? Int == 68, "\(partner)")
        let first = (o["years"] as? [[String: Any]] ?? []).first ?? [:]
        expect(cents(first["cppPaid"]) ?? 0 > 0, "the household's CPP is in years from now: \(first)")
        expect(o["toCheck"] == nil, "every job ends: \(o["toCheck"] ?? "")")

        let job = d.payroll!.ruleID!
        d.setLastDayOfWork(nil)
        o = object(try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        let name = d.rule(job)!.name
        expect((o["toCheck"] as? [String] ?? []).contains { $0.hasPrefix(name) && $0.contains("no last day") }, "\(o["toCheck"] ?? "")")
        let i = d.rules.firstIndex { $0.id == job }!
        var finite = d
        finite.rules[i].schedule.recurrence = .dates([Day(2027, 1, 15), Day(2027, 2, 15)])
        o = object(try finite.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        expect(!(o["toCheck"] as? [String] ?? []).contains { $0.hasPrefix(name) }, "a job paid on set dates isn't named")
        d.rules[i].isActive = false
        o = object(try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        expect(!(o["toCheck"] as? [String] ?? []).contains { $0.hasPrefix(name) }, "a job turned off isn't named")
    }

    /// No plan yet: it says so rather than failing.
    func noPlanYet() throws {
        var d = allowed()
        d.retirement = nil
        let o = object(try d.runAssistantTool("get_retirement", [:], today: today, documents: nil).text)
        expect(o["plan"] is NSNull && (o["note"] as? String ?? "").contains("Retirement screen") && o["years"] == nil, "\(o)")
    }
}

extension RetirementToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try RetirementToolChecks().matchesTheScreen() }),
            ("partsAddUp", { try RetirementToolChecks().partsAddUp() }),
            ("appForecastGivesTheSame", { try RetirementToolChecks().appForecastGivesTheSame() }),
            ("refusedWhileOff", { RetirementToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try RetirementToolChecks().recordedInHistory() }),
            ("partnerAndJobs", { try RetirementToolChecks().partnerAndJobs() }),
            ("noPlanYet", { try RetirementToolChecks().noPlanYet() }),
        ]
    }
}
