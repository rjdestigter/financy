import Foundation
import FinanceCore

/// Finding what repeats in transactions. Every payee and amount is made up.
struct RegularItemChecks {
    /// A household with a chequing account, a card and a savings account, and transactions added by hand.
    struct Book {
        var data = Seed.blank(today: Day(2026, 12, 7))
        let chequing = Account(name: "Everyday Chequing", kind: .chequing, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "5551234")
        let visa = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "5560")
        let savings = Account(name: "Rainy Day Savings", kind: .savings, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "9990001")
        var count = 0

        init() {
            data.accounts = [chequing, visa, savings]
            // Each account's statements run to early December.
            for account in [chequing, visa, savings] { add(account, Day(2026, 12, 4), "ONE-OFF PURCHASE \(account.name)", -1.00) }
        }

        mutating func add(_ account: Account, _ day: Day, _ payee: String, _ dollars: Double) {
            count += 1
            data.transactions.append(Transaction(accountID: account.id, date: day, payee: payee, amount: Money.cents(dollars), importHash: "check|\(count)"))
        }

        /// The same payee and amount on one day of each of these months of 2026.
        mutating func monthly(_ account: Account, _ payee: String, _ dollars: Double, day: Int, months: ClosedRange<Int>) {
            for m in months { add(account, Day(2026, m, day), payee, dollars) }
        }

        func found(_ name: String) -> [RegularItem] {
            RegularItems.find(in: data).filter { $0.name.lowercased().hasPrefix(name.lowercased()) }
        }
    }

    /// The demo household's transactions, with its scheduled items taken away, give them back: the same dates
    /// over the coming year, the same amounts where they're fixed, and none of the day-to-day shopping.
    func findsTheDemoSchedule() {
        let today = Day(2026, 12, 7)
        var data = Demo.make(today: today)
        let had = data.rules.filter { !$0.isEstimate && !$0.name.hasPrefix("Extra spending") }
        expect(had.count == 18, "\(had.count) scheduled items in the demo")
        data.rules = []
        data.mortgage = nil
        for i in data.transactions.indices {
            data.transactions[i].ruleID = nil; data.transactions[i].fulfills = nil
            data.transactions[i].isTransfer = false; data.transactions[i].categoryID = nil
        }
        let items = RegularItems.find(in: data)
        let calendar = BusinessCalendar(years: 2026...2028, settings: data.settings)
        func dates(_ s: Schedule) -> [Day] { s.occurrences(from: today, through: today.adding(days: 365), calendar: calendar).map(\.actual) }

        var matched = Set<String>()
        for rule in had {
            guard let item = items.first(where: { $0.accountID == rule.accountID && $0.name.lowercased().hasPrefix(rule.name.lowercased()) }) else {
                expect(false, "\(rule.name) wasn't found")
                continue
            }
            matched.insert(item.id)
            expect(dates(item.schedule) == dates(rule.schedule), "\(rule.name): \(item.schedule.label), was \(rule.schedule.label)")
            expect(item.isSure && item.timesSeen >= 20, "\(rule.name) seen \(item.timesSeen) times")
            expect(item.matchText.count == 1 && rule.name.lowercased().contains(item.matchText[0]) || item.matchText[0].contains(rule.name.lowercased()), "\(rule.name): \(item.matchText)")
            if case .fixed(let amount) = rule.amount, amount > 0, rule.bill == nil { expect(item.amount == amount && !item.varies, "\(rule.name): \(item.amount)") }
            if case .steps = rule.amount { expect(item.amount == rule.amount.amount(on: today) && !item.varies, "\(rule.name): \(item.amount)") }
            if case .seasonal = rule.amount { expect(item.varies, "\(rule.name) varies") }
            // A transfer is one when its other side is in an account's transactions. The TFSA's isn't.
            let toSeen = rule.toAccountID.map { to in data.transactions.contains { $0.accountID == to && $0.amount == item.amount } } ?? false
            expect(item.direction == (rule.direction == .transfer && !toSeen ? .expense : rule.direction), "\(rule.name): \(item.direction)")
            if toSeen { expect(item.toAccountID == rule.toAccountID, "\(rule.name) goes to the wrong account") }
        }
        // Besides those: the mortgage payment, and a few things bought on the same day two years running.
        let others = items.filter { !matched.contains($0.id) }
        expect(others.filter(\.isSure).map(\.name) == ["Mortgage payment"], "\(others.filter(\.isSure).map(\.name))")
        expect(others.filter { !$0.isSure }.allSatisfy { if case .yearly = $0.schedule.recurrence { return $0.timesSeen == 2 } else { return false } })
        for shop in ["Safeway", "Sobeys", "Costco", "Tim Hortons", "Starbucks", "Shell", "Esso", "SkipTheDishes", "Walmart", "Amazon", "Visa payment", "Interest"] {
            expect(!items.contains { $0.name.lowercased().hasPrefix(shop.lowercased()) }, "\(shop) isn't a regular item")
        }
        expect(items.first?.direction == .income && items.prefix(3).allSatisfy { $0.direction == .income }, "income first")
    }

    /// Dates that keep to a schedule, allowing for weekends, holidays and a day or two's delay in posting.
    func schedules() {
        var book = Book()
        // Every Friday.
        for week in 0..<8 { book.add(book.chequing, Day(2026, 10, 9).adding(days: week * 7), "ALLOWANCE TO SAM", -20) }
        // Every second Friday, the Thursday before when Friday is Good Friday.
        for day in [Day(2026, 1, 9), Day(2026, 1, 23), Day(2026, 2, 6), Day(2026, 2, 20), Day(2026, 3, 6), Day(2026, 3, 20), Day(2026, 4, 2), Day(2026, 4, 17), Day(2026, 5, 1)] {
            book.add(book.chequing, day, "PAYROLL DEPOSIT NORTHWIND LOGISTICS 00\(day.day)417", 2480.12)
        }
        for more in 1...15 { book.add(book.chequing, Day(2026, 5, 1).adding(days: more * 14), "PAYROLL DEPOSIT NORTHWIND LOGISTICS 00\(more)93", 2480.12) }
        // The 15th, or the next business day.
        for day in [Day(2026, 6, 15), Day(2026, 7, 15), Day(2026, 8, 17), Day(2026, 9, 15), Day(2026, 10, 15), Day(2026, 11, 16)] {
            book.add(book.chequing, day, "RENT MAPLE COURT", -1650)
        }
        // The 11th, sometimes posted a day or two late.
        for (month, day) in [(6, 11), (7, 12), (8, 11), (9, 13), (10, 11), (11, 11)] { book.add(book.visa, Day(2026, month, day), "STREAMING CO 866-555-0100", -16.99) }
        // The last day of the month.
        for month in 5...11 { book.add(book.chequing, Day(2026, month, Day.daysIn(2026, month)), "MONTHLY PLAN FEE", -4) }
        // The 15th and the last day of the month, early when that's a weekend.
        for day in [Day(2026, 7, 15), Day(2026, 7, 31), Day(2026, 8, 14), Day(2026, 8, 31), Day(2026, 9, 15), Day(2026, 9, 30), Day(2026, 10, 15), Day(2026, 10, 30), Day(2026, 11, 13), Day(2026, 11, 30)] {
            book.add(book.chequing, day, "DIRECT DEPOSIT HARBOUR CLINIC", 1840.55)
        }
        // Every four weeks, which no day of the month keeps up with.
        for visit in 0..<8 { book.add(book.visa, Day(2026, 4, 21).adding(days: visit * 28), "DOG GROOMING SALON", -85) }
        // Once a year.
        for year in [2024, 2025, 2026] { book.add(book.chequing, Day(year, 3, 10), "HOME INSURANCE PREMIUM", -1284.00) }

        func label(_ name: String) -> String { book.found(name).first?.schedule.label ?? "not found" }
        expect(label("Allowance") == "Weekly on Fri", label("Allowance"))
        expect(label("Northwind") == "Every 2 weeks on Fri · business day before if needed", label("Northwind"))
        expect(label("Rent") == "Monthly on the 15th · business day after if needed", label("Rent"))
        expect(label("Streaming") == "Monthly on the 11th", label("Streaming"))
        expect(label("Monthly Plan Fee") == "Monthly on the last day of the month", label("Monthly Plan Fee"))
        expect(label("Harbour") == "Twice a month, the 15th and last day of the month · business day before if needed", label("Harbour"))
        expect(label("Dog Grooming") == "Every 4 weeks on Tue", label("Dog Grooming"))
        expect(label("Home Insurance") == "Yearly on Mar 10th", label("Home Insurance"))

        // What each is: the bank's words and numbers aren't part of the name, and the text kept finds the next one.
        let pay = book.found("Northwind").first
        expect(pay?.name == "Northwind Logistics" && pay?.matchText == ["payroll deposit northwind logistics"], "\(String(describing: pay?.name)) \(String(describing: pay?.matchText))")
        expect(pay?.direction == .income && pay?.amount == 248_012 && pay?.varies == false && pay?.timesSeen == 24 && pay?.yearly == 248_012 * 26)
        let streaming = book.found("Streaming").first
        expect(streaming?.name == "Streaming Co" && streaming?.matchText == ["streaming co"] && streaming?.accountID == book.visa.id && streaming?.direction == .expense)
        let all = RegularItems.find(in: book.data)
        expect(all.count == 8 && all.prefix(2).allSatisfy { $0.direction == .income } && all[2].name == "Rent Maple Court", "\(all.map(\.name))")
    }

    /// The text kept to find the next one is the payee's own, not the bank's words in front of it, however many
    /// of those there are: other purchases on the card don't carry it.
    func textThatFindsTheNextOne() {
        var book = Book()
        for month in 5...11 { book.add(book.chequing, Day(2026, month, 9), "POS PURCHASE \(month % 2 == 0 ? 1111 : 2222) MOVIEBOX", -12.99) }
        for month in 5...11 { book.add(book.chequing, Day(2026, month, 18), "ONLINE BANKING BILL PAYMENT 00\(month)731 NORTHSIDE WATER", -61.40) }
        let box = book.found("Moviebox").first
        expect(box?.matchText == ["moviebox"] && box?.name == "Moviebox", "\(String(describing: box?.matchText))")
        let water = book.found("Northside").first
        expect(water?.matchText == ["northside water"] && water?.name == "Northside Water", "\(String(describing: water?.matchText))")

        // Scheduled, it doesn't claim another purchase the bank words the same way, or hide it from being found.
        var data = book.data
        guard let box else { return }
        let rule = data.schedule(box)
        expect(RegularItems.find(in: data).map(\.name) == ["Northside Water"], "\(RegularItems.find(in: data).map(\.name))")
        var row = ParsedRow(accountText: "", date: Day(2026, 12, 9), description: "POS PURCHASE 1111 CORNER GROCER", amount: -1_299)
        row.accountID = book.chequing.id
        _ = Importer.apply([row], fileName: "december.csv", to: &data, today: Day(2026, 12, 10))
        expect(data.transactions.last?.ruleID == nil && data.transactions.filter { $0.ruleID == rule.id }.count == 7)
    }

    /// The first payment seen can be the one a holiday moved: every second Friday, starting with the Thursday
    /// before Christmas.
    func firstOneMoved() {
        var book = Book()
        for day in [Day(2026, 12, 24), Day(2027, 1, 8), Day(2027, 1, 22)] { book.add(book.chequing, day, "DIRECT DEPOSIT LAKESIDE DENTAL", 1500) }
        let pay = book.found("Lakeside")
        expect(pay.count == 1 && pay.first?.schedule.label == "Every 2 weeks on Fri · business day before if needed", "\(pay.map(\.schedule.label))")
        expect(pay.first?.schedule.start == Day(2026, 12, 25) && pay.first?.timesSeen == 3)
        // Scheduled, each payment is tied to its own date, the first to the holiday it was moved from.
        var data = book.data
        guard let item = pay.first else { return }
        let rule = data.schedule(item)
        expect(Set(data.transactions.filter { $0.ruleID == rule.id }.compactMap(\.fulfills)) == [Day(2026, 12, 25), Day(2027, 1, 8), Day(2027, 1, 22)])
    }

    /// Shopping that happens often, or now and then, on no particular day isn't regular. Nor is something that
    /// stopped, or that's been seen too little to tell.
    func whatIsNotRegular() {
        var book = Book()
        // Forty grocery trips scattered through the year, and coffee most weekdays.
        for i in 0..<40 { book.add(book.visa, Day(2026, 1, 2).adding(days: (i * i * 7 + i * 3) % 330), "CORNER GROCER #\(1000 + i % 3)", -Double(20 + (i * 37) % 90)) }
        for i in 0..<120 where i % 7 < 5 && i % 3 != 0 { book.add(book.visa, Day(2026, 6, 1).adding(days: i), "COFFEE SHOP", -4.50) }
        // Three visits about a month apart, on different days.
        for day in [Day(2026, 8, 10), Day(2026, 9, 12), Day(2026, 10, 9)] { book.add(book.visa, day, "NOODLE HOUSE", -32.40) }
        // A subscription that ended in the spring.
        book.monthly(book.visa, "OLD MAGAZINE", -9.99, day: 5, months: 1...5)
        // Seen once; and seen twice a month apart for different amounts.
        book.add(book.chequing, Day(2026, 11, 3), "FURNITURE BARN", -1234.56)
        book.add(book.chequing, Day(2026, 10, 20), "CITY HYDRO", -96.10)
        book.add(book.chequing, Day(2026, 11, 20), "CITY HYDRO", -112.45)
        expect(RegularItems.find(in: book.data).isEmpty, "\(RegularItems.find(in: book.data).map(\.name))")

        // Twice a month apart for the same amount is found, but flagged as not much to go on.
        book.monthly(book.chequing, "PARKING PASS", -75, day: 3, months: 10...11)
        let twice = book.found("Parking")
        expect(twice.count == 1 && twice[0].isSure == false && twice[0].schedule.label == "Monthly on the 3rd", "\(twice.map(\.schedule.label))")
        // A third hydro bill makes it regular, with an amount that varies.
        book.add(book.chequing, Day(2026, 9, 21), "CITY HYDRO", -88.02)
        let hydro = book.found("City Hydro")
        expect(hydro.count == 1 && hydro[0].varies && hydro[0].amount == 9_610 && hydro[0].isSure, "\(hydro.map(\.amount))")
    }

    /// One payee can be two things at once, or one thing whose price went up.
    func amounts() {
        var book = Book()
        // Two subscriptions from one company, on their own days.
        book.monthly(book.visa, "APP STORE BILL", -3.99, day: 5, months: 5...11)
        book.monthly(book.visa, "APP STORE BILL", -14.99, day: 20, months: 5...11)
        let two = book.found("App Store").sorted { $0.amount < $1.amount }
        expect(two.count == 2 && two.map(\.amount) == [399, 1_499] && two.map(\.schedule.label) == ["Monthly on the 5th", "Monthly on the 20th"], "\(two.map(\.schedule.label))")
        expect(Set(two.map(\.id)).count == 2 && two.allSatisfy { !$0.varies && $0.timesSeen == 7 })

        // A price that went up: one item, at the new price, with all of its history.
        book.monthly(book.visa, "STREAMING CO", -16.99, day: 11, months: 3...8)
        book.monthly(book.visa, "STREAMING CO", -18.99, day: 11, months: 9...11)
        let streaming = book.found("Streaming")
        expect(streaming.count == 1 && streaming[0].amount == 1_899 && !streaming[0].varies && streaming[0].timesSeen == 9, "\(streaming.map(\.amount))")

        // A new price seen only once so far isn't taken as settled.
        book.monthly(book.visa, "CLOUD BACKUP", -5.00, day: 8, months: 5...10)
        book.add(book.visa, Day(2026, 11, 8), "CLOUD BACKUP", -6.00)
        let backup = book.found("Cloud Backup")
        expect(backup.count == 1 && backup[0].varies && backup[0].amount == 500, "\(backup.map(\.amount))")

        // Amounts that moved about and then stayed put for six months: it has varied, so it's an estimate.
        for (month, dollars) in zip(3...11, [80.0, 110, 95, 100, 100, 100, 100, 100, 100]) { book.add(book.chequing, Day(2026, month, 22), "PRAIRIE GAS", -dollars) }
        let gas = book.found("Prairie Gas")
        expect(gas.count == 1 && gas[0].varies && gas[0].amount == 10_000, "\(gas.map(\.varies))")
        // A first payment for part of a month, then the same every time: settled.
        book.add(book.visa, Day(2026, 5, 14), "IRON GYM", -23.50)
        book.monthly(book.visa, "IRON GYM", -42, day: 14, months: 6...11)
        let gym = book.found("Iron Gym")
        expect(gym.count == 1 && !gym[0].varies && gym[0].amount == 4_200 && gym[0].timesSeen == 7, "\(gym.map(\.amount))")
    }

    /// Two of the same subscription, charged the same amount on the same day, are two items: scheduled, each
    /// payment has its own date to answer and the forecast has both.
    func twoOfTheSame() {
        var book = Book()
        for _ in 1...2 { book.monthly(book.visa, "CLOUD DRIVE", -9.99, day: 9, months: 5...11) }
        let found = book.found("Cloud Drive")
        expect(found.count == 2 && found.allSatisfy { $0.amount == 999 && $0.timesSeen == 7 && !$0.varies && $0.schedule.label == "Monthly on the 9th" }, "\(found.map(\.timesSeen))")
        expect(Set(found.map(\.id)).count == 2 && Set(found.flatMap(\.transactionIDs)).count == 14 && found.reduce(0) { $0 + $1.yearly } == 999 * 24)
        guard found.count == 2 else { return }

        var data = book.data
        let first = data.schedule(found[0])
        expect(Set(data.transactions.filter { $0.ruleID == first.id }.compactMap(\.fulfills)).count == 7)
        let left = RegularItems.find(in: data)
        expect(left.count == 1 && left.first?.timesSeen == 7 && left.first?.amount == 999, "\(left.map(\.timesSeen))")
        guard let other = left.first else { return }
        let second = data.schedule(other)
        expect(Set(data.transactions.filter { $0.ruleID == second.id }.compactMap(\.fulfills)).count == 7 && RegularItems.find(in: data).isEmpty)
    }

    /// A scheduled item speaks for its own payments, not for everything else from the same payee: the other of
    /// two subscriptions, or money that comes in under the name money goes out to.
    func oneScheduledOfTwo() {
        var book = Book()
        book.monthly(book.visa, "APP STORE BILL", -3.99, day: 5, months: 5...11)
        book.monthly(book.visa, "APP STORE BILL", -14.99, day: 20, months: 5...11)
        book.monthly(book.chequing, "E-TRANSFER JORDAN LEE", 700, day: 2, months: 5...11)
        book.monthly(book.chequing, "E-TRANSFER JORDAN LEE", -45, day: 15, months: 5...11)
        func left(_ data: AppData) -> [String] { RegularItems.find(in: data).map { "\($0.name) \($0.direction == .income ? "+" : "-")\($0.amount)" }.sorted() }
        expect(left(book.data) == ["App Store Bill -1499", "App Store Bill -399", "E-Transfer Jordan Lee +70000", "E-Transfer Jordan Lee -4500"], "\(left(book.data))")

        var data = book.data
        guard let cheap = RegularItems.find(in: data).first(where: { $0.amount == 399 }) else { return expect(false, "not found") }
        data.schedule(cheap)
        expect(left(data) == ["App Store Bill -1499", "E-Transfer Jordan Lee +70000", "E-Transfer Jordan Lee -4500"], "\(left(data))")
        guard let share = RegularItems.find(in: data).first(where: { $0.direction == .income }) else { return expect(false, "not found") }
        data.schedule(share)
        expect(left(data) == ["App Store Bill -1499", "E-Transfer Jordan Lee -4500"], "\(left(data))")
        for item in RegularItems.find(in: data) { data.schedule(item) }
        expect(left(data).isEmpty && data.rules.count == 4 && data.transactions.filter { $0.ruleID != nil }.count == 28, "\(left(data))")

        // An item set up by hand after its payments came in: they were never tied to it, but they're its own and
        // aren't found again. The other subscription still is.
        var byHand = book.data
        byHand.rules.append(RecurringRule(name: "Apps", direction: .expense, amount: .fixed(399), schedule: Schedule(.monthly(.day(5)), start: Day(2026, 12, 1)),
                                          accountID: book.visa.id, matchText: ["app store"]))
        expect(left(byHand).filter { $0.hasPrefix("App Store") } == ["App Store Bill -1499"], "\(left(byHand))")
    }

    /// Money moving between your own accounts is a transfer, listed once, from the side it leaves. Paying a card
    /// that's in the app isn't listed: the card's own settings say how it's paid.
    func transfers() {
        var book = Book()
        for month in 6...11 {
            book.add(book.chequing, Day(2026, month, 16), "TFR-TO 9990001", -300)
            book.add(book.savings, Day(2026, month, 16), "TFR-FROM 5551234", 300)
            let owing = Double(900 + month * 37)
            book.add(book.chequing, Day(2026, month, 12), "VISA PAYMENT", -owing)
            book.add(book.visa, Day(2026, month, 13), "PAYMENT - THANK YOU", owing)
            book.add(book.savings, Day(2026, month, Day.daysIn(2026, month)), "INTEREST PAID", 2.10 + Double(month) / 100)
        }
        let items = RegularItems.find(in: book.data)
        expect(items.map(\.name) == ["Interest Paid", "Tfr-To"], "\(items.map(\.name))")
        let move = items.last
        expect(move?.direction == .transfer && move?.accountID == book.chequing.id && move?.toAccountID == book.savings.id && move?.amount == 30_000)
        // With a rate on the account, the forecast works its interest out already.
        book.data.accounts[2].interestRate = 0.025
        expect(RegularItems.find(in: book.data).map(\.name) == ["Tfr-To"])
    }

    /// The same amount moved each month to two accounts, worded alike but for the account's number: two
    /// transfers, each to its own account, not one payment twice a month.
    func transfersToTwoAccounts() {
        var book = Book()
        let holiday = Account(name: "Holiday Fund", kind: .savings, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "9990002")
        book.data.accounts.append(holiday)
        book.add(holiday, Day(2026, 12, 4), "ONE-OFF PURCHASE", -1)
        for month in 6...11 {
            book.add(book.chequing, Day(2026, month, 5), "TFR-TO 9990001", -300)
            book.add(book.savings, Day(2026, month, 5), "TFR-FROM 5551234", 300)
            book.add(book.chequing, Day(2026, month, 20), "TFR-TO 9990002", -300)
            book.add(holiday, Day(2026, month, 20), "TFR-FROM 5551234", 300)
        }
        let items = RegularItems.find(in: book.data)
        expect(items.count == 2 && items.allSatisfy { $0.direction == .transfer && $0.accountID == book.chequing.id && $0.timesSeen == 6 }, "\(items.map(\.name)) \(items.map(\.direction))")
        expect(Set(items.map(\.id)).count == 2)
        let first = items.first { $0.toAccountID == book.savings.id }, second = items.first { $0.toAccountID == holiday.id }
        expect(first?.schedule.label == "Monthly on the 5th" && first?.matchText == ["tfr-to 9990001"], "\(String(describing: first?.schedule.label))")
        expect(second?.schedule.label == "Monthly on the 20th" && second?.matchText == ["tfr-to 9990002"], "\(String(describing: second?.schedule.label))")

        // Scheduling one leaves the other to be found; scheduling both leaves nothing, and every side is a move.
        var data = book.data
        guard let first, let second else { return }
        data.schedule(first)
        let left = RegularItems.find(in: data)
        expect(left.count == 1 && left.first?.toAccountID == holiday.id && left.first?.direction == .transfer, "\(left.map(\.name))")
        data.schedule(left.first ?? second)
        expect(RegularItems.find(in: data).isEmpty && data.transactions.filter { $0.payee.hasPrefix("TFR") }.allSatisfy(\.isTransfer))
    }

    /// Scheduling a found item ties its transactions to it, so it isn't found again and the next one that comes
    /// in on a statement is matched to it.
    func schedulingOne() {
        var book = Book()
        for day in [Day(2026, 6, 15), Day(2026, 7, 15), Day(2026, 8, 17), Day(2026, 9, 15), Day(2026, 10, 15), Day(2026, 11, 16)] {
            book.add(book.chequing, day, "RENT MAPLE COURT", -1650)
        }
        for month in 6...11 {
            book.add(book.chequing, Day(2026, month, 16), "TFR-TO 9990001", -300)
            book.add(book.savings, Day(2026, month, 16), "TFR-FROM 5551234", 300)
        }
        book.monthly(book.chequing, "CITY HYDRO", -96.10, day: 20, months: 6...8)
        book.monthly(book.chequing, "CITY HYDRO", -112.45, day: 20, months: 9...9)
        book.monthly(book.chequing, "CITY HYDRO", -88.02, day: 20, months: 10...11)
        var data = book.data
        // As they came in from statements: nothing filed yet, so everything is waiting to be looked at.
        for i in data.transactions.indices { data.transactions[i].needsReview = true }
        let rent = book.found("Rent")[0]
        let rule = data.schedule(rent)
        expect(data.rules.count == 1 && rule.name == "Rent Maple Court" && rule.direction == .expense && rule.amount == .fixed(165_000) && !rule.isEstimate)
        expect(rule.matchText == ["rent maple court"] && rule.accountID == book.chequing.id && rule.schedule.start == Day(2026, 6, 15))
        let tied = data.transactions.filter { $0.ruleID == rule.id }
        expect(tied.count == 6 && Set(tied.compactMap(\.fulfills)).count == 6 && tied.compactMap(\.fulfills).min() == Day(2026, 6, 15), "\(tied.compactMap(\.fulfills))")
        expect(tied.first { $0.date == Day(2026, 8, 17) }?.fulfills == Day(2026, 8, 15), "the Monday payment is the Saturday's")
        expect(!RegularItems.find(in: data).contains { $0.name.hasPrefix("Rent") } && RegularItems.find(in: data).count == 2)

        // December's rent arrives on a statement and is matched to it.
        var row = ParsedRow(accountText: "", date: Day(2026, 12, 15), description: "RENT MAPLE COURT", amount: -165_000)
        row.accountID = book.chequing.id
        let outcome = Importer.apply([row], fileName: "december.csv", to: &data, today: Day(2026, 12, 16))
        expect(outcome.record.added == 1 && outcome.record.matched == 1, "\(outcome.record.matched) matched")
        expect(data.transactions.last?.ruleID == rule.id && data.transactions.last?.fulfills == Day(2026, 12, 15))

        // A transfer: both sides are marked as a move between accounts.
        let move = data.schedule(RegularItems.find(in: data).first { $0.direction == .transfer }!)
        expect(move.direction == .transfer && move.toAccountID == book.savings.id)
        expect(data.transactions.filter { $0.payee.hasPrefix("TFR") }.allSatisfy(\.isTransfer) && data.transactions.filter { $0.ruleID == move.id }.count == 6)
        // Filed as moves, neither side is left waiting for a category. Rent, which has none yet, still is.
        expect(data.transactions.filter { $0.payee.hasPrefix("TFR") }.allSatisfy { !$0.needsReview }, "transfers still waiting")
        expect(data.transactions.filter { $0.payee.hasPrefix("RENT") && $0.date < Day(2026, 12, 1) }.allSatisfy(\.needsReview))
        // One that varies is scheduled as a bill that says so, which matches one that isn't quite the same.
        let hydro = data.schedule(RegularItems.find(in: data).first { $0.name == "City Hydro" }!)
        expect(!hydro.isEstimate && hydro.amountVaries == true && hydro.amount == .fixed(9_610) && RegularItems.find(in: data).isEmpty, "\(hydro.amount)")
    }

    /// Once a transfer is scheduled, the next one that comes in on a statement is filed as a move between
    /// accounts, both sides, whichever account's statement arrives first.
    func importingAScheduledTransfer() {
        var book = Book()
        for month in 6...11 {
            book.add(book.chequing, Day(2026, month, 16), "TFR-TO 9990001", -300)
            book.add(book.savings, Day(2026, month, 16), "TFR-FROM 5551234", 300)
        }
        var data = book.data
        guard let found = RegularItems.find(in: data).first(where: { $0.direction == .transfer }) else { return expect(false, "not found") }
        let move = data.schedule(found)
        func row(_ account: Account, _ day: Day, _ text: String, _ amount: Cents) -> ParsedRow {
            var row = ParsedRow(accountText: "", date: day, description: text, amount: amount)
            row.accountID = account.id
            return row
        }
        func sides(_ day: Day) -> [Transaction] { data.transactions.filter { $0.date == day } }

        // December: both sides in one go.
        let december = Day(2026, 12, 16)
        let both = Importer.apply([row(book.chequing, december, "TFR-TO 9990001", -30_000), row(book.savings, december, "TFR-FROM 5551234", 30_000)],
                                  fileName: "december.csv", to: &data, today: Day(2026, 12, 17))
        expect(both.record.added == 2 && both.record.matched == 1 && both.record.needsReview == 0, "\(both.record.needsReview) to file")
        expect(sides(december).count == 2 && sides(december).allSatisfy { $0.isTransfer && !$0.needsReview })
        expect(sides(december).first { $0.amount < 0 }?.ruleID == move.id)

        // January: the savings statement first. Nothing says what the deposit is until the other side arrives.
        let january = Day(2027, 1, 16)
        let arriving = Importer.apply([row(book.savings, january, "TFR-FROM 5551234", 30_000)], fileName: "savings.csv", to: &data, today: Day(2027, 1, 17))
        expect(arriving.record.needsReview == 1 && sides(january).allSatisfy { !$0.isTransfer })
        let leaving = Importer.apply([row(book.chequing, january, "TFR-TO 9990001", -30_000)], fileName: "chequing.csv", to: &data, today: Day(2027, 1, 17))
        expect(leaving.record.matched == 1 && leaving.record.needsReview == 0)
        expect(sides(january).count == 2 && sides(january).allSatisfy { $0.isTransfer && !$0.needsReview })

        // February: the chequing statement first, the deposit two days later.
        let february = Day(2027, 2, 16)
        let first = Importer.apply([row(book.chequing, february, "TFR-TO 9990001", -30_000)], fileName: "chequing.csv", to: &data, today: Day(2027, 2, 19))
        expect(first.record.needsReview == 0)
        let second = Importer.apply([row(book.savings, february.adding(days: 2), "TFR-FROM 5551234", 30_000)], fileName: "savings.csv", to: &data, today: Day(2027, 2, 19))
        expect(second.record.needsReview == 0 && sides(february.adding(days: 2)).allSatisfy { $0.isTransfer && !$0.needsReview })

        // A deposit of the same amount with no transfer near it is left to be filed, and so is a second one
        // beside a transfer that already has its other side.
        let stray = Importer.apply([row(book.savings, Day(2027, 3, 3), "BRANCH DEPOSIT", 30_000), row(book.savings, february.adding(days: 1), "BRANCH DEPOSIT", 30_000)],
                                   fileName: "savings.csv", to: &data, today: Day(2027, 3, 4))
        expect(stray.record.added == 2 && stray.record.needsReview == 2 && data.transactions.filter { $0.payee == "BRANCH DEPOSIT" }.allSatisfy { !$0.isTransfer })

        // A transfer that's given a category keeps it, and isn't refiled as a plain move.
        guard let category = data.categories.first?.id, let k = data.rules.firstIndex(where: { $0.id == move.id }) else { return }
        data.rules[k].categoryID = category
        let march = Importer.apply([row(book.chequing, Day(2027, 3, 16), "TFR-TO 9990001", -30_000)], fileName: "chequing.csv", to: &data, today: Day(2027, 3, 17))
        expect(march.record.matched == 1 && data.transactions.last?.categoryID == category && data.transactions.last?.isTransfer == false)
    }
}

extension RegularItemChecks {
    /// The 20th of May to November 2026, the Friday before when it's a weekend.
    static let rrifPaydays = [Day(2026, 5, 20), Day(2026, 6, 19), Day(2026, 7, 20), Day(2026, 8, 20), Day(2026, 9, 18), Day(2026, 10, 20),
                              Day(2026, 11, 20)]

    /// Money moved each month out of an investment or a loan into chequing is a transfer from there, once that
    /// account's statement is in too (#196). A RRIF pays $1,500.00 on the 20th, the Friday before when that's a
    /// weekend; a line of credit draws $400.00 early in each month. Before, both were found as nothing at all.
    func transferOutOfAnInvestmentOrLoan() {
        var book = Book()
        let rrif = Account(name: "RRIF", kind: .investment, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "7770001")
        let credit = Account(name: "Line of Credit", kind: .loan, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "6660001")
        let paydays = Self.rrifPaydays
        var onlyChequing = book
        for day in paydays { onlyChequing.add(book.chequing, day, "RRIF PAYMENT FROM 7770001", 1500) }
        let alone = onlyChequing.found("Rrif")
        expect(alone.count == 1 && alone.first?.direction == .income && alone.first?.amount == 150_000, "chequing alone: \(alone.map(\.name))")

        book.data.accounts += [rrif, credit]
        book.add(rrif, Day(2026, 12, 4), "MANAGEMENT FEE", -12)
        book.add(credit, Day(2026, 12, 4), "INTEREST", -9)
        for day in paydays {
            book.add(rrif, day, "RRIF PAYMENT TO 5551234", -1500)
            book.add(book.chequing, day, "RRIF PAYMENT FROM 7770001", 1500)
        }
        for day in [Day(2026, 6, 5), Day(2026, 7, 6), Day(2026, 8, 5), Day(2026, 9, 8), Day(2026, 10, 5), Day(2026, 11, 5)] {
            book.add(credit, day, "TFR-TO 5551234", -400)
            book.add(book.chequing, day, "TFR-FROM 6660001", 400)
        }
        let items = RegularItems.find(in: book.data)
        expect(items.count == 2, "\(items.map(\.name))")
        let pension = items.first { $0.accountID == rrif.id }, draw = items.first { $0.accountID == credit.id }
        expect(pension?.direction == .transfer && pension?.toAccountID == book.chequing.id && pension?.amount == 150_000 && pension?.timesSeen == 7,
               "\(String(describing: pension))")
        expect(pension?.schedule.recurrence == .monthly(.day(20)) && pension?.schedule.shift == .before, "\(String(describing: pension?.schedule))")
        expect(pension?.matchText == ["rrif payment to 5551234"], "\(String(describing: pension?.matchText))")
        expect(draw?.direction == .transfer && draw?.toAccountID == book.chequing.id && draw?.amount == 40_000 && draw?.timesSeen == 6,
               "\(String(describing: draw))")
        // An investment account's own activity (its fee) isn't looked through.
        expect(!items.contains { $0.direction != .transfer }, "\(items.map(\.direction))")

        // Already scheduled as income from chequing's statement alone: the RRIF's statement adds nothing to count twice.
        guard let income = alone.first else { return }
        onlyChequing.data.schedule(income)
        onlyChequing.data.accounts.append(rrif)
        onlyChequing.add(rrif, Day(2026, 12, 4), "MANAGEMENT FEE", -12)
        for day in paydays { onlyChequing.add(rrif, day, "RRIF PAYMENT TO 5551234", -1500) }
        let again = RegularItems.find(in: onlyChequing.data)
        expect(again.isEmpty, "\(again.map(\.name))")
    }

    /// Scheduling the RRIF's transfer: what left the RRIF is what reached chequing, every side of it is a move, and
    /// nothing is found again.
    func transferOutOfAnInvestmentAddsUp() {
        var book = Book()
        let rrif = Account(name: "RRIF", kind: .investment, balance: 0, balanceDate: Day(2026, 1, 1), importKey: "7770001")
        book.data.accounts.append(rrif)
        for day in Self.rrifPaydays {
            book.add(rrif, day, "RRIF PAYMENT TO 5551234", -1500)
            book.add(book.chequing, day, "RRIF PAYMENT FROM 7770001", 1500)
        }
        guard let item = book.found("Rrif").first else { return expect(false, "not found") }
        var data = book.data
        data.schedule(item)
        let moves = data.transactions.filter { $0.payee.hasPrefix("RRIF PAYMENT") }
        let out = moves.filter { $0.accountID == rrif.id }.reduce(0) { $0 + $1.amount }
        let into = moves.filter { $0.accountID == book.chequing.id }.reduce(0) { $0 + $1.amount }
        expect(out == -into && into == item.amount * Cents(item.timesSeen), "out \(out), in \(into)")
        expect(moves.allSatisfy(\.isTransfer) && data.transactions.filter { $0.ruleID != nil }.allSatisfy { $0.accountID == rrif.id })
        expect(RegularItems.find(in: data).isEmpty, "\(RegularItems.find(in: data).map(\.name))")
    }

    /// A subscription charged with a new code each time, joined to the merchant's name, is found whatever the code
    /// (#197). Two of the six codes have fewer than three digits; before, the subscription wasn't found at all.
    func codeJoinedToTheMerchant() {
        for codes in [["K7Q2WZ4R1", "4R8T2W6ZQ", "ABXQ1MNTP", "9H7J5K3LM", "QXLMN2OPA", "P3L5K7J9H"],
                      ["K7Q2WZ4R1", "4R8T2W6ZQ", "ABXQ1MNTP", "9H7J5K3LM", "Q8W4E2R7T", "P3L5K7J9H"]] {
            var book = Book()
            for (i, code) in codes.enumerated() { book.add(book.visa, Day(2026, 6 + i, 9), "STREAMBOX*\(code) STREAMBOX.CA/BILL ON", -9.99) }
            let items = RegularItems.find(in: book.data)
            let item = items.first
            expect(items.count == 1 && item?.name == "Streambox" && item?.timesSeen == 6 && item?.amount == 999
                   && item?.schedule.recurrence == .monthly(.day(9)), "\(codes): \(items.map { "\($0.name) \($0.timesSeen)" })")
            // Scheduled, it takes all six charges: $59.94.
            guard let item else { continue }
            var data = book.data
            let rule = data.schedule(item)
            expect(data.transactions.filter { $0.ruleID == rule.id }.reduce(0) { $0 + $1.amount } == -5_994)
        }
        // Charged as the code alone, with nothing else shared: the merchant's name still finds the next one.
        var bare = Book()
        for (i, code) in ["K7Q2WZ4R1", "4R8T2W6ZQ", "ABXQ1MNTP", "9H7J5K3LM", "QXLMN2OPA", "P3L5K7J9H"].enumerated() {
            bare.add(bare.visa, Day(2026, 6 + i, 9), "STREAMBOX*\(code)", -9.99)
            bare.add(bare.chequing, Day(2026, 6 + i, 11), "STREAMBOX*\(code) ON", -4.99)
        }
        let alone = RegularItems.find(in: bare.data)
        expect(alone.count == 2 && alone.allSatisfy { $0.timesSeen == 6 && $0.matchText == ["streambox"] }, "\(alone.map(\.matchText))")
        // A merchant's name after a mark in front isn't a code: shops paid through the same till company stay apart,
        // digits in their names or not.
        var book = Book()
        book.monthly(book.visa, "SQ *TIMS KIOSK", -4.50, day: 3, months: 6...11)
        book.monthly(book.visa, "SQ *JAVA HUT", -6.00, day: 21, months: 6...11)
        book.monthly(book.visa, "SQ *STUDIO54", -40.00, day: 12, months: 6...11)
        book.monthly(book.visa, "SQ *CAFE7", -7.25, day: 26, months: 6...11)
        let shops = RegularItems.find(in: book.data)
        expect(shops.map(\.amount).sorted() == [450, 600, 725, 4_000] && shops.allSatisfy { $0.timesSeen == 6 }, "\(shops.map(\.name))")
    }
}

extension RegularItemChecks: CheckList {
    static var checks: [Check] {
        [
            ("findsTheDemoSchedule", { RegularItemChecks().findsTheDemoSchedule() }),
            ("schedules", { RegularItemChecks().schedules() }),
            ("firstOneMoved", { RegularItemChecks().firstOneMoved() }),
            ("textThatFindsTheNextOne", { RegularItemChecks().textThatFindsTheNextOne() }),
            ("whatIsNotRegular", { RegularItemChecks().whatIsNotRegular() }),
            ("amounts", { RegularItemChecks().amounts() }),
            ("twoOfTheSame", { RegularItemChecks().twoOfTheSame() }),
            ("oneScheduledOfTwo", { RegularItemChecks().oneScheduledOfTwo() }),
            ("transfers", { RegularItemChecks().transfers() }),
            ("transfersToTwoAccounts", { RegularItemChecks().transfersToTwoAccounts() }),
            ("schedulingOne", { RegularItemChecks().schedulingOne() }),
            ("importingAScheduledTransfer", { RegularItemChecks().importingAScheduledTransfer() }),
            ("transferOutOfAnInvestmentOrLoan", { RegularItemChecks().transferOutOfAnInvestmentOrLoan() }),
            ("transferOutOfAnInvestmentAddsUp", { RegularItemChecks().transferOutOfAnInvestmentAddsUp() }),
            ("codeJoinedToTheMerchant", { RegularItemChecks().codeJoinedToTheMerchant() }),
        ]
    }
}
