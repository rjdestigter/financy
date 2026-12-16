import Foundation
import FinanceCore

/// What each catalogue item cost in a month or a year, from the receipt lines recorded (`AppData.itemSpending`), with
/// the lines not linked to an item as one figure so the two add up. Made-up households only.
struct ItemSpendingChecks {
    let december = SpendingPeriod(.month, containing: Day(2026, 12, 7))
    let november = SpendingPeriod(.month, containing: Day(2026, 11, 7))
    let year = SpendingPeriod(.year, containing: Day(2026, 12, 7))

    func household() -> AppData {
        let visa = Account(name: "Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "4021")
        return AppData(accounts: [visa], categories: [FinanceCore.Category(name: "Groceries", group: "Food")])
    }

    /// Records a receipt as paid from the card, as the Import screen does for one paid in cash.
    func record(_ data: inout AppData, _ store: String, on day: Day, _ lines: [ReceiptLine], gst: Double = 0) {
        let total = lines.reduce(gst) { $0 + $1.amount }
        let r = Receipt(store: store, date: day, lines: lines, taxes: gst == 0 ? nil : [ReceiptTax(name: "GST", amount: gst)],
                        total: (total * 100).rounded() / 100)
        data.addReceipt(r, fileName: "\(store)-\(day).json")
        let waiting = data.waitingReceipts.first { $0.receipt.date == day && $0.receipt.store == store }
        expect(waiting.flatMap { data.recordReceipt($0.id, account: data.accounts[0].id) } != nil, "\(store) on \(day) not recorded")
    }

    func milk(_ text: String, _ amount: Double) -> ReceiptLine {
        ReceiptLine(text: text, name: "Milk 2% 4L", quantity: 1, unit: "jug", amount: amount)
    }

    func heater(_ amount: Double) -> ReceiptLine {
        ReceiptLine(text: "CERAMIC HTR 1500W", name: "Ceramic heater", quantity: 1, unit: "each", amount: amount)
    }

    func spent(_ name: String, _ s: ItemSpending, in data: AppData) -> ItemSpending.Row? {
        data.item(matching: name).flatMap { i in s.items.first { $0.itemID == i.id } }
    }

    /// A month with no receipts in it has nothing to show, and neither has an empty file.
    func periodWithNoReceipts() {
        var data = household()
        record(&data, "Safeway", on: Day(2026, 11, 30), [milk("MILK 2% 4L", 6.99), ReceiptLine(text: "DESK FAN", amount: 30)])
        let s = data.itemSpending(in: december)
        expect(s.items.isEmpty && s.notInCatalogue == 0 && s.total == 0 && s.bought == 0, "\(s)")
        let empty = AppData().itemSpending(in: december)
        expect(empty.items.isEmpty && empty.total == 0, "\(empty)")
        // The last day of November is in November only.
        expect(data.itemSpending(in: november).total == 3_699, "\(data.itemSpending(in: november).total)")
    }

    /// One item bought at two stores, written two ways, is one row with both purchases added up.
    func boughtAtTwoStoresAddsUp() {
        var data = household()
        record(&data, "Safeway", on: Day(2026, 12, 2), [milk("MILK 2% 4L", 6.99)])
        record(&data, "Costco Wholesale", on: Day(2026, 12, 5), [milk("KS MLK 2% 4L", 5.49)])
        record(&data, "Safeway", on: Day(2026, 11, 20), [milk("MILK 2% 4L", 6.79)])
        expect(data.catalog.count == 1, "\(data.catalog.map(\.name))")
        let dec = spent("Milk 2% 4L", data.itemSpending(in: december), in: data)
        expect(dec?.spent == 1_248 && dec?.bought == 2 && dec?.returned == 0, "\(String(describing: dec))")
        let all = spent("Milk 2% 4L", data.itemSpending(in: year), in: data)
        expect(all?.spent == 1_927 && all?.bought == 3, "\(String(describing: all))")
    }

    /// A refund comes off the item in the period it came back in, not the one it was bought in.
    func refundLowersIt() {
        var data = household()
        record(&data, "Canadian Tire", on: Day(2026, 11, 28), [heater(80)])
        record(&data, "Canadian Tire", on: Day(2026, 12, 3), [heater(-80)])
        let nov = spent("Ceramic heater", data.itemSpending(in: november), in: data)
        let dec = spent("Ceramic heater", data.itemSpending(in: december), in: data)
        let all = spent("Ceramic heater", data.itemSpending(in: year), in: data)
        expect(nov?.spent == 8_000 && nov?.bought == 1, "\(String(describing: nov))")
        expect(dec?.spent == -8_000 && dec?.returned == 1 && dec?.bought == 0, "\(String(describing: dec))")
        expect(all?.spent == 0 && all?.bought == 1 && all?.returned == 1, "\(String(describing: all))")
        // Part of the price back in the same month lowers what it cost that month.
        record(&data, "Canadian Tire", on: Day(2026, 12, 10), [heater(80)])
        record(&data, "Canadian Tire", on: Day(2026, 12, 12), [heater(-30)])
        let again = spent("Ceramic heater", data.itemSpending(in: december), in: data)
        expect(again?.spent == -3_000 && again?.bought == 1 && again?.returned == 2, "\(String(describing: again))")
    }

    /// The items and "not in the catalogue" add up to what the period's receipts came to before tax, largest first:
    /// lines without a name or with blank text, discounts, and a line whose item was deleted all land in the one figure.
    func totalsAddUp() {
        var data = household()
        record(&data, "Safeway", on: Day(2026, 12, 2), [
            milk("MILK 2% 4L", 6.99), ReceiptLine(text: "BREAD WW", name: "Bread", amount: 3.49),
            ReceiptLine(text: "DESK FAN", amount: 30), ReceiptLine(text: "SAVINGS", amount: -1.50), ReceiptLine(text: " ", amount: 2),
        ], gst: 1.50)
        record(&data, "Costco Wholesale", on: Day(2026, 12, 2), [milk("KS MLK 2% 4L", 5.49),
                                                                 ReceiptLine(text: "ROTISSERIE", name: "Chicken", amount: 8.99)])
        record(&data, "Canadian Tire", on: Day(2026, 12, 9), [heater(80)], gst: 4)
        record(&data, "Canadian Tire", on: Day(2026, 12, 11), [heater(-80)], gst: -4)
        record(&data, "Safeway", on: Day(2026, 11, 2), [milk("MILK 2% 4L", 6.99)])
        let chicken = data.item(matching: "Chicken")!.id
        data.deleteItem(chicken)

        let s = data.itemSpending(in: december)
        let beforeTax = (699 + 349 + 3_000 - 150 + 200) + (549 + 899) + 8_000 - 8_000
        expect(s.total == beforeTax, "total \(s.total), receipts before tax \(beforeTax)")
        expect(s.notInCatalogue == 3_000 - 150 + 200 + 899, "not in the catalogue \(s.notInCatalogue)")
        expect(!data.unlinkedLines().contains { $0.key.isEmpty }, "a line without a name is listed")
        let names = s.items.map { i in data.catalog.first { $0.id == i.itemID }?.name ?? "?" }
        expect(names == ["Milk 2% 4L", "Bread", "Ceramic heater"], "\(names)")
        expect(s.items.map(\.spent) == [1_248, 349, 0] && s.bought == 4, "\(s.items.map(\.spent))")
        // Each month's figures add up to the year's.
        let months = (1...12).map { data.itemSpending(in: SpendingPeriod(.month, containing: Day(2026, $0, 1))).total }
        expect(months.reduce(0, +) == data.itemSpending(in: year).total, "\(months)")
    }
}

extension ItemSpendingChecks: CheckList {
    static var checks: [Check] {
        [
            ("periodWithNoReceipts", { ItemSpendingChecks().periodWithNoReceipts() }),
            ("boughtAtTwoStoresAddsUp", { ItemSpendingChecks().boughtAtTwoStoresAddsUp() }),
            ("refundLowersIt", { ItemSpendingChecks().refundLowersIt() }),
            ("totalsAddUp", { ItemSpendingChecks().totalsAddUp() }),
        ]
    }
}
