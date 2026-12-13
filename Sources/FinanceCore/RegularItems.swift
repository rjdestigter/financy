import Foundation

/// Something that repeats in the transactions and isn't scheduled yet: rent, pay, a subscription, a bill.
/// `RegularItems.find` works these out; `AppData.schedule(_:)` turns one into a scheduled item.
public struct RegularItem: Identifiable, Hashable, Sendable {
    /// The account, the direction and the payee, so the same item has the same id each time it's found.
    public var id: String
    public var name: String
    /// Income, an expense, or a transfer when the other side shows up in another of your accounts.
    public var direction: Direction
    /// The account it's seen in: where income arrives, or where an expense or transfer leaves from.
    public var accountID: UUID
    /// Where a transfer goes.
    public var toAccountID: UUID?
    /// The amount each time, positive. When it varies, the middle of the recent ones.
    public var amount: Cents
    /// The amount isn't the same each time (a utility bill, pay by the hour), so `amount` is an estimate.
    public var varies: Bool
    public var schedule: Schedule
    /// Text every one of its transactions has in common, which finds the next one.
    public var matchText: [String]
    /// How its transactions are already filed, when they agree.
    public var categoryID: UUID?
    /// The transactions it was found in, oldest first.
    public var transactionIDs: [UUID]
    public var lastSeen: Day

    public var timesSeen: Int { transactionIDs.count }
    /// Seen three times or more. Twice, a year or a month apart, may be chance.
    public var isSure: Bool { timesSeen >= 3 }
    /// Everyday spending rather than a bill: something different each time, every week or two, like a weekly shop.
    /// A bill that varies (hydro, a phone) comes monthly or less often.
    public var isEverydaySpending: Bool { varies && Self.isEveryday(direction, schedule.recurrence) }
    /// Whether something that varies, paid this often, is everyday spending.
    static func isEveryday(_ direction: Direction, _ recurrence: Recurrence) -> Bool {
        guard direction == .expense, case .weekly(let weeks, _) = recurrence else { return false }
        return weeks <= 2
    }
    /// What it comes to in a year, positive.
    public var yearly: Cents { amount * (schedule.recurrence.perYear ?? 1) }
}

public enum RegularItems {
    /// What repeats in the transactions that no scheduled item covers yet. Income first, then the biggest over a
    /// year.
    ///
    /// A payee is regular when its dates fit a schedule the app can hold (weekly, every two or four weeks, twice a
    /// month, monthly, yearly), allowing for weekends and holidays, and it was still happening when the account's
    /// transactions end. Shopping that happens often but on no particular day isn't.
    public static func find(in data: AppData) -> [RegularItem] {
        let years = data.transactions.map(\.date.year)
        guard let low = years.min(), let high = years.max() else { return [] }
        let calendar = BusinessCalendar(years: (low - 1)...(high + 1), settings: data.settings)
        let kinds = Dictionary(data.accounts.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        // Where each account's transactions end: an item that stopped well before then has stopped.
        var ends: [UUID: Day] = [:]
        for t in data.transactions { ends[t.accountID] = max(ends[t.accountID] ?? t.date, t.date) }

        // Each transaction's other side, and the account it's in, when it's a move between two of them.
        let pairs = pairs(data.transactions)
        let byID = Dictionary(data.transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sides = pairs.compactMapValues { byID[$0]?.accountID }

        // What a scheduled item already stands for, though it was never tied to it.
        let spoken = spokenFor(in: data, calendar: calendar)

        /// Bank accounts and cards: the ones whose transactions are looked through.
        func looked(_ account: UUID) -> Bool { kinds[account].map { $0.isCash || $0 == .creditCard } ?? false }

        struct Key: Hashable { var account: UUID; var income: Bool; var words: String }
        var groups: [Key: [Transaction]] = [:]
        for t in data.transactions where t.ruleID == nil && t.amount != 0 && !spoken.contains(t.id) {
            // From another account (an investment, a loan), only money moved out into one of those: that side stands
            // for the move, as it does between two bank accounts. Not when a scheduled item already counts what arrives.
            guard looked(t.accountID) || (t.amount < 0 && pairs[t.id].flatMap { byID[$0] }.map { side in
                looked(side.accountID) && side.ruleID == nil && !spoken.contains(side.id)
            } == true) else { continue }
            let words = self.words(t.payee).joined(separator: " ")
            guard !words.isEmpty else { continue }
            groups[Key(account: t.accountID, income: t.amount > 0, words: words), default: []].append(t)
        }

        /// One payee's transactions, as an item if they keep to a schedule. `tag` tells apart two items with the
        /// same payee (two subscriptions from one company).
        func item(_ group: [Transaction], _ key: Key, tag: String = "") -> RegularItem? {
            guard let end = ends[key.account], let last = group.last else { return nil }
            guard let fit = fit(group.map(\.date), income: key.income, calendar: calendar) else { return nil }
            let perYear = fit.schedule.recurrence.perYear ?? 1
            guard last.date.days(until: end) <= 365 / perYear * 3 / 2 + 5 else { return nil }

            // The amount: what it is now when that's settled, otherwise the middle of the recent ones. Settled is
            // an amount that holds from one time to the next over the whole of what's been seen: the same every
            // time, or a price that changed and stayed changed, the latest seen at least twice. The first of all
            // may stand alone (a part month). A bill that came to something different each time and then to the
            // same amount for a while still varies: the next one may not match.
            var holds: [Int] = []
            for (i, t) in group.enumerated() {
                if i > 0, t.amount == group[i - 1].amount { holds[holds.count - 1] += 1 } else { holds.append(1) }
            }
            let settled = holds.count == 1 || holds.dropFirst().allSatisfy { $0 >= 2 }
            let recent = group.suffix(6).map { abs($0.amount) }
            let amount = settled ? recent.last! : recent.sorted()[recent.count / 2]
            // Twice isn't much to go on: both have to be the same amount.
            if group.count < 3 && !settled { return nil }

            // A transfer, when most of them have their other side in another account: the same amount the other
            // way within a few days.
            var others: [UUID: Int] = [:]
            for t in group { if let side = sides[t.id] { others[side, default: 0] += 1 } }
            let other = others.max { ($0.value, $0.key.uuidString) < ($1.value, $1.key.uuidString) }.flatMap { $0.value * 5 >= group.count * 3 ? $0.key : nil }
            // The side the money arrives on is the same transfer seen again; the side it leaves from stands for it.
            if other != nil && key.income { return nil }
            // Out of an account that isn't looked through, only a move into one that is gets scheduled from there.
            if other == nil && !looked(key.account) { return nil }
            // Paying a card that's in the app: the card's own settings say how it's paid, so it isn't scheduled too.
            if let other, kinds[other] == .creditCard { return nil }
            // Marked as a move between accounts, with no other account to show for it: nothing to schedule it to.
            if other == nil && group.filter(\.isTransfer).count * 2 > group.count { return nil }

            let filed = Dictionary(grouping: group.compactMap(\.categoryID), by: { $0 }).max { ($0.value.count, $0.key.uuidString) < ($1.value.count, $1.key.uuidString) }
            var schedule = fit.schedule
            schedule.start = fit.first
            return RegularItem(
                id: "\(key.account)|\(key.income ? "in" : "out")|\(key.words)\(tag)", name: itemName(last.payee),
                direction: other != nil ? .transfer : key.income ? .income : .expense, accountID: key.account, toAccountID: other,
                amount: amount, varies: !settled, schedule: schedule, matchText: matchText(group.map(\.payee), numbers: other != nil).map { [$0] } ?? [],
                categoryID: other == nil && (filed?.value.count ?? 0) * 2 > group.count ? filed?.key : nil,
                transactionIDs: group.map(\.id), lastSeen: last.date)
        }

        /// One payee's transactions, oldest first, as the item or items they make.
        func items(_ group: [Transaction], _ key: Key, tag: String) -> [RegularItem] {
            // Two of the same thing (a subscription each for two people) are charged the same amount on the same
            // day. Taken together they'd look like one, and half of what's paid would go unforecast: the second
            // of each such pair is set apart from the first, and each set is tried on its own.
            struct Same: Hashable { var date: Day; var amount: Cents }
            var seen: [Same: Int] = [:], sets: [[Transaction]] = []
            for t in group {
                let n = seen[Same(date: t.date, amount: t.amount), default: 0]
                seen[Same(date: t.date, amount: t.amount)] = n + 1
                if n == sets.count { sets.append([]) }
                sets[n].append(t)
            }
            return sets.enumerated().flatMap { n, set in set.count >= 2 ? byAmount(set, key, tag: n == 0 ? tag : "\(tag)|\(n + 1)") : [] }
        }

        func byAmount(_ group: [Transaction], _ key: Key, tag: String) -> [RegularItem] {
            // One payee can be several things at once, each with its own amount and day (two subscriptions from
            // one company): amounts seen three times or more whose dates run alongside each other. Those are tried
            // each on their own. Amounts that follow one another are one thing whose price changed, and an amount
            // that's rarely the same twice is one thing that varies: both are tried whole.
            let stable = Dictionary(grouping: group, by: \.amount).filter { $0.value.count >= 3 }.sorted { $0.key < $1.key }.map(\.value)
            let alongside = stable.indices.contains { i in
                stable.indices.contains { j in i < j && stable[i].first!.date <= stable[j].last!.date && stable[j].first!.date <= stable[i].last!.date }
            }
            if !alongside, let whole = item(group, key, tag: tag) { return [whole] }
            var out: [RegularItem] = []
            var rest = group
            for same in stable where same.count < group.count {
                guard let one = item(same, key, tag: "\(tag)|\(same[0].amount)") else { continue }
                out.append(one)
                let used = Set(one.transactionIDs)
                rest.removeAll { used.contains($0.id) }
            }
            if rest.count >= 2, rest.count < group.count || alongside, let one = item(rest, key, tag: rest.count == group.count ? tag : "\(tag)|rest") { out.append(one) }
            return out
        }

        var found: [RegularItem] = []
        for (key, unsorted) in groups where unsorted.count >= 2 {
            let group = unsorted.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
            // The mortgage payment has its own place in the app.
            let sample = (group.last?.payee ?? "").lowercased()
            if !key.income, let m = data.mortgage, m.payFromAccountID == key.account, m.paymentMatchText.contains(where: { !$0.isEmpty && sample.contains($0.lowercased()) }) { continue }
            // Interest on an account with a rate: the forecast already works it out.
            if key.income, key.words.contains("interest"), data.account(key.account)?.interestRate != nil { continue }

            // The same wording can be money moved to two of your accounts, told apart only by a number the
            // grouping leaves out: each account it goes to is tried on its own, and what's left together.
            let to = Dictionary(grouping: group, by: { sides[$0.id] }).filter { $0.key != nil && $0.value.count >= 2 }
            guard to.count >= 2 else {
                found += items(group, key, tag: "")
                continue
            }
            for (account, part) in to.sorted(by: { ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "") }) {
                found += items(part, key, tag: "|to \(account?.uuidString ?? "")")
            }
            let rest = group.filter { to[sides[$0.id]] == nil }
            if rest.count >= 2 { found += items(rest, key, tag: "") }
        }
        return found.sorted {
            if ($0.direction == .income) != ($1.direction == .income) { return $0.direction == .income }
            return ($0.yearly, $1.id) > ($1.yearly, $0.id)
        }
    }

    /// Transactions a scheduled item already stands for, though they aren't tied to it: it was set up after they
    /// came in. A transaction is one when it's the item's as a statement's row would be (its account, its
    /// direction, its text, its amount) and falls on one of the item's dates that nothing else has taken. So one
    /// of two subscriptions from the same company, scheduled, doesn't speak for the other's payments.
    static func spokenFor(in data: AppData, calendar: BusinessCalendar) -> Set<UUID> {
        let open = data.transactions.filter { $0.ruleID == nil && $0.amount != 0 }
        guard let low = open.map(\.date).min(), let high = open.map(\.date).max() else { return [] }
        let window = ProjectionEngine.matchWindowDays
        var out = Set<UUID>()
        for rule in data.rules where rule.isActive {
            let texts = rule.matchText.filter { !$0.isEmpty }.map { $0.lowercased() }
            guard !texts.isEmpty else { continue }
            let mine = open.filter { t in
                guard t.accountID == rule.accountID, (t.amount > 0) == (rule.direction == .income), !out.contains(t.id) else { return false }
                let text = t.payee.lowercased() + " " + t.memo.lowercased()
                return texts.contains { text.contains($0) }
            }.sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
            guard !mine.isEmpty else { continue }

            // Its dates as far back as the transactions go: it may have been set up to start from today.
            var schedule = rule.schedule
            if schedule.start > low, schedule.end == .never {
                if case .weekly(let weeks, let anchor) = schedule.recurrence, anchor > low {
                    let step = max(1, weeks) * 7
                    schedule.recurrence = .weekly(weeks: weeks, anchor: anchor.adding(days: -((low.days(until: anchor) + step - 1) / step) * step))
                }
                schedule.start = low
            }
            let taken = TakenOccurrences(data.transactions)
            let expected = schedule.occurrences(from: low.adding(days: -window), through: high.adding(days: window), calendar: calendar)
                .filter { !taken.contains(rule.id, $0) }
            var free = [Bool](repeating: true, count: expected.count)
            // As near as a statement's row has to be to match: roughly when the amount varies, closely otherwise.
            let loose: Bool = rule.matchesRoughly
            for t in mine {
                var pick: Int?
                for (i, o) in expected.enumerated() where free[i] {
                    let off = abs(o.actual.days(until: t.date))
                    guard off <= window, pick.map({ off < abs(expected[$0].actual.days(until: t.date)) }) ?? true else { continue }
                    let asked = abs(rule.amount.amount(on: o.nominal))
                    let tolerance = loose ? max(asked * 45 / 100, 2_000) : max(asked / 50, 100)
                    if rule.amountFromBills || abs(asked - abs(t.amount)) <= tolerance { pick = i }
                }
                guard let pick else { continue }
                free[pick] = false
                out.insert(t.id)
            }
        }
        return out
    }

    /// For each transaction that is one side of a move between accounts, the account its other side is in: the
    /// same amount the other way, in another account, within a few days. A transaction is the other side of one
    /// at most, the nearest in time.
    static func otherSides(_ transactions: [Transaction]) -> [UUID: UUID] {
        let accounts = Dictionary(transactions.map { ($0.id, $0.accountID) }, uniquingKeysWith: { a, _ in a })
        return pairs(transactions).compactMapValues { accounts[$0] }
    }

    /// For each transaction that is one side of a move between accounts, its other side's id (see `otherSides`).
    static func pairs(_ transactions: [Transaction]) -> [UUID: UUID] {
        var arriving: [Cents: [Transaction]] = [:]
        for t in transactions where t.amount > 0 { arriving[t.amount, default: []].append(t) }
        var used = Set<UUID>(), out: [UUID: UUID] = [:]
        for t in transactions.filter({ $0.amount < 0 }).sorted(by: { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }) {
            func away(_ other: Transaction) -> Int { abs(other.date.days(until: t.date)) }
            let near = (arriving[-t.amount] ?? []).filter { $0.accountID != t.accountID && !used.contains($0.id) && away($0) <= 3 }
            guard let side = near.min(by: { (away($0), $0.date, $0.id.uuidString) < (away($1), $1.date, $1.id.uuidString) }) else { continue }
            used.insert(side.id)
            out[t.id] = side.id
            out[side.id] = t.id
        }
        return out
    }

    // MARK: Payees

    /// The words of a payee that stay the same from one time to the next, in lower case: reference numbers, card
    /// and store numbers, phone numbers and dates are left out, and so is a code joined to the merchant's name.
    static func words(_ payee: String) -> [String] {
        tokens(payee).kept.map { $0.lowercased() }.filter { token in
            token.contains(where: \.isLetter) && token.filter(\.isNumber).count < 3
        }
    }

    /// Where a card statement joins a code to the merchant's name ("STREAMBOX*K7Q2WZ4R1").
    static let codeMarks: Set<Character> = ["*", "#"]

    /// A payee's words, with a code joined to the merchant's name cut off: what follows a `codeMarks` when it mixes
    /// letters and digits, as a reference that changes with each charge does. `nameEnds` counts the words up to the first.
    static func tokens(_ payee: String) -> (kept: [String], nameEnds: Int?) {
        var kept: [String] = [], nameEnds: Int?
        for token in payee.split(whereSeparator: \.isWhitespace) {
            guard let mark = token.firstIndex(where: { codeMarks.contains($0) }) else { kept.append(String(token)); continue }
            let code = token[token.index(after: mark)...]
            // A mark in front ("SQ *STUDIO54") brings in the merchant's name, not a code.
            guard mark > token.startIndex, code.contains(where: \.isLetter), code.contains(where: \.isNumber) else {
                kept.append(String(token)); continue
            }
            kept.append(String(token[..<mark]))
            nameEnds = nameEnds ?? kept.count
        }
        return (kept, nameEnds)
    }

    /// Text that finds the next one: `common`, or when codes joined to the merchant's name leave no whole word shared,
    /// `common` of the payees without them, as long as every payee as printed has it.
    static func matchText(_ payees: [String], numbers: Bool) -> String? {
        if let text = common(payees, numbers: numbers) { return text }
        let cut = payees.map { tokens($0).kept.joined(separator: " ") }
        guard cut != payees, let text = common(cut, numbers: numbers) else { return nil }
        if payees.allSatisfy({ $0.lowercased().contains(text) }) { return text }
        // A code between its words ("STREAMBOX*K7Q2WZ4R1 ON"): the longest of them every payee has.
        return text.split(separator: " ").map(String.init)
            .filter { word in word.filter(\.isLetter).count >= matchLetters && payees.allSatisfy { $0.lowercased().contains(word) } }
            .max { $0.count < $1.count }
    }

    /// A found item's name: the merchant's name before its code when the payee has one, else `name`.
    static func itemName(_ payee: String) -> String {
        let (kept, nameEnds) = tokens(payee)
        let named = kept.prefix(nameEnds ?? kept.count)
        return name((named.joined().filter(\.isLetter).count >= 3 ? named : kept[...]).joined(separator: " "))
    }

    /// What banks put in front of a payee's name.
    private static let prefixes = ["aft", "pre-authorized debit", "pre-authorized credit", "pre-authorized payment", "preauthorized debit",
                                   "preauthorized credit", "preauthorized payment", "pos purchase", "point of sale purchase",
                                   "visa debit purchase", "debit card purchase", "online banking", "bill payment", "direct deposit",
                                   "payroll deposit", "misc payment", "recurring payment", "-", "–", "|"]

    /// A name to show: the payee without its numbers or the bank's own words in front, and not in capitals.
    static func name(_ payee: String) -> String {
        let kept = payee.split(whereSeparator: \.isWhitespace).filter { token in
            token.contains(where: \.isLetter) && token.filter(\.isNumber).count < 3
        }.map(String.init)
        var rest = kept
        var dropped = true
        while dropped {
            dropped = false
            for prefix in prefixes.map({ $0.split(separator: " ").map(String.init) }) where rest.count > prefix.count {
                if rest.prefix(prefix.count).map({ $0.lowercased() }) == prefix { rest.removeFirst(prefix.count); dropped = true }
            }
        }
        if rest.joined().filter(\.isLetter).count < 3 { rest = kept }
        let text = rest.joined(separator: " ")
        return text == text.uppercased() || text == text.lowercased() ? text.capitalized : text
    }

    /// Which of these lower-case words are the bank's own: part of what banks put in front of a payee's name.
    static func bankWords(_ words: [String]) -> Set<Int> {
        var out = Set<Int>()
        for prefix in prefixes.map({ $0.split(separator: " ").map(String.init) }) where prefix.contains(where: { $0.contains(where: \.isLetter) }) {
            guard words.count >= prefix.count else { continue }
            for i in 0...(words.count - prefix.count) where Array(words[i..<(i + prefix.count)]) == prefix {
                out.formUnion(i..<(i + prefix.count))
            }
        }
        return out
    }

    /// Letters text needs to tell one payee from another when it finds the next one.
    static let matchLetters = 4

    /// The run of whole words every payee has that says the most about who it is, in lower case: what the next
    /// one will have too. The bank's own words ("POS PURCHASE") count for nothing beside the payee's, so a run
    /// of them isn't picked over the name. Nil when what's shared is too short, or only the bank's words, to
    /// tell this payee from another. A number at either end is left off, unless `numbers` says to keep it: for a
    /// move between accounts it's the account, and all that tells one from another.
    static func common(_ payees: [String], numbers: Bool = false) -> String? {
        let all = payees.map { $0.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }
        guard var run = all.first else { return nil }
        /// Letters in the words of a run that are the payee's own.
        func own(_ words: ArraySlice<String>, _ bank: Set<Int>) -> Int {
            words.indices.filter { !bank.contains($0) }.reduce(0) { $0 + words[$1].filter(\.isLetter).count }
        }
        for other in all.dropFirst() {
            // The run of words the two share that has the most of the payee's own, then the longest.
            let bank = bankWords(run)
            var best: (start: Int, count: Int, own: Int) = (0, 0, -1)
            for i in run.indices {
                for j in other.indices {
                    var n = 0
                    while i + n < run.count, j + n < other.count, run[i + n] == other[j + n] { n += 1 }
                    guard n > 0 else { continue }
                    let letters = own(run[i..<(i + n)], bank)
                    if (letters, n) > (best.own, best.count) { best = (i, n, letters) }
                }
            }
            run = Array(run[best.start..<(best.start + best.count)])
            if run.isEmpty { return nil }
        }
        // Not the bank's punctuation at either end.
        func kept(_ word: String) -> Bool { word.contains(where: \.isLetter) || (numbers && word.contains(where: \.isNumber)) }
        while let word = run.first, !kept(word) { run.removeFirst() }
        while let word = run.last, !kept(word) { run.removeLast() }
        let text = run.joined(separator: " ")
        let bank = bankWords(run)
        guard text.filter(\.isLetter).count >= matchLetters, own(run[...], bank) > 0 else { return nil }
        // The words are a run in every payee, but the space between them may not be the same: then the longest
        // word of the payee's own stands for it.
        if payees.allSatisfy({ $0.lowercased().contains(text) }) { return text }
        return run.indices.filter { !bank.contains($0) && run[$0].filter(\.isLetter).count >= matchLetters }.map { run[$0] }.max { $0.count < $1.count }
    }

    // MARK: Fitting a schedule

    struct Fit {
        var schedule: Schedule
        /// The first date the schedule asks for that a transaction answers.
        var first: Day
        var score: Int
    }

    /// The schedule these dates keep to, when they keep to one.
    static func fit(_ dates: [Day], income: Bool, calendar: BusinessCalendar) -> Fit? {
        let days = Array(Set(dates)).sorted()
        guard days.count >= 2, let first = days.first, let last = days.last else { return nil }
        let gaps = zip(days.dropFirst(), days).map { $1.days(until: $0) }.sorted()
        let gap = gaps[gaps.count / 2]

        // Business days: banks', and for income the payroll ones as well. Money in tends to come early when its
        // day is a weekend; money out tends to go late.
        let shifts: [(Shift, CalendarKind)] = income
            ? [(.keep, .bank), (.before, .payroll), (.before, .bank), (.after, .bank)]
            : [(.keep, .bank), (.after, .bank), (.before, .bank)]
        func each(_ recurrence: Recurrence) -> [Schedule] {
            shifts.map { Schedule(recurrence, shift: $0.0, calendar: $0.1, start: first.adding(days: -10)) }
        }
        // Days of the month seen, the commonest first, with the last day and last business day when dates fall there.
        let seen = Dictionary(grouping: days, by: \.day).sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
        let monthEnd: [MonthDay] = days.contains(where: { $0.day >= Day.daysIn($0.year, $0.month) - 3 }) ? [.last, .lastBusinessDay] : []

        /// Candidates, how close a date must be to count, and how many dates it takes to believe it.
        var families: [(schedules: [Schedule], within: Int, atLeast: Int)] = []
        func weekly(_ weeks: Int, within: Int) {
            let step = weeks * 7
            let anchors = Dictionary(grouping: days, by: { (($0.serial % step) + step) % step })
                .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.prefix(3).compactMap { $0.value.first }
            // A date moved off a holiday isn't on its usual weekday: the day after and before are tried too.
            let tried = anchors + anchors.prefix(1).flatMap { [$0.adding(days: 1), $0.adding(days: -1)] }
            // A schedule gives no dates before the one it counts from, and the first date seen may be the one
            // that was moved: each is taken back, whole periods at a time, to before the first.
            let from = first.adding(days: -10)
            let reaching = tried.map { $0 > from ? $0.adding(days: -((from.days(until: $0) + step - 1) / step) * step) : $0 }
            families.append((reaching.flatMap { each(.weekly(weeks: weeks, anchor: $0)) }, within, 3))
        }
        switch gap {
        case ...10:
            weekly(1, within: 1)
        case 11...20:
            weekly(2, within: 2)
            let halves = monthEnd + seen.prefix(8).map { MonthDay.day($0) }
            var pairs: [Schedule] = []
            for a in seen.prefix(8) {
                for b in halves {
                    // The second date comes a week or more after the first.
                    if case .day(let d) = b { if d - a < 7 { continue } } else if a > 22 { continue }
                    pairs += each(.twiceMonthly(.day(a), b))
                }
            }
            families.append((pairs, 2, 4))
        case 21...45:
            // The day asked for may never be seen when it keeps landing on weekends: days either side are tried.
            let near = Set(seen.flatMap { d in (-2...2).map { d + $0 } }).filter { (1...31).contains($0) }
            let ordered = seen + near.subtracting(seen).sorted()
            families.append(((monthEnd + ordered.map { MonthDay.day($0) }).flatMap { each(.monthly($0)) }, 3, 2))
            weekly(4, within: 2)
        case 300...430:
            let yearDays = Set(days.map { [$0.month, $0.day] })
            families.append((yearDays.sorted { ($0[0], $0[1]) < ($1[0], $1[1]) }.flatMap { each(.yearly(month: $0[0], .day($0[1]))) }, 5, 2))
        default:
            return nil
        }

        var best: Fit?
        for family in families where days.count >= family.atLeast {
            for schedule in family.schedules {
                let expected = schedule.occurrences(from: first.adding(days: -family.within), through: last.adding(days: family.within), calendar: calendar)
                guard !expected.isEmpty else { continue }
                // Each date takes the nearest expected date that's still free.
                var free = [Bool](repeating: true, count: expected.count)
                var exact = 0, close = 0, earliest: Day?
                for day in days {
                    var pick: Int?
                    for (i, o) in expected.enumerated() where free[i] {
                        let off = abs(o.actual.days(until: day))
                        if off <= family.within, pick.map({ off < abs(expected[$0].actual.days(until: day)) }) ?? true { pick = i }
                    }
                    guard let i = pick else { continue }
                    free[i] = false
                    if expected[i].actual == day { exact += 1 } else { close += 1 }
                    earliest = min(earliest ?? expected[i].nominal, expected[i].nominal)
                }
                // Expected dates, between the first and last seen, that nothing answered.
                let inside = expected.indices.filter { expected[$0].actual >= first && expected[$0].actual <= last }
                let missed = inside.filter { free[$0] }.count
                let stray = days.count - exact - close
                // Most dates on the day, nearly all near it, and few gaps.
                guard exact * 5 >= days.count * 2, (exact + close) * 5 >= days.count * 4, missed * 10 <= inside.count * 3, let earliest else { continue }
                let score = exact * 3 + close * 2 - missed * 3 - stray * 3
                guard score > (best?.score ?? Int.min) else { continue }
                // It counts from the first date it asked for that was answered.
                var kept = schedule
                if case .weekly(let weeks, _) = kept.recurrence { kept.recurrence = .weekly(weeks: weeks, anchor: earliest) }
                best = Fit(schedule: kept, first: earliest, score: score)
            }
        }
        return best
    }
}
