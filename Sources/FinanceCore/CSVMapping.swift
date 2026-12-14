import Foundation

/// How a bank's CSV is laid out: which column holds what. It's guessed from a file (`CSVMapping.guess`), and once
/// it's kept with an account, the next file laid out the same way reads without asking (`rows(from:)`).
/// Columns are counted from 0.
public struct CSVMapping: Codable, Hashable, Sendable {
    /// What separates the columns: ",", ";" or a tab.
    public var separator: String
    /// The header row's names (`CSVText.tidy`), when the file has one. Another file is laid out the same way when
    /// it has the same header.
    public var header: [String]?
    /// How many columns the rows have. For a file with no header, this and the columns reading as they should
    /// are what say another file is laid out the same way.
    public var width: Int
    public var date: Int
    public var dateOrder: CSVText.DateOrder
    /// The columns that make up the description, joined in this order.
    public var description: [Int]
    /// One column of amounts, or a column each for money out (`debit`) and money in (`credit`).
    public var amount: Int?
    public var debit: Int?
    public var credit: Int?
    public var balance: Int?
    /// The column that names the account, when one file can hold several.
    public var account: Int?
    /// The file writes money out as a positive number, as card statements often do, so amounts are turned round.
    public var amountFlipped: Bool
    /// The file writes money owed as a positive balance, so the balance is turned round.
    public var balanceFlipped: Bool

    public init(separator: String = ",", header: [String]? = nil, width: Int, date: Int, dateOrder: CSVText.DateOrder = .monthFirst,
                description: [Int], amount: Int? = nil, debit: Int? = nil, credit: Int? = nil, balance: Int? = nil,
                account: Int? = nil, amountFlipped: Bool = false, balanceFlipped: Bool = false) {
        self.separator = separator; self.header = header; self.width = width; self.date = date; self.dateOrder = dateOrder
        self.description = description; self.amount = amount; self.debit = debit; self.credit = credit
        self.balance = balance; self.account = account; self.amountFlipped = amountFlipped; self.balanceFlipped = balanceFlipped
    }

    /// What a guess couldn't settle from the file alone, for the person to confirm.
    public enum Doubt: String, Sendable {
        /// Every date reads as a real date with the month first and with the day first.
        case dateOrder
        /// Whether a positive amount is money in or money out.
        case sign
        /// A lone column of amounts, none negative, sits beside an empty column. The empty one may be its other
        /// half (money in beside money out) with nothing in it in this file.
        case columns
    }

    public struct Guess: Sendable {
        public var mapping: CSVMapping
        public var doubts: Set<Doubt>
        /// With one column of amounts and a running balance: whether the balance falls as the amounts written
        /// positive come in. Nil without a balance, or when the balance fits both ways (equal amounts on one day).
        public var balanceOpposite: Bool? = nil
    }

    /// This layout with its one column of amounts read one way, positive as money in or as money out. The balance
    /// turns round with the amounts when it runs against them, as `guess` turns it; without `balanceOpposite`, it
    /// keeps the way it runs in this layout.
    public func reading(positiveAsMoneyIn: Bool, balanceOpposite: Bool?) -> CSVMapping {
        var m = self
        m.amountFlipped = !positiveAsMoneyIn
        m.balanceFlipped = m.amountFlipped != (balanceOpposite ?? (amountFlipped != balanceFlipped))
        return m
    }

    // MARK: Reading a file with a mapping

    private func cell(_ row: [String], _ column: Int) -> String { column < row.count ? row[column] : "" }

    /// The row's amount as the app keeps it: money in is positive. Nil when the row has none.
    private func value(_ row: [String]) -> Cents? {
        if let amount {
            return CSVText.amount(cell(row, amount)).map { amountFlipped ? -$0 : $0 }
        }
        let out = debit.map { cell(row, $0) } ?? "", into = credit.map { cell(row, $0) } ?? ""
        guard !out.isEmpty || !into.isEmpty else { return nil }
        let paid = out.isEmpty ? 0 : CSVText.amount(out), received = into.isEmpty ? 0 : CSVText.amount(into)
        guard let paid, let received else { return nil }
        // Some banks put a minus on what went out; it's money out either way.
        return abs(received) - abs(paid)
    }

    /// What separates a date's numbers, or a time from it: a cell of digits and these is written as a date.
    static let dateMarks: Set<Character> = ["/", "-", ".", " ", ":", "T"]

    /// The file's rows, when it's laid out the way this mapping says. Nil when it isn't: the header differs, the
    /// rows have a different number of columns, or too few of them read as a date and an amount. Throws when it is
    /// laid out that way but a row with an amount is dated on a day that doesn't exist.
    public func rows(from text: String) throws -> [ParsedRow]? {
        guard let mark = separator.first else { return nil }
        var table = CSVText.table(text, separator: mark)
        // Rows are named as the file counts them, its headings and anything above them included.
        var above = 0
        if let header {
            guard let at = table.prefix(30).firstIndex(where: { $0.map(CSVText.tidy) == header }) else { return nil }
            table = Array(table[(at + 1)...])
            above = at + 1
        }
        let used = Set([date] + description + [amount, debit, credit, balance, account].compactMap { $0 })
        let reach = used.max() ?? 0
        var out: [ParsedRow] = [], looked = 0, widest = 0
        var misdated: ImportError?
        for (n, row) in table.enumerated() where row.count >= 3 {
            guard let day = CSVText.day(cell(row, date), order: dateOrder) else {
                // A row whose date is missing, or written as a date but not a day that exists. With an amount, it
                // doesn't count against the layout; once the layout is known to fit, the file is refused for it.
                let written = cell(row, date)
                let meant = !written.isEmpty && written.allSatisfy { $0.isNumber || CSVMapping.dateMarks.contains($0) }
                // With no header, a row like that of another width is laid out some other way, as a dated one is.
                if header == nil, meant, row.count > width || row.count <= reach { return nil }
                if written.isEmpty || meant, value(row) != nil, header != nil || (row.count <= width && row.count > reach) {
                    misdated = misdated ?? .notADate(row: "Row \(above + n + 1)", date: written)
                } else {
                    looked += 1
                }
                continue
            }
            looked += 1
            // With no header to go by, a dated row that's wider than the layout, or stops short of a column the
            // layout reads, is laid out some other way. Reading it anyway would take the wrong cells for amounts.
            if header == nil, row.count > width || row.count <= reach { return nil }
            guard let cents = value(row) else {
                // A dated row with no amount where the layout looks, but one in a column the layout doesn't read,
                // is laid out some other way. Passing over it would leave a transaction out without a word.
                if row.indices.contains(where: { !used.contains($0) && CSVText.number(row[$0])?.decimals == 2 }) { return nil }
                continue
            }
            var owing: Cents?
            if let balance, !cell(row, balance).isEmpty {
                guard let b = CSVText.amount(cell(row, balance)) else { continue }
                owing = balanceFlipped ? -b : b
            }
            var words = description.map { cell(row, $0) }.filter { !$0.isEmpty }.joined(separator: " ")
            // A row with nothing in its description columns is described by whatever else it says.
            if words.isEmpty {
                words = row.indices.filter { !used.contains($0) && row[$0].contains(where: \.isLetter) }.map { row[$0] }.max { $0.count < $1.count } ?? ""
            }
            out.append(ParsedRow(accountText: account.map { cell(row, $0) } ?? "", date: day,
                                 description: words.split(whereSeparator: \.isWhitespace).joined(separator: " "),
                                 amount: cents, balance: owing))
            widest = max(widest, row.count)
        }
        // A file under the layout's own headings is laid out this way even when none of its rows has a real date.
        if let misdated, header != nil, out.isEmpty { throw misdated }
        guard !out.isEmpty, out.count * 5 >= looked * 4 else { return nil }
        if header == nil, widest != width { return nil }
        if let misdated { throw misdated }

        // Rows are numbered newest first, whichever way the bank wrote them, one account at a time: a file can hold
        // several, one after the other. An account's dates say which way its rows run; when they're all the same
        // day, its running balance does. Amounts and balances have their signs settled by now, so the balance
        // moves the way the amounts do.
        var accounts: [String] = [], members: [String: [Int]] = [:]
        for i in out.indices {
            if members[out[i].accountText] == nil { accounts.append(out[i].accountText) }
            members[out[i].accountText, default: []].append(i)
        }
        var numbered = 0
        for name in accounts {
            let mine = members[name] ?? []
            let first = out[mine.first!], last = out[mine.last!]
            var oldestFirst = first.date < last.date
            if first.date == last.date,
               let run = CSVMapping.run(mine.map { out[$0].amount }, mine.map { out[$0].balance }, oldestFirst: nil, sameWay: true) {
                oldestFirst = run.oldestFirst
            }
            for (k, i) in mine.enumerated() { out[i].index = numbered + (oldestFirst ? mine.count - 1 - k : k) }
            numbered += mine.count
        }
        return out
    }

    /// How a column of balances moves with the amounts beside it, when it does: whether the oldest row comes first,
    /// whether the balance moves the opposite way to the amounts (money owed, written as a positive number), and
    /// whether no other reading that fits as well says otherwise. Nil when the column isn't a running balance of
    /// these amounts. `sameWay` rules out the opposite way, for amounts and balances whose signs are already settled.
    /// `breaks` are the rows where another account starts: a balance doesn't run on from the account above.
    static func run(_ amounts: [Cents?], _ balances: [Cents?], oldestFirst: Bool?, sameWay: Bool = false,
                    breaks: Set<Int> = []) -> (oldestFirst: Bool, opposite: Bool, oppositeSure: Bool)? {
        guard amounts.count == balances.count, amounts.count >= 2 else { return nil }
        // Oldest first: each balance is the one above plus this row's amount. Newest first: the one above is this
        // one plus the amount above.
        var hits = [0, 0, 0, 0], steps = 0
        for i in 1..<amounts.count where !breaks.contains(i) {
            guard let above = balances[i - 1], let here = balances[i], let amountAbove = amounts[i - 1], let amount = amounts[i] else { continue }
            steps += 1
            let step = here - above
            if step == amount { hits[0] += 1 }
            if step == -amount { hits[1] += 1 }
            if step == -amountAbove { hits[2] += 1 }
            if step == amountAbove { hits[3] += 1 }
        }
        let allowed = (oldestFirst.map { $0 ? [0, 1] : [2, 3] } ?? [0, 1, 2, 3]).filter { !sameWay || $0 % 2 == 0 }
        guard steps > 0, let best = allowed.max(by: { hits[$0] < hits[$1] }), hits[best] > 0, hits[best] * 5 >= steps * 4 else { return nil }
        // When more than one reading fits as well (equal amounts on one day), a balance that moves the way the
        // amounts do is the likelier, and then oldest first.
        let fitting = [0, 2, 1, 3].filter { allowed.contains($0) && hits[$0] == hits[best] }
        let pick = fitting.first ?? best
        return (pick < 2, pick % 2 == 1, fitting.allSatisfy { $0 % 2 == pick % 2 })
    }

    // MARK: Guessing the layout

    /// What's known about one column from the rows that hold transactions.
    private struct Column {
        var filled = 0, numbers = 0, withCents = 0, negatives = 0, withLetters = 0, length = 0
        var values = Set<String>()
        /// Every cell that has something in it is a number.
        var isNumeric: Bool { numbers == filled }
        /// A column of amounts: all numbers, nearly all written with cents.
        var isMoney: Bool { filled > 0 && isNumeric && withCents * 5 >= filled * 4 }
    }

    /// Works out which column holds what, from the header's names where the file has a header and from what's in
    /// the columns where it doesn't. Nil when the text isn't a table of transactions: no column of dates, no
    /// amounts, or nothing to describe them.
    public static func guess(_ text: String) -> Guess? {
        let mark = CSVText.separator(of: text)
        let table = CSVText.table(text, separator: mark)
        func cell(_ row: [String], _ column: Int) -> String { column < row.count ? row[column] : "" }
        func isDay(_ s: String) -> Bool { CSVText.day(s, order: .monthFirst) != nil || CSVText.day(s, order: .dayFirst) != nil }
        let most = table.map(\.count).max() ?? 0
        guard most >= 3 else { return nil }

        // The date column is the one where the most rows hold a date. Those rows are the transactions.
        let dated = (0..<most).map { c in table.filter { $0.count >= 3 && isDay(cell($0, c)) }.count }
        guard let top = dated.max(), top > 0, let likely = dated.firstIndex(of: top),
              let first = table.firstIndex(where: { $0.count >= 3 && isDay(cell($0, likely)) }) else { return nil }

        // The row above the first transaction is a header when it's all names: no dates, no numbers.
        var names: [String]?
        if first > 0 {
            let above = table[first - 1]
            if above.count >= 3, above.filter({ $0.contains(where: \.isLetter) }).count >= 2,
               !above.contains(where: { isDay($0) || CSVText.amount($0) != nil }) {
                names = above.map(CSVText.tidy)
            }
        }
        func named(_ column: Int, _ words: [String]) -> Bool {
            guard let names, column < names.count else { return false }
            return words.contains { names[column].contains($0) }
        }
        // With a header, the date column goes by its name: one called a date, and of two, the day it posted, which
        // is what the bank's own records go by. Never the column that names the account: an account number of
        // eight digits can read as a date on every row.
        let accountWords = ["account", "compte", "card", "carte", "folio"]
        var dateColumn = likely
        if names != nil {
            func rank(_ c: Int) -> (Int, Int) { (named(c, ["post"]) ? 2 : named(c, ["date"]) ? 1 : 0, dated[c]) }
            let dateLike = (0..<most).filter { dated[$0] > 0 && !named($0, accountWords) }
            if let best = dateLike.max(by: { rank($0) < rank($1) || (rank($0) == rank($1) && $0 > $1) }) { dateColumn = best }
        }
        let data = table[first...].filter { $0.count >= 3 && isDay(cell($0, dateColumn)) }
        guard !data.isEmpty else { return nil }
        let width = data.map(\.count).max() ?? most

        var columns = [Column](repeating: Column(), count: width)
        for row in data {
            for c in 0..<width {
                let v = cell(row, c)
                guard !v.isEmpty else { continue }
                columns[c].filled += 1
                if let n = CSVText.number(v) {
                    columns[c].numbers += 1
                    if n.decimals == 2 { columns[c].withCents += 1 }
                    if n.cents < 0 { columns[c].negatives += 1 }
                }
                if v.contains(where: \.isLetter) { columns[c].withLetters += 1 }
                columns[c].length += v.count
                columns[c].values.insert(v)
            }
        }

        var m = CSVMapping(separator: String(mark), header: names, width: width, date: dateColumn, description: [])
        var doubts = Set<Doubt>()
        // Columns of dates are spoken for, whichever one was picked. One that names the account isn't one of them.
        var taken = Set((0..<width).filter { dated[$0] * 2 > data.count && !named($0, accountWords) }).union([dateColumn])

        // By name, where there's a header. A named amount column needn't be written with cents; it does need to
        // hold numbers.
        if names != nil {
            let accountColumns = (0..<width).filter { !taken.contains($0) && named($0, accountWords) && !named($0, ["balance", "solde", "amount", "montant"]) }
            if let c = accountColumns.first(where: { named($0, ["number", "numero"]) }) ?? accountColumns.first(where: { !named($0, ["type"]) }) ?? accountColumns.first {
                m.account = c
            }
            taken.formUnion(accountColumns)
            let outWords = ["debit", "withdraw", "retrait", "paid out", "money out"], inWords = ["credit", "deposit", "depot", "paid in", "money in"]
            for c in 0..<width where !taken.contains(c) && columns[c].isNumeric {
                // A name with a word each way ("Debit/Credit", "Débit/Crédit") is one column of signed amounts.
                let out = named(c, outWords), into = named(c, inWords)
                if named(c, ["balance", "solde"]) { if m.balance == nil { m.balance = c; taken.insert(c) } }
                else if out && into, columns[c].filled > 0 { if m.amount == nil { m.amount = c; taken.insert(c) } }
                else if out { if m.debit == nil { m.debit = c; taken.insert(c) } }
                else if into { if m.credit == nil { m.credit = c; taken.insert(c) } }
                else if named(c, ["amount", "montant", "cad"]), columns[c].filled > 0 { if m.amount == nil { m.amount = c; taken.insert(c) } }
            }
            // A column each way beats a single one, should a file have both.
            if m.debit != nil || m.credit != nil { m.amount = nil }
        }

        // By what's in them, for whatever the names didn't settle.
        var lone: Int?
        let money = (0..<width).filter { !taken.contains($0) && columns[$0].isMoney }
        if m.amount == nil && m.debit == nil && m.credit == nil {
            // Two columns side by side, never both filled in on one row and never negative: money out, then money in.
            let pair = money.first { a in
                money.contains(a + 1) && columns[a].negatives == 0 && columns[a + 1].negatives == 0
                    && data.allSatisfy { (CSVText.amount(cell($0, a)) ?? 0) == 0 || (CSVText.amount(cell($0, a + 1)) ?? 0) == 0 }
            }
            if let pair {
                m.debit = pair; m.credit = pair + 1
            } else if let one = money.first(where: { columns[$0].negatives > 0 }) ?? money.first {
                m.amount = one
                lone = one
            } else {
                return nil
            }
            taken.formUnion([m.amount, m.debit, m.credit].compactMap { $0 })
        }

        // Which way the dates read, when numbers alone don't say.
        let dates = data.map { cell($0, dateColumn) }
        let monthFirst = dates.map { CSVText.day($0, order: .monthFirst) }, dayFirst = dates.map { CSVText.day($0, order: .dayFirst) }
        let asMonths = monthFirst.compactMap { $0 }, asDays = dayFirst.compactMap { $0 }
        if asMonths.count != asDays.count {
            m.dateOrder = asMonths.count > asDays.count ? .monthFirst : .dayFirst
        } else if monthFirst != dayFirst {
            // Both read. A statement's dates run in order, which only one reading may keep. Failing that, month
            // first, as most Canadian banks write it.
            func inOrder(_ days: [Day]) -> Bool { days == days.sorted() || days == days.sorted(by: >) }
            m.dateOrder = !inOrder(asMonths) && inOrder(asDays) ? .dayFirst : .monthFirst
            doubts.insert(.dateOrder)
        }
        // Which way the rows run, from the first account whose dates differ: a file that holds several accounts
        // puts one after the other, so the file's first and last dates say nothing.
        let days = data.map { CSVText.day(cell($0, dateColumn), order: m.dateOrder) }
        let owners = data.map { row in m.account.map { cell(row, $0) } ?? "" }
        let breaks = Set(data.indices.dropFirst().filter { owners[$0] != owners[$0 - 1] })
        var oldestFirst: Bool?
        var start = 0
        for end in Array(breaks).sorted() + [data.count] where oldestFirst == nil {
            if let a = days[start], let b = days[end - 1], a != b { oldestFirst = a < b }
            start = end
        }

        // The balance: by name, or the column that runs with the amounts. Either way, how it runs says whether the
        // file counts money owed as positive.
        var amounts = data.map { m.value($0) }
        func runs(_ column: Int) -> (oldestFirst: Bool, opposite: Bool, oppositeSure: Bool)? {
            run(amounts, data.map { CSVText.amount(cell($0, column)) }, oldestFirst: oldestFirst, breaks: breaks)
        }
        if m.balance == nil, let found = money.first(where: { !taken.contains($0) && runs($0) != nil }) {
            m.balance = found; taken.insert(found)
        }
        var opposite = m.balance.flatMap(runs)?.opposite

        // A lone column of amounts, none negative, beside an empty column: likely one of a pair whose other half
        // has nothing in it this time (a statement with only withdrawals, or only deposits). Kept as a single
        // column, a later file's other half would go unread. The balance says which half this is: it falls as
        // money goes out. Without one, it's left as it is and flagged.
        if let one = lone, columns[one].negatives == 0 {
            func empty(_ c: Int) -> Bool { c >= 0 && c < width && !taken.contains(c) && columns[c].filled == 0 }
            if opposite == true, empty(one + 1) {
                (m.amount, m.debit, m.credit) = (nil, one, one + 1)
            } else if opposite == false, empty(one - 1) {
                (m.amount, m.debit, m.credit) = (nil, one - 1, one)
            } else if empty(one + 1) || empty(one - 1) {
                doubts.insert(.columns)
            }
            if m.amount == nil {
                taken.formUnion([one - 1, one, one + 1].filter { $0 == m.debit || $0 == m.credit })
                amounts = data.map { m.value($0) }
                opposite = m.balance.flatMap(runs)?.opposite
            }
        }

        if m.amount != nil {
            // One column of amounts. Most rows of a statement are money going out, so when most are positive the
            // file is counting money out as positive. It's a guess either way without a column each.
            let signed = amounts.compactMap { $0 }.filter { $0 != 0 }
            let positive = signed.filter { $0 > 0 }.count
            if positive * 2 > signed.count { m.amountFlipped = true; doubts.insert(.sign) }
            else if positive * 2 == signed.count { doubts.insert(.sign) }
            m.balanceFlipped = m.amountFlipped != (opposite ?? false)
        } else {
            m.balanceFlipped = opposite ?? false
        }

        // The account: by name, or a column that says the same thing on every row and looks like an account or
        // card number.
        if m.account == nil, names == nil {
            m.account = (0..<width).first { c in
                !taken.contains(c) && !columns[c].isMoney && columns[c].filled * 5 >= data.count * 4 && columns[c].values.count <= 3
                    && columns[c].values.allSatisfy { v in v.contains("*") || v.filter(\.isNumber).count >= 4 }
            }
        }
        if let account = m.account { taken.insert(account) }

        // The description: by name, or the column of words with the most to say. A column that repeats the same
        // few words (a transaction type, the branch's name) says little, and one that never changes says nothing.
        let worded = (0..<width).filter { !taken.contains($0) && columns[$0].filled > 0 && columns[$0].withLetters * 2 > columns[$0].filled }
        func weight(_ c: Int) -> Double {
            let length = Double(columns[c].length) / Double(columns[c].filled)
            if data.count >= 2, columns[c].values.count == 1 { return length / 20 }
            return data.count >= 4 ? length * Double(columns[c].values.count) / Double(columns[c].filled) : length
        }
        let byName = worded.first { named($0, ["description"]) } ?? worded.first { named($0, ["payee", "merchant", "name", "detail", "libelle", "narrative", "particulars"]) }
        guard let main = byName ?? worded.max(by: { weight($0) < weight($1) }) else { return nil }
        m.description = [main]
        // "Description 1" and "Description 2", or a description and its sub-description, are read together. A
        // second one with nothing in it in this file is kept too: a later file may fill it in.
        if named(main, ["description"]) {
            m.description += (0..<width).filter { c in
                c != main && !taken.contains(c) && named(c, ["description"]) && (worded.contains(c) || columns[c].filled == 0)
            }
        }

        let sure = m.balance.flatMap(runs)?.oppositeSure == true
        return Guess(mapping: m, doubts: doubts, balanceOpposite: m.amount != nil && sure ? opposite : nil)
    }
}
