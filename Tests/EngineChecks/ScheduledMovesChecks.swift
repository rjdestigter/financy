import Foundation
import FinanceCore

/// Money between accounts is only the transfers you've scheduled; gaps are flagged with a transfer drafted.
struct ScheduledMovesChecks {
    let today = Day(2026, 12, 5)

    func forecast(_ d: AppData) -> (RetirementForecast, Projection) {
        let plan = d.resolvedRetirement!
        let p = ProjectionEngine.project(d, today: today, months: d.retirementProjectionMonths(plan, today: today), scenario: .expected)
        return (d.retirementForecast(plan, today: today, projection: p, scenario: .expected), p)
    }

    /// With no transfers at all, the everyday account goes short and a drafted transfer covers it.
    func gapsAndFixes() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        let plan = d.resolvedRetirement!
        var (f, p) = forecast(d)
        var gaps = d.planGaps(plan, today: today, projection: p)
        let everyday = d.everydayAccount(plan)!
        expect(gaps.contains { $0.kind == .piling && $0.accountID == everyday.id }, "cash piles up while working: \(gaps.map(\.id))")
        guard let short = gaps.first(where: { $0.kind == .short && $0.accountID == everyday.id }) else { expect(false, "short after the jobs end"); return }
        expect(f.runsOutAt == nil, "every account together still covers it")
        let source = d.gapAccounts(short, plan: plan).first!
        let fix = d.draftTransfer(for: short, other: source, today: today)
        expect(fix.direction == .transfer && fix.toAccountID == everyday.id && fix.schedule.start == short.from && fix.schedule.end == .on(short.to))
        d.rules.append(fix)
        (f, p) = forecast(d)
        gaps = d.planGaps(plan, today: today, projection: p)
        let left = gaps.first { $0.kind == .short && $0.accountID == everyday.id && $0.from <= short.to }
        expect(fix.asNeeded == true, "as needed, into the everyday account")
        expect(left == nil || left!.from > short.from, "covered until \(source.name) runs dry: \(left?.from.description ?? "all of it")")
        d.rules.removeAll { $0.id == fix.id }
        // From an RRSP, tax is held back and the year's income counts it.
        let rrsp = d.accounts.first { $0.registration == .rrsp }!
        let t = d.draftTransfer(for: short, other: rrsp, today: today)
        expect(t.asNeeded == true && t.accountID == rrsp.id)
        d.rules.append(t)
        (f, p) = forecast(d)
        expect(p.items.contains { $0.id.hasPrefix("retire|held|") }, "tax held back")
        expect(f.years.contains { ($0.taken[rrsp.id] ?? 0) > 0 }, "counted as taken from the RRSP")
    }

    /// As-needed transfers: a short set covers the whole plan, with no fixed amounts.
    func asNeeded() {
        var d = Demo.make(today: today)
        let first = d.rules.filter { d.isAppMadeTransfer($0) }
        let n = d.suggestTransfers(today: today)
        let again = d.rules.filter { d.isAppMadeTransfer($0) }
        expect(n >= 2 && n <= 8 && n == again.count, "a handful: \(n)")
        func told(_ rs: [RecurringRule]) -> [String] { rs.map { "\($0.name) \($0.schedule.start) \($0.schedule.end)" } }
        expect(told(first) == told(again), "the same ones when asked again: \(told(again))")
        let (f, p) = forecast(d)
        let plan = d.resolvedRetirement!
        let everyday = d.everydayAccount(plan)!
        expect(f.runsOutAt == nil, "the money lasts")
        let gaps = d.planGaps(plan, today: today, projection: p)
        expect(!gaps.contains { $0.kind == .short }, "nothing short: \(gaps.map(\.id))")
        expect(!gaps.contains { $0.kind == .piling }, "nothing piling up")
        // The everyday account stays near its comfortable amount once extra is swept away.
        let later = p.balance(everyday.id, on: Day(2040, 6, 15)) ?? 0
        expect(later > 0 && later < 6_000_000, "chequing isn't hoarding: \(later)")
        expect(f.years.contains { $0.putAway > 0 } && f.years.contains { $0.savings > 0 }, "put away while working, taken after")
        if ProcessInfo.processInfo.environment["FINANCES_VERBOSE"] != nil {
            for r in d.rules where r.asNeeded == true { print("   ", r.name, r.schedule.start, r.schedule.end) }
            print("   left", f.years.last!.money)
        }
        // Taking the source away leaves the everyday account short: nothing moves that isn't scheduled.
        d.rules.removeAll { $0.asNeeded == true && $0.toAccountID == everyday.id }
        let (_, q) = forecast(d)
        expect(d.planGaps(plan, today: today, projection: q).contains { $0.kind == .short && $0.accountID == everyday.id }, "short without them")
    }

    /// Playing the plan: questions come in time order, each answer is one transfer, and it ends with nothing short.
    func playing() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        expect(!d.rules.contains { d.isAppMadeTransfer($0) }, "starts with no app-made transfers")
        let plan = d.resolvedRetirement!
        let everyday = d.everydayAccount(plan)!
        var dates: [Day] = [], kinds: [PlayQuestion.Kind] = []
        let t0 = Date()
        var p = d.playProjection(today: today)!
        let one = Date().timeIntervalSince(t0)
        while let q = d.nextPlayQuestion(today: today, projection: p), dates.count < 30 {
            let options = d.playOptions(q, today: today, projection: p)
            expect(!options.isEmpty, "a question has answers")
            if q.kind == .short {
                expect(options.allSatisfy { $0.monthly > 0 || $0.first > 0 }, "each answer says what it takes")
                // The first top-up also refills the everyday account, so it's the larger one; and what's told a month
                // is every month of the rest of the year, not only the months something moved.
                let cushion = Double(plan.moves?.cushion ?? 0)
                for o in options where (o.lastsUntil ?? Day(9999, 1, 1)) > q.date.adding(months: 13) {
                    expect(Double(o.first) >= cushion * 0.5, "the first top-up refills \(everyday.name): \(o.first) against a cushion of \(cushion)")
                    let f = pow(1 + plan.inflation, Double(today.days(until: q.date)) / 365.25)
                    var moved = 0.0
                    for it in o.projection.items where it.date >= q.date.adding(months: 1) && it.date < q.date.adding(months: 12) && it.toAccountID == everyday.id
                        && it.accountID == o.account.id && it.detail.hasPrefix("As needed") { moved += Double(-it.amount) / f }
                    expect(Double(o.monthly) * 11 >= moved * 0.85 && Double(o.monthly - o.held) * 11 <= moved * 1.15,
                           "a month is the rest of the year over eleven months: \(o.monthly) a month against \(Int(moved)) moved")
                }
            }
            // The answer that lasts longest when short; the first offered otherwise.
            let pick = q.kind == .short ? options.max { ($0.lastsUntil ?? Day(9999, 1, 1)) < ($1.lastsUntil ?? Day(9999, 1, 1)) }! : options[0]
            dates.append(q.date); kinds.append(q.kind)
            d.answerPlay(q, with: pick.account, today: today)
            p = d.playProjection(today: today)!
        }
        expect(dates == dates.sorted(), "questions come in time order: \(dates)")
        expect(dates.count >= 2 && dates.count <= 12, "a handful of questions: \(dates.count)")
        expect(kinds.contains(.short) && kinds.contains(.extra), "asks about being short and about extra")
        expect(d.firstShort(p, everyday: everyday.id, from: today, end: p.through) == nil, "nothing short at the end")
        let (f, _) = forecast(d)
        expect(f.runsOutAt == nil, "the money lasts")
        if ProcessInfo.processInfo.environment["FINANCES_VERBOSE"] != nil {
            print("    one projection \(Int(one * 1000)) ms;", zip(dates, kinds).map { "\($0) \($1)" })
            for r in d.rules where d.isAppMadeTransfer(r) { print("   ", r.name, r.schedule.start, r.schedule.end, r.schedule.isOneTime) }
        }
        // Answering the rest by rule gets to the same place.
        var e = Demo.make(today: today)
        e.startPlayOver()
        let n = e.answerRestOfPlay(today: today)
        let q = e.playProjection(today: today)!
        expect(n >= 2 && e.nextPlayQuestion(today: today, projection: q) == nil, "answering the rest leaves no question: \(n)")
        // A lump landing in the everyday account is asked about once, and answering it settles it.
        var l = e
        let plan2 = l.resolvedRetirement!, every = l.everydayAccount(plan2)!
        let when = today.adding(months: 60)
        l.rules.append(RecurringRule(name: "Windfall", direction: .income, amount: .fixed(30_000_000),
                                     schedule: Schedule(.once(Day(when.year, when.month, 15)), start: Day(when.year, when.month, 15)), accountID: every.id))
        let lq = l.nextPlayQuestion(today: today, projection: l.playProjection(today: today)!)
        expect(lq?.kind == .lump, "a windfall is asked about: \(String(describing: lq?.kind)) \(String(describing: lq?.date))")
        if let lq, let to = lq.accounts.compactMap({ l.account($0) }).last {
            let before = l.playProjection(today: today)!
            l.answerPlay(lq, with: to, today: today)
            let after = l.playProjection(today: today)!
            let next = l.nextPlayQuestion(today: today, projection: after)
            expect(next?.kind != .lump || next?.date != lq.date, "answering settles it")
            let land = Day(when.year, when.month, 20)
            expect(abs((after.balance(every.id, on: land) ?? 0) - (before.balance(every.id, on: land) ?? 0)) < 100_000, "nothing is pulled in ahead of it")
            expect((after.balance(to.id, on: lq.date.adding(days: 3)) ?? 0) > (before.balance(to.id, on: lq.date.adding(days: 3)) ?? 0) + 20_000_000, "it goes to the account picked")
        }
        // Changing an answer brings its question back.
        let first = e.rules.filter { e.isAppMadeTransfer($0) }.min { $0.schedule.start < $1.schedule.start }!
        e.replay(from: first)
        expect(!e.rules.contains { e.isAppMadeTransfer($0) }, "replaying from the first clears the rest")
    }

    /// Changing an answer puts the transfers back as they were before it, so the same question comes up again: the
    /// earlier transfer it took over from runs on, not cut off at the day before.
    func changingAnAnswer() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        d.answerRestOfPlay(today: today)
        let main = d.everydayAccount(d.resolvedRetirement!)!
        let at = today.adding(months: 60)
        d.rules.append(RecurringRule(name: "Windfall", direction: .income, amount: .fixed(30_000_000),
                                     schedule: Schedule(.once(Day(at.year, at.month, 15)), start: Day(at.year, at.month, 15)), accountID: main.id))
        guard let q = d.nextPlayQuestion(today: today, projection: d.playProjection(today: today)!),
              let to = q.accounts.compactMap({ d.account($0) }).last else { expect(false, "the windfall is asked about"); return }
        let before = d.rules
        guard let made = d.answerPlay(q, with: to, today: today) else { expect(false, "the windfall is answered"); return }
        expect(d.rules.contains { $0.id != made.id && $0.asNeeded == true && $0.schedule.end != .never && $0.accountID == main.id },
               "the answer takes over from the sweep before it")
        d.replay(from: made)
        // The answers after it go too: the plan plays on from there.
        expect(d.rules == before.filter { !d.isAppMadeTransfer($0) || $0.schedule.start <= q.date }, "the transfers are as they were: \(d.rules.filter { $0.asNeeded == true }.map { "\($0.name) \($0.schedule.start) \($0.schedule.end)" })")
        let again = d.nextPlayQuestion(today: today, projection: d.playProjection(today: today)!)
        expect(again == q, "the same question again: asked \(q.kind) \(q.date), now \(String(describing: again?.kind)) \(String(describing: again?.date))")

        // An answer that does away with a later one: the sweep the later one had cut off gets its own end back.
        var g = d
        if g.answerPlay(q, with: to, today: today) != nil {
            var earlier = q
            earlier.date = q.date.adding(months: -12)
            if let r = g.answerPlay(earlier, with: to, today: today) {
                g.replay(from: r)
                expect(g.rules == d.rules, "no end is left from an answer that's gone: \(g.rules.filter { $0.asNeeded == true }.map { "\($0.name) \($0.schedule.start) \($0.schedule.end)" })")
            } else { expect(false, "the earlier question is answered") }
        }

        // Each answer while playing the demo through, changed straight after it's given.
        var e = Demo.make(today: today)
        e.startPlayOver()
        for _ in 0..<30 {
            guard let q = e.nextPlayQuestion(today: today, projection: e.playProjection(today: today)!),
                  let a = q.accounts.compactMap({ e.account($0) }).last else { break }
            var f = e
            if let r = f.answerPlay(q, with: a, today: today) {
                f.replay(from: r)
                expect(f.rules == e.rules, "changing the \(q.kind) answer on \(q.date) puts the transfers back")
            }
            guard e.answerPlay(q, with: a, today: today) != nil else { break }
        }
    }

    /// Taking from an RRSP in a year you're still working: April bills only the tax the withdrawal adds. The pay's
    /// own tax came off each pay, and none of it is billed again.
    func workingYearTax() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        let plan = d.resolvedRetirement!, everyday = d.everydayAccount(plan)!
        guard let rrsp = d.accounts.first(where: { $0.registration == .rrsp }) else { expect(false, "the demo has an RRSP"); return }
        let day = Day(today.year + 2, 6, 15)
        let base = forecast(d).1, jobs = d.jobRuleIDs
        expect(base.items.contains { it in
            guard it.date.year == day.year, it.amount > 0, case .rule(let id) = it.source else { return false }
            return jobs.contains(id)
        }, "still paid by a job then")
        expect(!base.items.contains { $0.id == "retire|tax|\(day.year)" }, "no bill in April with nothing taken out")
        /// Tax on a withdrawal: what's held back and what April bills, as a share of it.
        func share(_ amount: Cents) -> (Double, Bool) {
            var e = d
            e.rules.append(e.lumpTransfer(from: rrsp, to: everyday, on: day, amount: amount, today: today))
            let p = forecast(e).1
            var gross = 0.0, tax = 0.0
            for it in p.items where it.date.year == day.year && it.accountID == rrsp.id {
                if it.toAccountID == everyday.id { gross += Double(-it.amount) } else if it.id.hasPrefix("retire|held|") { gross += Double(-it.amount); tax += Double(-it.amount) }
            }
            let bill = p.items.first { $0.id == "retire|tax|\(day.year)" }
            tax -= Double(bill?.amount ?? 0)
            return (gross > 0 ? tax / gross : -1, gross > 0)
        }
        let (small, a) = share(100_000), (large, b) = share(1_500_000)
        expect(a && b, "the withdrawals happen")
        expect(small > 0.15 && small < 0.55, "a small one is taxed at about your top rate, not billed the whole year's gap: \(small)")
        expect(large > 0.15 && large < 0.55 && abs(large - small) < 0.12, "a larger one at about the same: \(large) and \(small)")
    }

    /// A whole-balance transfer empties one account into another on its date, with no tax between two RRSPs.
    func wholeBalance() {
        var d = Demo.make(today: today)
        let rrsps = d.accounts.filter { $0.registration == .rrsp }
        guard rrsps.count >= 2 else { expect(false, "the demo has two RRSPs"); return }
        // The last day of a month, when the month's growth is paid in: none of it may stay behind.
        let month = today.adding(months: 24)
        let day = Day(month.year, month.month, Day.daysIn(month.year, month.month))
        let before = forecast(d).1
        d.rules.removeAll { $0.direction == .transfer && ($0.accountID == rrsps[0].id || $0.accountID == rrsps[1].id) }
        let base = forecast(d).1
        d.rules.append(d.lumpTransfer(from: rrsps[0], to: rrsps[1], on: day, amount: nil, today: today))
        let p = forecast(d).1
        _ = before
        let after = day.adding(days: 2)
        expect((p.balance(rrsps[0].id, on: after) ?? 1) == 0, "the first is empty: \(p.balance(rrsps[0].id, on: after) ?? -1)")
        expect((p.balance(rrsps[0].id, on: day.adding(months: 13)) ?? 1) == 0, "and stays empty")
        // Once emptied it isn't offered as an answer any more.
        var e = d
        e.startPlayOver()
        var asked = 0
        while let q = e.nextPlayQuestion(today: today, projection: e.playProjection(today: today)!), asked < 30 {
            if q.date >= day { expect(!q.accounts.contains(rrsps[0].id), "not offered after it's emptied (\(q.kind) \(q.date))") }
            guard let a = q.accounts.compactMap({ e.account($0) }).last, e.answerPlay(q, with: a, today: today) != nil else { break }
            asked += 1
        }
        expect(asked >= 2 && asked < 30, "the questions come to an end: \(asked)")
        let together = (base.balance(rrsps[0].id, on: after) ?? 0) + (base.balance(rrsps[1].id, on: after) ?? 0)
        let now = (p.balance(rrsps[0].id, on: after) ?? 0) + (p.balance(rrsps[1].id, on: after) ?? 0)
        expect(abs(together - now) < 50_000, "nothing lost to tax between two RRSPs: \(together) vs \(now)")
        expect(!p.items.contains { $0.id.hasPrefix("retire|held|") && $0.date == day }, "no tax held back")
    }

    /// An account a one-time transfer will empty is offered as an answer until the day it's emptied, however early the
    /// item's "Starts" date is. The app sets that to the day the item is added.
    func emptiedOnItsDay() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        guard let q = d.nextPlayQuestion(today: today, projection: d.playProjection(today: today)!), q.accounts.count >= 2,
              let a = d.account(q.accounts[0]), let b = d.account(q.accounts[1]) else { expect(false, "a question with two answers"); return }
        var r = d.lumpTransfer(from: a, to: b, on: q.date.adding(months: 24), amount: nil, today: today)
        r.schedule.start = today
        expect(r.schedule.placedOn == q.date.adding(months: 24), "goes by the day it happens, not \(r.schedule.placedOn)")
        expect(Schedule(.monthly(.day(1)), start: today).placedOn == today, "a repeating one goes by its start")
        d.rules.append(r)
        let again = d.nextPlayQuestion(today: today, projection: d.playProjection(today: today)!)
        expect(again?.date == q.date && again?.kind == q.kind, "the same question: \(String(describing: again))")
        expect(again?.accounts.contains(a.id) == true, "\(a.name) isn't offered on \(q.date), two years before it's emptied")
    }

    /// Skipping a transfer of everything in an account leaves the money where it is, lists it as skipped with what it
    /// would have moved, and restoring it moves the money again.
    func skippedWholeBalance() {
        let a = Account(name: "Old savings", kind: .savings, balance: 500_000, balanceDate: today)
        let b = Account(name: "New savings", kind: .savings, balance: 0, balanceDate: today)
        var d = AppData()
        d.accounts = [a, b]
        let day = Day(2027, 1, 15)
        let r = d.lumpTransfer(from: a, to: b, on: day, amount: nil, today: today)
        d.rules = [r]
        let before = ProjectionEngine.project(d, today: today, months: 3)
        expect(before.balance(a.id, on: day) == 0 && before.balance(b.id, on: day) == 500_000, "it moves when not skipped")
        Manual.skip(rule: r.id, nominal: day, in: &d)
        let p = ProjectionEngine.project(d, today: today, months: 3)
        expect(p.balance(a.id, on: day) == 500_000 && p.balance(b.id, on: day) == 0,
               "skipped, but balances are \(p.balance(a.id, on: day) ?? -1) and \(p.balance(b.id, on: day) ?? -1)")
        expect(!p.items.contains { $0.source == .rule(r.id) }, "skipped, but still in items")
        let s = p.skipped.first { $0.id == "\(r.id)|\(day)" }
        expect(s?.amount == -500_000 && s?.toAccountID == b.id, "listed as skipped, with what it would move: \(String(describing: s?.amount))")
        Manual.unskip(rule: r.id, nominal: day, in: &d)
        expect(ProjectionEngine.project(d, today: today, months: 3).balance(a.id, on: day) == 0, "restored, it moves again")
    }

    /// The same for a transfer made as needed.
    func skippedAsNeeded() {
        var d = Demo.make(today: today)
        let ids = Set(d.rules.filter { $0.asNeeded == true }.map(\.id))
        let before = ProjectionEngine.project(d, today: today, months: 240)
        guard let it = before.items.first(where: { if case .rule(let id) = $0.source { return ids.contains(id) && $0.isTransfer }; return false }),
              case .rule(let rule) = it.source else { expect(false, "an as-needed transfer happens"); return }
        Manual.skip(rule: rule, nominal: it.nominal, in: &d)
        let p = ProjectionEngine.project(d, today: today, months: 240)
        expect(!p.items.contains { $0.id == it.id }, "skipped \(it.name) on \(it.nominal), still moves")
        expect(p.skipped.first { $0.id == it.id }?.amount == it.amount, "listed as skipped, with what it would move")
        for acct in [it.accountID, it.toAccountID!] {
            let was = before.balance(acct, on: it.date.adding(days: -1)), now = p.balance(acct, on: it.date.adding(days: -1))
            expect(was == now, "the day before is the same")
        }
        expect(p.balance(it.accountID, on: it.date) != before.balance(it.accountID, on: it.date), "the money stays where it was")
        Manual.unskip(rule: rule, nominal: it.nominal, in: &d)
        expect(ProjectionEngine.project(d, today: today, months: 240).items.contains { $0.id == it.id }, "restored, it moves again")
    }

    /// An as-needed top-up that looks ahead to one of your own RRSP withdrawals counts only what reaches chequing,
    /// after the tax held back, not the gross. Made-up figures: chequing $3,000 with a $3,000 comfortable amount, a
    /// $10,000 RRSP withdrawal on the 15th (with $2,000 held back) and $10,000 of bills on the 20th.
    func topUpSeesTaxHeldBack() {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 300_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        func add(_ name: String, _ kind: AccountKind, _ balance: Cents, _ reg: Registration? = nil) -> UUID {
            var a = Account(name: name, kind: kind, balance: balance, balanceDate: today)
            a.registration = reg
            a.interestRate = 0
            d.accounts.append(a)
            return a.id
        }
        let savings = add("Savings", .savings, 5_000_000)
        let rrsp = add("RRSP", .investment, 50_000_000, .rrsp)
        func monthly(_ day: Int) -> Schedule { Schedule(.monthly(.day(day)), start: Day(2027, 1, 1), end: .on(Day(2027, 1, 31))) }
        d.rules.append(RecurringRule(name: "From the RRSP", direction: .transfer, amount: .fixed(1_000_000), schedule: monthly(15),
                                     accountID: rrsp, toAccountID: chq))
        d.rules.append(RecurringRule(name: "Bills", direction: .expense, amount: .fixed(1_000_000), schedule: monthly(20), accountID: chq))
        var top = RecurringRule(name: "Top up", direction: .transfer, amount: .fixed(0), schedule: monthly(4), accountID: savings, toAccountID: chq)
        top.asNeeded = true
        d.rules.append(top)
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70,
                                  yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000, extraInto: savings)
        d.retirement = plan
        let p = ProjectionEngine.project(d, today: today)
        let moved = p.items.first { $0.source == .rule(top.id) && $0.date == Day(2027, 1, 4) }.map { -$0.amount } ?? 0
        expect(moved == 200_000, "the top-up on January 4 moves the $2,000 held back from the withdrawal: \(moved)")
        let after = p.balance(chq, on: Day(2027, 1, 20)) ?? 0
        expect(after >= 300_000, "chequing is left at \(after) after the bills")
    }

    /// A top-up out of a RRIF uses up what's left of its yearly minimum, so your own withdrawal from it later has tax
    /// held back, and the top-up allows for that. Made-up figures: a $340,000 RRIF at 56 owes a $10,000 minimum in
    /// 2027; chequing $3,000 with a $3,000 comfortable amount, a $10,000 withdrawal on the 15th and $20,000 of bills
    /// on the 20th.
    func topUpUsesTheMinimum() {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 300_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        var rrif = Account(name: "RRIF", kind: .investment, balance: 34_000_000, balanceDate: today)
        rrif.registration = .rrif
        rrif.interestRate = 0
        d.accounts.append(rrif)
        func monthly(_ day: Int) -> Schedule { Schedule(.monthly(.day(day)), start: Day(2027, 1, 1), end: .on(Day(2027, 1, 31))) }
        d.rules.append(RecurringRule(name: "From the RRIF", direction: .transfer, amount: .fixed(1_000_000), schedule: monthly(15),
                                     accountID: rrif.id, toAccountID: chq))
        d.rules.append(RecurringRule(name: "Bills", direction: .expense, amount: .fixed(2_000_000), schedule: monthly(20), accountID: chq))
        var top = RecurringRule(name: "Top up", direction: .transfer, amount: .fixed(0), schedule: monthly(4), accountID: rrif.id, toAccountID: chq)
        top.asNeeded = true
        d.rules.append(top)
        var plan = RetirementPlan(birth: Day(1970, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70,
                                  yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000, extraInto: chq)
        d.retirement = plan
        let p = ProjectionEngine.project(d, today: today)
        let after = p.balance(chq, on: Day(2027, 1, 20)) ?? 0
        expect(after >= 300_000, "chequing is left at \(after) after the bills")
    }

    /// A made-up person of 70 with a $300,000 RRIF and no growth, who has scheduled $1,500 a month out of it into
    /// chequing: $18,000 a year, more than the $15,285.60 minimum for 2027.
    func rrifHousehold(today: Day) -> (data: AppData, rrif: UUID, rule: UUID) {
        var d = Seed.blank(today: today)
        let chq = d.accounts[0].id
        d.accounts[0].balance = 1_000_000
        d.accounts[0].balanceDate = today
        d.accounts[0].interestRate = 0
        var rrif = Account(name: "RRIF", kind: .investment, balance: 30_000_000, balanceDate: today)
        rrif.registration = .rrif
        rrif.interestRate = 0
        d.accounts.append(rrif)
        let own = RecurringRule(name: "From the RRIF", direction: .transfer, amount: .fixed(150_000),
                                schedule: Schedule(.monthly(.day(10)), start: today), accountID: rrif.id, toAccountID: chq)
        d.rules.append(own)
        var plan = RetirementPlan(birth: Day(1956, 1, 1), retireAge: 60, lifeExpectancy: 90, cppAt65: 0, cppStartAge: 70, oasStartAge: 70,
                                  yearsInCanada: 0)
        plan.inflation = 0
        plan.moves = AutoMoves(cushion: 300_000)
        d.retirement = plan
        return (d, rrif.id, own.id)
    }

    /// Your own withdrawals count toward a RRIF's minimum for the whole year, also the ones after the forecast ends:
    /// what's taken on top of them is the same however far ahead it looks.
    func ownWithdrawalsPastTheEnd() {
        let today = Day(2026, 6, 5), end = Day(2027, 6, 5)
        func extra(_ d: AppData, months: Int? = nil, through: Day = Day(2027, 6, 5)) -> [Cents] {
            ProjectionEngine.project(d, today: today, months: months).items
                .filter { $0.id.hasSuffix("|minimum") && $0.date <= through }.map(\.amount)
        }
        let (d, rrif, rule) = rrifHousehold(today: today)
        expect(extra(d).isEmpty, "covered by your own, but more comes out over 12 months: \(extra(d))")
        let left = ProjectionEngine.project(d, today: today).balance(rrif, on: Day(2027, 5, 31))
        expect(left == 28_200_000, "the RRIF on May 31: \(left ?? -1)")
        // The last year of a longer forecast is cut short the same way.
        let later = extra(d, months: 24, through: Day(2028, 6, 5))
        expect(later.isEmpty, "covered by your own, but more comes out over 24 months: \(later)")

        // What doesn't happen after the end doesn't count: skipped ones, ones already marked done, ones past the
        // transfer's own end, and ones that stop when the home's sold.
        var skips = d
        for m in 8...12 { Manual.skip(rule: rule, nominal: Day(2027, m, 10), in: &skips) }
        var done = d
        for m in 8...12 {
            var t = Transaction(accountID: rrif, date: today, payee: "From the RRIF", amount: -150_000, isTransfer: true)
            t.ruleID = rule
            t.fulfills = Day(2027, m, 10)
            done.transactions.append(t)
        }
        var ends = d
        ends.rules[ends.rules.count - 1].schedule.end = .on(Day(2027, 7, 31))
        var sells = d
        let home = Account(name: "Home", kind: .asset, balance: 40_000_000, balanceDate: today)
        sells.accounts.append(home)
        sells.retirement?.homeSale = HomeSale(homeAccountID: home.id, age: 71, stops: [rule])
        sells.retirement?.homeSale?.date = Day(2027, 8, 1)
        for (name, x) in [("skipped", skips), ("done", done), ("ended", ends), ("home sold", sells)] {
            let short = extra(x), long = extra(x, months: 36, through: end)
            expect(!long.isEmpty && short == long, "\(name): \(short) over 12 months, \(long) over 36")
        }
    }

    /// Your own "TFSA top-up" (TFSA to chequing, $500 on the 1st, June to August 2027, your note "Mine: summers off"),
    /// made as needed, is yours: Start Over in Play your plan, Start My Plan and Start over on Plan each keep it. An
    /// app-made transfer whose note you changed is yours too.
    func yourAsNeededTransferStays() {
        var d = Demo.make(today: today)
        guard let tfsa = d.accounts.first(where: { $0.name == "TFSA" }), let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" }),
              let plan = d.retirement else { return expect(false, "the demo's TFSA, chequing and plan") }
        var mine = RecurringRule(name: "TFSA top-up", detail: "Mine: summers off", direction: .transfer, amount: .fixed(50_000),
                                 schedule: Schedule(.monthly(.day(1)), start: Day(2027, 6, 1), end: .on(Day(2027, 8, 31))),
                                 accountID: tfsa.id, toAccountID: chequing.id)
        mine.asNeeded = true
        d.rules.append(mine)
        var renamed = d.asNeededTransfer(from: chequing, to: tfsa, start: Day(2027, 1, 1), end: nil)
        expect(d.isAppMadeTransfer(renamed), "the app's own, with its note")
        renamed.detail = "Mine now"
        d.rules.append(renamed)
        expect(!d.isAppMadeTransfer(mine) && !d.isAppMadeTransfer(renamed), "yours, as needed or with a changed note")
        var play = d
        play.startPlayOver()
        var started = d
        started.startPlan(plan, today: today)
        var cleared = d
        cleared.clearPlan()
        for (name, after) in [("Start Over", play), ("Start My Plan", started), ("Start over", cleared)] {
            // By id: Start My Plan may give a transfer with no end the day you stop working.
            expect(after.rules.contains { $0.id == mine.id } && after.rules.contains { $0.id == renamed.id }, "\(name) kept your transfers")
        }
        expect(!cleared.rules.contains { cleared.isAppMadeTransfer($0) } && cleared.retirement == nil, "Start over took the app's away, and the plan")
    }

    /// #330: answering Play your plan's questions takes over only from the app's own as-needed transfers. Yours stay as
    /// they were: "TFSA top-up" into chequing, from six months after the first "short" answer, and "Extra to savings"
    /// out of chequing, from six months after the first "extra" one. On main both were taken away.
    /// Review of #369: your own sweep out of chequing, running from the start, takes a later windfall before an answer
    /// can. Play doesn't ask about it again and again: it asks only about the app's own sweeps, and plays to the end.
    func playAsksOnceWithYourSweep() {
        var d = Demo.make(today: today)
        d.startPlayOver()
        guard let plan = d.resolvedRetirement, let everyday = d.everydayAccount(plan),
              let savings = d.accounts.first(where: { $0.name == "High-Interest Savings" }) else {
            return expect(false, "the demo's plan and savings")
        }
        var mine = RecurringRule(name: "Extra to savings", detail: "Mine", direction: .transfer, amount: .fixed(0),
                                 schedule: Schedule(.monthly(.day(1)), start: today.firstOfMonth.adding(months: 1)),
                                 accountID: everyday.id, toAccountID: savings.id)
        mine.asNeeded = true
        let when = today.adding(months: 60), day = Day(when.year, when.month, 15)
        d.rules += [mine, RecurringRule(name: "Windfall", direction: .income, amount: .fixed(30_000_000),
                                        schedule: Schedule(.once(day), start: day), accountID: everyday.id)]
        _ = d.answerRestOfPlay(today: today)
        let left = d.playProjection(today: today, scenario: .expected).flatMap { d.nextPlayQuestion(today: today, projection: $0) }
        expect(left == nil, "Play stopped with a question left: \(String(describing: left))")
        expect(d.rules.first { $0.id == mine.id } == mine, "your sweep is as it was")
    }

    func playKeepsYourAsNeededTransfers() {
        var probe = Demo.make(today: today)
        probe.startPlayOver()
        guard let plan = probe.resolvedRetirement, let everyday = probe.everydayAccount(plan),
              let tfsa = probe.accounts.first(where: { $0.name == "TFSA" }),
              let savings = probe.accounts.first(where: { $0.name == "High-Interest Savings" }) else {
            return expect(false, "the demo's plan, TFSA and savings")
        }
        // When the questions come, answered by rule.
        var asked = probe
        _ = asked.answerRestOfPlay(today: today)
        let played = asked.rules.filter { $0.detail == AppData.playedDetail }
        guard let short = played.filter({ $0.toAccountID == everyday.id }).map(\.schedule.start).min(),
              let extra = played.filter({ $0.accountID == everyday.id }).map(\.schedule.start).min() else {
            return expect(false, "Play asks about being short and about extra")
        }
        func yours(_ name: String, from: Account, to: Account, start: Day) -> RecurringRule {
            var r = RecurringRule(name: name, detail: "Mine", direction: .transfer, amount: .fixed(0),
                                  schedule: Schedule(.monthly(.day(1)), start: start), accountID: from.id, toAccountID: to.id)
            r.asNeeded = true
            return r
        }
        let into = yours("TFSA top-up", from: tfsa, to: everyday, start: short.adding(months: 6).firstOfMonth)
        let out = yours("Extra to savings", from: everyday, to: savings, start: extra.adding(months: 6).firstOfMonth)
        var d = probe
        d.rules += [into, out]
        let answered = d.answerRestOfPlay(today: today)
        expect(answered >= 2, "questions were answered: \(answered)")
        for r in [into, out] { expect(d.rules.first { $0.id == r.id } == r, "\(r.name) is as it was") }
        // Invariant: the app's own answers still hand over, so no two of them move money the same way at once.
        for into in [true, false] {
            let app = d.rules.filter { d.isAppMadeTransfer($0) && $0.asNeeded == true && $0.isActive
                && (into ? $0.toAccountID == everyday.id : $0.accountID == everyday.id) }.sorted { $0.schedule.start < $1.schedule.start }
            for (a, b) in zip(app, app.dropFirst()) {
                guard case .on(let end) = a.schedule.end, end < b.schedule.start else {
                    return expect(false, "\(a.name) from \(a.schedule.start) still runs when \(b.name) starts \(b.schedule.start)")
                }
            }
        }
    }

    /// Start over and Start My Plan remove the app's transfers through deleteRules: a payment tied to one is let go, and
    /// the data from before (the screen's Undo) has the transfer and its tie back. Nothing else changes (invariant: every
    /// transaction's amount, date and account stay).
    func clearingLetsTiesGo() {
        var d = Demo.make(today: today)
        guard let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" }), let tfsa = d.accounts.first(where: { $0.name == "TFSA" }),
              let plan = d.retirement, let i = d.transactions.firstIndex(where: { $0.accountID == chequing.id && $0.ruleID == nil && $0.amount < 0 })
        else { return expect(false, "the demo's accounts, plan and a payment") }
        let made = d.asNeededTransfer(from: chequing, to: tfsa, start: Day(2026, 1, 1), end: nil)
        d.rules.append(made)
        d.transactions[i].ruleID = made.id
        d.transactions[i].fulfills = Day(2026, 11, 1)
        let tied = d.transactions[i].id
        func moved(_ x: AppData) -> [String] { x.transactions.map { "\($0.id) \($0.amount) \($0.date) \($0.accountID)" } }
        var cleared = d
        cleared.clearPlan()
        var started = d
        started.startPlan(plan, today: today)
        for (name, after) in [("Start over", cleared), ("Start My Plan", started)] {
            let t = after.transactions.first { $0.id == tied }
            expect(!after.rules.contains { $0.id == made.id } && t?.ruleID == nil && t?.fulfills == nil, "\(name) let the tie go: \(String(describing: t))")
            expect(moved(after) == moved(d), "\(name) changed only ties")
            let undo = DataUndo(before: d, after: after)
            expect(undo.isSafe(on: after) && undo.before.rules.contains(made) && undo.before.transactions.first { $0.id == tied }?.ruleID == made.id,
                   "\(name)'s Undo puts back the transfer and its tie")
        }
    }

    /// Without a plan, your own as-needed transfer moves nothing: TFSA ends the forecast where it would without it.
    func asNeededWithoutAPlanMovesNothing() {
        var d = Demo.make(today: today)
        d.clearPlan()
        guard let tfsa = d.accounts.first(where: { $0.name == "TFSA" }), let chequing = d.accounts.first(where: { $0.name == "Everyday Chequing" })
        else { return expect(false, "the demo's TFSA and chequing") }
        let end = Day(2027, 12, 1)
        let without = ProjectionEngine.project(d, today: today, months: 13).balance(tfsa.id, on: end)
        var mine = RecurringRule(name: "TFSA top-up", detail: "Mine", direction: .transfer, amount: .fixed(50_000),
                                 schedule: Schedule(.monthly(.day(1)), start: Day(2027, 6, 1), end: .on(Day(2027, 8, 31))),
                                 accountID: tfsa.id, toAccountID: chequing.id)
        mine.asNeeded = true
        d.rules.append(mine)
        let with = ProjectionEngine.project(d, today: today, months: 13).balance(tfsa.id, on: end)
        expect(without != nil && with == without, "TFSA on \(end): \(String(describing: without)) without it, \(String(describing: with)) with it")
    }
}

extension ScheduledMovesChecks: CheckList {
    static var checks: [Check] {
        [
            ("gapsAndFixes", { ScheduledMovesChecks().gapsAndFixes() }),
            ("asNeeded", { ScheduledMovesChecks().asNeeded() }),
            ("playing", { ScheduledMovesChecks().playing() }),
            ("changingAnAnswer", { ScheduledMovesChecks().changingAnAnswer() }),
            ("wholeBalance", { ScheduledMovesChecks().wholeBalance() }),
            ("emptiedOnItsDay", { ScheduledMovesChecks().emptiedOnItsDay() }),
            ("workingYearTax", { ScheduledMovesChecks().workingYearTax() }),
            ("skippedWholeBalance", { ScheduledMovesChecks().skippedWholeBalance() }),
            ("skippedAsNeeded", { ScheduledMovesChecks().skippedAsNeeded() }),
            ("topUpSeesTaxHeldBack", { ScheduledMovesChecks().topUpSeesTaxHeldBack() }),
            ("topUpUsesTheMinimum", { ScheduledMovesChecks().topUpUsesTheMinimum() }),
            ("ownWithdrawalsPastTheEnd", { ScheduledMovesChecks().ownWithdrawalsPastTheEnd() }),
            ("yourAsNeededTransferStays", { ScheduledMovesChecks().yourAsNeededTransferStays() }),
            ("playAsksOnceWithYourSweep", { ScheduledMovesChecks().playAsksOnceWithYourSweep() }),
            ("playKeepsYourAsNeededTransfers", { ScheduledMovesChecks().playKeepsYourAsNeededTransfers() }),
            ("clearingLetsTiesGo", { ScheduledMovesChecks().clearingLetsTiesGo() }),
            ("asNeededWithoutAPlanMovesNothing", { ScheduledMovesChecks().asNeededWithoutAPlanMovesNothing() }),
        ]
    }
}
