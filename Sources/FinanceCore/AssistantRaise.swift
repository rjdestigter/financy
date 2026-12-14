import Foundation

// record_raise: a raise the person knows of before a pay statement shows it ("I'm getting 3% from April"), and the
// raise they expect each year. The same changes the Pay screen's "Raises you know of" and "Raise each year" make,
// behind the same switch as the other chores, with Undo in the banner.

extension AssistantTools {
    /// The most a yearly raise may be, as a fraction: past it, decades of the largest pay with it on top would be more
    /// than the app can count to.
    static let largestYearlyRaise = 0.2
    /// The largest percent a one-off raise may cut a pay by: a cut of all of it would leave nothing to pay.
    static let wholePayPercent = 100.0

    nonisolated(unsafe) static let raiseTool: [String: Any] = [
        "name": "record_raise",
        "description": "Records a raise at a job that no pay statement shows yet, the Pay screen's \"Record a raise\": the gross a pay "
            + "from the day it takes effect, given as `gross` a pay, an `annualSalary`, or `percent` more than the pay before. The app "
            + "keeps the gross a pay, and the answer says what it recorded. A raise already recorded from the same day is replaced. "
            + "With `yearly` and `month` it sets the raise expected each year instead, or as well. Removing a raise is done on the Pay "
            + "screen. \(undoAndSwitch)",
        "inputSchema": ["type": "object",
                        "properties": [
                            "job": ["type": "string",
                                    "description": "The employer, as get_finance_context names it. Needed only with more than one job."],
                            "from": ["type": "string",
                                     "description": "yyyy-mm-dd the new pay starts. Needed with gross, annualSalary or percent."],
                            "gross": ["type": "number", "description": "Dollars a pay, before tax."],
                            "annualSalary": ["type": "number",
                                             "description": "Dollars a year, before tax: divided by the job's pays a year."],
                            "percent": ["type": "number",
                                        "description": "Percent more than the pay before `from`, e.g. 3. Below zero for a pay cut."],
                            "yearly": ["type": "number",
                                       "description": "The raise expected each year, in percent, e.g. 2.5. 0 turns it off."],
                            "month": ["type": "integer",
                                      "description": "The month the yearly raise lands, 1–12. Kept as it is when left out."]]]
    ]
}

extension AppData {
    /// A refusal: the call changed nothing.
    fileprivate func no(_ why: String) -> AssistantError { AssistantError(why + " Nothing was changed.") }

    /// Where in `jobs` the job an assistant names is: by its employer, or the only job when none is named.
    func assistantJob(_ value: Any?) throws -> Int {
        let all = jobs
        guard !all.isEmpty else { throw no("There's no job in the app yet: add one on the Pay screen.") }
        let names = all.map(\.employer).joined(separator: ", ")
        guard let want = (value as? String).map(Catalog.key), !want.isEmpty else {
            guard all.count == 1 else { throw no("There's more than one job: give the `job`, one of \(names).") }
            return 0
        }
        let exact = all.indices.filter { Catalog.key(all[$0].employer) == want }
        guard exact.count <= 1 else {
            throw no("\(exact.count) jobs are called \"\(value as? String ?? "")\": the user can tell them apart on the Pay screen.")
        }
        if let i = exact.first { return i }
        let close = all.indices.filter { Catalog.key(all[$0].employer).contains(want) }
        guard close.count == 1 else {
            throw no("\(close.isEmpty ? "No job is" : "More than one job is") called \"\(value as? String ?? "")\". The jobs: \(names).")
        }
        return close[0]
    }

    mutating func assistantRecordRaise(_ args: [String: Any], today: Day) throws -> AssistantResult {
        func given(_ k: String) -> Bool { args[k].map { !($0 is NSNull) } ?? false }
        let ways = ["gross", "annualSalary", "percent"].filter(given)
        guard ways.count <= 1 else { throw no("Give one of `gross`, `annualSalary` and `percent`, not \(ways.count).") }
        guard !ways.isEmpty || given("yearly") || given("month") else {
            throw no("It needs the raise: `from` with `gross`, `annualSalary` or `percent`, or `yearly`.")
        }
        let i = try assistantJob(args["job"])
        var job = jobs[i]
        let reads = settings.claudeReads == true
        var said: [String] = [], banner: [String] = []

        var recorded: Day?
        if let way = ways.first {
            let raise = try raiseGross(args, way: way, job: job, today: today, reads: reads)
            let old = job.raises.first { $0.from == raise.from }
            if old?.gross == raise.gross {
                said.append("That raise is already recorded for \(job.employer) from \(raise.from.medium).")
            } else {
                guard job.recordRaise(from: raise.from, gross: raise.gross) else {
                    throw no("The app wouldn't record that raise.")
                }
                recorded = raise.from
                let replaced = old.map { reads ? " (\(Money.format($0.gross)) a pay)" : "" }
                said.append(raise.said + (replaced.map { " It replaces the raise already recorded from that day\($0)." } ?? ""))
                banner.append("recorded a raise for \(job.employer): \(Money.format(raise.gross)) a pay from \(raise.from.medium)")
            }
        }
        if given("yearly") || given("month") {
            let (text, short) = try setYearlyRaise(args, job: &job)
            said.append(text)
            banner.append(short)
        } else if let day = recorded, (job.yearlyRaise ?? 0) != 0, job.raises.last?.from == day {
            // Before a recorded raise the yearly ones stop: saying they carry on keeps the assistant from saying they're gone.
            let starts = rules.first { $0.id == job.ruleID }?.schedule.start
            said.append("Yearly raises carry on after it, next in \(job.nextYearlyRaise(after: day, startsOn: starts).monthYear).")
        }
        let changed = job != jobs[i]
        updateJob(i) { $0 = job }
        guard changed else { return AssistantResult(text: said.joined(separator: " ") + " Nothing changed.") }
        return AssistantResult(text: said.joined(separator: " "), banner: banner.joined(separator: "; ") + ".")
    }

    /// The day and gross a pay of the raise sent, and the words for it: the gross is left out for a percent with
    /// reading off, since it gives away the pay before.
    private func raiseGross(_ args: [String: Any], way: String, job: PayrollProfile, today: Day, reads: Bool) throws
        -> (from: Day, gross: Cents, said: String) {
        guard let known = job.salaryKnownOn else {
            throw no("\(job.employer) has no gross a pay yet for a raise to go on top of: set it on the Pay screen.")
        }
        let day: Day?
        do { day = try AppData.assistantDay(args["from"], "from") } catch { throw no("\(error.localizedDescription)") }
        guard let from = day else {
            throw no("It needs `from`: the yyyy-mm-dd the new pay starts.")
        }
        guard from > known else {
            throw no("A statement or the gross set from \(known.medium) already says the pay then: a raise to record starts after it.")
        }
        guard from <= today.adding(months: AssistantTools.farthestStartYears * 12) else {
            throw no("`from` is more than \(AssistantTools.farthestStartYears) years away.")
        }
        let gross: Cents, said: String
        let lead = "Recorded a raise for \(job.employer)"
        switch way {
        case "gross":
            guard let g = AppData.cents(args["gross"]) else { throw no("`gross` should be dollars a pay.") }
            gross = g
            said = "\(lead): \(Money.format(g)) a pay before tax, from \(from.medium)."
        case "annualSalary":
            guard let a = AppData.cents(args["annualSalary"]) else { throw no("`annualSalary` should be dollars a year.") }
            let pays = job.periodsPerYear
            gross = Cents((Double(a) / Double(pays)).rounded())
            said = "\(lead): \(Money.format(a)) a year over \(pays) pays is \(Money.format(gross)) a pay before tax, from \(from.medium)."
        default:
            guard let pct = (args["percent"] as? NSNumber)?.doubleValue, pct.isFinite else {
                throw no("`percent` should be a number, e.g. 3 for 3%.")
            }
            guard pct != 0 else { throw no("A raise of 0% changes nothing.") }
            guard pct > -AssistantTools.wholePayPercent else { throw no("A cut of all the pay can't be recorded.") }
            let before = job.gross(on: from.adding(days: -1))
            guard let g = Cents(exactly: (Double(before) * (1 + pct / AssistantTools.wholePayPercent)).rounded()) else {
                throw no("That raise is more than a pay can be.")
            }
            gross = g
            let what = pct > 0 ? "\(AppData.percentText(pct))% more" : "a cut of \(AppData.percentText(-pct))%"
            said = (pct > 0 ? lead : "Recorded a pay cut for \(job.employer)") + ": \(what) than the pay before, from \(from.medium)"
                + (reads ? ", \(Money.format(g)) a pay before tax." : ".")
        }
        guard gross > 0 else {
            throw no("A raise needs a gross above zero. Removing a raise is done on the Pay screen.")
        }
        guard gross <= PayrollProfile.largestRaisedGross else {
            throw no("More than \(Money.format(PayrollProfile.largestRaisedGross, decimals: false)) a pay isn't forecast.")
        }
        if let clash = job.oneTimePayClash(from: from, gross: gross) {
            throw no("The \(clash.payDate.medium) statement's bonus pay is this much: record the raise from the day after.")
        }
        return (from, gross, said)
    }

    /// Sets the raise expected each year and its month, as the Pay screen stores them (0% and January as nil).
    private func setYearlyRaise(_ args: [String: Any], job: inout PayrollProfile) throws -> (text: String, banner: String) {
        var rate = job.yearlyRaise
        if let raw = args["yearly"], !(raw is NSNull) {
            guard let pct = (raw as? NSNumber)?.doubleValue, pct.isFinite else {
                throw no("`yearly` should be a percent, e.g. 2.5.")
            }
            guard pct >= 0, pct / AssistantTools.wholePayPercent <= AssistantTools.largestYearlyRaise else {
                let most = AppData.percentText(AssistantTools.largestYearlyRaise * AssistantTools.wholePayPercent)
                throw no("`yearly` should be from 0 to \(most)%.")
            }
            rate = pct == 0 ? nil : pct / AssistantTools.wholePayPercent
        }
        var month = job.raiseMonth
        if let raw = args["month"], !(raw is NSNull) {
            guard let m = (raw as? NSNumber)?.intValue, (raw as? NSNumber)?.doubleValue == Double(m), (1...12).contains(m) else {
                throw no("`month` should be 1 to 12.")
            }
            guard rate != nil else {
                throw no("There's no yearly raise for a month to go with: give `yearly` too.")
            }
            month = m == 1 ? nil : m
        }
        job.yearlyRaise = rate
        job.raiseMonth = month
        let name = Day.monthNames[job.raiseMonthNumber - 1]
        guard let rate else {
            return ("\(job.employer) now has no raise each year: forecast pays stay at the salary they're on.",
                    "turned off the raise each year for \(job.employer)")
        }
        let each = "\(AppData.percentText(rate * AssistantTools.wholePayPercent))% each year in \(name)"
        // The rate is the user's own unless the assistant sent it: with reading off, the answer says only the month.
        let sent = args["yearly"].map { !($0 is NSNull) } ?? false
        let said = sent || settings.claudeReads == true ? each : "a raise each year in \(name)"
        return ("\(job.employer)'s raise is now \(said).", "set \(job.employer)'s raise to \(each)")
    }

    /// 3 as "3", 2.5 as "2.5".
    static func percentText(_ p: Double) -> String { p.formatted(.number.precision(.fractionLength(0...2))) }
}
