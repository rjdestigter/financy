import Foundation
import FinanceCore

/// Bills from billers, worked out by hand: how a bill file's lines are filed against the biller's template, a line
/// that isn't on the template, the rates and seasonal use fitted from bills with meter readings, the estimate the
/// forecast takes for a bill not received yet, a corrected copy of a bill, which payment a bill is due on, and a
/// bill's payment imported before or after the bill (`Bills.swift`, `BillFiles.swift`). These write down the engine
/// as it is, so the next change here can tell what it moved. Made-up billers only, in Alberta.
///
/// How the engine treats a bill, which every figure below follows:
/// - A bill file's line is the template line with its `line` name, or failing that its own name, ignoring case and
///   punctuation; "Meter › Line" picks among lines of the same name. It takes the template line's name. A line with a
///   quantity and no unit takes its meter's unit. A line that matches nothing is kept on the bill under its own name.
///   A meter with no reading takes its use from the quantity on its usage lines.
/// - A bill is due on the first payment on or after its statement date (the nominal day, before any weekend move). A
///   payment day past a month's end is that month's last day. When two bills fall on one payment, the later one wins.
/// - Refitting from the bills: use for each payment month is the average of the bills paid that month, and a month
///   with no bill sits between the nearest months with one, weighted towards the nearer; per-unit and per-day rates
///   are the latest bill's; a line the same each bill is the average of the last three; a tax is the latest bill's tax
///   over its lines tied to a taxed template line, to a tenth of a percent, or over those and its lines not on the
///   template when that's nearer the rate it had; the days a bill covers are the average.
/// - An estimate prices each line from the template, and the tax on the unrounded lines, each rounded to the cent.
/// - The forecast takes a received bill's lines for the payment it's due on, and the estimate for the rest.
/// - A bill's payment from a statement that the import left unmatched is matched again when the bill is filed.
///
/// Rules already pinned elsewhere, so not copied here: estimating each kind of line (`BillTests.estimatesEachLine`),
/// fitting a daily-and-usage line (`BillTests.fitsTheTemplateToBills`), untaxed lines (`BillTests.untaxedLinesStayOutOfTax`),
/// a bill updating a payment recorded from a statement or typed in (`BillPaymentTests`), and setting up a biller with
/// the assistant (`BillFileTests.setsUpABillerAndFilesBills`).
struct BillChecks {
    // MARK: - Households

    /// Chequing with $5,000.00, and the Utilities category the biller's payments go under.
    func household(_ rule: (UUID, UUID) -> RecurringRule) -> AppData {
        var chq = Account(name: "Chq", kind: .chequing, balance: 500_000, balanceDate: Day(2026, 10, 1))
        chq.importKey = "CHQ-1"
        let utilities = FinanceCore.Category(name: "Utilities", group: "Utilities")
        var d = AppData(accounts: [chq], categories: [utilities])
        d.settings.home = .alberta
        d.rules = [rule(chq.id, utilities.id)]
        return d
    }

    /// Bright Power, paid from chequing on the 25th: Energy by the kWh on the Electricity meter, Admin by the day,
    /// Delivery the same each bill, and GST at 5% on the rest. No rates until a bill comes in.
    func brightPower() -> AppData {
        household { chq, cat in
            let meter = BillMeter(name: "Electricity", unit: "kWh")
            var r = RecurringRule(name: "Bright Power", direction: .expense, amount: .fixed(10_000),
                                  schedule: Schedule(.monthly(.day(25)), start: Day(2026, 1, 1)), accountID: chq,
                                  categoryID: cat, matchText: ["bright power"])
            r.setUpBill(BillTemplate(meters: [meter], lines: [
                BillLine(name: "Energy", basis: .usage, meterID: meter.id, isUsage: true),
                BillLine(name: "Admin", basis: .daily, meterID: meter.id),
                BillLine(name: "Delivery", basis: .fixed, meterID: meter.id),
                BillLine(name: "GST", basis: .tax, rate: 0.05),
            ], days: 30))
            return r
        }
    }

    /// Bright Power's bill dated Thu 5 Nov 2026, for 6 Oct to 4 Nov (30 days), 640 kWh: Energy $64.00 (10¢/kWh),
    /// Admin $9.00 (30¢/day), Delivery $20.00, GST $4.65 (5% of $93.00). $97.65 in all, due Wed 25 Nov.
    func november(readings: Bool = true) -> BillFile {
        BillFile(biller: "Bright Power", date: Day(2026, 11, 5), from: Day(2026, 10, 6), to: Day(2026, 11, 4),
                 readings: readings ? [BillFileReading(amount: 640)] : nil,
                 lines: [BillFileLine(name: "Energy", amount: 64.00, quantity: 640), BillFileLine(name: "Admin", amount: 9.00),
                         BillFileLine(name: "Delivery", amount: 20.00), BillFileLine(name: "GST", amount: 4.65)],
                 total: 97.65)
    }

    /// Bright Power's bill dated Sat 5 Dec 2026, for 5 Nov to 4 Dec (30 days), 800 kWh: Energy $88.00 (11¢/kWh),
    /// Admin $9.30 (31¢/day), Delivery $23.50, GST $6.04 (5% of $120.80). $126.84 in all, due Fri 25 Dec.
    func december(delivery: Double = 23.50, gst: Double = 6.04, total: Double = 126.84, extra: [BillFileLine] = [],
                  note: String? = nil) -> BillFile {
        BillFile(biller: "Bright Power", date: Day(2026, 12, 5), from: Day(2026, 11, 5), to: Day(2026, 12, 4),
                 readings: [BillFileReading(amount: 800)],
                 lines: [BillFileLine(name: "Energy", amount: 88.00, quantity: 800), BillFileLine(name: "Admin", amount: 9.30),
                         BillFileLine(name: "Delivery", amount: delivery)] + extra + [BillFileLine(name: "GST", amount: gst)],
                 total: total, note: note)
    }

    /// Power, paid from chequing on the 15th, matched by "power co": Energy the same each bill and GST at 5%, with a
    /// first bill dated Tue 20 Oct 2026 for Energy $100.00 and GST $5.00. Its estimate is $105.00.
    func power() throws -> AppData {
        var d = household { chq, cat in
            var r = RecurringRule(name: "Power", direction: .expense, amount: .fixed(10_500),
                                  schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: chq,
                                  categoryID: cat, matchText: ["power co"])
            r.setUpBill(BillTemplate(lines: [BillLine(name: "Energy", basis: .fixed), BillLine(name: "GST", basis: .tax, rate: 0.05)]))
            return r
        }
        _ = try d.fileBill(powerBill(Day(2026, 10, 20), energy: 100.00, gst: 5.00))
        return d
    }

    func powerBill(_ date: Day, energy: Double, gst: Double, extra: [BillFileLine] = []) -> BillFile {
        let lines = [BillFileLine(name: "Energy", amount: energy)] + extra + [BillFileLine(name: "GST", amount: gst)]
        return BillFile(biller: "Power", date: date, lines: lines, total: lines.reduce(0) { $0 + $1.amount })
    }

    /// Power's payment of `amount` from chequing on Fri 11 Dec 2026, from the bank's statement, imported on Sat 12 Dec.
    func importPayment(_ amount: Cents, into d: inout AppData) {
        let row = ParsedRow(accountText: "CHQ-1", date: Day(2026, 12, 11), description: "POWER CO PAYMENT", amount: -amount, index: 0)
        _ = Importer.apply([row], fileName: "chq.csv", to: &d, today: Day(2026, 12, 12))
    }

    /// The biller's payments in the forecast, by date: "Fri Dec 25 $126.84 bill" for a received bill's amount, or
    /// "estimate".
    func payments(_ d: AppData, today: Day, through: Day) -> [String] {
        let rule = d.rules[0].id
        return ProjectionEngine.project(d, today: today, months: 4).items
            .filter { $0.source == .rule(rule) && $0.date <= through }
            .sorted { $0.date < $1.date }
            .map { "\($0.date.short) \(Money.format(-$0.amount)) \($0.billID != nil ? "bill" : "estimate")" }
    }
    func pay(_ d: Day, _ amount: Cents, _ kind: String) -> String { "\(d.short) \(Money.format(amount)) \(kind)" }

    /// The template's estimate for the payment on `day`, line by line.
    func estimate(_ d: AppData, on day: Day) -> [Cents] { d.rules[0].bill?.estimate(on: day).map(\.amount) ?? [] }

    // MARK: - Filing a bill

    /// Bright Power's November bill, written the way a bill reads: "Energy charge" naming its template line as
    /// "Electricity › Energy", "Administration fee" naming "Admin", "DELIVERY" in capitals, and "GST". The reading
    /// names no meter, as the template has one. All four link to the template's lines in order and take their names;
    /// the energy line's 640 takes the meter's unit, kWh. The bill is $97.65, with the 640 kWh reading on the meter, and
    /// its note says where it came from. Nothing was replaced and nothing is left unlinked; no payment is recorded yet.
    func templateLinesFiled() throws {
        var d = brightPower()
        let file = BillFile(biller: "bright power", date: Day(2026, 11, 5), from: Day(2026, 10, 6), to: Day(2026, 11, 4),
                            readings: [BillFileReading(amount: 640)],
                            lines: [BillFileLine(name: "Energy charge", line: "Electricity › Energy", amount: 64.00, quantity: 640),
                                    BillFileLine(name: "Administration fee", line: "Admin", amount: 9.00),
                                    BillFileLine(name: "DELIVERY", amount: 20.00),
                                    BillFileLine(name: "GST", amount: 4.65)],
                            total: 97.65, source: "Bright Power PDF")
        let filed = try d.fileBill(file)
        expect(filed.ruleName == "Bright Power" && !filed.replaced && filed.unlinked.isEmpty && filed.payment == nil, "\(filed)")
        let r = d.rules[0]
        guard let t = r.bill, let bills = r.bills, bills.count == 1, t.meters.count == 1 else {
            expect(false, "one bill on a template with one meter: \(r.bills?.count ?? 0)"); return
        }
        let bill = bills[0]
        expect(bill.id == filed.billID && bill.total == 9_765 && bill.days == 30, "\(Money.format(bill.total)) \(bill.days ?? 0) days")
        expect(bill.lines.map(\.name) == ["Energy", "Admin", "Delivery", "GST"], "\(bill.lines.map(\.name))")
        expect(bill.lines.map(\.billLineID) == t.lines.map { Optional($0.id) }, "each line tied to its template line, in order")
        expect(bill.lines.map(\.amount) == [6_400, 900, 2_000, 465], "\(bill.lines.map(\.amount))")
        expect(bill.lines.map(\.unit) == ["kWh", nil, nil, nil] && bill.lines.first?.quantity == 640, "\(bill.lines.map(\.unit))")
        expect(bill.readings == [MeterReading(meterID: t.meters[0].id, amount: 640)], "\(bill.readings)")
        expect(bill.note == "From Bright Power PDF", bill.note)
    }

    /// Bright Power's December bill with a $2.50 late payment charge, which isn't on the template and carries no GST:
    /// $126.84 + $2.50 = $129.34. The charge is kept on the bill under its own name, tied to no template line, and
    /// reported as unlinked. The GST rate stays 5% ($6.04 on the $120.80 of template lines).
    ///
    /// Today is Mon 7 Dec 2026. The 25 Dec payment is the bill's $129.34, charge included. January's estimate leaves it
    /// out: with one bill, use is 800 kWh every month, so Energy 800 × 11¢ = $88.00, Admin 30 × 31¢ = $9.30, Delivery
    /// $23.50, GST 5% of $120.80 = $6.04, $126.84.
    func lineNotOnTheTemplate() throws {
        var d = brightPower()
        let file = december(total: 129.34, extra: [BillFileLine(name: "Late payment charge", amount: 2.50)])
        let filed = try d.fileBill(file)
        expect(filed.unlinked == ["Late payment charge"], "\(filed.unlinked)")
        let bill = d.rules[0].bills?.first
        let late = bill?.lines.first { $0.name == "Late payment charge" }
        expect(bill?.total == 12_934 && late?.amount == 250 && late?.billLineID == nil, "\(bill?.lines ?? [])")
        let gst = d.rules[0].bill?.lines.last
        expect(gst?.name == "GST" && gst?.rate == 0.05, "GST \(gst?.rate ?? 0)")
        let today = Day(2026, 12, 7)
        let paid = payments(d, today: today, through: Day(2027, 1, 31))
        expect(paid == [pay(Day(2026, 12, 25), 12_934, "bill"), pay(Day(2027, 1, 25), 12_684, "estimate")], "\(paid)")
        let dec = ProjectionEngine.project(d, today: today, months: 1).items.first { $0.date == Day(2026, 12, 25) }
        expect(dec?.lines?.count == 5 && dec?.lines?.contains { $0.name == "Late payment charge" && $0.billLineID == nil } == true,
               "\(dec?.lines?.map(\.name) ?? [])")
    }

    // MARK: - Rates and estimates

    /// Bright Power's November bill, then its December bill.
    ///
    /// After November's (640 kWh, 30 days): Energy 6,400 / 640 = 10¢/kWh, Admin 900 / 30 = 30¢/day, Delivery $20.00,
    /// GST 465 / 9,300 = 5%, and 640 kWh in every month. December's estimate is a bill like November's, $97.65.
    ///
    /// After December's (800 kWh, 30 days), the latest bill's rates: Energy 8,800 / 800 = 11¢/kWh, Admin 930 / 30 =
    /// 31¢/day; Delivery the average of $20.00 and $23.50, $21.75; GST 604 / 12,080 = 5%; bills cover 30 days. November's
    /// bill is paid in November and December's in December, so those months' use is 640 and 800 kWh. The months between
    /// December and November (going round the year) are weighted towards the nearer:
    /// - January, 1 month after December and 10 before November: (800 × 10 + 640 × 1) / 11 = 785.45 kWh;
    /// - February: (800 × 9 + 640 × 2) / 11 = 770.91 kWh;
    /// - October: (800 × 1 + 640 × 10) / 11 = 654.55 kWh.
    ///
    /// The estimate for Mon 25 Jan 2027: Energy 785.45 × 11¢ = $86.3995, so $86.40; Admin 30 × 31¢ = $9.30; Delivery
    /// $21.75; GST 5% of $117.4495 = $5.872475, so $5.87. $123.32 in all.
    func ratesAndNextEstimateFromReadings() throws {
        var d = brightPower()
        _ = try d.fileBill(november())
        var lines = d.rules[0].bill?.lines ?? []
        expect(lines.map(\.perUnit) == [10, 0, 0, 0] && lines.map(\.perDay) == [0, 30, 0, 0]
               && lines.map(\.fixed) == [0, 0, 2_000, 0] && lines.last?.rate == 0.05, "\(lines)")
        expect(d.rules[0].bill?.meters.first?.usage == Array(repeating: 640, count: 12), "\(d.rules[0].bill?.meters.first?.usage ?? [])")
        expect(estimate(d, on: Day(2026, 12, 25)) == [6_400, 900, 2_000, 465], "\(estimate(d, on: Day(2026, 12, 25)))")

        _ = try d.fileBill(december())
        guard let t = d.rules[0].bill, t.lines.count == 4, let u = t.meters.first?.usage, u.count == 12 else {
            expect(false, "four lines and a year of use"); return
        }
        lines = t.lines
        expect(lines.map(\.perUnit) == [11, 0, 0, 0] && lines.map(\.perDay) == [0, 31, 0, 0]
               && lines.map(\.fixed) == [0, 0, 2_175, 0] && lines[3].rate == 0.05 && t.days == 30, "\(lines) \(t.days)")
        expect(u[10] == 640 && u[11] == 800, "November and December \(u[10]) \(u[11])")
        expect(u[0] == 785.45 && u[1] == 770.91 && u[9] == 654.55, "January \(u[0]), February \(u[1]), October \(u[9])")
        let jan = d.rules[0].bill?.estimate(on: Day(2027, 1, 25)) ?? []
        expect(jan.map(\.amount) == [8_640, 930, 2_175, 587], "\(jan.map(\.amount))")
        expect(jan.first?.quantity == 785.45 && jan.first?.unit == "kWh", "\(jan.first?.quantity ?? 0)")
        expect(jan.reduce(0) { $0 + $1.amount } == 12_332, Money.format(jan.reduce(0) { $0 + $1.amount }))
    }

    /// Bright Power with both bills filed, and today Mon 7 Dec 2026. December's bill is due Fri 25 Dec, so that payment
    /// is the bill's $126.84, with its four lines, though the template would estimate $125.00 for December (Energy 800
    /// × 11¢ = $88.00, Admin $9.30, Delivery $21.75, GST 5% of $119.05 = $5.9525, so $5.95). January and February are
    /// estimates (`ratesAndNextEstimateFromReadings` for January's):
    /// - Mon 25 Jan: $123.32;
    /// - Thu 25 Feb: Energy 770.91 × 11¢ = $84.8001, so $84.80; Admin $9.30; Delivery $21.75; GST 5% of $115.8501 =
    ///   $5.7925, so $5.79. $121.64.
    func forecastTakesTheBillsAmount() throws {
        var d = brightPower()
        _ = try d.fileBill(november())
        let filed = try d.fileBill(december())
        expect(estimate(d, on: Day(2026, 12, 25)).reduce(0, +) == 12_500, "\(estimate(d, on: Day(2026, 12, 25)))")
        let today = Day(2026, 12, 7)
        let paid = payments(d, today: today, through: Day(2027, 2, 28))
        expect(paid == [pay(Day(2026, 12, 25), 12_684, "bill"), pay(Day(2027, 1, 25), 12_332, "estimate"),
                        pay(Day(2027, 2, 25), 12_164, "estimate")], "\(paid)")
        let dec = ProjectionEngine.project(d, today: today, months: 1).items.first { $0.date == Day(2026, 12, 25) }
        expect(dec?.billID == filed.billID && dec?.lines?.map(\.amount) == [8_800, 930, 2_350, 604], "\(dec?.lines?.map(\.amount) ?? [])")
    }

    // MARK: - A corrected copy

    /// Bright Power with November's bill filed, so December's estimate is $97.65, and the app recorded the Fri 25 Dec
    /// payment from that estimate. December's bill comes in with a note and its PDF: the payment is corrected to the
    /// bill's $126.84 and split into its four lines.
    ///
    /// Then a corrected copy with the same date: Delivery $21.50, not $23.50, so GST 5% of $118.80 = $5.94, and $124.74 in
    /// all. It has no note or PDF of its own. It replaces the first copy (the same bill, so two bills, not three), keeps
    /// the first copy's note and PDF, and corrects the payment again, $126.84 → $124.74. Delivery is refitted without the
    /// first copy: the average of $20.00 and $21.50, $20.75.
    func correctedCopySameDate() throws {
        var d = brightPower()
        _ = try d.fileBill(november())
        let due = Day(2026, 12, 25)
        var recorded = Transaction(accountID: d.accounts[0].id, date: due, payee: "Bright Power", amount: -9_765)
        recorded.settle(.init(key: d.rules[0].id, nominal: due))
        d.transactions = [recorded]
        d.noteRecordedByApp(rule: d.rules[0].id, nominal: due)
        let pdf = "bright-power/2026-12-05.pdf"

        let first = try d.fileBill(december(note: "Read from the PDF"), document: pdf)
        expect(first.payment == "Also corrected the Dec 25, 2026 payment from Chq, which was recorded from the estimate: "
               + "\(Money.format(9_765)) → \(Money.format(12_684)), split into the bill's lines.", first.payment ?? "nil")
        expect(d.transactions.first?.amount == -12_684 && d.transactions.first?.lines?.count == 4, "\(d.transactions)")

        let copy = try d.fileBill(december(delivery: 21.50, gst: 5.94, total: 124.74))
        expect(copy.replaced && copy.billID == first.billID && d.rules[0].bills?.count == 2, "\(copy) \(d.rules[0].bills?.count ?? 0)")
        let bill = d.rules[0].bills?.last
        expect(bill?.note == "Read from the PDF" && bill?.document == pdf, "\(bill?.note ?? "nil") \(bill?.document ?? "nil")")
        expect(bill?.total == 12_474 && bill?.lines.map(\.amount) == [8_800, 930, 2_150, 594], "\(bill?.lines.map(\.amount) ?? [])")
        expect(copy.payment == "Also corrected the Dec 25, 2026 payment from Chq, which was recorded from the estimate: "
               + "\(Money.format(12_684)) → \(Money.format(12_474)), split into the bill's lines.", copy.payment ?? "nil")
        expect(d.transactions.count == 1 && d.transactions.first?.amount == -12_474
               && d.transactions.first?.lines?.map(\.amount) == [8_800, 930, 2_150, 594], "\(d.transactions)")
        expect(d.rules[0].bill?.lines.first { $0.name == "Delivery" }?.fixed == 2_075, "\(d.rules[0].bill?.lines ?? [])")
    }

    // MARK: - Which payment a bill is due on

    /// Power is paid on the 15th. Besides its 20 Oct bill (due Sun 15 Nov), a bill dated on a payment day, Tue 15 Dec
    /// 2026, is due that same day; one dated the day after, Wed 16 Dec, waits for Fri 15 Jan.
    ///
    /// Lakeview Water is paid on the 31st, with Water and Wastewater the same each bill. A bill dated Sat 30 Jan 2027
    /// ($35.00 + $25.00 = $60.00) is due Sun 31 Jan. One dated Sat 27 Feb ($37.00 + $27.00 = $64.00) is due Sun 28 Feb,
    /// February's last day, not 31 Mar. Today is Sat 27 Feb 2027: the forecast pays the bill's $64.00 on 28 Feb, and
    /// estimates $36.00 + $26.00 = $62.00 (the averages of the two bills) on Wed 31 Mar and on Fri 30 Apr, April's last
    /// day.
    func billOnThePaymentDayAndMonthEnd() throws {
        var d = try power()
        let onTheDay = try d.fileBill(powerBill(Day(2026, 12, 15), energy: 100.00, gst: 5.00))
        let dayAfter = try d.fileBill(powerBill(Day(2026, 12, 16), energy: 106.00, gst: 5.30))
        let cal = BusinessCalendar(years: 2025...2028, settings: d.settings)
        let due = d.rules[0].billsByPayment(calendar: cal).mapValues(\.id)
        expect(due.count == 3 && due[Day(2026, 12, 15)] == onTheDay.billID && due[Day(2027, 1, 15)] == dayAfter.billID,
               "\(due.keys.sorted())")

        var w = household { chq, cat in
            var r = RecurringRule(name: "Lakeview Water", direction: .expense, amount: .fixed(6_000),
                                  schedule: Schedule(.monthly(.day(31)), start: Day(2026, 1, 1)), accountID: chq, categoryID: cat)
            r.setUpBill(BillTemplate(lines: [BillLine(name: "Water", basis: .fixed), BillLine(name: "Wastewater", basis: .fixed)]))
            return r
        }
        func water(_ date: Day, _ a: Double, _ b: Double) -> BillFile {
            BillFile(biller: "Lakeview Water", date: date, lines: [BillFileLine(name: "Water", amount: a), BillFileLine(name: "Wastewater", amount: b)],
                     total: a + b)
        }
        let jan = try w.fileBill(water(Day(2027, 1, 30), 35.00, 25.00))
        let feb = try w.fileBill(water(Day(2027, 2, 27), 37.00, 27.00))
        let wdue = w.rules[0].billsByPayment(calendar: cal).mapValues(\.id)
        expect(wdue == [Day(2027, 1, 31): jan.billID, Day(2027, 2, 28): feb.billID], "\(wdue.keys.sorted())")
        let paid = payments(w, today: Day(2027, 2, 27), through: Day(2027, 4, 30))
        expect(paid == [pay(Day(2027, 2, 28), 6_400, "bill"), pay(Day(2027, 3, 31), 6_200, "estimate"),
                        pay(Day(2027, 4, 30), 6_200, "estimate")], "\(paid)")
    }

    // MARK: - A bill's payment from the bank

    /// Power with its 20 Oct bill, so its estimate is $105.00. Its 20 Nov bill, Energy $150.00 and GST $7.50, $157.50,
    /// is filed on Thu 10 Dec; it's due Tue 15 Dec. The statement imported on Sat 12 Dec has "POWER CO PAYMENT" for
    /// $157.50 on Fri 11 Dec. It pays the 15 Dec payment, split into the bill's two lines, nothing left over.
    ///
    /// The forecast from 12 Dec has nothing more on 15 Dec. Its next payment is Fri 15 Jan's estimate: Energy the average
    /// of $100.00 and $150.00, $125.00, and GST 5%, $6.25. $131.25.
    func paymentAfterTheBillLinksAndSplits() throws {
        var d = try power()
        _ = try d.fileBill(powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50))
        importPayment(15_750, into: &d)
        guard d.transactions.count == 1 else { expect(false, "one payment: \(d.transactions)"); return }
        let t = d.transactions[0]
        expect(t.ruleID == d.rules[0].id && t.fulfills == Day(2026, 12, 15), "\(String(describing: t.fulfills))")
        expect(t.lines?.map(\.name) == ["Energy", "GST"] && t.lines?.map(\.amount) == [15_000, 750] && t.unassigned == 0,
               "\(t.lines ?? [])")
        let paid = payments(d, today: Day(2026, 12, 12), through: Day(2027, 1, 31))
        expect(paid == [pay(Day(2027, 1, 15), 13_125, "estimate")], "\(paid)")
    }

    /// Power, estimated at $105.00. The statement imported on Sat 12 Dec has "POWER CO PAYMENT" for $147.00 on Fri
    /// 11 Dec, before its bill is filed. $42.00 off the estimate is within 45% ($47.25), so it pays the 15 Dec payment,
    /// not split yet. The 20 Nov bill then comes in: Energy $140.00 and GST $7.00, $147.00, due 15 Dec. The payment is
    /// split into its two lines, and the forecast has nothing more on 15 Dec.
    func paymentBeforeTheBillCloseToTheEstimate() throws {
        var d = try power()
        importPayment(14_700, into: &d)
        guard d.transactions.count == 1 else { expect(false, "one payment: \(d.transactions)"); return }
        expect(d.transactions[0].ruleID == d.rules[0].id && d.transactions[0].fulfills == Day(2026, 12, 15)
               && d.transactions[0].lines == nil, "\(d.transactions[0])")
        let filed = try d.fileBill(powerBill(Day(2026, 11, 20), energy: 140.00, gst: 7.00))
        expect(filed.payment == "Also split the Dec 11, 2026 payment from Chq into the bill's 2 lines.", filed.payment ?? "nil")
        expect(d.transactions[0].lines?.map(\.amount) == [14_000, 700] && d.transactions[0].unassigned == 0, "\(d.transactions[0])")
        let paid = payments(d, today: Day(2026, 12, 12), through: Day(2026, 12, 31))
        expect(paid.isEmpty, "\(paid)")
    }

    /// Power with no category of its own, but Utilities on each template line. Its $147.00 payment, imported before
    /// the bill and matched to the 15 Dec payment, has no category, so it needs one. The bill comes in at the
    /// payment's amount and splits it into its two lines, each under Utilities: it doesn't need a category any more,
    /// as when it's imported after the bill (#244). The same for a payment the app recorded from the estimate, which
    /// the bill corrects to $147.00.
    func paymentBeforeTheBillSplitByItsLines() throws {
        var d = try power()
        let utilities = d.categories[0].id
        d.rules[0].categoryID = nil
        for i in d.rules[0].bill!.lines.indices { d.rules[0].bill!.lines[i].categoryID = utilities }
        importPayment(14_700, into: &d)
        guard d.transactions.count == 1 else { expect(false, "one payment: \(d.transactions)"); return }
        expect(d.transactions[0].ruleID == d.rules[0].id && d.transactions[0].needsReview, "\(d.transactions[0])")
        let filed = try d.fileBill(powerBill(Day(2026, 11, 20), energy: 140.00, gst: 7.00))
        expect(filed.payment == "Also split the Dec 11, 2026 payment from Chq into the bill's 2 lines.", filed.payment ?? "nil")
        let t = d.transactions[0]
        expect(t.lines?.allSatisfy { $0.categoryID == utilities } == true && t.isFiled && !t.needsReview, "\(t)")

        // Recorded by the app from the $105.00 estimate instead, with no category: the bill corrects it to $147.00 and
        // splits it, and it doesn't need a category any more either.
        var e = try power()
        e.rules[0].categoryID = nil
        for i in e.rules[0].bill!.lines.indices { e.rules[0].bill!.lines[i].categoryID = utilities }
        let due = Day(2026, 12, 15)
        var recorded = FinanceCore.Transaction(accountID: e.accounts[0].id, date: due, payee: "Power", amount: -10_500)
        recorded.settle(.init(key: e.rules[0].id, nominal: due)); recorded.needsReview = true
        e.transactions = [recorded]
        e.noteRecordedByApp(rule: e.rules[0].id, nominal: due)
        _ = try e.fileBill(powerBill(Day(2026, 11, 20), energy: 140.00, gst: 7.00))
        let c = e.transactions.first
        expect(c?.amount == -14_700 && c?.lines?.map(\.amount) == [14_000, 700] && c?.isFiled == true && c?.needsReview == false,
               "\(String(describing: c))")
    }

    /// Power, estimated at $105.00. The statement imported on Sat 12 Dec has "POWER CO PAYMENT" for $157.50 on Fri 11 Dec,
    /// $52.50 off the estimate, past 45% ($47.25), so the import leaves it unmatched. Then the 20 Nov bill comes in:
    /// Energy $150.00, GST $7.50, $157.50, due Tue 15 Dec (#205). As in the other order
    /// (`paymentAfterTheBillLinksAndSplits`), the payment now pays the 15 Dec payment, split into the bill's two lines
    /// under Utilities, and filing the bill says so. The forecast from 12 Dec has nothing more on 15 Dec.
    ///
    /// At $160.00 instead, also past 45% of the estimate, it's matched again: $2.50 off the bill, as the import would have
    /// matched it had the bill come first. It isn't the bill's amount, so it's left as it is, not split.
    ///
    /// With no category on Power, but one on each template line, the $157.50 payment needs a category until it's split;
    /// split into the lines, it doesn't any more, as when it's imported after the bill.
    func paymentBeforeTheBillFarFromTheEstimate() throws {
        var d = try power()
        importPayment(15_750, into: &d)
        guard d.transactions.count == 1 else { expect(false, "one payment: \(d.transactions)"); return }
        expect(d.transactions[0].ruleID == nil, "the import leaves it unmatched: \(d.transactions[0])")
        let filed = try d.fileBill(powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50))
        let t = d.transactions[0]
        expect(t.ruleID == d.rules[0].id && t.fulfills == Day(2026, 12, 15), "\(String(describing: t.fulfills))")
        expect(t.lines?.map(\.name) == ["Energy", "GST"] && t.lines?.map(\.amount) == [15_000, 750] && t.unassigned == 0
               && t.categoryID == d.categories[0].id && !t.needsReview, "\(t)")
        expect(filed.payment == "Also matched the Dec 11, 2026 payment from Chq to this bill and split it into the bill's 2 lines.",
               filed.payment ?? "nil")
        let paid = payments(d, today: Day(2026, 12, 12), through: Day(2026, 12, 31))
        expect(paid.isEmpty, "\(paid)")

        var e = try power()
        importPayment(16_000, into: &e)
        expect(e.transactions.first?.ruleID == nil, "\(e.transactions)")
        let other = try e.fileBill(powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50))
        expect(e.transactions.first?.fulfills == Day(2026, 12, 15) && e.transactions.first?.lines == nil, "\(e.transactions)")
        expect(other.payment == "Also matched the Dec 11, 2026 payment from Chq to this bill. It was \(Money.format(16_000)), "
               + "not the bill's \(Money.format(15_750)), so it's left as it is.", other.payment ?? "nil")

        var lines = try power()
        let utilities = lines.categories[0].id
        lines.rules[0].categoryID = nil
        for i in lines.rules[0].bill!.lines.indices { lines.rules[0].bill!.lines[i].categoryID = utilities }
        importPayment(15_750, into: &lines)
        expect(lines.transactions.first?.needsReview == true, "uncategorized at first: \(lines.transactions)")
        _ = try lines.fileBill(powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50))
        let split = lines.transactions.first
        expect(split?.lines?.allSatisfy { $0.categoryID == utilities } == true && split?.isFiled == true && split?.needsReview == false,
               "\(String(describing: split))")
    }

    /// Power's payments of `amounts` from chequing, by date, from the bank's statement, imported on `today`.
    func importPayments(_ rows: [(Day, Cents)], into d: inout AppData, today: Day) {
        let parsed = rows.enumerated().map { i, r in
            ParsedRow(accountText: "CHQ-1", date: r.0, description: "POWER CO PAYMENT", amount: -r.1, index: i)
        }
        _ = Importer.apply(parsed, fileName: "chq.csv", to: &d, today: today)
    }

    /// Power's 15 Dec 2026 payment moved to Sun 10 Jan 2027 on Mon 7 Dec (#447). A $157.50 payment from the statement on
    /// Fri 8 Jan is too far off the $105.00 estimate to match when it's imported. When the $157.50 bill of 20 Nov comes in,
    /// the payment is matched to it: 2 days from the day it was moved to, though 24 from its date. Not moved, the same
    /// payment is left unmatched, as before. Moved, with payments on Fri 11 Dec (4 days from its date) and Sat 9 Jan
    /// (1 day from the day it was moved to), the nearer one, 9 Jan, is matched. So is 8 Jan when days off had put
    /// the payment on 24 Dec before it was moved.
    func movedPaymentRematchesNearItsDay() throws {
        let dec15 = Day(2026, 12, 15), jan8 = Day(2027, 1, 8), jan9 = Day(2027, 1, 9), jan10 = Day(2027, 1, 10)
        let bill = powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50)
        func moved() throws -> AppData {
            var d = try power()
            let move = d.movePayment(rule: d.rules[0].id, nominal: dec15, to: jan10, today: Day(2026, 12, 7))
            expect((try? move.get()) != nil, "Power's December payment moves to 10 Jan: \(move)")
            return d
        }
        var d = try moved()
        importPayments([(jan8, 15_750)], into: &d, today: jan9)
        expect(d.transactions.count == 1 && d.transactions[0].ruleID == nil, "the import leaves it unmatched: \(d.transactions)")
        _ = try d.fileBill(bill)
        let t = d.transactions[0]
        expect(t.ruleID == d.rules[0].id && t.fulfills == dec15 && t.amount == -15_750, "\(String(describing: t.fulfills))")
        expect(t.lines?.map(\.amount) == [15_000, 750], "\(String(describing: t.lines))")
        let due = ProjectionEngine.project(d, today: jan9, months: 2).items.filter { $0.source == .rule(d.rules[0].id) && $0.nominal == dec15 }
        expect(due.isEmpty, "December's payment is off the forecast: \(due.map(\.date))")

        var still = try power()
        importPayments([(jan8, 15_750)], into: &still, today: jan9)
        _ = try still.fileBill(bill)
        expect(still.transactions.first?.ruleID == nil, "not moved, it's too far from 15 Dec: \(still.transactions)")

        var two = try moved()
        importPayments([(Day(2026, 12, 11), 15_750), (jan9, 15_750)], into: &two, today: jan10)
        expect(two.transactions.allSatisfy { $0.ruleID == nil }, "\(two.transactions)")
        _ = try two.fileBill(bill)
        let matched = two.transactions.filter { $0.fulfills == dec15 }.map(\.date)
        expect(matched == [jan9], "the nearer one: \(matched)")

        // Days off from 15 to 23 Dec put the payment on Thu 24 Dec, 9 days after its date, before it's moved to 10 Jan.
        var off = try power()
        off.rules[0].schedule.shift = .after
        off.settings.extraDaysOff = (15...23).map { Day(2026, 12, $0) }
        let move = off.movePayment(rule: off.rules[0].id, nominal: dec15, to: jan10, today: Day(2026, 12, 7))
        expect((try? move.get())?.planned == Day(2026, 12, 24), "planned for 24 Dec: \(move)")
        importPayments([(jan8, 15_750)], into: &off, today: jan9)
        _ = try off.fileBill(bill)
        expect(off.transactions.first?.fulfills == dec15, "after long days off: \(off.transactions)")
    }

    /// Totals are kept: for every day Power's December payment can be moved to from Mon 7 Dec, a $157.50 payment from the
    /// statement 2 days before it, left unmatched at import, is matched to it when the bill comes in. The statement's
    /// payments add up to the same, exactly one stands for December's payment, and it's off the forecast.
    func movedPaymentRematchesOnEveryDay() throws {
        let dec15 = Day(2026, 12, 15), today = Day(2026, 12, 7)
        let base = try power()
        guard case .success(let range) = base.moveRange(rule: base.rules[0].id, nominal: dec15) else { return expect(false, "no move range") }
        var day = range.earliest(today: today), tried = 0
        while day <= range.latest {
            var d = base
            if day != range.planned { _ = d.movePayment(rule: d.rules[0].id, nominal: dec15, to: day, today: today) }
            let row = day.adding(days: -2), after = day.adding(days: 1)
            importPayments([(row, 15_750)], into: &d, today: max(row, after))
            let total = d.transactions.reduce(0) { $0 + $1.amount }
            _ = try d.fileBill(powerBill(Day(2026, 11, 20), energy: 150.00, gst: 7.50))
            let settling = d.transactions.filter { $0.ruleID == d.rules[0].id && $0.fulfills == dec15 }
            let left = ProjectionEngine.project(d, today: after, months: 2).items.filter { $0.source == .rule(d.rules[0].id) && $0.nominal == dec15 }
            expect(d.transactions.reduce(0) { $0 + $1.amount } == total && settling.map(\.date) == [row] && left.isEmpty,
                   "moved to \(day): \(settling.map(\.date)), \(left.map(\.date))")
            tried += 1
            day = day.adding(days: 1)
        }
        expect(tried > 30, "\(tried) days")
    }

    // MARK: - A one-off line, and use without a reading

    /// Power with its 20 Oct bill ($105.00), GST at 5%. Its 20 Nov bill has a $50.00 reconnection fee that isn't on the
    /// template: Energy $100.00, Reconnection fee $50.00, GST $7.50 (5% of $150.00), $157.50 (#201). Over the template's
    /// line alone the GST would be 750 / 10,000 = 7.5%; with the fee, 750 / 15,000 = 5%, nearer the 5% it had, so GST stays
    /// 5%. Today is Sat 5 Dec 2026: the 15 Dec payment is the bill's $157.50, and the fee is left out of later estimates,
    /// $100.00 + $5.00 = $105.00 on Fri 15 Jan and Mon 15 Feb.
    ///
    /// The same bill as a new biller's first, with no GST rate yet: the fee counts as taxed, so GST is 5% too. And with
    /// GST on the lines of the template's only meter, as Bright Power's would be, it's 5% as well.
    func oneOffFeeLeavesTheGSTRate() throws {
        var d = try power()
        let nov = powerBill(Day(2026, 11, 20), energy: 100.00, gst: 7.50, extra: [BillFileLine(name: "Reconnection fee", amount: 50.00)])
        let filed = try d.fileBill(nov)
        expect(filed.unlinked == ["Reconnection fee"], "\(filed.unlinked)")
        let gst = d.rules[0].bill?.lines.last?.rate
        expect(gst == 0.05, "GST \(gst ?? 0)")
        let paid = payments(d, today: Day(2026, 12, 5), through: Day(2027, 2, 28))
        expect(paid == [pay(Day(2026, 12, 15), 15_750, "bill"), pay(Day(2027, 1, 15), 10_500, "estimate"),
                        pay(Day(2027, 2, 15), 10_500, "estimate")], "\(paid)")

        var fresh = household { chq, cat in
            var r = RecurringRule(name: "Power", direction: .expense, amount: .fixed(10_500),
                                  schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: chq, categoryID: cat)
            r.setUpBill(BillTemplate(lines: [BillLine(name: "Energy", basis: .fixed), BillLine(name: "GST", basis: .tax)]))
            return r
        }
        _ = try fresh.fileBill(nov)
        expect(fresh.rules[0].bill?.lines.last?.rate == 0.05, "first bill's GST \(fresh.rules[0].bill?.lines.last?.rate ?? 0)")

        var metered = household { chq, cat in
            let meter = BillMeter(name: "Electricity", unit: "kWh")
            var r = RecurringRule(name: "Power", direction: .expense, amount: .fixed(10_500),
                                  schedule: Schedule(.monthly(.day(15)), start: Day(2026, 1, 1)), accountID: chq, categoryID: cat)
            r.setUpBill(BillTemplate(meters: [meter], lines: [BillLine(name: "Energy", basis: .fixed, meterID: meter.id),
                                                              BillLine(name: "GST", basis: .tax, meterID: meter.id, rate: 0.05)]))
            return r
        }
        _ = try metered.fileBill(nov)
        expect(metered.rules[0].bill?.lines.last?.rate == 0.05, "GST on the one meter \(metered.rules[0].bill?.lines.last?.rate ?? 0)")
    }

    /// Bright Power's November bill without its reading: the Energy line still says 640 kWh, so that's the meter's use
    /// (#202). As with the reading (`ratesAndNextEstimateFromReadings`), Energy is 10¢/kWh and use 640 kWh a month. Today
    /// is Mon 9 Nov 2026: the bill's $97.65 on Wed 25 Nov, and estimates like it, $97.65, on Fri 25 Dec and Mon 25 Jan.
    func useOnlyOnTheUsageLine() throws {
        var d = brightPower()
        _ = try d.fileBill(november(readings: false))
        let t = d.rules[0].bill
        let bill = d.rules[0].bills?.first
        expect(bill?.lines.first?.quantity == 640 && bill?.readings == [MeterReading(meterID: t!.meters[0].id, amount: 640)],
               "\(bill?.readings ?? [])")
        expect(t?.lines.first?.perUnit == 10 && t?.meters.first?.usage == Array(repeating: 640, count: 12), "\(t?.lines.first?.perUnit ?? -1)")
        let paid = payments(d, today: Day(2026, 11, 9), through: Day(2027, 1, 31))
        expect(paid == [pay(Day(2026, 11, 25), 9_765, "bill"), pay(Day(2026, 12, 25), 9_765, "estimate"),
                        pay(Day(2027, 1, 25), 9_765, "estimate")], "\(paid)")
    }

    /// Use from usage lines' quantities that differ, still with no reading. Sunny Power, paid on the 25th, charges Energy
    /// in two tiers (what you use) and Delivery per kWh on the whole use, on one meter:
    /// - tiers of 500 and 140 kWh and Delivery on 640: the tiers add up to Delivery's 640, so 640;
    /// - the two tiers alone: 500 + 140 = 640;
    /// - tiers of 500 and 140 and Delivery on 600: they don't agree, so no use is taken, rather than a wrong one.
    /// Bright Power's November bill, then a December bill whose Energy line says 0 kWh ($0.00; Admin $9.30, Delivery
    /// $23.50, GST 5% of $32.80, $1.64): its use is 0, as with a reading of 0, so December's use is 0.
    func useFromUsageLinesThatDiffer() throws {
        func filed(_ quantities: [Double]) throws -> [MeterReading] {
            var d = household { chq, cat in
                let meter = BillMeter(name: "Electricity", unit: "kWh")
                var r = RecurringRule(name: "Sunny Power", direction: .expense, amount: .fixed(10_000),
                                      schedule: Schedule(.monthly(.day(25)), start: Day(2026, 1, 1)), accountID: chq, categoryID: cat)
                r.setUpBill(BillTemplate(meters: [meter], lines: [
                    BillLine(name: "Energy tier 1", basis: .usage, meterID: meter.id, isUsage: true),
                    BillLine(name: "Energy tier 2", basis: .usage, meterID: meter.id, isUsage: true),
                    BillLine(name: "Delivery", basis: .usage, meterID: meter.id),
                ], days: 30))
                return r
            }
            let names = ["Energy tier 1", "Energy tier 2", "Delivery"]
            let lines = quantities.enumerated().map { BillFileLine(name: names[$0.offset], amount: 10.00, quantity: $0.element) }
            _ = try d.fileBill(BillFile(biller: "Sunny Power", date: Day(2026, 11, 5), lines: lines, total: Double(lines.count) * 10))
            return d.rules[0].bills?.first?.readings ?? []
        }
        let withDelivery = try filed([500, 140, 640]), tiers = try filed([500, 140]), neither = try filed([500, 140, 600])
        expect(withDelivery.map(\.amount) == [640], "tiers and delivery: \(withDelivery)")
        expect(tiers.map(\.amount) == [640], "tiers alone: \(tiers)")
        expect(neither.isEmpty, "500, 140 and 600: \(neither)")

        var d = brightPower()
        _ = try d.fileBill(november(readings: false))
        _ = try d.fileBill(BillFile(biller: "Bright Power", date: Day(2026, 12, 5), from: Day(2026, 11, 5), to: Day(2026, 12, 4),
                                    lines: [BillFileLine(name: "Energy", amount: 0, quantity: 0), BillFileLine(name: "Admin", amount: 9.30),
                                            BillFileLine(name: "Delivery", amount: 23.50), BillFileLine(name: "GST", amount: 1.64)],
                                    total: 34.44))
        expect(d.rules[0].bills?.last?.readings.map(\.amount) == [0], "\(d.rules[0].bills?.last?.readings ?? [])")
        expect(d.rules[0].bill?.meters.first?.usage[11] == 0, "December's use \(d.rules[0].bill?.meters.first?.usage ?? [])")
    }
}

extension BillChecks: CheckList {
    static var checks: [Check] {
        [
            ("templateLinesFiled", { try BillChecks().templateLinesFiled() }),
            ("lineNotOnTheTemplate", { try BillChecks().lineNotOnTheTemplate() }),
            ("ratesAndNextEstimateFromReadings", { try BillChecks().ratesAndNextEstimateFromReadings() }),
            ("forecastTakesTheBillsAmount", { try BillChecks().forecastTakesTheBillsAmount() }),
            ("correctedCopySameDate", { try BillChecks().correctedCopySameDate() }),
            ("billOnThePaymentDayAndMonthEnd", { try BillChecks().billOnThePaymentDayAndMonthEnd() }),
            ("paymentAfterTheBillLinksAndSplits", { try BillChecks().paymentAfterTheBillLinksAndSplits() }),
            ("paymentBeforeTheBillCloseToTheEstimate", { try BillChecks().paymentBeforeTheBillCloseToTheEstimate() }),
            ("oneOffFeeLeavesTheGSTRate", { try BillChecks().oneOffFeeLeavesTheGSTRate() }),
            ("useOnlyOnTheUsageLine", { try BillChecks().useOnlyOnTheUsageLine() }),
            ("useFromUsageLinesThatDiffer", { try BillChecks().useFromUsageLinesThatDiffer() }),
            ("paymentBeforeTheBillSplitByItsLines", { try BillChecks().paymentBeforeTheBillSplitByItsLines() }),
            ("paymentBeforeTheBillFarFromTheEstimate", { try BillChecks().paymentBeforeTheBillFarFromTheEstimate() }),
            ("movedPaymentRematchesNearItsDay", { try BillChecks().movedPaymentRematchesNearItsDay() }),
            ("movedPaymentRematchesOnEveryDay", { try BillChecks().movedPaymentRematchesOnEveryDay() }),
        ]
    }
}
