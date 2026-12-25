import Foundation
import FinanceCore

/// get_bills: the Bills screen's figures for an assistant, only with reading on, and in the history.
struct BillsToolChecks {
    let today = Day(2026, 12, 7)
    let noon = Date(timeIntervalSince1970: 1_796_000_000)

    func object(_ text: String) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:] }
    func number(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }
    func cents(_ v: Any?) -> Cents? { number(v).map { Int(($0 * 100).rounded()) } }
    func rows(_ o: [String: Any]?, _ key: String) -> [[String: Any]] { o?[key] as? [[String: Any]] ?? [] }
    func part(_ o: [String: Any]?, _ key: String) -> [String: Any]? { o?[key] as? [String: Any] }
    func notes(_ o: [String: Any]) -> String { (o["notes"] as? [String] ?? []).joined(separator: "\n") }
    /// Two figures the same but for JSON's rounding: `within` half of the last decimal the answer gives.
    func same(_ a: Double?, _ b: Double?, within: Double) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return abs(a - b) <= within
    }
    /// A price per unit in the answer (dollars) and on the screen (cents).
    func samePrice(_ a: Any?, _ b: Double?) -> Bool { same(number(a), b.map { $0 / 100 }, within: 0.000_006) }
    func sameUse(_ a: Any?, _ b: Double?) -> Bool { same(number(a), b, within: 0.000_6) }

    func allowed(_ data: AppData? = nil) -> AppData {
        var d = data ?? Demo.make(today: today)
        d.settings.claudeReads = true
        return d
    }
    func ask(_ d: AppData, _ args: [String: Any] = [:], on day: Day? = nil) throws -> [String: Any] {
        var copy = d
        let r = try copy.runAssistantTool("get_bills", args, today: day ?? today, documents: nil)
        expect(copy == d, "changed nothing")
        expect(r.looked == "your bills" && r.banner == nil, "\(r.looked ?? "-")")
        return object(r.text)
    }

    /// Bright Power (`BillChecks`): 640 kWh in November and 800 in December, energy up from 10¢ to 11¢.
    func brightPower(december: Bool = true) throws -> AppData {
        var d = BillChecks().brightPower()
        _ = try d.fileBill(BillChecks().november())
        if december { _ = try d.fileBill(BillChecks().december()) }
        return allowed(d)
    }

    /// The figures at the top of a biller's page, as the screen has them.
    func sameTop(_ o: [String: Any], _ r: RecurringRule, _ p: Projection) {
        let h = BillHistory(r), what = r.name
        expect(o["biller"] as? String == r.name && o["bills"] as? Int == h.bills.count, "\(what): \(o)")
        expect(o["meters"] as? [String] ?? [] == r.bill?.meters.map(\.name), "\(what): meters \(o["meters"] ?? "-")")
        let last = part(o, "lastBill"), average = part(o, "averageBill"), next = part(o, "nextPayment")
        expect(cents(last?["total"]) == h.last?.total && last?["date"] as? String == h.last?.bill.date.description, "\(what): last \(last ?? [:])")
        expect(cents(average?["amount"]) == h.average && average?["ofLastBills"] as? Int == (h.average == nil ? nil : h.recent.count),
               "\(what): average \(average ?? [:])")
        expect(number(o["shareForUsePercent"]) == h.useShare.map { ($0 * 100).rounded() }, "\(what): share")
        let due = p.items.first { $0.source == .rule(r.id) }
        expect(cents(next?["amount"]) == due.map { -$0.amount } && next?["due"] as? String == due?.date.description
               && next?["estimated"] as? Bool == due.map { $0.billID == nil }, "\(what): next \(next ?? [:])")
        let changes = rows(o, "priceChanges"), shown = Array(r.rateChanges().prefix(BillHistory.changesShown))
        expect(changes.count == shown.count, "\(what): \(changes.count) price changes")
        for (c, s) in zip(changes, shown) {
            expect(c["line"] as? String == s.line && c["per"] as? String == s.per && c["fromBillDated"] as? String == s.date.description
                   && samePrice(c["before"], s.from) && samePrice(c["now"], s.to) && number(c["changePercent"]) == (s.change * 100).rounded(),
                   "\(what): \(c) vs \(s)")
        }
    }

    /// The demo's billers: the overview and each one's own answer have the figures the engine gives the screen.
    func matchesTheScreen() throws {
        let d = allowed(), p = ProjectionEngine.project(d, today: today), billed = d.rules.filter(\.hasBill)
        let all = rows(try ask(d), "billers")
        expect(billed.count > 1 && all.count == billed.count, "\(all.count) billers")
        for (o, r) in zip(all, billed) {
            sameTop(o, r, p)
            expect(o["billsNewestFirst"] == nil && o["nextBillEstimate"] == nil, "the overview is short")
        }
        for r in billed {
            let answer = try ask(d, ["biller": r.name.uppercased()]), list = rows(answer, "billers")
            guard list.count == 1, let o = list.first else { expect(false, "\(r.name): \(list.count)"); continue }
            sameTop(o, r, p)
            let sums = r.billSummaries(), listed = rows(o, "billsNewestFirst")
            expect(sums.count > 1 && listed.count == min(sums.count, AssistantTools.billsListed), "\(r.name): \(listed.count) of \(sums.count)")
            for (b, s) in zip(listed, sums.reversed()) { sameBill(b, s, r.name) }
            sameUseOverBills(rows(o, "useOverLastBills"), BillHistory(r), r.name)
            sameEstimate(part(o, "nextBillEstimate"), r, p)
        }
    }

    func sameBill(_ b: [String: Any], _ s: BillSummary, _ biller: String) {
        let what = "\(biller) \(s.bill.date)", lines = rows(b, "lines"), readings = rows(b, "readings")
        expect(b["date"] as? String == s.bill.date.description && cents(b["total"]) == s.total && cents(b["use"]) == s.usage
               && cents(b["deliveryAndFees"]) == s.fees && cents(b["tax"]) == s.tax, "\(what): \(b)")
        expect(b["from"] as? String == s.bill.from?.description && b["to"] as? String == s.bill.to?.description && b["days"] as? Int == s.bill.days, what)
        expect(lines.map { $0["name"] as? String } == s.bill.lines.map(\.name) && lines.map { cents($0["amount"]) } == s.bill.lines.map(\.amount), "\(what): lines")
        for (l, x) in zip(lines, s.bill.lines) { expect(sameUse(l["quantity"], x.quantity) && samePrice(l["pricePerUnit"], x.unitPrice), "\(what): \(l)") }
        expect(readings.count == s.meters.count, "\(what): \(readings.count) readings")
        for (m, x) in zip(readings, s.meters) {
            expect(m["meter"] as? String == x.meter.name && sameUse(m["used"], x.used) && samePrice(m["pricePerUnit"], x.price), "\(what): \(m)")
        }
    }

    func sameUseOverBills(_ list: [[String: Any]], _ h: BillHistory, _ biller: String) {
        let used = h.use.filter { !$0.points.isEmpty }
        expect(list.count == used.count, "\(biller): \(list.count) meters")
        for (o, m) in zip(list, used) {
            expect(o["meter"] as? String == m.meter.name && o["unit"] as? String == m.meter.unit && o["ofLastBills"] as? Int == m.points.count
                   && sameUse(o["used"], m.total) && samePrice(o["firstPricePerUnit"], m.prices?.first) && samePrice(o["lastPricePerUnit"], m.prices?.last),
                   "\(biller): \(o)")
        }
    }

    func sameEstimate(_ o: [String: Any]?, _ r: RecurringRule, _ p: Projection) {
        guard let t = r.bill else { return }
        let payment = p.paymentToEstimate(of: r.id), est = t.estimate(on: payment?.nominal ?? today), lines = rows(o, "lines")
        expect(payment != nil && o?["forPaymentOn"] as? String == payment?.date.description && cents(o?["total"]) == est.reduce(0) { $0 + $1.amount }, "\(r.name): \(o ?? [:])")
        expect(lines.map { $0["name"] as? String } == t.lines.map(\.name), "\(r.name): estimate lines")
        expect(lines.map { cents($0["amount"]) } == t.lines.map { l in est.first { $0.billLineID == l.id }?.amount ?? 0 }, "\(r.name): estimate amounts")
    }

    /// Bright Power's own amounts, worked out by hand in `BillChecks`: two bills, the price change between them, and use.
    func knownAmounts() throws {
        let d = try brightPower()
        guard let o = rows(try ask(d, ["biller": "bright power"]), "billers").first else { return expect(false, "no Bright Power") }
        expect(cents(part(o, "lastBill")?["total"]) == 12_684 && cents(part(o, "averageBill")?["amount"]) == (9_765 + 12_684) / 2, "\(o)")
        // Energy is 64 + 88 of the two bills' 97.65 + 126.84: 67.7%.
        expect(number(o["shareForUsePercent"]) == 68, "\(o["shareForUsePercent"] ?? "-")")
        let bills = rows(o, "billsNewestFirst"), energy = rows(o, "priceChanges").first
        expect(bills.map { cents($0["total"]) } == [12_684, 9_765] && bills.map { cents($0["tax"]) } == [604, 465]
               && bills.map { cents($0["deliveryAndFees"]) } == [3_280, 2_900], "\(bills)")
        expect(rows(bills.first, "readings").map { number($0["used"]) } == [800], "\(bills)")
        expect(energy?["line"] as? String == "Energy" && energy?["per"] as? String == "kWh" && samePrice(energy?["before"], 10) && samePrice(energy?["now"], 11)
               && number(energy?["changePercent"]) == 10 && energy?["fromBillDated"] as? String == "2026-12-05", "\(energy ?? [:])")
        let next = part(o, "nextPayment")
        expect(next?["due"] as? String == "2026-12-25" && next?["estimated"] as? Bool == false && cents(next?["amount"]) == 12_684, "\(next ?? [:])")
    }

    /// Money is conserved: a bill's lines, and its use, delivery and tax, add up to its total; bills listed and left
    /// out add up to them all.
    func partsAddUp() throws {
        let d = allowed()
        for r in d.rules where r.hasBill {
            for args in [["biller": r.name], ["biller": r.name, "through": "2026-06-30"]] {
                guard let o = rows(try ask(d, args), "billers").first else { return expect(false, r.name) }
                let bills = rows(o, "billsNewestFirst"), left = part(o, "leftOut")
                for b in bills {
                    let lines = rows(b, "lines").reduce(0) { $0 + (cents($1["amount"]) ?? 0) }
                    let kinds = ["use", "deliveryAndFees", "tax"].reduce(0) { $0 + (cents(b[$1]) ?? 0) }
                    expect(lines == cents(b["total"]) && kinds == lines, "\(r.name): \(b)")
                }
                let rest = ["olderBills", "newerBills"].compactMap { part(left, $0) }
                let count = bills.count + rest.reduce(0) { $0 + ($1["count"] as? Int ?? 0) }
                let total = (bills + rest).reduce(0) { $0 + (cents($1["total"]) ?? 0) }
                expect(count == r.bills?.count && total == (r.bills ?? []).reduce(0) { $0 + $1.total }, "\(args): \(count) bills, \(total)")
            }
        }
    }

    /// Five years of monthly bills: the newest are listed, the rest counted and added up, and `through` reaches them.
    func longHistoriesAreBounded() throws {
        var d = try brightPower(december: false)
        let first = Day(2022, 1, 5), many = 60
        d.rules[0].bills = (0..<many).map { i in
            Bill(date: first.adding(months: i), lines: [LineItem(name: "Energy", amount: 1_000 + i, quantity: 100 + Double(i % 2) * 50, unit: "kWh")])
        }
        let limit = AssistantTools.billsListed
        let answer = try ask(d, ["biller": "Bright Power"])
        let o = rows(answer, "billers").first, older = part(part(o, "leftOut"), "olderBills")
        expect(rows(o, "billsNewestFirst").count == limit && rows(o, "billsNewestFirst").first?["date"] as? String == "2026-12-05", "\(limit) newest")
        expect(older?["count"] as? Int == many - limit && older?["from"] as? String == "2022-01-05" && older?["through"] as? String == "2025-11-05"
               && cents(older?["total"]) == (0..<(many - limit)).reduce(0) { $0 + 1_000 + $1 }, "\(older ?? [:])")
        let changes = d.rules[0].rateChanges().count
        expect(changes > BillHistory.changesShown && rows(o, "priceChanges").count == BillHistory.changesShown
               && part(o, "leftOut")?["olderPriceChanges"] as? Int == changes - BillHistory.changesShown, "\(part(o, "leftOut") ?? [:])")
        expect(notes(answer).contains("Not everything is listed") && notes(answer).contains("`through`"), notes(answer))
        let back = rows(try ask(d, ["biller": "Bright Power", "through": "2025-11-05"]), "billers").first, left = part(back, "leftOut")
        expect(rows(back, "billsNewestFirst").first?["date"] as? String == "2025-11-05" && part(left, "newerBills")?["count"] as? Int == limit
               && part(left, "olderBills")?["count"] as? Int == many - 2 * limit, "\(left ?? [:])")
        d.rules[0].bills = Array((d.rules[0].bills ?? []).prefix(1))
        let one = try ask(d, ["biller": "Bright Power"])
        expect(rows(one, "billers").first?["leftOut"] == nil && !notes(one).contains("Not everything"), "nothing left out when they all fit")
    }

    /// One bill: it's the last and the average, and there's no price change to compare. None yet: no bill figures, but
    /// still the estimate. No meter: no use.
    func oneBillOrNone() throws {
        let one = rows(try ask(try brightPower(december: false), ["biller": "Bright Power"]), "billers").first
        expect(rows(one, "billsNewestFirst").count == 1 && cents(part(one, "lastBill")?["total"]) == 9_765
               && cents(part(one, "averageBill")?["amount"]) == 9_765 && part(one, "averageBill")?["ofLastBills"] as? Int == 1, "\(one ?? [:])")
        expect(one?["priceChanges"] == nil && one?["leftOut"] == nil, "\(one ?? [:])")
        let none = rows(try ask(allowed(BillChecks().brightPower()), ["biller": "Bright Power"]), "billers").first
        expect(none?["bills"] as? Int == 0 && none?["lastBill"] == nil && none?["averageBill"] == nil && rows(none, "billsNewestFirst").isEmpty
               && part(none, "nextBillEstimate") != nil, "\(none ?? [:])")
        let plain = rows(try ask(allowed(try BillChecks().power()), ["biller": "Power"]), "billers").first
        expect(plain?["useOverLastBills"] == nil && plain?["shareForUsePercent"] == nil && cents(part(plain, "lastBill")?["total"]) == 10_500, "\(plain ?? [:])")
    }

    /// A credit on a bill is a negative line and comes off its total; a bill that's all credit has a negative total,
    /// and with nothing paid there's no share for use.
    func credits() throws {
        var d = try brightPower(december: false)
        let meter = d.rules[0].bill?.meters.first?.id ?? UUID()
        _ = try d.fileBill(BillChecks().december(total: 26.84, extra: [BillFileLine(name: "Loyalty credit", amount: -100.00)]))
        let o = rows(try ask(d, ["biller": "Bright Power"]), "billers").first, bill = rows(o, "billsNewestFirst").first
        let credit = rows(bill, "lines").first { $0["name"] as? String == "Loyalty credit" }
        expect(cents(bill?["total"]) == 2_684 && cents(credit?["amount"]) == -10_000 && cents(part(o, "nextPayment")?["amount"]) == 2_684, "\(bill ?? [:])")
        d.rules[0].bills = [Bill(date: Day(2026, 12, 5), readings: [MeterReading(meterID: meter, amount: 0)], lines: [LineItem(name: "Refund", amount: -5_000)])]
        let owed = try ask(d, ["biller": "Bright Power"]), top = rows(owed, "billers").first
        expect(cents(part(top, "lastBill")?["total"]) == -5_000 && cents(part(top, "averageBill")?["amount"]) == -5_000 && top?["shareForUsePercent"] == nil, "\(top ?? [:])")
        expect(rows(rows(top, "billsNewestFirst").first, "readings").first?["pricePerUnit"] == nil, "no price with nothing used")
    }

    /// No account, customer or phone number leaves in any answer or refusal: a note isn't given, a document's path
    /// isn't, and a long number in a name is cut out. Short numbers, like a plan's speed, stay.
    func numbersStayHome() throws {
        var d = try brightPower()
        d.rules[0].name = "Bright Power 4417-203-9956"
        d.rules[0].bill?.lines[2].name = "Delivery to 88213457"
        d.rules[0].bill?.meters[0].name = "Meter 60213344"
        d.rules[0].bills?[0].note = "Customer no. 48213"
        d.rules[0].bills?[0].document = "bright-power-4417-203-9956/2026-11-05.pdf"
        d.rules[0].bills?[1].lines[0].name = "Energy 1000 plan, site 0040 1122 3344"
        var texts: [String] = []
        for args in [[:], ["biller": "Bright Power"], ["biller": "Bright Power 4417-203-9956"], ["biller": "Bright Power …"]] as [[String: Any]] {
            var copy = d
            texts.append(try copy.runAssistantTool("get_bills", args, today: today, documents: nil).text)
        }
        do { _ = try ask(d, ["biller": "Nobody"]); expect(false, "answered") } catch { texts.append(error.localizedDescription) }
        // A refusal doesn't repeat one from the name it was asked for either.
        refused(d, ["biller": "Nobody 4417-203-9956"], "No biller is called “Nobody …”. The billers are “")
        var two = d
        two.rules.append(d.rules[0])
        two.rules[0].name = "Enmax Home"; two.rules[1].name = "Enmax Shop"
        refused(two, ["biller": "Enmax Home, Enmax Shop 4417-203-9956"], "“Enmax Home, Enmax Shop …” could be “")
        for t in texts {
            for secret in ["4417", "9956", "88213457", "60213344", "48213", "0040", "3344", ".pdf"] { expect(!t.contains(secret), "\(secret) in \(t)") }
            expect(t.contains("Bright Power …"), t)
        }
        expect(texts[1].contains("Energy 1000 plan, site …") && texts[1].contains("Delivery to …"), texts[1])
        // However the groups are set apart, and what's too short to be one.
        for (name, shown) in [("4417 - 203 - 9956", "…"), ("0040  1122\u{00A0} 3344", "…"), ("4417–203—9956", "…"), ("(403) 555-1234", "(…"),
                              ("44/17/20/39", "…"), ("4417.203.9956", "…"), ("12345", "12345"), ("2 lines, 1000 kWh", "2 lines, 1000 kWh")] {
            d.rules[0].bills?[1].lines[0].name = "Energy " + name
            let bills = rows(rows(try ask(d, ["biller": "Bright Power"]), "billers").first, "billsNewestFirst")
            expect(rows(bills.first, "lines").first?["name"] as? String == "Energy " + shown, "\(name): \(rows(bills.first, "lines").first ?? [:])")
        }
        expect(texts[1].contains("Some bills have a note") && !texts[0].contains("Some bills have a note"), texts[1])
    }

    /// A biller is found by its whole name or a part only one has. Two with one name both answer; a part two share, an
    /// unknown name, and an item with no breakdown are refused, saying what there is.
    func findsTheBiller() throws {
        var d = allowed()
        expect(rows(try ask(d, ["biller": "calgary"]), "billers").map { $0["biller"] as? String } == ["City of Calgary"])
        let cases: [(args: [String: Any], says: String)] = [
            (["biller": "Springfield Gas"], "No biller is called “Springfield Gas”. The billers are “"),
            (["biller": "?!"], "No biller is called"),
            (["biller": "netflix"], "Netflix is scheduled but has no bill breakdown"),
            (["biller": 5], "`biller` should be text"),
            (["biller": "Enmax", "through": "December"], "`through` should be a date"),
            (["through": "2026-06-30"], "`through` needs `biller`")
        ]
        for c in cases { refused(d, c.args, c.says) }
        guard let i = d.rules.firstIndex(where: { $0.name == "Telus" }), let k = d.rules.firstIndex(where: { $0.name == "Enmax" }) else { return expect(false, "no Telus") }
        // One scheduled without a breakdown is itself, not another whose name has its name in it.
        var alone = d
        alone.rules[i].name = "Enmax"; alone.rules[i].bill = nil; alone.rules[k].name = "Enmax Home"
        refused(alone, ["biller": "Enmax"], "Enmax is scheduled but has no bill breakdown")
        d.rules[i].name = "Enmax Home"; d.rules[k].name = "Enmax Shop"
        refused(d, ["biller": "Enmax"], "could be “")
        d.rules[i].name = "Enmax"; d.rules[k].name = "Enmax"
        expect(rows(try ask(d, ["biller": "Enmax"]), "billers").count == 2, "two of one name both answer")
    }

    func refused(_ d: AppData, _ args: [String: Any], _ says: String) {
        var copy = d
        do {
            _ = try copy.runAssistantTool("get_bills", args, today: today, documents: nil)
            expect(false, "\(args) answered")
        } catch let e as AssistantError { expect(e.message.contains(says), "\(args): \(e.message)") }
        catch { expect(false, "\(args): \(error)") }
        expect(copy == d)
    }

    /// Percents are whole ones with a half rounded away from zero, as the screen prints them: 12.5% is 13%, -12.5% is -13%.
    func percentsRoundAsOnScreen() throws {
        var d = try brightPower(december: false)
        guard let energy = d.rules[0].bill?.lines[0].id else { return expect(false, "no Energy line") }
        func bill(_ day: Day, use: Cents, delivery: Cents) -> Bill {
            Bill(date: day, lines: [LineItem(name: "Energy", amount: use, quantity: 100, unit: "kWh", billLineID: energy),
                                    LineItem(name: "Delivery", amount: delivery)])
        }
        // 800 then 700 for the same use is 12.5% less; use is 1,500 of 1,500 + 10,500.
        d.rules[0].bills = [bill(Day(2026, 11, 5), use: 800, delivery: 5_000), bill(Day(2026, 12, 5), use: 700, delivery: 5_500)]
        let o = rows(try ask(d), "billers").first
        expect(number(o?["shareForUsePercent"]) == 13 && number(rows(o, "priceChanges").first?["changePercent"]) == -13, "\(o ?? [:])")
    }

    /// A payment moved to another day: the estimate is worked out for the day it was planned, and says the day it's due.
    func movedPayment() throws {
        var d = try brightPower(december: false)
        let before = part(rows(try ask(d, ["biller": "Bright Power"], on: Day(2026, 11, 28)), "billers").first, "nextBillEstimate")
        d.rules[0].schedule.shift = .after
        d.rules[0].schedule.calendar = .bank
        // 25 December is a holiday, the 26th and 27th a weekend, and the 28th is Boxing Day's day off.
        let o = rows(try ask(d, ["biller": "Bright Power"], on: Day(2026, 11, 28)), "billers").first, how = part(o, "nextBillEstimate")
        expect(before?["forPaymentOn"] as? String == "2026-12-25", "\(before ?? [:])")
        expect(how?["forPaymentOn"] as? String == "2026-12-29", "\(how ?? [:])")
        expect(cents(how?["total"]) == cents(before?["total"]), "the same estimate")
    }

    /// The day a bill's payment is due and the day after, a month's last day, and a bill dated the last day asked for.
    func boundaryDays() throws {
        let d = try brightPower()
        func next(on day: Day) throws -> [String: Any]? { part(rows(try ask(d, on: day), "billers").first, "nextPayment") }
        expect(try next(on: Day(2026, 12, 25))?["due"] as? String == "2026-12-25", "still due on its day")
        for day in [Day(2026, 12, 25), Day(2026, 12, 26), Day(2026, 12, 31), Day(2027, 1, 1), Day(2027, 1, 30), Day(2027, 2, 28)] {
            let due = ProjectionEngine.project(d, today: day).items.first { $0.source == .rule(d.rules[0].id) }
            expect(try next(on: day)?["due"] as? String == due?.date.description && due != nil, "\(day)")
        }
        let upTo = rows(try ask(d, ["biller": "Bright Power", "through": "2026-11-05"]), "billers").first
        expect(rows(upTo, "billsNewestFirst").map { $0["date"] as? String } == ["2026-11-05"], "the last day is counted")
        let before = rows(try ask(d, ["biller": "Bright Power", "through": "2026-11-04"]), "billers").first
        expect(rows(before, "billsNewestFirst").isEmpty && part(part(before, "leftOut"), "newerBills")?["count"] as? Int == 2, "\(before ?? [:])")
    }

    /// No billers, in an empty file or one with only plain payments, says how one is added.
    func noBillersYet() throws {
        var plain = allowed()
        for i in plain.rules.indices { plain.rules[i].bill = nil; plain.rules[i].bills = nil }
        for d in [allowed(AppData(accounts: [])), plain] {
            for args in [[:], ["biller": "Enmax"]] as [[String: Any]] {
                let o = try ask(d, args)
                expect(rows(o, "billers").isEmpty && notes(o).hasPrefix("No biller has a bill breakdown yet") && notes(o).contains("set_up_biller"), notes(o))
            }
        }
    }

    /// Refused while reading is off, with where the switch is and no figures, and nothing changes.
    func refusedWhileOff() {
        var d = Demo.make(today: today)
        d.settings.claudeReads = false
        let before = d
        for args in [[:], ["biller": "Enmax"], ["biller": "Nobody"]] as [[String: Any]] {
            do {
                _ = try d.runAssistantTool("get_bills", args, today: today, documents: nil)
                expect(false, "answered with reading off")
            } catch let off as AssistantSwitchOff {
                expect(off.which == .reading && off.message.contains(AssistantTools.readingSwitch) && !off.message.contains("$") && !off.message.contains("Enmax"),
                       off.message)
            } catch { expect(false, "\(error)") }
        }
        expect(d == before)
        expect(AssistantTools.reach(of: "get_bills") == .sees && AssistantSwitch(tool: "get_bills") == .reading)
    }

    /// A look goes in the history with its own words, and the app's question names it.
    func recordedInHistory() throws {
        let d = allowed()
        var log: [AssistantActivity] = [], copy = d
        let r = try copy.runAssistantTool("get_bills", ["biller": "Enmax"], today: today, documents: nil, client: "Claude")
        log.record("get_bills", by: "Claude", result: r, dataChanged: copy != d, at: noon)
        expect(log.count == 1 && log[0].tool == "get_bills" && !log[0].changed, "\(log)")
        expect(log[0].sentence == "Claude looked at your bills", log[0].sentence)
        let ask = AssistantAsk(which: .reading, who: "Claude", tool: "get_bills", date: noon)
        expect(ask.line == "Claude asked to see your bills.", ask.line)
    }
}

extension BillsToolChecks: CheckList {
    static var checks: [Check] {
        [
            ("matchesTheScreen", { try BillsToolChecks().matchesTheScreen() }),
            ("knownAmounts", { try BillsToolChecks().knownAmounts() }),
            ("partsAddUp", { try BillsToolChecks().partsAddUp() }),
            ("longHistoriesAreBounded", { try BillsToolChecks().longHistoriesAreBounded() }),
            ("oneBillOrNone", { try BillsToolChecks().oneBillOrNone() }),
            ("credits", { try BillsToolChecks().credits() }),
            ("numbersStayHome", { try BillsToolChecks().numbersStayHome() }),
            ("findsTheBiller", { try BillsToolChecks().findsTheBiller() }),
            ("percentsRoundAsOnScreen", { try BillsToolChecks().percentsRoundAsOnScreen() }),
            ("movedPayment", { try BillsToolChecks().movedPayment() }),
            ("boundaryDays", { try BillsToolChecks().boundaryDays() }),
            ("noBillersYet", { try BillsToolChecks().noBillersYet() }),
            ("refusedWhileOff", { BillsToolChecks().refusedWhileOff() }),
            ("recordedInHistory", { try BillsToolChecks().recordedInHistory() }),
        ]
    }
}
