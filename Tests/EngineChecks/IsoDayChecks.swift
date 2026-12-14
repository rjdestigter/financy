import Foundation
import FinanceCore

/// Dates written year first ("2026-12-15") that don't exist are refused or skipped, not filed on another day, except in
/// the data file, which still opens. Every store, biller and amount is made up.
struct IsoDayChecks {
    let impossible = ["2026-11-31", "2026-02-29", "2026-13-05", "2026-12-00"]

    func json(_ s: String) -> WSJSON { (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? WSJSON ?? [:] }

    /// `Day(iso:)` takes a four-digit year, a month from 1 to 12 and a day that month has, and nothing else. A receipt,
    /// a bill, a CSV with no headings and Wealthsimple's activity and history refuse or skip the rest.
    func impossibleDatesAreRefused() {
        expect(Day(iso: "2026-12-15") == Day(2026, 12, 15) && Day(iso: "2028-02-29") == Day(2028, 2, 29), "real dates read")
        expect(Day(iso: "2026-1-5") == Day(2026, 1, 5), "one-digit month and day")
        for s in impossible + ["13-11-2026", "2026-12-15x", "2026--12-15", "+2026-12-15", "2026-12"] {
            expect(Day(iso: s) == nil, "\(s): \(String(describing: Day(iso: s)))")
        }
        for date in impossible {
            // A: a receipt.
            let receipt = #"{"format":"finances-receipt","version":1,"store":"Corner Bakery","date":"\#(date)","#
                + #""lines":[{"text":"Sourdough","amount":6.25}],"total":6.25}"#
            do { _ = try Receipts.read(Data(receipt.utf8)); expect(false, "receipt dated \(date) read") }
            catch ReceiptError.problems(let p) {
                expect(p == ["It couldn't be read: “date” should be a date like 2026-12-15."], "\(p)")
            }
            catch { expect(false, "\(error)") }
            // B: a bill, its period ending on the date.
            let bill = #"{"format":"finances-bill","version":1,"biller":"Bow River Water","date":"2026-12-01","from":"2025-12-01","#
                + #""to":"\#(date)","lines":[{"name":"Water","amount":40.00}],"total":40.00}"#
            do { _ = try BillFiles.read(Data(bill.utf8)); expect(false, "bill to \(date) read") }
            catch BillFileError.problems(let p) { expect(p == ["It couldn't be read: “to” should be a date like 2026-12-15."], "\(p)") }
            catch { expect(false, "\(error)") }
            // C: a CSV with no headings files no row on another day.
            let csv = "2026-12-01,RENT MAPLE COURT,1650.00,\n\(date),CORNER BAKERY,42.00,\n"
            let rows = (try? BankFormats.read(csv))?.rows ?? []
            expect(!rows.contains { $0.description == "CORNER BAKERY" }, "\(date): \(rows.map(\.date))")
            // D: Wealthsimple activity, in each form it writes a time, and a history point.
            for at in ["\(date)T15:00:00.000000+00:00", "\(date)T15:00:00Z", date] {
                let a = #"{"canonicalId":"d1","accountId":"tfsa-1","type":"DEPOSIT","amount":"100","currency":"CAD","#
                    + #""status":"completed","occurredAt":"\#(at)"}"#
                expect(WSActivity(json: json(a)) == nil, "activity at \(at)")
            }
            expect(WSHistoryPoint(json: json(#"{"date":"\#(date)","netLiquidationValueV2":{"amount":"100"}}"#)) == nil, "history \(date)")
        }
        let real = #"{"canonicalId":"d1","accountId":"tfsa-1","type":"DEPOSIT","amount":"100","currency":"CAD","#
            + #""status":"completed","occurredAt":"2026-11-30T15:00:00.000000+00:00"}"#
        expect(WSActivity(json: json(real)) != nil, "a real date still reads")
        let point = WSHistoryPoint(json: json(#"{"date":"2026-11-30","netLiquidationValueV2":{"amount":"100"}}"#))
        expect(point?.date == Day(2026, 11, 30) && point?.value == 10_000, "a real history point still reads")
    }

    /// A data file holding 2026-11-31, edited by hand, still opens: the day reads as 1 Dec and is saved as 2026-12-01.
    func dataFileStillOpens() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iso-day-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = DataFile(url: folder.appendingPathComponent("finances.json"))
        var d = Seed.blank(today: Day(2026, 12, 7))
        d.accounts[0].balanceDate = Day(2026, 11, 30)
        try file.save(d)
        let text = try String(contentsOf: file.url, encoding: .utf8)
        expect(text.contains("\"2026-11-30\""), "the date is in the file")
        try text.replacingOccurrences(of: "\"2026-11-30\"", with: "\"2026-11-31\"").write(to: file.url, atomically: true, encoding: .utf8)
        let opened = try file.load()
        expect(opened.accounts[0].balanceDate == Day(2026, 12, 1), "read as \(opened.accounts[0].balanceDate)")
        try file.save(opened)
        let saved = try String(contentsOf: file.url, encoding: .utf8)
        expect(saved.contains("\"2026-12-01\"") && !saved.contains("2026-11-31"), "saved as 2026-12-01")
        expect((try? JSONDecoder().decode(Day.self, from: Data(#""2026-11-31""#.utf8))) == nil, "only the data file reads it")
    }
}

extension IsoDayChecks: CheckList {
    static var checks: [Check] {
        [
            ("impossibleDatesAreRefused", { IsoDayChecks().impossibleDatesAreRefused() }),
            ("dataFileStillOpens", { try IsoDayChecks().dataFileStillOpens() }),
        ]
    }
}
