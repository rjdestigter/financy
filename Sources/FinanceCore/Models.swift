import Foundation

/// Money in cents. Integers keep every sum exact.
public typealias Cents = Int

public enum Money {
    public static func cents(_ dollars: Double) -> Cents { Int((dollars * 100).rounded()) }

    /// The most a figure from outside the app (an assistant's arguments, a receipt or bill file) may be, either way:
    /// far past any household's, and far short of where cents stop fitting in an `Int`.
    public static let largestDollars: Double = 1_000_000_000

    /// Dollars to cents for a figure from outside the app: nil when it isn't a number or is past `largestDollars`,
    /// where `cents` would stop the app.
    public static func cents(checking dollars: Double) -> Cents? {
        guard dollars.isFinite, abs(dollars) <= largestDollars else { return nil }
        return Int((dollars * 100).rounded())
    }

    /// Whether cents from outside the app (the phone's requests) are within `largestDollars`, either way.
    public static func isWithinLargest(_ cents: Cents) -> Bool { cents.magnitude <= Money.cents(largestDollars).magnitude }

    /// "$1,234.56" or "−$1,234.56"
    public static func format(_ c: Cents, sign: Bool = false, decimals: Bool = true) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = decimals ? 2 : 0
        f.maximumFractionDigits = decimals ? 2 : 0
        let body = f.string(from: NSNumber(value: Double(abs(c)) / 100)) ?? "0"
        if c < 0 { return "−$" + body }
        return (sign && c > 0 ? "+$" : "$") + body
    }

    /// "$27.7k" and "$1.27M" style for headline numbers.
    public static func compact(_ c: Cents) -> String {
        let d = Double(abs(c)) / 100
        let s: String
        if d >= 999_950 {
            var m = String(format: "%.2f", d / 1_000_000)
            while m.hasSuffix("0") { m.removeLast() }
            if m.hasSuffix(".") { m.removeLast() }
            s = "$" + m + "M"
        } else if d >= 1000 { s = String(format: "$%.1fk", d / 1000).replacingOccurrences(of: ".0k", with: "k") }
        else { s = String(format: "$%.0f", d) }
        return c < 0 ? "−" + s : s
    }

    /// Parses "$1,234.56", "-1234.56", "(12.00)", "−$5", whatever the Mac's format: for files. A field the person
    /// types in uses `FieldNumber`.
    public static func parse(_ s: String) -> Cents? {
        var t = s.trimmingCharacters(in: .whitespaces)
        var negative = false
        if t.hasPrefix("(") && t.hasSuffix(")") { negative = true; t = String(t.dropFirst().dropLast()) }
        if t.hasPrefix("-") || t.hasPrefix("−") { negative = true; t = String(t.dropFirst()) }
        t = t.replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: "")
        guard !t.isEmpty, let v = Double(t) else { return nil }
        return cents(negative ? -v : v)
    }
}

// MARK: - Accounts and transactions

public enum AccountKind: String, Codable, CaseIterable, Sendable {
    case chequing, savings, cash, creditCard, mortgage, loan, investment, asset

    /// Counted as money on hand (investments aren't).
    public var isCash: Bool { self == .chequing || self == .savings || self == .cash }
    /// Can earn a rate in the forecast.
    public var earns: Bool { self == .savings || self == .investment }
    public var isDebt: Bool { self == .creditCard || self == .mortgage || self == .loan }
    /// Something you own, like your home: its value is set by hand and changes by an expected yearly rate.
    public var isAsset: Bool { self == .asset }
    /// Worth what you say it is: no statements to import, value updated by hand.
    public var isValuedByHand: Bool { self == .investment || self == .asset }
    /// Has a yearly rate in the forecast: interest, an expected return, or a change in value.
    public var hasRate: Bool { earns || self == .asset }
    /// Has conservative and optimistic rates beside the expected one: investment returns and what a home is worth
    /// swing both ways. A savings account earns its own rate whichever forecast you choose.
    public var hasScenarioRates: Bool { self == .investment || self == .asset }
    public var label: String {
        switch self {
        case .chequing: "Chequing"
        case .savings: "Savings"
        case .cash: "Cash"
        case .creditCard: "Credit card"
        case .mortgage: "Mortgage"
        case .loan: "Loan"
        case .investment: "Investment"
        case .asset: "Home or other asset"
        }
    }
}

/// Tax registration of a savings or investment account.
public enum Registration: String, Codable, CaseIterable, Sendable {
    case tfsa, rrsp, rrif, fhsa, lira, lif
    public var label: String { rawValue.uppercased() }

    /// What it is, in a few words.
    public var meaning: String {
        switch self {
        case .tfsa: "Tax-Free Savings Account"
        case .rrsp: "Registered Retirement Savings Plan"
        case .rrif: "Registered Retirement Income Fund"
        case .fhsa: "First Home Savings Account"
        case .lira: "Locked-In Retirement Account"
        case .lif: "Life Income Fund"
        }
    }

    /// Withdrawals are income, all of them, and the bank holds back tax from them: everything but a TFSA. (An FHSA's
    /// are tax-free when they buy a first home; the forecast doesn't know when that is, so it counts them as income.)
    public var taxedWithdrawals: Bool { self != .tfsa }

    /// Locked in until it's moved to a LIF: the forecast takes nothing out of it.
    public var isLockedIn: Bool { self == .lira }

    /// At most a yearly maximum can come out: a LIF's.
    public var hasMaximum: Bool { self == .lif }

    /// Withdrawals count as pension income from 65, for the pension income amount: a RRIF's and a LIF's, and an
    /// RRSP's as they would once it's a RRIF.
    public var isPensionIncome: Bool { [.rrsp, .rrif, .lif].contains(self) }
}

/// Whose an account or an income is, for whose tax return what comes out of it goes on, once the retirement plan has
/// a partner. Nil is yours.
public enum Owner: String, Codable, CaseIterable, Sendable {
    case you, partner, joint
}

/// How a credit card gets paid, which decides when card spending leaves the bank account.
public enum CardHabit: Codable, Hashable, Sendable {
    /// Each charge is paid off a few days later.
    case payAsYouGo(lagDays: Int)
    /// The statement balance is paid in full on the due date.
    case statementInFull(statementDay: Int, dueDay: Int)

    public var label: String {
        switch self {
        case .payAsYouGo(let d): "Pay each purchase within \(d) days"
        case .statementInFull(_, let due): "Pay the statement in full on the \(Ordinal.of(due))"
        }
    }
}

public struct Account: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: AccountKind
    /// Balance as of `balanceDate`, after that day's transactions. Debts are negative.
    public var balance: Cents
    public var balanceDate: Day
    /// When the balance was last set (by hand or from a statement). Entries typed in after this
    /// count toward the balance even when they're dated on or before `balanceDate`.
    public var balanceSetAt: Date?
    public var lowBalanceAlert: Cents?
    public var cardHabit: CardHabit? {
        didSet { movedCardPayments = CardPaymentMove.kept(movedCardPayments, from: oldValue, to: cardHabit) }
    }
    /// Card payments you moved to another day, just that once. An older app drops this and pays them on their usual day.
    public fileprivate(set) var movedCardPayments: [CardPaymentMove]? = nil
    /// Which account pays this card or loan.
    public var paidFrom: UUID?
    /// Text that identifies this account in bank exports (e.g. "12345678-loan-1" or "1234").
    public var importKey: String?
    /// The last four digits of other cards that pay from this account: a second card, or the number a phone wallet
    /// reports for a card. A receipt's card picks the account by these and the import key (`cardEndings`).
    public var cardNumbers: [String]? = nil
    /// How this account's bank lays out its CSV statements, once that's been worked out for one file. The next
    /// file laid out the same way is read with it.
    public var csvMapping: CSVMapping? = nil
    public var includeInCash: Bool
    /// Annual interest rate as a fraction (0.0275 = 2.75%). Worked out on each day's balance, paid monthly.
    public var interestRate: Double?
    /// TFSA, RRSP and the rest; nil for a regular account. Sets how the retirement plan taxes what comes out.
    public var registration: Registration?
    /// Whose it is, once the retirement plan has a partner: what comes out goes on their return. A registered account
    /// is one person's; a joint one outside a plan is split in half. Nil is yours.
    public var owner: Owner? = nil
    /// Whose return what comes out goes on: `owner`, except that a registered account is one person's, so a joint
    /// mark left on one counts as yours.
    public var holder: Owner? { registration != nil && owner == .joint ? .you : owner }
    /// The Wealthsimple account this one is kept up to date from.
    public var wealthsimpleID: String? = nil
    /// Yearly rates for the conservative and optimistic forecasts; nil works them out from `interestRate`.
    public var interestRateLow: Double? = nil
    public var interestRateHigh: Double? = nil
    /// Made with no balance of its own (an assistant's `add_account`, for an account with no statement to hand): it
    /// shows zero until its first statement or download gives it one, whatever day that's as of. Nil once it has
    /// one, and for every other account.
    public var waitingForBalance: Bool? = nil
    /// The bank's page this account's statements are downloaded from, as typed in. Opened in the browser only, and
    /// read through `downloadURL`, which keeps only https links.
    public var downloadPage: String? = nil

    public init(id: UUID = UUID(), name: String, kind: AccountKind, balance: Cents, balanceDate: Day,
                lowBalanceAlert: Cents? = nil, cardHabit: CardHabit? = nil, paidFrom: UUID? = nil,
                importKey: String? = nil, includeInCash: Bool = true) {
        self.id = id; self.name = name; self.kind = kind; self.balance = balance; self.balanceDate = balanceDate
        self.lowBalanceAlert = lowBalanceAlert; self.cardHabit = cardHabit; self.paidFrom = paidFrom
        self.importKey = importKey; self.includeInCash = includeInCash
    }
}

/// One card payment you moved to another day, saved flat so a key this version doesn't know is ignored rather than
/// unreadable: a statement by its closing day, or a pay-as-you-go charge by its item and scheduled date.
public struct CardPaymentMove: Codable, Hashable, Sendable {
    public var statement: Day?
    public var rule: UUID?
    public var charge: Day?
    /// The day it's paid instead, as picked, with no move off a weekend or holiday.
    public var to: Day

    public init(_ key: CardPaymentKey, to: Day) {
        switch key {
        case .statement(let s): statement = s
        case .charge(let r, let d): rule = r; charge = d
        }
        self.to = to
    }

    /// Which payment it moves; nil for one saved with neither key, or with both.
    public var key: CardPaymentKey? {
        switch (statement, rule, charge) {
        case (let s?, nil, nil): .statement(closing: s)
        case (nil, let r?, let d?): .charge(rule: r, nominal: d)
        default: nil
        }
    }
}

/// Which card payment: the one for a statement, by its closing day, or the one covering a scheduled item's charge, by
/// the item and the charge's scheduled date. Neither changes as the day it's paid or its amount does.
public enum CardPaymentKey: Hashable, Sendable {
    case statement(closing: Day)
    case charge(rule: UUID, nominal: Day)
}

public struct Transaction: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var date: Day
    public var payee: String
    /// Positive = money in, negative = money out.
    public var amount: Cents
    public var categoryID: UUID?
    /// Set when this is one side of a move between your own accounts.
    public var isTransfer: Bool
    /// The recurring rule this transaction fulfilled, if any. Changed only through the writer below.
    public fileprivate(set) var ruleID: UUID?
    /// The scheduled date of the occurrence it fulfilled.
    public fileprivate(set) var fulfills: Day?
    public var memo: String
    /// Bank-reported balance after this transaction, when the export has one.
    public var bankBalance: Cents?
    /// Original currency text, e.g. "€9.99".
    public var foreignAmount: String?
    public var needsReview: Bool
    /// Stable fingerprint so re-importing the same file adds nothing. Nil for entries typed in by hand.
    public var importHash: String?
    /// When it was typed in. It counts toward the balance until a newer balance is set.
    public var recordedAt: Date?
    /// Links the two sides of a transfer typed in by hand.
    public var pairID: UUID?
    /// What it was made up of, e.g. the lines of a receipt or a utility bill. Anything the lines don't
    /// cover stays under `categoryID`.
    public var lines: [LineItem]? = nil
    /// The receipt its lines came from. When that receipt is removed, another receipt can split it again.
    public var receiptID: UUID? = nil
    /// What the bank file or statement called it, exactly as given, set on import and never changed after. Nil for
    /// entries typed in by hand and those imported before it was kept. `AppData.bankWords(of:)` reads it.
    public fileprivate(set) var bankDescription: String? = nil
    /// True while a payee rule's filing of an import waits for a look on To review; nil once looked at, and for
    /// everything else, so older files and older apps read it as looked at. Changed only through the writers below.
    public fileprivate(set) var awaitingReview: Bool? = nil

    /// Typed in by hand rather than imported.
    public var isManual: Bool { importHash == nil }
    public var isSplit: Bool { !(lines ?? []).isEmpty }

    /// Signed amount for a line, in the transaction's direction.
    public func signed(_ line: LineItem) -> Cents { amount < 0 ? -line.amount : line.amount }

    /// What the lines don't cover, signed like `amount`.
    public var unassigned: Cents { amount - (lines ?? []).reduce(0) { $0 + signed($1) } }

    /// Where the money went: each line under its category (or the transaction's when it has none),
    /// and anything left over under the transaction's category. Signed like `amount`.
    public var allocations: [(categoryID: UUID?, amount: Cents, line: LineItem?)] {
        var out = (lines ?? []).map { (categoryID: $0.categoryID ?? categoryID, amount: signed($0), line: Optional($0)) }
        let rest = unassigned
        if rest != 0 || out.isEmpty { out.append((categoryID: categoryID, amount: rest, line: nil)) }
        return out
    }

    /// Filed: it has a category, or every line has one and they cover the whole amount.
    public var isFiled: Bool {
        if isTransfer || categoryID != nil { return true }
        return isSplit && unassigned == 0 && (lines ?? []).allSatisfy { $0.categoryID != nil }
    }

    public init(id: UUID = UUID(), accountID: UUID, date: Day, payee: String, amount: Cents,
                categoryID: UUID? = nil, isTransfer: Bool = false, ruleID: UUID? = nil, fulfills: Day? = nil,
                memo: String = "", bankBalance: Cents? = nil, foreignAmount: String? = nil,
                needsReview: Bool = false, importHash: String? = nil, bankDescription: String? = nil) {
        self.id = id; self.accountID = accountID; self.date = date; self.payee = payee; self.amount = amount
        self.categoryID = categoryID; self.isTransfer = isTransfer; self.ruleID = ruleID; self.fulfills = fulfills
        self.memo = memo; self.bankBalance = bankBalance; self.foreignAmount = foreignAmount
        self.needsReview = needsReview; self.importHash = importHash; self.bankDescription = bankDescription
    }
}

/// One line of a transaction: an item on a receipt, a charge on a bill.
public struct LineItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Positive; it goes the same way as the transaction (money out for a purchase).
    public var amount: Cents
    /// Nil: filed under the transaction's category.
    public var categoryID: UUID?
    /// How much, e.g. 640 for 640 kWh or 2 for two cartons.
    public var quantity: Double?
    /// e.g. "kWh", "GJ", "kg".
    public var unit: String?
    /// The line of a bill template this is, for a utility bill.
    public var billLineID: UUID? = nil
    /// The catalogue item it is, e.g. "Milk 2% 4L" (`Catalog.swift`).
    public var itemID: UUID? = nil

    public init(id: UUID = UUID(), name: String, amount: Cents, categoryID: UUID? = nil,
                quantity: Double? = nil, unit: String? = nil, billLineID: UUID? = nil, itemID: UUID? = nil) {
        self.id = id; self.name = name; self.amount = amount; self.categoryID = categoryID
        self.quantity = quantity; self.unit = unit; self.billLineID = billLineID; self.itemID = itemID
    }

    /// e.g. "640 kWh", or nil.
    public var quantityText: String? {
        guard let q = quantity else { return nil }
        let n = q.formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
        let u = (unit ?? "").trimmingCharacters(in: .whitespaces)
        return u.isEmpty ? n : "\(n) \(u)"
    }

    /// Price per unit, e.g. 18.2¢ per kWh, when there's a quantity.
    public var unitPrice: Double? {
        guard let q = quantity, q > 0 else { return nil }
        return Double(amount) / q
    }
}

// MARK: - Categories and budget

public struct Category: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Name of the top-level category this sits under (its own name at the top). Kept up to date by
    /// `AppData.normalizeCategories()`; the tree itself is `parentID`.
    public var group: String
    /// Planned spending per month for this category itself, positive. Categories inside it add their own.
    public var monthlyBudget: Cents
    /// Annual or irregular costs: budgeted as a yearly amount set aside monthly. Set on the top level, inherited.
    public var isIrregular: Bool
    /// Set on the top level, inherited.
    public var isIncome: Bool
    /// Colour key for the dot shown next to items. Set on the top level, inherited.
    public var colorKey: String
    /// The category this one sits inside; nil at the top level. At most three levels deep.
    public var parentID: UUID? = nil
    /// Hidden from menus and the budget, but kept so past transactions still show it.
    public var archived: Bool? = nil
    /// What the app itself files under this category, so renaming it doesn't break anything.
    public var role: CategoryRole? = nil
    /// Where the Budget shows it, when you've moved it: otherwise worked out (`AppData.budgetKind`).
    public var budgetKind: BudgetKind? = nil
    /// The month ("2026-12") `budgetKind` holds from, when the app kept it there for you; earlier months are worked
    /// out. Nil: every month.
    public var budgetKindSince: String? = nil
    /// A different plan for one month, keyed "2026-12", in place of `monthlyBudget`.
    public var monthPlans: [String: Cents]? = nil
    /// `monthlyBudget` applies from this month ("2026-12") on; earlier months use `planHistory`. Nil: every month.
    public var planSince: String? = nil
    /// Plans used before `planSince`, keyed by the month each took effect (`fromTheStart`: from the start).
    public var planHistory: [String: Cents]? = nil
    /// The `planHistory` key of a plan in place from the start, before any month.
    public static let fromTheStart = "0000-00"
    /// For money set aside: the month its pot starts counting from, and what was in it then. With none, the pot counts
    /// from the first month there are transactions, starting empty.
    public var potStart: Day? = nil
    public var potOpening: Cents? = nil

    public var isArchived: Bool { archived == true }

    public init(id: UUID = UUID(), name: String, group: String, monthlyBudget: Cents = 0,
                isIrregular: Bool = false, isIncome: Bool = false, colorKey: String? = nil, parentID: UUID? = nil) {
        self.id = id; self.name = name; self.group = group; self.monthlyBudget = monthlyBudget
        self.isIrregular = isIrregular; self.isIncome = isIncome; self.colorKey = colorKey ?? group
        self.parentID = parentID
    }
}

/// Categories the app files things under by itself.
public enum CategoryRole: String, Codable, Sendable, CaseIterable {
    case mortgage, extraMortgage, interest
    /// The parts of a regular mortgage payment, inside Mortgage.
    case mortgageInterest, mortgagePrincipal, propertyTax
    /// Pay, and what comes off it (pay statements).
    case salary, incomeTax, cpp, ei, rrspContribution, payrollBenefits
    public var defaultName: String {
        switch self {
        case .mortgage: "Mortgage"
        case .extraMortgage: "Extra mortgage payments"
        case .interest: "Interest"
        case .mortgageInterest: "Interest"
        case .mortgagePrincipal: "Principal"
        case .propertyTax: "Property tax"
        case .salary: "Salary"
        case .incomeTax: "Income tax"
        case .cpp: "CPP"
        case .ei: "EI"
        case .rrspContribution: "RRSP"
        case .payrollBenefits: "Benefit premiums"
        }
    }
    /// Found by its name when no category has the role yet (data from before roles). The mortgage parts never are:
    /// they share names with other categories.
    public var matchesByName: Bool { [.mortgage, .extraMortgage, .interest].contains(self) }
}

/// How a top-level category is budgeted.
public enum CategoryKind: String, CaseIterable, Sendable {
    case spending, irregular, income
    public var label: String {
        switch self {
        case .spending: "Monthly spending"
        case .irregular: "Irregular and annual"
        case .income: "Income"
        }
    }
}

// MARK: - Recurring rules

/// Which day in a month.
public enum MonthDay: Codable, Hashable, Sendable {
    case day(Int)            // clamped to the month's length
    case last
    case lastBusinessDay

    public var label: String {
        switch self {
        case .day(let d): Ordinal.of(d)
        case .last: "last day of the month"
        case .lastBusinessDay: "last business day"
        }
    }
}

public enum Recurrence: Codable, Hashable, Sendable {
    case once(Day)
    case monthly(MonthDay)
    case twiceMonthly(MonthDay, MonthDay)
    /// Every `weeks` weeks, counting from `anchor`.
    case weekly(weeks: Int, anchor: Day)
    case yearly(month: Int, MonthDay)
    /// Explicit list of dates (e.g. a few one-off payments).
    case dates([Day])
    /// Every `months` months on `anchor`'s day of the month (the last day, in a shorter month), counting from
    /// `anchor` either way: 3 is quarterly, 6 twice a year. `months` divides a year (2, 3, 4 or 6), so it's paid a whole
    /// number of times a year; yearly is `yearly`. Added in file version 5.
    case everyMonths(months: Int, anchor: Day)

    /// How many times a year, for a regular one.
    public var perYear: Int? {
        switch self {
        case .monthly: 12
        case .twiceMonthly: 24
        case .weekly(let w, _): w > 0 ? 52 / w : nil
        case .yearly: 1
        case .everyMonths(let m, _): m > 0 && 12 % m == 0 ? 12 / m : nil
        case .once, .dates: nil
        }
    }

    /// How many months apart its payments are, for one paid by the month or a number of months: 1 for monthly, 3 for
    /// quarterly, 12 for yearly. Nil for the others.
    public var monthsApart: Int? {
        switch self {
        case .monthly: 1
        case .everyMonths(let m, _): max(1, m)
        case .yearly: 12
        default: nil
        }
    }

    /// Paid once for a term of more than a month (quarterly, twice a year, yearly): insurance, say. Its bill covers
    /// the whole term, and is due when the term starts.
    public var paysForATerm: Bool { (monthsApart ?? 1) > 1 }

    public var label: String {
        switch self {
        case .once(let d): "Once on \(d.medium)"
        case .monthly(let m): "Monthly on the \(m.label)"
        case .twiceMonthly(let a, let b): "Twice a month, the \(a.label) and \(b.label)"
        case .weekly(let w, let a): w == 1 ? "Weekly on \(Day.weekdayNames[a.weekday - 1])" : "Every \(w) weeks on \(Day.weekdayNames[a.weekday - 1])"
        case .yearly(let m, let d): "Yearly on \(Day.monthNames[m - 1]) \(d.label)"
        case .dates(let ds): ds.count == 1 ? "Once on \(ds[0].medium)" : "\(ds.count) dates"
        case .everyMonths(let m, let a):
            switch m {
            case 3: "Quarterly on the \(Ordinal.of(a.day)), from \(a.medium)"
            case 6: "Twice a year on the \(Ordinal.of(a.day)), from \(a.medium)"
            default: "Every \(m) months on the \(Ordinal.of(a.day)), from \(a.medium)"
            }
        }
    }
}

/// What to do when a date lands on a weekend or holiday.
public enum Shift: String, Codable, CaseIterable, Sendable {
    case keep, before, after
    public var label: String {
        switch self {
        case .keep: "Keep the date"
        case .before: "Move to the business day before"
        case .after: "Move to the business day after"
        }
    }
}

/// Which holiday list decides business days for a rule.
public enum CalendarKind: String, Codable, CaseIterable, Sendable {
    case bank, payroll
}

public enum EndRule: Codable, Hashable, Sendable {
    case never
    case on(Day)
    case after(count: Int)
}

public struct Schedule: Codable, Hashable, Sendable {
    public var recurrence: Recurrence
    public var shift: Shift
    public var calendar: CalendarKind
    public var start: Day
    public var end: EndRule

    public init(_ recurrence: Recurrence, shift: Shift = .keep, calendar: CalendarKind = .bank,
                start: Day, end: EndRule = .never) {
        self.recurrence = recurrence; self.shift = shift; self.calendar = calendar; self.start = start; self.end = end
    }
}

extension Schedule {
    /// Happens once, on one date.
    public var isOneTime: Bool { if case .once = recurrence { return true } else { return false } }
    /// The day that places it in a list or on a timeline: the day a one-time item happens, else the day it starts.
    /// A one-time item's `start` is only the earliest it may happen, usually the day it was added.
    public var placedOn: Day { if case .once(let d) = recurrence { return d } else { return start } }
    /// Repeats on a pattern, rather than on dates picked one by one.
    public var repeats: Bool {
        switch recurrence {
        case .once, .dates: false
        default: true
        }
    }
}

/// A month range that wraps around the year, e.g. Nov–Mar.
public struct SeasonPeriod: Codable, Hashable, Sendable {
    public var fromMonth: Int
    public var toMonth: Int
    public var amount: Cents

    public init(_ from: Int, _ to: Int, _ amount: Cents) { fromMonth = from; toMonth = to; self.amount = amount }

    public func contains(month m: Int) -> Bool {
        fromMonth <= toMonth ? (m >= fromMonth && m <= toMonth) : (m >= fromMonth || m <= toMonth)
    }
    public var label: String {
        fromMonth == toMonth ? Day.monthNames[fromMonth - 1] : "\(Day.monthNames[fromMonth - 1])–\(Day.monthNames[toMonth - 1])"
    }
}

public struct AmountStep: Codable, Hashable, Sendable {
    public var from: Day
    public var amount: Cents
    public init(from: Day, amount: Cents) { self.from = from; self.amount = amount }
}

/// How big each occurrence is. Amounts are positive; the rule's direction gives the sign.
/// A recurring amount that grows each year: by inflation, or by a rate of your own.
public struct AmountRise: Codable, Hashable, Sendable {
    /// A year, e.g. 0.03. Nil: inflation, as set in your retirement plan (2.1% unless changed).
    public var rate: Double?
    /// The amount set on the item is in this day's dollars; it goes up each January 1 after.
    public var from: Day
    public init(rate: Double? = nil, from: Day) { self.rate = rate; self.from = from }

    /// How much an amount has grown by `day`.
    public func factor(on day: Day, inflation: Double) -> Double {
        let years = day.year - from.year
        return years > 0 ? pow(1 + (rate ?? inflation), Double(years)) : 1
    }
}

public enum AmountRule: Codable, Hashable, Sendable {
    case fixed(Cents)
    /// Different amounts by month of the year (salary before/after CPP & EI max out, summer water).
    case seasonal([SeasonPeriod])
    /// Changes on given dates (a raise, a new mortgage payment).
    case steps([AmountStep])

    public func amount(on day: Day) -> Cents {
        switch self {
        case .fixed(let c): return c
        case .seasonal(let ps): return ps.first { $0.contains(month: day.month) }?.amount ?? ps.first?.amount ?? 0
        case .steps(let ss): return ss.sorted { $0.from < $1.from }.last { $0.from <= day }?.amount ?? ss.first?.amount ?? 0
        }
    }

    public var typical: Cents {
        switch self {
        case .fixed(let c): c
        case .seasonal(let ps): ps.isEmpty ? 0 : ps.map(\.amount).reduce(0, +) / ps.count
        case .steps(let ss): ss.sorted { $0.from < $1.from }.last?.amount ?? 0
        }
    }

    public var modeLabel: String {
        switch self {
        case .fixed: "Same each time"
        case .seasonal: "By season"
        case .steps: "Changes on a date"
        }
    }
}

public enum Direction: String, Codable, CaseIterable, Sendable {
    case income, expense, transfer
}

public struct RecurringRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var detail: String
    public var direction: Direction
    public var amount: AmountRule
    public var schedule: Schedule
    /// Account the money leaves from (expenses, transfers) or arrives in (income).
    public var accountID: UUID
    /// Destination for transfers.
    public var toAccountID: UUID?
    public var categoryID: UUID?
    /// Lowercased text that identifies this rule in imported descriptions.
    public var matchText: [String]
    /// An allowance for everyday spending (typical weekly groceries, say) rather than a bill. The budget's plan
    /// stands in for it. A bill that isn't the same each time is `amountVaries`, not this.
    public var isEstimate: Bool
    public var isActive: Bool
    public var note: String
    /// Scheduled dates (before any weekend shift) left out of the forecast, one for each payment: a date with two
    /// skipped is here twice.
    public fileprivate(set) var skipped: [Day]?
    /// Payments you moved to another day, just that once. An older app drops this and keeps them on their planned day.
    public fileprivate(set) var moved: [ScheduleMove]? = nil
    /// When set, each occurrence from this day on is recorded as a transaction on the day it's due.
    public var autoRecordFrom: Day? = nil
    /// Scheduled dates (before any weekend shift) already recorded automatically, so one you delete stays deleted.
    public fileprivate(set) var autoRecorded: [Day]? = nil
    /// Stops on the day you retire (from your retirement plan), whatever its own end date says.
    public var endsAtRetirement: Bool? = nil
    /// An expense with no end date that you've said is for life, so the retirement plan stops asking.
    public var runsForLife: Bool? = nil
    /// A transfer with no set amount: on each of its dates it moves what's needed. Into the everyday account, enough to
    /// bring it up to the comfortable amount for the month ahead; out of it, whatever is above that. Only in a plan
    /// whose moves are all scheduled (`AutoMoves.scheduled`), and only when one side is the everyday account.
    public var asNeeded: Bool? = nil
    /// A transfer of everything that's in the account on its date, whatever that comes to (for merging two accounts).
    public var wholeBalance: Bool? = nil
    /// An answer from playing the plan: the as-needed transfers it took over from, with the end each had before, so
    /// changing the answer gives them back (`AppData.replay(from:)`).
    public var tookOver: [TakenOver]? = nil
    /// A bill, pay or transfer that isn't the same each time, so `amount` is only about right and a statement's row is
    /// matched to it roughly. Everything else treats it as the bill it is.
    public var amountVaries: Bool? = nil
    public var recordsAutomatically: Bool { autoRecordFrom != nil }
    /// Whether a transaction needs only to be near the amount to be one of these.
    var matchesRoughly: Bool { if case .fixed = amount { isEstimate || amountVaries == true } else { true } }
    /// How the bill is worked out, for a utility bill (`Bills.swift`).
    public var bill: BillTemplate? = nil
    /// Bills received, oldest first.
    public var bills: [Bill]? = nil
    /// Grows the amount each year (with inflation, say), so a forecast years out isn't stuck at today's prices.
    public var rises: AmountRise? = nil
    /// Whose income it is, once the retirement plan has a partner, for whose return it goes on. Nil is yours.
    public var owner: Owner? = nil
    /// You've said to count it on top of your budget's day-to-day plans ("Keep both" on Scheduled), so Scheduled stops
    /// asking whether the budget should plan it (`BudgetSpending.countedOnTop`). Nil hasn't been answered.
    public var keptWithBudget: Bool? = nil
    /// Has a breakdown with at least one line.
    public var hasBill: Bool { !(bill?.lines ?? []).isEmpty }

    public init(id: UUID = UUID(), name: String, detail: String = "", direction: Direction, amount: AmountRule,
                schedule: Schedule, accountID: UUID, toAccountID: UUID? = nil, categoryID: UUID? = nil,
                matchText: [String] = [], isEstimate: Bool = false, isActive: Bool = true, note: String = "") {
        self.id = id; self.name = name; self.detail = detail; self.direction = direction; self.amount = amount
        self.schedule = schedule; self.accountID = accountID; self.toAccountID = toAccountID
        self.categoryID = categoryID; self.matchText = matchText; self.isEstimate = isEstimate
        self.isActive = isActive; self.note = note
    }

    /// Signed amount for the account the rule belongs to.
    public func signedAmount(on day: Day) -> Cents {
        let a = amount.amount(on: day)
        return direction == .income ? a : -a
    }
}

/// One payment you moved to another day: its scheduled date (before any weekend shift), which stays its identity, and
/// the day it goes out instead, as picked, with no move off a weekend or holiday.
public struct ScheduleMove: Codable, Hashable, Sendable {
    public var from: Day
    public var to: Day
    public init(from: Day, to: Day) { self.from = from; self.to = to }
}

/// A transfer an answer took over from, and the end it had before.
public struct TakenOver: Codable, Hashable, Sendable {
    public var id: UUID
    public var end: EndRule
    public init(id: UUID, end: EndRule) { self.id = id; self.end = end }
}

// MARK: - Import rules

/// "When the description contains (or is exactly) … file it as …".
public struct PayeeRule: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Any of these (case-insensitive) matches: as part of the description, or as all of it when `isWhole`.
    public var contains: [String]
    public var categoryID: UUID?
    public var isTransfer: Bool
    public var renameTo: String?
    /// Only apply to this account, if set.
    public var accountID: UUID?
    /// True when the text must be the whole description, as for rules made from a payee's bank words. Nil, the only
    /// other value written, is part of it: what every rule did before, and what an older app reads it as.
    public var whole: Bool? = nil

    public init(id: UUID = UUID(), contains: [String], categoryID: UUID? = nil, isTransfer: Bool = false,
                renameTo: String? = nil, accountID: UUID? = nil, whole: Bool = false) {
        self.id = id; self.contains = contains; self.categoryID = categoryID; self.isTransfer = isTransfer
        self.renameTo = renameTo; self.accountID = accountID; self.isWhole = whole
    }

    /// Whether the text must be the whole description (`whole`).
    public var isWhole: Bool {
        get { whole == true }
        set { whole = newValue ? true : nil }
    }

    public func matches(_ text: String, accountID acct: UUID) -> Bool {
        if let a = accountID, a != acct { return false }
        if isWhole {
            let t = PayeeRule.wholeText(text)
            return contains.contains { PayeeRule.wholeText($0) == t }
        }
        let t = text.lowercased()
        return contains.contains { t.contains($0.lowercased()) }
    }

    /// A description as a whole rule compares it: lowercased, with spaces at the ends dropped and runs of them made
    /// one, since banks pad their descriptions.
    public static func wholeText(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

// MARK: - Settings

public struct HolidayOverride: Codable, Hashable, Sendable {
    public var bank: Bool?
    public var payroll: Bool?
    public init(bank: Bool? = nil, payroll: Bool? = nil) { self.bank = bank; self.payroll = payroll }
}

public struct Settings: Codable, Hashable, Sendable {
    /// Keyed by holiday id, e.g. "truth-reconciliation".
    public var holidayOverrides: [String: HolidayOverride]
    public var extraDaysOff: [Day]
    public var lookAheadDays: Int
    public var projectionMonths: Int
    /// Which rates the forecast uses for interest, returns and changes in value. Nil is expected.
    public var rateScenario: RateScenario? = nil
    /// You've let AI assistants see balances, transactions and the budget through the connector
    /// (`AssistantTools.reading`). Nil is off: an assistant can add what you give it, but can't read your money.
    /// It applies to every assistant you connect; the name is from when Claude was the only one, and is kept so
    /// the setting in existing data stays as you left it.
    public var claudeReads: Bool? = nil
    /// You've let AI assistants make the changes in `AssistantTools.actions` when you ask: mark as paid, skip, file under a
    /// category, set a balance. Nil is off. Adding receipts, bills and pay statements doesn't need it.
    public var claudeActs: Bool? = nil
    /// Where the household lives. Nil only in a file saved before provinces existed, until `AppData.migrate`
    /// sets Alberta, which is what the app assumed then. Read `home` instead.
    public var province: Province? = nil
    /// A profile that's just been made and hasn't been through the first-run setup yet. Nil once it has, and in
    /// every file from before the setup existed.
    public var setupPending: Bool? = nil
    /// Overview lists what's left to do (`NextSteps`): true from the end of the first-run setup until it's hidden
    /// or done, nil in every file from before the setup had it.
    public var nextSteps: Bool? = nil
    /// The account the forecast takes the budget's day-to-day spending from, once you've chosen one on the Budget
    /// screen. Nil, or an account that's gone, is the app's own pick (`BudgetEngine.spendingAccount`).
    public var budgetAccountID: UUID? = nil
    /// The app imports bank files saved to the Downloads folder that match an account (`DownloadsFolder`).
    /// Nil is off, and nothing is watched.
    public var importFromDownloads: Bool? = nil

    /// The province or territory the household lives in.
    public var home: Province {
        get { province ?? .alberta }
        set { province = newValue }
    }

    public init(holidayOverrides: [String: HolidayOverride] = [:], extraDaysOff: [Day] = [],
                lookAheadDays: Int = 45, projectionMonths: Int = 12, province: Province = .alberta) {
        self.holidayOverrides = holidayOverrides; self.extraDaysOff = extraDaysOff
        self.lookAheadDays = lookAheadDays; self.projectionMonths = projectionMonths
        self.province = province
    }
}

public enum Ordinal {
    public static func of(_ n: Int) -> String {
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }
}

// MARK: - Rate scenarios

/// How the forecast treats interest, returns and changes in value: careful, as expected, or hopeful.
public enum RateScenario: String, Codable, CaseIterable, Sendable, Identifiable {
    case conservative, expected, optimistic
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .conservative: "Conservative"
        case .expected: "Expected"
        case .optimistic: "Optimistic"
        }
    }
}

extension Account {
    /// The yearly rate the forecast uses in a scenario. The expected rate is `interestRate`; for an investment or a
    /// home the others are what you set, or worked out from it when you haven't. Savings and every other account
    /// earn their own rate in every scenario.
    public func rate(_ s: RateScenario) -> Double? {
        guard kind.hasScenarioRates else { return interestRate.flatMap { $0 != 0 ? $0 : nil } }
        guard let r = interestRate, r != 0 else {
            switch s {
            case .expected: return nil
            case .conservative: return interestRateLow
            case .optimistic: return interestRateHigh
            }
        }
        switch s {
        case .expected: return r
        case .conservative: return interestRateLow ?? Account.defaultRate(.conservative, expected: r, kind: kind)
        case .optimistic: return interestRateHigh ?? Account.defaultRate(.optimistic, expected: r, kind: kind)
        }
    }

    /// The rate used when you haven't set one for the scenario.
    public static func defaultRate(_ s: RateScenario, expected r: Double, kind: AccountKind) -> Double {
        func round4(_ x: Double) -> Double { (x * 10_000).rounded() / 10_000 }
        switch (s, kind) {
        case (.expected, _): return r
        case (.conservative, .investment): return round4(max(r - 0.03, 0))
        case (.optimistic, .investment): return round4(r + 0.02)
        case (.conservative, .asset): return round4(r - 0.02)
        case (.optimistic, .asset): return round4(r + 0.01)
        default: return r
        }
    }
}

// MARK: - The one writer of how a scheduled payment ended

// These four fields are set only here. `Settlements` reads them; `AppData.noteRecordedByApp`, `Manual.skip`,
// `Manual.unskip`, `AppData.keepSettled`, `AppData.deleteRules` and `AppData.replaceRules` say when they change.
// `RecurringRule.moved` is set here too, by `AppData.movePayment`, `AppData.dropMove` and `AppData.carryMoves`;
// `Account.movedCardPayments` by `AppData.moveCardPayment` and a change of `Account.cardHabit`.

public extension Transaction {
    /// Makes it stand for a scheduled payment, its item and date, or (nil) for none.
    mutating func settle(_ f: Manual.Fulfilment?) { ruleID = f?.key; fulfills = f?.nominal }
    /// Ties it to an item without a date: a pay deposit that's no pay day's.
    mutating func link(to rule: UUID) { ruleID = rule; fulfills = nil }
}

extension Transaction {
    /// Takes another's tie as it is: a statement's row replacing the entry you typed in.
    mutating func takeLink(from other: Transaction) { ruleID = other.ruleID; fulfills = other.fulfills }
    /// Gives back a tie kept before a change.
    mutating func restore(_ l: RuleLink) { ruleID = l.ruleID; fulfills = l.fulfills }
}

// `awaitingReview` is set only here: an import marks what a payee rule filed, and someone looking at it clears it.

extension Transaction {
    /// Waits on To review for someone to check the payee rule's filing.
    mutating func awaitReview() { awaitingReview = true }
    /// Off To review: someone looked at it, in the queue, the transaction's sheet or through an assistant.
    public mutating func markReviewed() { awaitingReview = nil }
}

extension RecurringRule {
    /// The scheduled dates skipped, one for each payment.
    mutating func setSkipped(_ days: [Day]?) { skipped = days }
    /// The scheduled dates the app has recorded a payment for.
    mutating func setRecordedByApp(_ days: [Day]?) { autoRecorded = days }
    /// The payments moved to another day.
    mutating func setMoved(_ moves: [ScheduleMove]?) { moved = moves?.isEmpty == true ? nil : moves }
}

extension Account {
    /// The card payments moved to another day.
    mutating func setMovedCardPayments(_ moves: [CardPaymentMove]?) { movedCardPayments = moves?.isEmpty == true ? nil : moves }
}
