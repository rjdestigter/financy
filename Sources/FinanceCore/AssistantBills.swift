import Foundation

// get_bills: what the Bills screen shows, for an assistant asked what a bill was made of or why it went up. Its figures
// are the screen's own (`BillHistory`, the bill template's estimate and the forecast), and it changes nothing.

extension AssistantTools {
    /// The most bills get_bills lists line by line: a year of monthly ones, and the same month a year earlier.
    public static let billsListed = 13

    nonisolated(unsafe) static let getBillsTool: [String: Any] = [
        "name": "get_bills",
        "description": "What each bill was made of, as the app's Bills screen shows it, to answer \"why did my hydro bill go up?\", \"what do my bills cost?\" or \"how much power did we use?\". Without `biller`, a short overview of every biller with a bill breakdown (power, gas, water, internet, phone and the like): what it meters (which says whose bill is the power bill), the last bill, the average, the next payment and the latest price changes. With `biller`, also its bills newest first, each with its total, lines, use on each meter and price per unit, and how the next bill is estimated. It's about bills received and their prices: for what's due on which day, or payments with no breakdown (rent, subscriptions), use get_calendar. \(needsSwitch)",
        "inputSchema": [
            "type": "object",
            "properties": [
                "biller": ["type": "string", "description": "One biller by name, as the overview lists it. Every biller, in short, when left out."],
                "through": ["type": "string", "description": "yyyy-mm-dd, with `biller`: list only bills dated up to this day, to reach ones older than the \(billsListed) newest."]
            ]
        ] as [String: Any],
        "annotations": ["readOnlyHint": true]
    ]
}

extension AppData {
    func assistantBills(_ args: [String: Any], _ f: AssistantForecast, today: Day) throws -> AssistantResult {
        let looked = "your bills"
        let name = try AppData.assistantText(args["biller"], "biller")
        let through = try AppData.assistantDay(args["through"], "through")
        guard through == nil || name != nil else { throw AssistantError("`through` needs `biller`, the one whose bills to list.") }
        guard rules.contains(where: \.hasBill) else {
            return AssistantResult(text: AppData.json([
                "today": today.description, "billers": [Any](),
                "notes": ["No biller has a bill breakdown yet. The person sets one up on Financy's Bills screen, or an assistant "
                          + "does from a bill with set_up_biller."]
            ] as [String: Any]), looked: looked)
        }
        let picked = try name.map { try assistantBillers(named: $0) } ?? rules.filter(\.hasBill)
        let billers = picked.map { r -> [String: Any] in
            let h = BillHistory(r)
            var o = assistantBiller(r, h, f.near)
            if name != nil { addBillerDetail(to: &o, r, h, f.near, through: through, today: today) }
            return o
        }

        var notes = [
            "A bill's lines add up to its total. A negative line is a credit, and a negative total is money the biller owes back.",
            "Prices per unit are in dollars. `priceChanges` compares a line's price with the last bill's that had it, newest first; "
                + "a line under $5 is left out.",
            "A next payment with `estimated` true is worked out from the biller's rates and typical use that month, not a bill received."
        ]
        if name == nil {
            notes.append("This is the overview. Give `biller` for one biller's bills line by line, its use and the next one's estimate.")
        }
        if billers.contains(where: { $0["leftOut"] != nil }) {
            let reach = name == nil ? "" : " `through` reaches older bills."
            notes.append("Not everything is listed: `leftOut` counts and adds up the rest." + reach)
        }
        if name != nil && picked.contains(where: { ($0.bills ?? []).contains { !$0.note.isEmpty } }) {
            notes.append("Some bills have a note. It isn't given, as it can hold an account number; the Bills screen shows it.")
        }
        let out: [String: Any] = ["today": today.description, "billers": billers, "notes": notes]
        return AssistantResult(text: AppData.json(out), looked: looked)
    }

    /// The billers a name means: every one called that, or else the only one whose name contains it (or is in it).
    private func assistantBillers(named text: String) throws -> [RecurringRule] {
        let billed = rules.filter(\.hasBill), key = Catalog.key(text)
        func clean(_ r: RecurringRule) -> String { AppData.withoutLongNumbers(r.name) }
        func shown(_ list: [RecurringRule]) -> String { list.map { "“\(clean($0))”" }.joined(separator: ", ") }
        // By the name this gives for it too, without its long number.
        func keys(_ r: RecurringRule) -> [String] {
            [r.name, clean(r)].map(Catalog.key).filter { !$0.isEmpty }
        }
        let same = billed.filter { keys($0).contains(key) }
        if !same.isEmpty { return same }
        // Before a part of a name: “Enmax” with no breakdown isn't “Enmax Home”.
        if let r = rules.first(where: { !$0.hasBill && keys($0).contains(key) }) {
            throw AssistantError("\(clean(r)) is scheduled but has no bill breakdown, so there are no bills to show. "
                + "get_calendar shows its payments. Billers with one: \(shown(billed)).")
        }
        let near = key.isEmpty ? [] : billed.filter { keys($0).contains { $0.contains(key) || key.contains($0) } }
        if near.count == 1 { return near }
        let asked = AppData.withoutLongNumbers(text)
        guard near.isEmpty else { throw AssistantError("`biller` “\(asked)” could be \(shown(near)). Give the whole name.") }
        throw AssistantError("No biller is called “\(asked)”. The billers are \(shown(billed)).")
    }

    /// The figures at the top of a biller's page.
    private func assistantBiller(_ r: RecurringRule, _ h: BillHistory, _ p: Projection) -> [String: Any] {
        let usd = AppData.dollars, clean = AppData.withoutLongNumbers
        var o: [String: Any] = ["biller": clean(r.name), "howOften": r.schedule.howOftenInWords, "bills": h.bills.count]
        if let meters = r.bill?.meters, !meters.isEmpty { o["meters"] = meters.map { clean($0.name) } }
        if let last = h.last { o["lastBill"] = ["date": last.bill.date.description, "total": usd(last.total)] as [String: Any] }
        if let average = h.average { o["averageBill"] = ["amount": usd(average), "ofLastBills": h.recent.count] as [String: Any] }
        if let share = h.useShare { o["shareForUsePercent"] = BillHistory.wholePercent(share) }
        if let next = p.nextPayment(of: r.id) {
            o["nextPayment"] = ["due": next.date.description, "amount": usd(-next.amount), "estimated": next.billID == nil] as [String: Any]
        }
        if !h.changes.isEmpty {
            o["priceChanges"] = h.changes.prefix(BillHistory.changesShown).map { c -> [String: Any] in
                ["line": clean(c.line), "per": c.per, "before": AppData.unitPrice(c.from), "now": AppData.unitPrice(c.to),
                 "changePercent": BillHistory.wholePercent(c.change), "fromBillDated": c.date.description]
            }
        }
        if h.changes.count > BillHistory.changesShown {
            o["leftOut"] = ["olderPriceChanges": h.changes.count - BillHistory.changesShown]
        }
        return o
    }

    /// The rest of a biller's page: its use, each bill, and how the next one is estimated.
    private func addBillerDetail(to o: inout [String: Any], _ r: RecurringRule, _ h: BillHistory, _ p: Projection,
                                 through: Day?, today: Day) {
        let usd = AppData.dollars, clean = AppData.withoutLongNumbers
        let used = h.use.filter { !$0.points.isEmpty }
        if !used.isEmpty {
            o["useOverLastBills"] = used.map { m -> [String: Any] in
                var x: [String: Any] = ["meter": clean(m.meter.name), "unit": m.meter.unit, "used": AppData.quantity(m.total),
                                        "ofLastBills": m.points.count]
                if let prices = m.prices {
                    x["firstPricePerUnit"] = AppData.unitPrice(prices.first)
                    x["lastPricePerUnit"] = AppData.unitPrice(prices.last)
                }
                return x
            }
        }

        let upTo = h.bills.filter { b in through.map { b.bill.date <= $0 } ?? true }
        let listed = upTo.suffix(AssistantTools.billsListed)
        o["billsNewestFirst"] = listed.reversed().map { assistantBill($0) }
        var leftOut = o["leftOut"] as? [String: Any] ?? [:]
        func rest(_ bills: ArraySlice<BillSummary>) -> [String: Any]? {
            guard let first = bills.first, let last = bills.last else { return nil }
            return ["count": bills.count, "total": usd(bills.reduce(0) { $0 + $1.total }), "from": first.bill.date.description,
                    "through": last.bill.date.description]
        }
        leftOut["olderBills"] = rest(upTo.dropLast(listed.count))
        leftOut["newerBills"] = rest(h.bills.dropFirst(upTo.count))
        if !leftOut.isEmpty { o["leftOut"] = leftOut }

        guard let t = r.bill else { return }
        let payment = p.paymentToEstimate(of: r.id)
        let estimate = t.estimate(on: payment?.nominal ?? today)
        var how: [String: Any] = [
            "total": usd(estimate.reduce(0) { $0 + $1.amount }),
            "ratesAndUseFrom": t.followsBills && !h.bills.isEmpty ? "the bills received" : "what's set on the Bills screen",
            "lines": t.lines.map { l -> [String: Any] in
                var x: [String: Any] = ["name": clean(l.name), "charged": l.basis.label, "rate": l.rateText(unit: t.meter(l.meterID)?.unit),
                                        "amount": usd(estimate.first { $0.billLineID == l.id }?.amount ?? 0)]
                if let m = t.meter(l.meterID) { x["meter"] = clean(m.name) }
                if let e = l.ends { x["ends"] = e.description }
                return x
            }
        ]
        if let payment { how["forPaymentOn"] = payment.date.description }
        if !t.meters.isEmpty {
            how["typicalUseJanuaryToDecember"] = t.meters.map { m -> [String: Any] in
                ["meter": clean(m.name), "unit": m.unit, "used": (1...12).map { AppData.quantity(m.usage(month: $0)) }]
            }
        }
        o["nextBillEstimate"] = how
    }

    private func assistantBill(_ b: BillSummary) -> [String: Any] {
        let usd = AppData.dollars, clean = AppData.withoutLongNumbers
        var o: [String: Any] = ["date": b.bill.date.description, "total": usd(b.total), "use": usd(b.usage),
                                "deliveryAndFees": usd(b.fees), "tax": usd(b.tax)]
        if let from = b.bill.from, let to = b.bill.to { o["from"] = from.description; o["to"] = to.description }
        if let days = b.bill.days { o["days"] = days }
        if !b.meters.isEmpty {
            o["readings"] = b.meters.map { m -> [String: Any] in
                var x: [String: Any] = ["meter": clean(m.meter.name), "unit": m.meter.unit, "used": AppData.quantity(m.used)]
                if let price = m.price { x["pricePerUnit"] = AppData.unitPrice(price) }
                return x
            }
        }
        o["lines"] = b.bill.lines.map { l -> [String: Any] in
            var x: [String: Any] = ["name": clean(l.name), "amount": usd(l.amount)]
            if let q = l.quantity { x["quantity"] = AppData.quantity(q) }
            if l.quantity != nil, let u = l.unit, !u.isEmpty { x["unit"] = u }
            if let price = l.unitPrice { x["pricePerUnit"] = AppData.unitPrice(price) }
            return x
        }
        return o
    }

    /// Cents per unit as dollars, to the thousandth of a cent the screen shows at most.
    static func unitPrice(_ cents: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.5f", cents / 100)) }
    /// How much was used, to the 3 decimals the screen shows at most.
    static func quantity(_ q: Double) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.3f", q)) }

    /// The digits a number needs to be taken for an account, customer or phone number.
    static let longNumberDigits = 6
    /// A name with any long number in it as "…", its digits together or in groups however they're set apart, so an
    /// account or customer number typed into a biller's or line's name isn't passed on.
    static func withoutLongNumbers(_ text: String) -> String {
        text.replacingOccurrences(of: #"\d(?:[\s.\p{Pd}/()_]*\d){\#(longNumberDigits - 1),}"#, with: "…", options: .regularExpression)
    }
}
