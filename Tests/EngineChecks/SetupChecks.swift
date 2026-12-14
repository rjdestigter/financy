import Foundation
import FinanceCore

/// The first-run setup: statements dropped into a new profile become accounts, what repeats is scheduled, and
/// the first forecast has something to say. Every account number, payee and amount here is made up.
struct SetupChecks {
    let today = Day(2026, 12, 7)

    /// A new profile, without the account it would otherwise start with.
    func base() -> AppData {
        var data = Seed.blank(today: today)
        data.accounts = []
        data.settings.setupPending = true
        return data
    }

    /// Six months of a chequing account as a bank would export it: pay every second Friday, rent on the 1st, a
    /// phone bill on the 15th, hydro around the 12th for a different amount each time, and some shopping.
    func chequing() -> String {
        var lines: [String] = [], n = 0
        func add(_ day: Day, _ amount: String, _ name: String) {
            n += 1
            lines.append(String(format: "<STMTTRN><TRNTYPE>%@<DTPOSTED>%04d%02d%02d<TRNAMT>%@<FITID>%d<NAME>%@</STMTTRN>",
                                amount.hasPrefix("-") ? "DEBIT" : "CREDIT", day.year, day.month, day.day, amount, 70_000 + n, name))
        }
        var pay = Day(2026, 6, 5)
        while pay <= Day(2026, 12, 4) { add(pay, "2480.12", "PAYROLL NORTHWIND LOGISTICS"); pay = pay.adding(days: 14) }
        for month in 6...12 { add(Day(2026, month, 1), "-1650.00", "RENT MAPLE COURT") }
        for month in 6...11 { add(Day(2026, month, 15), "-92.00", "PRAIRIE MOBILE") }
        for (month, amount) in zip(6...11, ["-88.02", "-96.10", "-112.45", "-101.30", "-93.77", "-96.10"]) { add(Day(2026, month, 12), amount, "CITY HYDRO") }
        for i in 0..<30 { add(Day(2026, 6, 2).adding(days: (i * i * 5 + i * 3) % 180), "-\(20 + (i * 37) % 90).00", "CORNER GROCER") }
        return """
        OFXHEADER:100
        DATA:OFXSGML

        <OFX>
        <BANKMSGSRSV1><STMTTRNRS><STMTRS>
        <CURDEF>CAD
        <BANKACCTFROM><BANKID>000100000<ACCTID>000-7781234<ACCTTYPE>CHECKING</BANKACCTFROM>
        <BANKTRANLIST>
        \(lines.joined(separator: "\n"))
        </BANKTRANLIST>
        <LEDGERBAL><BALAMT>3184.52<DTASOF>20261204</LEDGERBAL>
        </STMTRS></STMTTRNRS></BANKMSGSRSV1>
        </OFX>
        """
    }

    func province() {
        expect(Province.guess(timeZone: "America/Edmonton") == .alberta && Province.guess(timeZone: "America/Toronto") == .ontario)
        expect(Province.guess(timeZone: "America/Vancouver") == .britishColumbia && Province.guess(timeZone: "America/St_Johns") == .newfoundlandAndLabrador)
        expect(Province.guess(timeZone: "America/Halifax") == .novaScotia && Province.guess(timeZone: "America/Iqaluit") == .nunavut)
        expect(Province.guess(timeZone: "Europe/Paris") == nil && Province.guess(timeZone: "") == nil)
        // Every province but the one with no zone of its own can be guessed.
        let reachable = Set(TimeZone.knownTimeZoneIdentifiers.compactMap { Province.guess(timeZone: $0) })
        expect(Set(Province.allCases).subtracting(reachable).isSubset(of: [.princeEdwardIsland]), "\(Set(Province.allCases).subtracting(reachable))")
    }

    /// Statements that say what they are become accounts with nothing asked, the same accounts every time the
    /// household is worked out again.
    func statementsBecomeAccounts() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing()), SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX)]
        let built = draft.build(on: base(), today: today)
        expect(built.accounts.map(\.name) == ["Chequing ••1234", "Credit card ••5560"], "\(built.accounts.map(\.name))")
        expect(built.accounts.map(\.kind) == [.chequing, .creditCard] && built.accounts.allSatisfy { $0.kindKnown && $0.hasBalance })
        expect(built.accounts.map(\.balance) == [318_452, -128_644] && built.accounts.map(\.files) == [["chequing.qfx"], ["visa.ofx"]])
        expect(built.accounts[0].transactions == built.data.transactions.filter { $0.accountID == built.accounts[0].id }.count && built.accounts[1].transactions == 3)
        expect(built.accounts[0].from == Day(2026, 6, 1) && built.accounts[0].to == Day(2026, 12, 4))
        expect(built.files.allSatisfy { $0.problem == nil && $0.duplicates == 0 } && built.files.map(\.accounts) == built.accounts.map { [$0.id] })
        expect(built.data.accounts.map(\.id) == built.accounts.map(\.id) && built.data.settings.setupPending == true)

        let again = draft.build(on: base(), today: today)
        expect(again.accounts.map(\.id) == built.accounts.map(\.id), "the same accounts the second time")

        // A name and a kind of the person's own, kept through every rebuild.
        draft.edits[built.accounts[0].key] = SetupDraft.Edit(name: "Everyday", kind: .savings)
        let edited = draft.build(on: base(), today: today)
        expect(edited.accounts[0].name == "Everyday" && edited.accounts[0].kind == .savings && edited.data.accounts[0].name == "Everyday")
        draft.edits[built.accounts[0].key] = SetupDraft.Edit(name: "  ")
        expect(draft.build(on: base(), today: today).accounts[0].name == "Chequing ••1234", "an emptied name goes back to the statement's")

        // The same file dropped twice makes nothing new, and says so. Taking a file away takes its account away.
        draft.drops.append(SetupDraft.Drop(fileName: "chequing copy.qfx", text: chequing()))
        let twice = draft.build(on: base(), today: today)
        expect(twice.accounts.count == 2 && twice.files[2].added == 0 && twice.files[2].duplicates == built.accounts[0].transactions && twice.files[2].accounts == [built.accounts[0].id])
        expect(twice.accounts[0].files == ["chequing.qfx", "chequing copy.qfx"])
        draft.drops.removeAll { $0.fileName != "visa.ofx" }
        let fewer = draft.build(on: base(), today: today)
        expect(fewer.accounts.map(\.kind) == [.creditCard] && fewer.accounts[0].id == built.accounts[1].id && fewer.data.transactions.count == 3)
    }

    /// Files that can't be read say why, in plain words, and make nothing. One whose sign is all that's in doubt asks.
    func filesThatAreNotRead() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "statement.pdf", text: nil), SetupDraft.Drop(fileName: "letter.txt", text: "Dear customer,\nyour statement is ready.\n"),
                       SetupDraft.Drop(fileName: "card.csv", text: CSVChecks().purchasesPositive), SetupDraft.Drop(fileName: "empty.csv", text: "")]
        let built = draft.build(on: base(), today: today)
        expect(built.accounts.isEmpty && built.data.accounts.isEmpty && built.data.transactions.isEmpty)
        expect(built.files.count == 4 && built.files.allSatisfy { $0.problem != nil && $0.added == 0 && $0.accounts.isEmpty })
        expect(built.files[0].problem?.contains("PDF") == true && built.files[2].asksWhichWayIn, "\(built.files.map { $0.problem ?? "" })")
        // A good file beside them is still read.
        draft.drops.append(SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX))
        expect(draft.build(on: base(), today: today).accounts.count == 1)
    }

    /// CSVs with no column for the account: the first makes an account whose kind has to be said; one laid out
    /// the same way is more of that account when it carries on from it, and another account when it covers the
    /// same days. Either can be turned the other way.
    func filesThatNameNoAccount() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: CSVChecks().chequingNoHeader)]
        let one = draft.build(on: base(), today: today)
        expect(one.accounts.count == 1 && one.accounts[0].name == "New account" && !one.accounts[0].kindKnown && one.accounts[0].kind == .chequing)
        expect(one.accounts[0].balance == 160_863 && one.accounts[0].transactions == 5 && one.files[0].apart == nil)
        draft.edits[one.accounts[0].key] = SetupDraft.Edit(name: "Everyday", kind: .chequing)
        expect(draft.build(on: base(), today: today).accounts[0].kindKnown)

        // The same account's next download: it has rows already here.
        let next = CSVChecks().chequingNoHeader + "\n12/08/2026,HYDRO,96.10,,1512.53"
        draft.drops.append(SetupDraft.Drop(fileName: "chequing later.csv", text: next))
        let more = draft.build(on: base(), today: today)
        expect(more.accounts.count == 1 && more.files[1].apart == false && more.files[1].added == 1 && more.files[1].duplicates == 5, "\(more.files[1])")
        expect(more.accounts[0].transactions == 6 && more.accounts[0].balance == 151_253 && more.files[1].alongside == more.accounts[0].id)

        // A stretch that starts where the balance left off, with no row in common.
        draft.drops[1] = SetupDraft.Drop(fileName: "chequing december.csv", text: "12/08/2026,HYDRO,96.10,,1512.53\n12/09/2026,COFFEE SHOP,4.50,,1508.03")
        let carried = draft.build(on: base(), today: Day(2026, 12, 10))
        expect(carried.accounts.count == 1 && carried.files[1].apart == false && carried.accounts[0].transactions == 7, "\(carried.files[1])")

        // A card at the same bank, laid out the same way, over the same days: its own account, with what's owed
        // read the right way round.
        draft.drops[1] = SetupDraft.Drop(fileName: "card.csv", text: CSVChecks().cardNoHeader)
        let two = draft.build(on: base(), today: today)
        expect(two.accounts.count == 2 && two.files[1].apart == true && two.files[1].alongside == two.accounts[0].id, "\(two.files[1])")
        expect(two.accounts[1].transactions == 3 && two.accounts[1].balance == -128_668 && two.accounts[0].transactions == 5, "\(two.accounts.map(\.balance))")
        // Told it's the same account after all, it goes in with it.
        draft.drops[1].apart = false
        let together = draft.build(on: base(), today: today)
        expect(together.accounts.count == 1 && together.accounts[0].transactions == 8 && together.files[1].apart == false)
        // And a file taken for more of an account can be made its own.
        draft.drops[1] = SetupDraft.Drop(fileName: "chequing later.csv", text: next, apart: true)
        let split = draft.build(on: base(), today: today)
        expect(split.accounts.count == 2 && split.accounts[1].transactions == 6 && split.files[1].apart == true)

        // With two accounts laid out alike, a third file goes to the one it carries on from.
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: CSVChecks().chequingNoHeader), SetupDraft.Drop(fileName: "card.csv", text: CSVChecks().cardNoHeader),
                       SetupDraft.Drop(fileName: "chequing later.csv", text: next)]
        let three = draft.build(on: base(), today: today)
        expect(three.accounts.count == 2 && three.files[2].problem == nil && three.files[2].accounts == [three.accounts[0].id] && three.accounts[0].transactions == 6, "\(three.files[2])")
    }

    /// An account with no statement is a name and an amount; what's owed is typed as it's said.
    func accountsByHand() {
        var draft = SetupDraft()
        draft.byHand = [SetupDraft.ByHand(name: "Cash jar", kind: .cash, amount: 12_000), SetupDraft.ByHand(name: "Store card", kind: .creditCard, amount: 45_000)]
        let built = draft.build(on: base(), today: today)
        expect(built.accounts.map(\.balance) == [12_000, -45_000] && built.accounts.allSatisfy { $0.files.isEmpty && $0.kindKnown && $0.transactions == 0 })
        expect(built.data.accounts.map(\.name) == ["Cash jar", "Store card"] && built.data.accounts.allSatisfy { $0.balanceDate == today })
    }

    /// A file with no balance in it: the account holds nothing until the person says what's in it, and then it
    /// holds that today. A profile waiting for setup starts on the province its time zone suggests.
    func balanceTypedIn() {
        var draft = SetupDraft()
        let csv = "Date,Description,Withdrawals,Deposits\n2026-11-03,CORNER GROCER,54.20,\n2026-11-14,PAYROLL NORTHWIND,,2480.12\n2026-12-01,RENT MAPLE COURT,1650.00,"
        draft.drops = [SetupDraft.Drop(fileName: "everyday.csv", text: csv)]
        let bare = draft.build(on: base(), today: today)
        expect(bare.files[0].problem == nil && bare.accounts.count == 1, "\(bare.files)")
        guard let account = bare.accounts.first else { return }
        expect(!account.hasBalance && account.balance == 0 && account.transactions == 3 && !draft.balanceWasTyped(account))

        draft.edits[account.key] = SetupDraft.Edit(balance: 91_240)
        let typed = draft.build(on: base(), today: today)
        expect(typed.accounts[0].balance == 91_240 && !typed.accounts[0].hasBalance && draft.balanceWasTyped(typed.accounts[0]))
        expect(typed.data.accounts[0].balanceDate == today && typed.accounts[0].id == account.id)
        // As a card, what's typed is what's owed.
        draft.edits[account.key] = SetupDraft.Edit(kind: .creditCard, balance: 91_240)
        expect(draft.build(on: base(), today: today).accounts[0].balance == -91_240)
        // A statement's own balance isn't typed over.
        var other = SetupDraft()
        other.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing())]
        let read = other.build(on: base(), today: today)
        other.edits[read.accounts[0].key] = SetupDraft.Edit(balance: 5)
        expect(other.build(on: base(), today: today).accounts[0].balance == read.accounts[0].balance && read.accounts[0].hasBalance)

        var fresh = Seed.blank(today: today)
        fresh.awaitSetup(timeZone: "America/Toronto")
        expect(fresh.settings.setupPending == true && fresh.settings.home == .ontario)
        fresh.awaitSetup(timeZone: "Europe/Paris")
        expect(fresh.settings.home == .ontario)
    }

    /// From statements to a forecast: what repeats is found, the ones kept are scheduled, and the first forecast
    /// says when the account is lowest and what comes before the next pay.
    func throughToTheForecast() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing()), SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX)]
        let starter = Seed.blank(today: today).accounts
        let built = draft.build(on: base(), today: today)
        let found = RegularItems.find(in: built.data)
        expect(found.map(\.name) == ["Payroll Northwind Logistics", "Rent Maple Court", "City Hydro", "Prairie Mobile"], "\(found.map(\.name))")
        expect(found.allSatisfy(\.isSure) && found[2].varies && !found[1].varies)

        let kept = found.filter { $0.name != "Prairie Mobile" }
        let data = SetupDraft.finish(built, keeping: kept, starter: starter)
        expect(data.settings.setupPending == nil && data.rules.map(\.name) == kept.map(\.name) && data.accounts.count == 2)
        expect(data.transactions.filter { $0.ruleID != nil }.count == kept.reduce(0) { $0 + $1.timesSeen })

        guard let forecast = FirstForecast.make(data, today: today) else { return expect(false, "no forecast") }
        expect(forecast.account.id == built.accounts[0].id && forecast.days.count == 43 && forecast.days.first?.day == today && !forecast.isFlat)
        expect(forecast.days.first?.balance == 318_452, "\(forecast.days.first?.balance ?? 0)")
        // Pay every second Friday carries on from December 4.
        expect(forecast.nextPay == FirstForecast.Pay(name: "Payroll Northwind Logistics", amount: 248_012, date: Day(2026, 12, 18)), "\(String(describing: forecast.nextPay))")
        // Before then: hydro, around the 12th, at about what it's been.
        expect(forecast.goingOutNames == ["City Hydro"] && forecast.goingOut > 8_000 && forecast.goingOut < 12_000, "\(forecast.goingOutNames) \(forecast.goingOut)")
        expect(forecast.tightest.balance == forecast.days.map(\.balance).min() && forecast.tightest.day == forecast.days.first { $0.balance == forecast.tightest.balance }?.day)
        // Lowest once hydro is paid, and it stays there until pay lands.
        expect(forecast.tightest.day == Day(2026, 12, 12) && forecast.relief == Day(2026, 12, 18), "tightest on \(forecast.tightest.day)")
        // The card is taken as paid in full from chequing, on the day its statement shows it was paid: the 20th,
        // a Sunday, so the Friday before, the day pay lands. That pays the statement that closed Sun 29 Nov: the
        // $1,286.44 owed less what's been bought since (Furniture $1,234.56 and Gym $42.00), so $9.88. The two
        // purchases are on the statement closing Tue 29 Dec, due Wed 20 Jan, after the forecast's 43 days.
        expect(forecast.unpaidCards.isEmpty, "\(forecast.unpaidCards)")
        expect(data.accounts[1].cardHabit == .statementInFull(statementDay: 29, dueDay: 20) && data.accounts[1].paidFrom == built.accounts[0].id)
        let day: (Day) -> Cents = { d in forecast.days.first { $0.day == d }?.balance ?? 0 }
        expect(day(Day(2026, 12, 18)) - day(Day(2026, 12, 17)) == 248_012 - 988, "\(day(Day(2026, 12, 18)) - day(Day(2026, 12, 17)))")

        // Nothing kept: only the card's payment moves the line; with that left out too, it's flat, and it says so.
        // Nothing made: the profile keeps its starting account.
        var bare = SetupDraft.finish(built, keeping: [], starter: starter)
        expect(FirstForecast.make(bare, today: today)?.isFlat == false && FirstForecast.make(bare, today: today)?.nextPay == nil)
        bare.accounts[1].cardHabit = nil
        expect(FirstForecast.make(bare, today: today)?.isFlat == true)
        var empty = SetupDraft()
        let nothing = SetupDraft.finish(empty.build(on: base(), today: today), keeping: [], starter: starter)
        expect(nothing.accounts.map(\.name) == ["Chequing"] && nothing.settings.setupPending == nil)
        var none = nothing
        none.accounts = []
        expect(FirstForecast.make(none, today: today) == nil)
    }

    /// Each card is asked how it's paid, with the likely answer picked: in full from the everyday account. The
    /// answer is kept through every rebuild, and "not sure" leaves the card's payments out, as before.
    func cardsAsked() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing()), SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX)]
        draft.byHand = [SetupDraft.ByHand(name: "Store card", kind: .creditCard, amount: 45_000)]
        var built = draft.build(on: base(), today: today)
        let chequing = built.accounts[0], card = built.accounts[1], store = built.accounts[2]
        expect(chequing.payment == nil && card.payment == .inFull(day: 20) && card.paidFrom == chequing.id)
        // No payment into it to go by: the 15th.
        expect(store.payment == .inFull(day: 15) && built.data.account(store.id)?.cardHabit == .statementInFull(statementDay: 24, dueDay: 15))

        draft.pay(card, .leftOut, from: card.paidFrom, in: &built)
        expect(built.accounts[1].payment == .leftOut && built.data.account(card.id)?.cardHabit == nil && built.data.account(card.id)?.paidFrom == nil)
        expect(FirstForecast.make(built.data, today: today)?.unpaidCards == ["Credit card ••5560"])
        let again = draft.build(on: base(), today: today)
        expect(again.accounts[1].payment == .leftOut, "kept through a rebuild")

        draft.pay(card, .asYouGo, from: card.paidFrom, in: &built)
        expect(built.data.account(card.id)?.cardHabit == .payAsYouGo(lagDays: 2) && built.data.account(card.id)?.paidFrom == chequing.id)
        // Paid from an account that's since been taken out: the everyday account again.
        draft.edits[card.key]?.paidFrom = UUID()
        expect(draft.build(on: base(), today: today).data.account(card.id)?.paidFrom == chequing.id)
        // A card with no bank account to be paid from isn't paid at all.
        draft.drops.removeAll { $0.fileName == "chequing.qfx" }
        let alone = draft.build(on: base(), today: today)
        expect(alone.data.accounts.allSatisfy { $0.cardHabit == nil && $0.paidFrom == nil })
    }

    /// A household that started without downloads: its first one fills the Chequing it started with, and makes
    /// the card's account, so importing it adds every row. Once one has come in, a statement for an account
    /// that isn't there is left for Settings, as before.
    func firstDownloadLater() {
        var data = Seed.blank(today: today)
        let start = data.accounts[0]
        let first = try! BankFormats.read(chequing(), accounts: data.accounts).rows
        let made = try! data.makeFirstAccounts(for: first, today: today)
        expect(made.filled == ["Chequing"] && made.made.isEmpty && data.accounts.count == 1)
        let outcome = Importer.apply(made.rows, fileName: "chequing.qfx", to: &data, today: today)
        expect(outcome.unknownAccounts.isEmpty && outcome.record.added == first.count, "every row added")
        expect(data.accounts[0].id == start.id && data.accounts[0].importKey != nil && data.accounts[0].balance != 0)
        let card = try! BankFormats.read(StatementChecks().cardOFX, accounts: data.accounts).rows
        let later = try! data.makeFirstAccounts(for: card, today: today)
        expect(later.made.isEmpty && later.filled.isEmpty && data.accounts.count == 1, "not once one has come in")

        var both = Seed.blank(today: today)
        let rows = first + (try! BankFormats.read(StatementChecks().cardOFX, accounts: both.accounts).rows)
        let together = try! both.makeFirstAccounts(for: rows, today: today)
        expect(together.filled == ["Chequing"] && together.made.count == 1 && both.accounts.map(\.kind) == [.chequing, .creditCard])
        expect(Importer.apply(together.rows, fileName: "both", to: &both, today: today).unknownAccounts.isEmpty)
    }

    /// The day a card is paid goes by its payments, not by refunds or cash back that come in as often or later.
    func likelyDay() {
        var data = base()
        let bank = Account(name: "Chequing", kind: .chequing, balance: 0, balanceDate: today)
        let card = Account(name: "Card", kind: .creditCard, balance: 0, balanceDate: today)
        data.accounts = [bank, card]
        for month in 9...11 {
            data.transactions.append(Transaction(accountID: card.id, date: Day(2026, month, 20), payee: "PAYMENT - THANK YOU", amount: 30_000))
            data.transactions.append(Transaction(accountID: card.id, date: Day(2026, month, 25), payee: "HARDWARE STORE REFUND", amount: 2_000))
        }
        expect(SetupDraft.CardPayment.likely(for: card.id, in: data) == .inFull(day: 20), "a refund's day isn't the due day")
        // A payment the card's statement doesn't name, seen leaving the bank account.
        data.transactions.removeAll { $0.payee.hasPrefix("PAYMENT") }
        for month in 9...11 {
            data.transactions.append(Transaction(accountID: card.id, date: Day(2026, month, 8), payee: "ONLINE TRANSFER 4471", amount: 25_000))
            data.transactions.append(Transaction(accountID: bank.id, date: Day(2026, month, 7), payee: "CARD 5560", amount: -25_000))
        }
        expect(SetupDraft.CardPayment.likely(for: card.id, in: data) == .inFull(day: 8), "matched to the bank account")
        // Only refunds: the 15th.
        data.transactions.removeAll { $0.amount == 25_000 || $0.amount == -25_000 }
        expect(SetupDraft.CardPayment.likely(for: card.id, in: data) == .inFull(day: 15))
    }

    /// After the setup, Overview lists what's left, picked from what the statements showed, with what's done first.
    func nextSteps() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing()), SetupDraft.Drop(fileName: "visa.ofx", text: StatementChecks().cardOFX)]
        let built = draft.build(on: base(), today: today)
        expect(built.data.settings.nextSteps == nil, "not before the setup is done")
        var data = SetupDraft.finish(built, keeping: RegularItems.find(in: built.data), starter: [])
        expect(data.settings.nextSteps == true)

        let next = data.nextSteps(assistantConnected: false)
        // Pay was found, so a pay statement; hydro, so a bill. No mortgage payment, so no mortgage. The card's
        // download covers two weeks.
        expect(next.steps.map(\.kind) == [.statements, .regular, .olderDownload, .pay, .bill, .budget, .assistant], "\(next.steps.map(\.kind))")
        expect(next.done == 2 && !next.allDone && next.steps[0].detail == "2 accounts" && next.steps[1].detail == "4 items")
        expect(next.steps[2].title == "Add an older download of Credit card ••5560" && next.steps[2].account == built.accounts[1].id)

        // Done as each is done, and moved up with the others.
        data.categories[0].monthlyBudget = 50_000
        let more = data.nextSteps(assistantConnected: true)
        expect(more.done == 4 && more.steps.prefix(4).map(\.kind) == [.statements, .regular, .budget, .assistant], "\(more.steps.map(\.kind))")

        // Nothing in yet: the first two wait, and nothing else is guessed at.
        let empty = base().nextSteps(assistantConnected: false)
        expect(empty.steps.map(\.kind) == [.statements, .regular, .budget, .assistant] && empty.done == 0, "\(empty.steps.map(\.kind))")
    }

    // MARK: What the review of the first-run setup found

    /// Downloads with no headings and no account in them: two accounts' files stay two accounts, and the same account's
    /// next download joins it, with or without an empty account column.
    func headerlessWithoutAnAccount() {
        let chequing = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n2026-11-28,RENT MAPLE COURT,1650.00,\n"
        let savings = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: chequing), SetupDraft.Drop(fileName: "savings.csv", text: savings)]
        let two = draft.build(on: base(), today: today)
        expect(two.accounts.map(\.transactions) == [3, 2] && two.accounts.allSatisfy { $0.name == "New account" && !$0.kindKnown }, "\(two.accounts.map(\.name))")
        expect(two.files[1].apart == true && two.files[1].alongside == two.accounts[0].id && two.files[0].apart == nil)
        expect(two.data.accounts.allSatisfy { $0.importKey == nil })
        // Said to be more of the first, it is.
        draft.drops[1].apart = false
        let joined = draft.build(on: base(), today: today)
        expect(joined.accounts.map(\.transactions) == [5] && joined.files[1].apart == false)

        // The same account downloaded again a few days on.
        var again = SetupDraft()
        again.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: chequing),
                       SetupDraft.Drop(fileName: "chequing (1).csv", text: "2026-12-06,BOOK NOOK,18.40,\n" + chequing)]
        let one = again.build(on: base(), today: today)
        expect(one.accounts.map(\.transactions) == [4] && one.files[1].apart == false && one.files[1].duplicates == 3, "\(one.files[1])")

        // An account column that's there and empty is no account either.
        let blank = "2026-12-04,COFFEE SHOP,4.50,,\n2026-12-01,PAYROLL NORTHWIND,,2480.12,\n"
        var empty = SetupDraft()
        empty.drops = [SetupDraft.Drop(fileName: "a.csv", text: blank), SetupDraft.Drop(fileName: "b.csv", text: "2026-12-05,BOOK NOOK,18.40,,\n" + blank)]
        let same = empty.build(on: base(), today: today)
        expect(same.accounts.map(\.transactions) == [3] && same.files[1].apart == false, "\(same.accounts.map(\.transactions))")
        // A card's download names its card, and is no part of this.
        var card = SetupDraft()
        card.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: chequing),
                      SetupDraft.Drop(fileName: "visa.csv", text: "2026-12-04,COFFEE SHOP,4.50,,4500********5560\n2026-12-01,PAYMENT THANK YOU,,500.00,4500********5560\n")]
        let both = card.build(on: base(), today: today)
        expect(both.accounts.count == 2 && both.accounts[1].kind == .creditCard && both.files[1].apart == nil, "\(both.accounts.map(\.name))")
    }

    /// Two stretches of one account that names itself nowhere make one account whichever file is read first.
    func eitherFileFirst() {
        let header = "Date,Description,Withdrawals,Deposits\n"
        let older = header + "2026-10-03,CORNER GROCER,54.20,\n2026-10-14,PAYROLL NORTHWIND,,2480.12\n"
        let newer = header + "2026-11-03,CORNER GROCER,61.00,\n2026-11-14,PAYROLL NORTHWIND,,2480.12\n2026-12-01,RENT MAPLE COURT,1650.00,\n"
        for files in [[("older.csv", older), ("newer.csv", newer)], [("newer.csv", newer), ("older.csv", older)]] {
            var draft = SetupDraft()
            draft.drops = files.map { SetupDraft.Drop(fileName: $0.0, text: $0.1) }
            let built = draft.build(on: base(), today: today)
            expect(built.accounts.map(\.transactions) == [5] && built.files[1].apart == false, "\(files.map(\.0)): \(built.accounts.map(\.transactions))")
        }
    }

    /// A file taken as its own account is read by its own layout or not at all: never by another account's,
    /// which would take a card's purchases for money in.
    func ownLayoutOrNone() {
        let bank = "Date,Date Processed,Description,Amount\n04 Dec 2026,04 Dec 2026,CORNER GROCER,-54.20\n01 Dec 2026,01 Dec 2026,RENT MAPLE COURT,\"-1,650.00\"\n27 Nov 2026,27 Nov 2026,PAYROLL NORTHWIND,\"2,480.12\"\n"
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "bank.csv", text: bank), SetupDraft.Drop(fileName: "card.csv", text: CSVChecks().purchasesPositive)]
        let built = draft.build(on: base(), today: today)
        expect(built.files[0].problem == nil && built.accounts.count == 1, "\(built.files[0].problem ?? "")")
        expect(built.files[1].problem != nil && built.files[1].apart == true && built.files[1].alongside == built.accounts.first?.id && built.files[1].added == 0)
        expect(built.data.transactions.count == 3)
        // It can still be said to be more of the account it's laid out like.
        draft.drops[1].apart = false
        let joined = draft.build(on: base(), today: today)
        expect(joined.files[1].problem == nil && joined.accounts.map(\.transactions) == [6])
    }

    /// A file goes with the account whose balance it carries on from, even when it starts on the account's last day.
    func carriesOnFromTheBalance() {
        // It starts on the account's last day with no row in common, so nothing but the balance ties it to the account.
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: CSVChecks().chequingNoHeader),
                       SetupDraft.Drop(fileName: "later.csv", text: "12/04/2026,PHARMACY,20.00,,1588.63\n12/09/2026,COFFEE SHOP,4.50,,1584.13\n")]
        let carried = draft.build(on: base(), today: Day(2026, 12, 10))
        expect(carried.accounts.map(\.transactions) == [7] && carried.files[1].apart == false && carried.files[1].duplicates == 0, "\(carried.files[1])")
        expect(carried.accounts.map(\.balance) == [158_413])

        // The same balances on days the account already covers are a coincidence.
        draft.drops[1].text = "11/20/2026,PHARMACY,20.00,,1588.63\n12/03/2026,COFFEE SHOP,4.50,,1584.13\n"
        let earlier = draft.build(on: base(), today: Day(2026, 12, 10))
        expect(earlier.accounts.map(\.transactions) == [5, 2] && earlier.files[1].apart == true, "\(earlier.files[1])")
    }

    /// With two accounts a file could be more of, it goes with the one it has most in common with, and the first
    /// when they're as likely. Days alone don't say which of two it is.
    func whichOfTwoAccounts() {
        let header = "Date,Description,Withdrawals,Deposits\n"
        let shared = "2026-10-14,PAYROLL NORTHWIND,,2480.12\n"
        func build(_ drops: [(text: String, apart: Bool?)]) -> SetupDraft.Built {
            var draft = SetupDraft()
            draft.drops = drops.enumerated().map { SetupDraft.Drop(fileName: "\($0.offset).csv", text: $0.element.text, apart: $0.element.apart) }
            return draft.build(on: base(), today: today)
        }
        let first = header + "2026-10-03,CORNER GROCER,54.20,\n" + shared
        let second = header + shared + "2026-10-20,CITY HYDRO,96.10,\n"

        // One row in common with the first, two with the second.
        let more = build([(first, nil), (second, true), (second + "2026-10-25,BOOK NOOK,18.40,\n", nil)])
        expect(more.accounts.map(\.transactions) == [2, 3] && more.files[2].apart == false && more.files[2].alongside == more.accounts[1].id, "\(more.files[2])")

        // As many with each: the first.
        let tied = build([(first, nil), (first, true), (first + "2026-10-25,BOOK NOOK,18.40,\n", nil)])
        expect(tied.accounts.map(\.transactions) == [3, 2] && tied.files[2].alongside == tied.accounts[0].id, "\(tied.files[2])")

        // Later than both, with nothing in common with either: an account of its own, offered to the first.
        let neither = build([(first, nil), (second, true), (header + "2026-11-03,CORNER GROCER,61.00,\n", nil)])
        expect(neither.accounts.map(\.transactions) == [2, 2, 1] && neither.files[2].apart == true && neither.files[2].alongside == neither.accounts[0].id, "\(neither.files[2])")

        // It carries on from the first's balance, but one of its rows is already in the second.
        let pharmacy = "12/04/2026,PHARMACY,20.00,,1588.63\n"
        let row = build([(CSVChecks().chequingNoHeader, nil), ("11/24/2026,IRON GYM,42.00,,1608.63\n" + pharmacy, true), (pharmacy + "12/05/2026,COFFEE SHOP,4.50,,1584.13\n", nil)])
        expect(row.accounts.map(\.transactions) == [5, 3] && row.files[2].duplicates == 1, "\(row.files[2])")
    }

    /// An account made from a file taken as its own keeps the layout worked out for that file. When the layout
    /// can't be worked out, the file says so and isn't read.
    func layoutOfItsOwn() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: CSVChecks().chequingNoHeader), SetupDraft.Drop(fileName: "card.csv", text: CSVChecks().cardNoHeader)]
        let two = draft.build(on: base(), today: today)
        let chequing = CSVMapping.guess(CSVChecks().chequingNoHeader)?.mapping, card = CSVMapping.guess(CSVChecks().cardNoHeader)?.mapping
        expect(two.files[1].apart == true && chequing != nil && card != nil && chequing != card)
        expect(two.data.accounts.map(\.csvMapping) == [chequing, card], "\(two.data.accounts.map(\.csvMapping))")

        // Only cheques, each described by its number: no column of words, so there's nothing to guess from. The
        // chequing account's layout reads it.
        let header = "Date,Description,Withdrawals,Deposits\n"
        let cheques = header + "2026-12-02,0412,350.00,\n2026-12-03,0413,80.00,\n"
        expect(CSVMapping.guess(cheques) == nil)
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: header + "2026-12-01,RENT MAPLE COURT,1650.00,\n2026-12-04,PAYROLL NORTHWIND,,2480.12\n"),
                       SetupDraft.Drop(fileName: "cheques.csv", text: cheques)]
        let refused = draft.build(on: base(), today: today)
        expect(refused.files[1].problem?.contains("which column is which") == true && refused.files[1].added == 0 && refused.accounts.count == 1, "\(refused.files[1])")
        // It can still be added to the account it's laid out like.
        expect(refused.files[1].apart == true && refused.files[1].alongside == refused.accounts.first?.id)
        draft.drops[1].apart = false
        let joined = draft.build(on: base(), today: today)
        expect(joined.files[1].problem == nil && joined.accounts.map(\.transactions) == [4])
    }

    /// A file that names its account isn't compared with one whose layout happens to read it too.
    func namedByItsFile() {
        let text = "Date,Description,Amount,Card\n2026-12-01,CORNER GROCER,-54.20,4500********5560\n2026-12-03,FUEL STOP,-61.75,4500********5560\n2026-12-04,PAYMENT THANK YOU,500.00,4500********5560\n"
        guard let names = CSVMapping.guess(text)?.mapping else { return expect(false, "no guess") }
        var plain = names
        plain.account = nil
        expect(names.account == 3 && (try? plain.rows(from: text))?.count == 3)
        var everyday = Account(name: "Everyday", kind: .chequing, balance: 0, balanceDate: today)
        everyday.csvMapping = plain
        var visa = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: today, importKey: "5560")
        visa.csvMapping = names
        var data = base()
        data.accounts = [everyday, visa]
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "card.csv", text: text)]
        let built = draft.build(on: data, today: today)
        expect(built.files[0].accounts == [visa.id] && built.files[0].added == 3, "\(built.files[0])")
        expect(built.files[0].apart == nil && built.files[0].alongside == nil, "\(built.files[0])")
    }

    /// A file with its headings and nothing under them says it has no transactions.
    func headingsAndNothingElse() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "nothing.csv", text: "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n")]
        let built = draft.build(on: base(), today: today)
        expect(built.files[0].problem == "There are no transactions in this file." && built.accounts.isEmpty && built.files[0].apart == nil, "\(built.files[0])")
    }

    /// Files with no headings and no account are compared with the accounts other such files made, all of them and
    /// no others.
    func headerlessAmongTheirOwn() {
        let chequing = "2026-12-04,COFFEE SHOP,4.50,\n2026-12-01,PAYROLL NORTHWIND,,2480.12\n"
        let savings = "2026-12-03,INTEREST PAID,,3.10\n2026-11-30,TRANSFER IN,,200.00\n"
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.csv", text: chequing), SetupDraft.Drop(fileName: "savings.csv", text: savings),
                       SetupDraft.Drop(fileName: "savings (1).csv", text: "2026-12-05,TRANSFER IN,,50.00\n" + savings)]
        let three = draft.build(on: base(), today: today)
        expect(three.accounts.map(\.transactions) == [2, 3] && three.files[2].alongside == three.accounts[1].id && three.files[2].duplicates == 2, "\(three.files[2])")
        expect(three.data.accounts.allSatisfy { $0.csvMapping == nil })

        // The account a file with headings made isn't one of them, though the rows are the same.
        draft.drops = [SetupDraft.Drop(fileName: "headings.csv", text: "Date,Description,Withdrawals,Deposits\n" + chequing), SetupDraft.Drop(fileName: "chequing.csv", text: chequing)]
        let apart = draft.build(on: base(), today: today)
        expect(apart.accounts.map(\.transactions) == [2, 2] && apart.files[1].apart == nil && apart.files[1].alongside == nil, "\(apart.files[1])")
    }

    /// An account its statements name is the same account whichever of its files is taken out, and keeps what
    /// the person changed about it.
    func namedAccountsKeepTheirChanges() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "june to december.qfx", text: chequing()), SetupDraft.Drop(fileName: "again.qfx", text: chequing())]
        let first = draft.build(on: base(), today: today)
        expect(first.accounts.count == 1 && first.accounts[0].files.count == 2)
        guard let account = first.accounts.first else { return }
        draft.edits[account.key] = SetupDraft.Edit(name: "Everyday")
        draft.drops.removeFirst()
        let after = draft.build(on: base(), today: today)
        expect(after.accounts.map(\.id) == [account.id] && after.accounts[0].name == "Everyday" && after.accounts[0].key == account.key)
    }

    /// The bank's balance counts whichever of an account's files it's in, and a typed one only stands in until
    /// there is one.
    func balanceFromAnyFile() {
        let newer = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\"\n\"100-CHQ-7\",12/03/2026,\"FUEL STOP\",\"\",61.75,\n\"100-CHQ-7\",12/02/2026,\"CORNER GROCER\",\"\",54.20,\n"
        let older = "\"FullAccount\",Date,\"Description\",\"ChequeNumber\",\"DebitAmount\",\"CreditAmount\",\"Balance\"\n\"100-CHQ-7\",11/27/2026,\"PAYROLL NORTHWIND\",\"\",,2480.12,3000.00\n\"100-CHQ-7\",11/20/2026,\"RENT MAPLE COURT\",\"\",1650.00,,519.88\n"
        for files in [[("newer.csv", newer), ("older.csv", older)], [("older.csv", older), ("newer.csv", newer)]] {
            var draft = SetupDraft()
            draft.drops = files.map { SetupDraft.Drop(fileName: $0.0, text: $0.1) }
            let built = draft.build(on: base(), today: today)
            expect(built.accounts.count == 1 && built.accounts[0].hasBalance && built.accounts[0].transactions == 4, "\(files.map(\.0)): \(built.files.map { $0.problem ?? "read" })")
            guard let account = built.data.accounts.first, let made = built.accounts.first else { continue }
            expect(account.balance == 300_000 && account.balanceDate == Day(2026, 11, 27), "\(files.map(\.0)): \(account.balance) as of \(account.balanceDate)")
            expect(ProjectionEngine.currentBalance(account, built.data.transactions, today: today) == 300_000 - 6_175 - 5_420)
            // Typing doesn't change a balance the bank gave.
            draft.edits[made.key] = SetupDraft.Edit(balance: 5)
            expect(draft.build(on: base(), today: today).accounts[0].balance == 300_000 && !draft.balanceWasTyped(made))
            var copy = built
            expect(!draft.setBalance(made, to: 7, in: &copy, today: today) && copy.data.accounts[0].balance == 300_000)
        }
        // With only the file that has none, the account waits for one.
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "newer.csv", text: newer)]
        expect(draft.build(on: base(), today: today).accounts.map(\.hasBalance) == [false])
    }

    /// What was found in one working-out of the statements is scheduled against the transactions of another:
    /// each working-out makes its transactions afresh.
    func foundThenWorkedOutAgain() {
        var draft = SetupDraft()
        draft.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing())]
        let found = RegularItems.find(in: draft.build(on: base(), today: today).data)
        let again = draft.build(on: base(), today: today)
        expect(Set(found.flatMap(\.transactionIDs)).isDisjoint(with: again.data.transactions.map(\.id)) && !found.isEmpty)
        let kept = found.filter { $0.name != "Prairie Mobile" }
        let data = SetupDraft.finish(again, keeping: kept, starter: [])
        expect(data.rules.map(\.name) == kept.map(\.name), "\(data.rules.map(\.name))")
        expect(data.transactions.filter { $0.ruleID != nil }.count == kept.reduce(0) { $0 + $1.timesSeen })
    }

    /// What the person ticked or unticked stays with the item it was for when what repeats is found again. Of
    /// two subscriptions alike, the one left when an assistant schedules the other takes the other's id: a tick
    /// that went by id would pass to the wrong one.
    func ticksFollowTheirItems() {
        var book = RegularItemChecks.Book()
        for _ in 1...2 { book.monthly(book.visa, "CLOUD DRIVE", -9.99, day: 9, months: 5...11) }
        book.monthly(book.chequing, "RENT PAYMENT MAPLE COURT", -1_500.00, day: 1, months: 6...12)
        var d = book.data
        let old = RegularItems.find(in: d)
        let twins = old.filter { $0.name.lowercased().hasPrefix("cloud") }
        guard twins.count == 2, let rent = old.first(where: { $0.name.lowercased().hasPrefix("rent") }) else { return expect(false, "\(old.map(\.name))") }
        // The second of the two and the rent are unticked; then the first is scheduled from outside.
        let chosen = [twins[1].id: false, rent.id: false]
        d.schedule(twins[0])
        let new = RegularItems.find(in: d)
        guard new.count == 2, let left = new.first(where: { $0.name.lowercased().hasPrefix("cloud") }) else { return expect(false, "\(new.map(\.name))") }
        expect(left.id == twins[0].id && Set(left.transactionIDs) == Set(twins[1].transactionIDs), "the one left has the other's id and its own transactions")
        let carried = SetupDraft.choices(chosen, from: old, to: new, in: d)
        expect(carried == [left.id: false, rent.id: false], "\(carried)")
        // So nothing more is scheduled when the setup finishes, though both are seen often enough to be sure.
        var draft = SetupDraft()
        let kept = new.filter { carried[$0.id] ?? $0.isSure }
        expect(kept.isEmpty && SetupDraft.finish(draft.build(on: d, today: today), keeping: kept, starter: []).rules.count == 1)
        // A choice made for the one that's scheduled now goes with it: the one left doesn't inherit it.
        expect(SetupDraft.choices([twins[0].id: false], from: old, to: new, in: d).isEmpty)
        expect(SetupDraft.choices([twins[0].id: true, rent.id: true], from: old, to: new, in: d) == [rent.id: true])
        expect(SetupDraft.choices([:], from: old, to: new, in: d).isEmpty)

        // When the statements are worked out again their transactions are made afresh, and the id is what's left to go by.
        var fresh = SetupDraft()
        fresh.drops = [SetupDraft.Drop(fileName: "chequing.qfx", text: chequing())]
        let first = RegularItems.find(in: fresh.build(on: base(), today: today).data)
        let again = fresh.build(on: base(), today: today)
        let found = RegularItems.find(in: again.data)
        guard let one = first.first else { return expect(false, "nothing found") }
        expect(Set(first.flatMap(\.transactionIDs)).isDisjoint(with: again.data.transactions.map(\.id)))
        expect(SetupDraft.choices([one.id: !one.isSure], from: first, to: found, in: again.data) == [one.id: !one.isSure] && found.contains { $0.id == one.id })
    }

    /// What repeats is ticked by the person on the step that shows it. Something found after they looked (an
    /// assistant added a statement) is new to them, though it would be ticked: it waits to be seen.
    func newFindingsWaitToBeSeen() {
        var book = RegularItemChecks.Book()
        book.monthly(book.chequing, "RENT PAYMENT MAPLE COURT", -1_500.00, day: 1, months: 6...12)
        let old = RegularItems.find(in: book.data)
        var review = SetupDraft.Review()
        guard old.count == 1 else { return expect(false, "\(old.map(\.name))") }
        expect(review.unseen(among: old).count == 1 && review.isOn(old[0]), "found, sure, and not yet looked at")
        review.see(old)
        review.toggle(old[0])
        expect(review.unseen(among: old).isEmpty && !review.isOn(old[0]))

        // Another statement comes in: pay, which is sure and so ticked without anyone ticking it.
        book.monthly(book.chequing, "PAYROLL HARBOUR DESIGN", 2_100.00, day: 15, months: 6...11)
        let new = RegularItems.find(in: book.data)
        let next = review.carried(from: old, to: new, in: book.data)
        let unseen = next.unseen(among: new)
        expect(new.count == 2 && unseen.count == 1 && unseen.first?.name.lowercased().hasPrefix("payroll") == true, "\(unseen.map(\.name))")
        expect(unseen.first.map { $0.isSure && next.isOn($0) } == true, "it would be kept, which is why it has to be seen")
        // What they'd looked at and unticked stays that way.
        expect(new.first { $0.name.lowercased().hasPrefix("rent") }.map { !next.isOn($0) && !unseen.contains($0) } == true)
        // Ticking or unticking one is having seen it; looking at the list is having seen them all.
        var touched = next
        if let pay = unseen.first { touched.toggle(pay) }
        expect(touched.unseen(among: new).isEmpty)
        var looked = next
        looked.see(new)
        expect(looked.unseen(among: new).isEmpty && looked.chosen == next.chosen)

        // A look follows its item like a tick does: of two alike, the one left is still one they've seen.
        var twins = RegularItemChecks.Book()
        for _ in 1...2 { twins.monthly(twins.visa, "CLOUD DRIVE", -9.99, day: 9, months: 5...11) }
        var d = twins.data
        let both = RegularItems.find(in: d)
        guard both.count == 2 else { return expect(false, "\(both.count)") }
        var seen = SetupDraft.Review()
        seen.see([both[1]])
        d.schedule(both[0])
        let left = RegularItems.find(in: d)
        expect(seen.carried(from: both, to: left, in: d).unseen(among: left).isEmpty)
        var other = SetupDraft.Review()
        other.see([both[0]])
        expect(other.carried(from: both, to: left, in: d).unseen(among: left).count == 1, "seeing the one that's gone isn't seeing the one that's left")
    }

    /// A new name or a typed balance is taken into what's been worked out, and comes to what working it all
    /// out again would.
    func changedInPlace() {
        var draft = SetupDraft()
        let csv = "Date,Description,Withdrawals,Deposits\n2026-11-03,CORNER GROCER,54.20,\n2026-11-14,PAYROLL NORTHWIND,,2480.12\n"
        draft.drops = [SetupDraft.Drop(fileName: "everyday.csv", text: csv)]
        var built = draft.build(on: base(), today: today)
        guard let account = built.accounts.first else { return expect(false, "no account") }
        draft.rename(account, to: "Everyday", in: &built)
        expect(draft.setBalance(account, to: 91_240, in: &built, today: today))
        let fresh = draft.build(on: base(), today: today)
        expect(built.accounts.map(\.name) == ["Everyday"] && built.accounts.map(\.name) == fresh.accounts.map(\.name) && built.accounts.map(\.balance) == fresh.accounts.map(\.balance))
        expect(built.data.accounts.map(\.name) == fresh.data.accounts.map(\.name) && built.data.accounts.map(\.balance) == [91_240]
               && built.data.accounts.map(\.balanceDate) == fresh.data.accounts.map(\.balanceDate) && draft.balanceWasTyped(built.accounts[0]))
    }

    /// The account a new profile starts with is only left out while nothing uses it.
    func starterInUse() {
        var data = Seed.blank(today: today)
        guard let starter = data.accounts.first else { return expect(false, "no starter") }
        expect(data.isUntouched(starter.id) && !data.isUntouched(UUID()))
        data.rules.append(RecurringRule(name: "City Hydro", direction: .expense, amount: .fixed(9_600),
                                        schedule: Schedule(.monthly(.day(12)), start: today), accountID: starter.id))
        expect(!data.isUntouched(starter.id))
        var held = Seed.blank(today: today)
        held.accounts[0].balance = 100
        expect(!held.isUntouched(held.accounts[0].id))
    }

    /// The first forecast sees the account as it is: money arriving from another account moves its line, a card
    /// owes what it owes now, and what's in it today counts what's come since its balance.
    func forecastAsTheAccountSeesIt() {
        var data = base()
        let chequing = Account(name: "Everyday", kind: .chequing, balance: 100_000, balanceDate: Day(2026, 12, 1))
        let savings = Account(name: "Rainy day", kind: .savings, balance: 500_000, balanceDate: Day(2026, 12, 1))
        let card = Account(name: "Rewards Visa", kind: .creditCard, balance: 0, balanceDate: Day(2026, 12, 1))
        let paid = Account(name: "Store card", kind: .creditCard, balance: -20_000, balanceDate: Day(2026, 11, 20))
        data.accounts = [chequing, savings, card, paid]
        data.transactions = [Transaction(accountID: chequing.id, date: Day(2026, 12, 3), payee: "Corner Grocer", amount: -5_420),
                             Transaction(accountID: card.id, date: Day(2026, 12, 4), payee: "Book Nook", amount: -1_840),
                             Transaction(accountID: paid.id, date: Day(2026, 11, 28), payee: "Payment", amount: 20_000)]
        data.rules = [RecurringRule(name: "Top up", direction: .transfer, amount: .fixed(30_000),
                                    schedule: Schedule(.monthly(.day(20)), start: today), accountID: savings.id, toAccountID: chequing.id)]
        guard let forecast = FirstForecast.make(data, today: today) else { return expect(false, "no forecast") }
        expect(forecast.account.id == chequing.id && !forecast.isFlat && forecast.nextPay == nil && forecast.goingOut == 0)
        expect(forecast.days.last?.balance == 100_000 - 5_420 + 30_000, "\(forecast.days.last?.balance ?? 0)")
        expect(forecast.current == 94_580 && forecast.movedSince)
        expect(forecast.unpaidCards == ["Rewards Visa"], "\(forecast.unpaidCards)")
    }
}

extension SetupChecks: CheckList {
    static var checks: [Check] {
        [
            ("province", { SetupChecks().province() }),
            ("statementsBecomeAccounts", { SetupChecks().statementsBecomeAccounts() }),
            ("filesThatAreNotRead", { SetupChecks().filesThatAreNotRead() }),
            ("filesThatNameNoAccount", { SetupChecks().filesThatNameNoAccount() }),
            ("accountsByHand", { SetupChecks().accountsByHand() }),
            ("balanceTypedIn", { SetupChecks().balanceTypedIn() }),
            ("throughToTheForecast", { SetupChecks().throughToTheForecast() }),
            ("cardsAsked", { SetupChecks().cardsAsked() }),
            ("likelyDay", { SetupChecks().likelyDay() }),
            ("firstDownloadLater", { SetupChecks().firstDownloadLater() }),
            ("nextSteps", { SetupChecks().nextSteps() }),
            ("headerlessWithoutAnAccount", { SetupChecks().headerlessWithoutAnAccount() }),
            ("eitherFileFirst", { SetupChecks().eitherFileFirst() }),
            ("ownLayoutOrNone", { SetupChecks().ownLayoutOrNone() }),
            ("carriesOnFromTheBalance", { SetupChecks().carriesOnFromTheBalance() }),
            ("whichOfTwoAccounts", { SetupChecks().whichOfTwoAccounts() }),
            ("layoutOfItsOwn", { SetupChecks().layoutOfItsOwn() }),
            ("namedByItsFile", { SetupChecks().namedByItsFile() }),
            ("headingsAndNothingElse", { SetupChecks().headingsAndNothingElse() }),
            ("headerlessAmongTheirOwn", { SetupChecks().headerlessAmongTheirOwn() }),
            ("namedAccountsKeepTheirChanges", { SetupChecks().namedAccountsKeepTheirChanges() }),
            ("balanceFromAnyFile", { SetupChecks().balanceFromAnyFile() }),
            ("foundThenWorkedOutAgain", { SetupChecks().foundThenWorkedOutAgain() }),
            ("ticksFollowTheirItems", { SetupChecks().ticksFollowTheirItems() }),
            ("newFindingsWaitToBeSeen", { SetupChecks().newFindingsWaitToBeSeen() }),
            ("changedInPlace", { SetupChecks().changedInPlace() }),
            ("starterInUse", { SetupChecks().starterInUse() }),
            ("forecastAsTheAccountSeesIt", { SetupChecks().forecastAsTheAccountSeesIt() }),
        ]
    }
}
