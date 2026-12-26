import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { amountIn, dayIn, separatorOf, table, tidy } from "../src/contexts/importing/cells.ts"
import { readByLayout } from "../src/contexts/importing/csv-layout.ts"
import { type FileRow, guessLayout, type KeptLayout, newestBalance, readBankFile, readingPositiveAs, readKnown, unsure } from "../src/contexts/importing/index.ts"
import { ofxAmount, ofxDay } from "../src/contexts/importing/ofx.ts"
import { textOf } from "../src/infrastructure/bank-file-text.ts"
import { type AccountId, type Cents, Days, Money } from "../src/shared-kernel/index.ts"
import { cardOfx, qfx } from "./support/statements.ts"

/* What each bank's download looks like. Every account number, payee and amount is made up. */

const nobody = () => new Map<string, AccountId>()
const file = (text: string, kept: ReadonlyArray<KeptLayout> = []) => Result.getOrThrow(readBankFile(text, kept, nobody))
const whyNot = (text: string, kept: ReadonlyArray<KeptLayout> = []) => {
  const r = readBankFile(text, kept, nobody)
  return Result.isFailure(r) ? r.failure.message : undefined
}
/** Without the guess: undefined when nothing known reads it. */
const known = (text: string, kept: ReadonlyArray<KeptLayout> = []) => {
  const r = readKnown(text, kept, nobody)
  return Result.isSuccess(r) ? r.success.format : undefined
}
const line = (r: FileRow) =>
  `${Days.toIso(r.day)} ${r.amount / 100} ${r.description}${r.accountText ? ` [${r.accountText}]` : ""}${r.balance === undefined ? "" : ` = ${r.balance / 100}`}`
const lines = (rows: ReadonlyArray<FileRow>) => rows.map(line)
const guessed = (text: string) => {
  const g = guessLayout(text)!, rows = Result.getOrThrow(readByLayout(g.layout, text))!
  return { layout: g.layout, doubts: [...g.doubts], rows, amounts: rows.map((r) => r.amount / 100) }
}
const by = (layout: Parameters<typeof readByLayout>[0], text: string) => Result.getOrThrow(readByLayout(layout, text))

describe("a CSV's cells", () => {
  it("IM-15: a day, however a bank writes it, and nothing else", () => {
    const the4th = Days.fromIso("2026-12-04")
    for (const written of [
      "2026-12-04", "2026/12/04", "20261204", "2026-12-04T10:15:00", "2026-12-04 10:15:00", "12/04/2026 00:00:00", "12/4/2026", "12-04-26", "04 Dec 2026",
      "4-Dec-2026", "Dec. 4, 2026", "December 4, 2026", "4 déc. 2026", "12/04/2026 9:05 PM"
    ]) expect([written, dayIn(written)]).toEqual([written, the4th])
    expect([dayIn("04/12/2026", "dayFirst"), dayIn("04/12/2026"), dayIn("13/11/2026"), dayIn("13/11/2026", "dayFirst")])
      .toEqual([the4th, Days.fromIso("2026-04-12"), undefined, Days.fromIso("2026-11-13")])
    expect(["1 juin 2026", "1 juil. 2026", "15 août 2026"].map((t) => Days.toIso(dayIn(t)!))).toEqual(["2026-06-01", "2026-07-01", "2026-08-15"])
    for (const written of [
      "", "COFFEE SHOP", "1,234.56", "1 234,56", "-4.50", "12.50", "2026-02-30", "20261304", "12345678", "4500000000005560", "Payment 12 Dec",
      "Dec 4 2026 COFFEE", "12/04"
    ]) expect([written, dayIn(written), dayIn(written, "dayFirst")]).toEqual([written, undefined, undefined])
  })
  it.each([
    ["$1,234.56", 1234.56], ["-1234.5", -1234.5], ["(12.00)", -12], ["12.00-", -12], ["+5", 5], ["−$5.25", -5.25], ["1 234,56", 1234.56], ["1\u202F234,56", 1234.56],
    ["1.234,56", 1234.56], ["12,34", 12.34], ["1,234", 1234], [".5", 0.5], ["$0.00", 0], ["", undefined], ["-", undefined], ["n/a", undefined], ["CAD$", undefined],
    ["1e5", undefined], ["12.34.56", undefined], ["0x10", undefined]
  ])("IM-16: %s is %s", (written, dollars) => expect(amountIn(written)).toBe(dollars === undefined ? undefined : Math.round(dollars * 100)))
  it("IM-17: come apart by a comma, a semicolon or a tab, which a quoted one can hold", () => {
    const commas = 'Date,Description,Amount\n2026-12-04,"COFFEE; TEA, AND ""MORE""",-4.50\n2026-12-03,BOOKS,-20.00\n'
    expect([separatorOf(commas), table(commas, ",")[1]]).toEqual([",", ["2026-12-04", 'COFFEE; TEA, AND "MORE"', "-4.50"]])
    const semicolons = "Date;Description;Retrait;Dépôt;Solde\r\n2026-12-04; CAFÉ ;4,50;;1608,63\r\n2026-12-01;LOYER;1650,00;;1613,13\r\n"
    expect([separatorOf(semicolons), table(semicolons, ";")[1]]).toEqual([";", ["2026-12-04", "CAFÉ", "4,50", "", "1608,63"]])
    expect(separatorOf("Date\tDescription\tAmount\n2026-12-04\tCOFFEE, TEA\t-4.50\n")).toBe("\t")
    expect([" Date-Posted ", "Dépôt", "CAD$"].map(tidy)).toEqual(["date posted", "depot", "cad$"])
  })
})

const chequing = `11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
12/01/2026,RENT MAPLE COURT,1650.00,,1830.12
12/02/2026,TFR-TO 9990001,200.00,,1630.12
12/04/2026,STREAMING CO,16.99,,1613.13
12/04/2026,COFFEE SHOP,4.50,,1608.63`
const card = `11/20/2026,PAYMENT - THANK YOU,,500.00,10.12
12/03/2026,FURNITURE BARN,1234.56,,1244.68
12/05/2026,IRON GYM,42.00,,1286.68`
const severalAccounts = `"Account Type","Account Number","Transaction Date","Cheque Number","Description 1","Description 2","CAD$","USD$"
Chequing,01234-5551234,11/13/2026,,"PAYROLL","NORTHWIND LOGISTICS",2480.12,,
Chequing,01234-5551234,12/1/2026,,"RENT MAPLE COURT","",-1650.00,,
Chequing,01234-5551234,12/4/2026,,"COFFEE SHOP","",-4.50,,
Visa,4500000000005560,12/3/2026,,"FURNITURE BARN","ANYTOWN",-1234.56,,
Visa,4500000000005560,12/5/2026,,"IRON GYM","",-42.00,,`
const amountSecond = `12/4/2026,-4.50,-,"POS Purchase","COFFEE SHOP"
12/4/2026,-16.99,-,"POS Purchase","STREAMING CO"
12/2/2026,-200.00,-,"Transfer","TO SAVINGS 9990001"
12/1/2026,-1650.00,-,"Bill Payment","RENT MAPLE COURT"
11/13/2026,2480.12,-,"Payroll Deposit","NORTHWIND LOGISTICS"`
const manyColumns = `"CAISSE DU PLATEAU","81530001234","EOP","2026/11/13",00001,"PAIE NORTHWIND LOGISTIQUE","",,2480.12,,,,,3480.12
"CAISSE DU PLATEAU","81530001234","EOP","2026/12/01",00002,"LOYER COUR DES ERABLES","",1650.00,,,,,,1830.12
"CAISSE DU PLATEAU","81530001234","EOP","2026/12/04",00003,"CAFE DU COIN","",4.50,,,,,,1825.62`
const nameAndMemo = `Date,Transaction,Name,Memo,Amount
11/13/2026,CREDIT,PAYROLL NORTHWIND LOGISTICS,Direct deposit,2480.12
12/1/2026,DEBIT,RENT MAPLE COURT,Pre-authorized,-1650
12/2/2026,DEBIT,STREAMING CO,,-16.99
12/4/2026,DEBIT,COFFEE SHOP,,-4.5
12/5/2026,OTHER,,Interest Paid,0.37`
const purchasesPositive = `Date,Date Processed,Description,Amount
05 Dec 2026,06 Dec 2026,IRON GYM,42.00
03 Dec 2026,04 Dec 2026,FURNITURE BARN,"1,234.56"
20 Nov 2026,20 Nov 2026,PAYMENT RECEIVED - THANK YOU,-500.00`

describe("nothing is left out without a word", () => {
  const known5 = '"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n"c-0",12/04/2026,"COFFEE",,4.50,,\n'
  it("a row whose day and amount are both unreadable stops the file, and an empty one or the names again don't", () => {
    expect(whyNot(`${known5}"c-0",11/31/2026,"SHOES",,n/a,,\n`)).toBe("Row 3's date, 11/31/2026, isn't a real date, so nothing was imported from this file.")
    expect(whyNot(`${known5}"c-0",12/05/2026,"SHOES",,20.00,,n/a\n`)).toMatch(/^Row 3.*n\/a/)
    expect(whyNot(qfx.replace(/(<LEDGERBAL>\s*<BALAMT>)[^<]*/, "$1n/a"))).toMatch(/^The balance.*n\/a/)
    expect(file(`${known5}"c-0",,"Pending",,,,\n${known5}`).rows).toHaveLength(2)
  })
  it("a described row with an amount and no day stops a file with names, and a total doesn't", () => {
    const rows = "Date,Description,Amount\n2026-12-01,RENT,-900.00\n2026-12-02,BOOKS,-20.00\n2026-12-03,COFFEE,-4.50\n2026-12-04,PAY,1200.00\n"
    expect(whyNot(`${rows}n/a,SHOES,-25.00\n`)).toBe("Row 6's date, n/a, isn't a real date, so nothing was imported from this file.")
    expect(file(`${rows}Total,,275.50\n`).rows).toHaveLength(4)
  })
  it("a row whose day doesn't exist stops the file, however little is left of it or whatever its amount says", () => {
    const misdated = (n: number, date: string) => `Row ${n}'s date, ${date}, isn't a real date, so nothing was imported from this file.`, cut = (n: number) => `Row ${n} stops before its last column, so nothing was imported from this file.`
    for (const date of ["11/31/2026", "20261131", "Nov 31, 2026"]) expect(whyNot(`${known5}"c-0","${date}","SHOES",,25.00\n`)).toBe(cut(3))
    expect(file(`${known5}"Thank you",3 pages\n`).rows).toHaveLength(1)
    const rows = "Date,Description,Amount\n2026-12-01,RENT,-900.00\n2026-12-02,BOOKS,-20.00\n2026-12-03,COFFEE,-4.50\n2026-12-04,PAY,1200.00\n"
    expect(whyNot(`${rows}2026-11-31,SHOES,n/a\n`)).toBe(misdated(6, "2026-11-31"))
    expect(whyNot(`${rows}2026-11-31,SHOES\n`)).toBe(cut(6))
    for (const more of ["Date,Description,Amount\n", "4 rows,\n", "2026,\n", "December 2026,\n", "Total,,n/a\n"]) expect(file(`${rows}${more}`).rows).toHaveLength(4)
    expect(whyNot("Date,Amount,Description\n2026-12-01,-900.00,RENT\n2026-12-02,-20.00,BOOKS\n2026-12-03,-4.50,COFFEE\n2026-12-04,1200.00,PAY\n2026-11-31,-25.00\n")).toBe(misdated(6, "2026-11-31"))
  })
  it("a quote that never closes stops the file, and one inside a name doesn't", () => {
    const head = "Date,Amount,Description\n2026-12-01,-900.00,RENT\n2026-12-02,-20.00,", why = "A quote opens in row 3 and doesn't close, so nothing was imported from this file."
    expect(whyNot(`${head}"BOOKS\n2026-12-03,-4.50,COFFEE\n`)).toBe(why)
    expect(whyNot(`${head}"BOOKS\n2026-12-03,-4.50,"COFFEE"\n2026-12-04,-5.50,TEA\n`)).toBe(why)
    expect(file(`${head}"12" PIPE"\n2026-12-03,-4.50,12" PIPE\n`).rows.map((r) => r.description)).toEqual(["RENT", '12" PIPE', '12" PIPE'])
    expect(whyNot(`${known5}"c-0",12/05/2026,"SHOES,,20.00,,\n"c-0",12/06/2026,"TEA",,2.00,,\n`)).toBe(why)
  })
})

describe("working out how a CSV is laid out", () => {
  it("from what's in the columns, where they have no names", () => {
    const c = guessed(chequing)
    expect(c.layout).toMatchObject({ width: 5, date: 0, description: [1], debit: 2, credit: 3, balance: 4, amountFlipped: false, balanceFlipped: false })
    expect([c.layout.header, c.layout.amount, c.layout.account, c.doubts, c.amounts]).toEqual([undefined, undefined, undefined, [], [2480.12, -1650, -200, -16.99, -4.5]])
    expect(c.rows.map((r) => r.index)).toEqual([4, 3, 2, 1, 0])
    // A card's balance is what's owed, so it comes in below zero.
    const visa = guessed(card)
    expect([visa.layout.balanceFlipped, visa.amounts, visa.rows.at(-1)!.balance]).toEqual([true, [500, -1234.56, -42], -128_668])
    const second = guessed(amountSecond)
    expect(second.layout).toMatchObject({ date: 0, amount: 1, description: [4] })
    expect([second.layout.balance, second.doubts, second.rows.map((r) => r.index)]).toEqual([undefined, [], [0, 1, 2, 3, 4]])
    const many = guessed(manyColumns)
    expect(many.layout).toMatchObject({ date: 3, description: [5], debit: 7, credit: 8, balance: 13, account: 1, width: 14, balanceFlipped: false })
    expect([many.amounts, many.rows[0]!.accountText]).toEqual([[2480.12, -1650, -4.5], "81530001234"])
  })
  it("IM-22: from their names", () => {
    const all = guessed(severalAccounts)
    expect(all.layout).toMatchObject({ date: 2, account: 1, amount: 6, description: [4, 5] })
    expect([all.doubts, all.rows[0]!.description, all.rows[3]!.accountText]).toEqual([[], "PAYROLL NORTHWIND LOGISTICS", "4500000000005560"])
    // A second description that's empty this time is still read when a later file fills it in.
    const empty = guessed(severalAccounts.replace('"NORTHWIND LOGISTICS"', '""').replace('"ANYTOWN"', '""'))
    expect([empty.layout.description, by(empty.layout, severalAccounts)![0]!.description]).toEqual([[4, 5], "PAYROLL NORTHWIND LOGISTICS"])
    const likeADate = guessed("Account Number,Date,Description,Amount\n20261204,2026-11-13,PAYROLL NORTHWIND,2480.12\n20261204,2026-12-01,RENT MAPLE COURT,-1650.00\n20261204,2026-12-02,STREAMING CO,-16.99\n")
    expect([likeADate.layout.date, likeADate.layout.account, likeADate.rows[0]!.accountText]).toEqual([1, 0, "20261204"])
    const posted = "Transaction Date,Posted Date,Description,Amount\n2026-12-01,2026-12-03,RENT MAPLE COURT,-1650.00\n2026-12-04,2026-12-05,COFFEE SHOP,-4.50\n"
    expect(guessed(posted).layout.date).toBe(1)
    const above = guessed(`Following data is valid as of 20261205101500 (Year/Month/Day/Hour/Minute/Second)

First Bank Card,Transaction Type,Date Posted, Transaction Amount,Description

'5000111122223333',CREDIT,20261113,2480.12,[DN]PAYROLL NORTHWIND
'5000111122223333',DEBIT,20261201,-1650.0,[PR]RENT MAPLE COURT
'5000111122223333',DEBIT,20261204,-4.5,[PR]COFFEE SHOP`)
    expect(above.layout.header).toEqual(["first bank card", "transaction type", "date posted", "transaction amount", "description"])
    expect([above.layout.date, above.layout.amount, above.layout.account, above.amounts]).toEqual([2, 3, 0, [2480.12, -1650, -4.5]])
    const named = guessed(nameAndMemo)
    expect([named.layout.description, named.doubts, named.rows[4]!.description, named.amounts[1]]).toEqual([[2], [], "Interest Paid", -1650])
    const french = guessed(`Date;Description;Catégorie;Retrait;Dépôt;Solde
2026-12-04;CAFÉ DU COIN;Restaurants;4,50;;1 825,62
2026-12-01;LOYER COUR DES ÉRABLES;Logement;1 650,00;;1 830,12
2026-11-13;PAIE NORTHWIND LOGISTIQUE;Revenus;;2 480,12;3 480,12`)
    expect(french.layout).toMatchObject({ separator: ";", debit: 3, credit: 4, balance: 5, description: [1], balanceFlipped: false })
    expect(french.amounts).toEqual([-4.5, -1650, 2480.12])
  })
  it("IM-19, IM-20: says what the file can't settle", () => {
    const visa = guessed(purchasesPositive)
    expect([visa.layout.amountFlipped, visa.doubts, visa.amounts]).toEqual([true, ["sign"], [-42, -1234.56, 500]])
    const dates = (...rows: ReadonlyArray<string>) => {
      const { doubts, layout } = guessed(["Date,Description,Amount", ...rows].join("\n"))
      return [layout.dateOrder, doubts]
    }
    expect(dates("03/04/2026,COFFEE SHOP,-4.50", "05/04/2026,BOOKS,-20.00")).toEqual(["monthFirst", ["dateOrder"]])
    // Only day first keeps them in order. Still a doubt.
    expect(dates("02/12/2026,COFFEE SHOP,-4.50", "01/12/2026,BOOKS,-20.00", "03/11/2026,SHOES,-80.00")).toEqual(["dayFirst", ["dateOrder"]])
    expect(dates("02/12/2026,COFFEE SHOP,-4.50", "13/11/2026,BOOKS,-20.00")).toEqual(["dayFirst", []])
    expect(Result.isFailure(unsure(new Set(["columns", "dateOrder", "sign"]))) && unsure(new Set(["columns", "dateOrder", "sign"])).pipe(Result.merge).message).toBe(
      "Financy can't be sure whether its dates put the day or the month first, which amounts are money in and which are money out or which column is which, so it hasn't read this file. If your bank offers an OFX or QFX download, that one reads without guessing.")
  })
  it("the answer about the sign turns the balance round with it", () => {
    const g = guessLayout("Date,Description,Amount,Balance\n2026-11-13,PAY,2480.12,3480.12\n2026-11-20,REFUND,100.00,3580.12\n2026-12-01,RENT,-1650.00,1930.12\n")!
    const read = (into: "moneyIn" | "moneyOut") => by(readingPositiveAs(into, g), "Date,Description,Amount,Balance\n2026-11-13,PAY,2480.12,3480.12\n")!.map((r) => [r.amount, r.balance])
    expect([[...g.doubts], read("moneyIn"), read("moneyOut")]).toEqual([["sign"], [[248_012, 348_012]], [[-248_012, -348_012]]])
  })
  it("IM-21: keeps both halves of a pair when one is empty this time", () => {
    const out = guessed("11/30/2026,RENT MAPLE COURT,1650.00,,1830.12\n12/02/2026,TFR-TO 9990001,200.00,,1630.12\n12/04/2026,COFFEE SHOP,4.50,,1625.62\n")
    expect(out.layout).toMatchObject({ debit: 2, credit: 3, balance: 4, balanceFlipped: false })
    expect([out.doubts, out.amounts, by(out.layout, chequing)![0]!.amount]).toEqual([[], [-1650, -200, -4.5], 248_012])
    const into = guessed("11/13/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12\n11/27/2026,PAYROLL NORTHWIND LOGISTICS,,2480.12,5960.24\n")
    expect([into.layout.debit, into.layout.credit, into.doubts, into.amounts]).toEqual([2, 3, [], [2480.12, 2480.12]])
    const noBalance = "12/01/2026,RENT MAPLE COURT,1650.00,\n12/02/2026,TFR-TO 9990001,200.00,\n12/04/2026,COFFEE SHOP,4.50,\n", unsure = guessed(noBalance)
    expect([unsure.layout.amount, unsure.layout.debit, unsure.doubts.includes("columns")]).toEqual([2, undefined, true])
    expect(by(unsure.layout, `${noBalance}12/05/2026,PAYROLL NORTHWIND,,2480.12\n12/06/2026,BOOKS,20.00,\n12/07/2026,SHOES,80.00,\n`)).toBeUndefined()
  })
  it("IM-23: doesn't read what's laid out another way", () => {
    for (const text of ["Name,Email,Phone\nSam Sample,sam@example.com,555-0100\n", "Date,Amount\n2026-12-04,-4.50\n", "", "just some words\n"]) expect(guessLayout(text)).toBeUndefined()
    const { layout } = guessed(chequing), named = guessed(nameAndMemo).layout
    expect(by(layout, card)).toHaveLength(3)
    for (const text of [amountSecond, manyColumns, severalAccounts, `${chequing}\n12/05/2026,REFUND,25.00,110.00\n`, `${chequing}\n12/05/2026,REFUND,,25.00,1633.63,EXTRA\n`]) {
      expect(by(layout, text)).toBeUndefined()
    }
    expect([by(named, purchasesPositive), by(named, chequing), by(named, `${nameAndMemo}\n12/6/2026,DEBIT,BOOKSHOP,,-31.20\n`)!.length]).toEqual([undefined, undefined, 6])
    // An amount that's more than money here can be isn't passed over.
    expect(by(layout, `${chequing}\n12/05/2026,TYPO,99999999999.00,,1.00\n`)).toBeUndefined()
  })
  it("IM-24: numbers each account's rows by its own dates, or on one day by its balance", () => {
    const { layout, rows } = guessed(`Account,Date,Description,Amount,Balance
5551234,12/04/2026,COFFEE SHOP,-4.50,1613.13
5551234,12/04/2026,STREAMING CO,-16.99,1596.14
4500000000005560,11/20/2026,PAYMENT - THANK YOU,500.00,-786.68
4500000000005560,11/20/2026,IRON GYM,-42.00,-828.68`)
    expect(layout).toMatchObject({ account: 0, date: 1, amount: 3, balance: 4, amountFlipped: false, balanceFlipped: false })
    expect(rows.map((r) => r.index)).toEqual([1, 0, 3, 2])
    const parking = (a: string, b: string) => guessed(`Date,Description,Amount,Balance\n12/04/2026,PARKING,-5.00,${a}\n12/04/2026,PARKING,-5.00,${b}\n`).rows.map((r) => r.index)
    expect([parking("90.00", "95.00"), parking("95.00", "90.00")]).toEqual([[0, 1], [1, 0]])
  })
})

const fullAccount = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"
"Chequing Plan - 0 - 55501234-cheq-0",12/04/2026 00:00:00,"Point of Sale  COFFEE SHOP","","$4.50","$0.00","$1,408.63"
"Chequing Plan - 0 - 55501234-cheq-0",12/01/2026 00:00:00,"Bill Payment RENT MAPLE COURT","","$1,650.00","$0.00","$1,413.13"
"Savings Plan - 0 - 55501234-sav-0",12/02/2026 00:00:00,"Transfer In from chequing","","$0.00","$200.00","$5,200.00"`
const dashed = `2026-11-13,PAYROLL NORTHWIND LOGISTICS,,2480.12,3480.12
2026-12-01,RENT MAPLE COURT,1650.00,,1830.12
2026-12-02,TFR-TO 9990001,200.00,,1630.12
2026-12-04,STREAMING CO,16.99,,1613.13`
const withBalances = [
  "2026-11-13 2480.12 PAYROLL NORTHWIND LOGISTICS = 3480.12", "2026-12-01 -1650 RENT MAPLE COURT = 1830.12", "2026-12-02 -200 TFR-TO 9990001 = 1630.12",
  "2026-12-04 -16.99 STREAMING CO = 1613.13"
]
const keeping = (name: string, text: string): KeptLayout => ({ account: name as AccountId, name, layout: guessLayout(text)!.layout })

describe("which reader takes a file", () => {
  it("IM-10: one that names each row's account", () => {
    const { format, guess, rows } = file(fullAccount), [cheq, sav] = ["Chequing Plan - 0 - 55501234-cheq-0", "Savings Plan - 0 - 55501234-sav-0"]
    expect([format, guess, lines(rows)]).toEqual(["Bank CSV", undefined, [
      `2026-12-04 -4.5 Point of Sale COFFEE SHOP [${cheq}] = 1408.63`, `2026-12-01 -1650 Bill Payment RENT MAPLE COURT [${cheq}] = 1413.13`,
      `2026-12-02 200 Transfer In from chequing [${sav}] = 5200`
    ]])
  })
  it("IM-11: one without names, with the account in its fifth column or none", () => {
    const c = "4500********5560", visa = file(`2026-12-05,IRON GYM,42.00,,${c}\n2026-12-03,FURNITURE  BARN,1234.56,,${c}\n2026-11-20,PAYMENT THANK YOU,,500.00,${c}\n`)
    expect([visa.format, lines(visa.rows)]).toEqual(["Bank CSV without headings", [`2026-12-05 -42 IRON GYM [${c}]`, `2026-12-03 -1234.56 FURNITURE BARN [${c}]`, `2026-11-20 500 PAYMENT THANK YOU [${c}]`]])
    const four = "2026-12-04,STREAMING CO,16.99,\n2026-11-13,PAYROLL,,2480.12\n"
    for (const text of [four, four.replaceAll("\n", ",\n")]) expect(lines(file(text).rows)).toEqual(["2026-12-04 -16.99 STREAMING CO [Bank download]", "2026-11-13 2480.12 PAYROLL [Bank download]"])
    expect(known("2026-12-05,IRON GYM,42.00,,4500000000005560\n2026-11-20,PAYMENT THANK YOU,,500.00,4500000000005560\n")).toBe("Bank CSV without headings")
  })
  it("IM-12, IM-14: any other is left to the guess, which reads it right", () => {
    const signed = "2026-11-13,PAYROLL NORTHWIND LOGISTICS,2480.12,3480.12\n2026-12-01,RENT MAPLE COURT,-1650.00,1830.12\n2026-12-02,TFR-TO 9990001,-200.00,1630.12\n2026-12-04,STREAMING CO,-16.99,1613.13\n"
    const dayFirst = dashed.replace(/^2026-(\d\d)-(\d\d)/gm, "$2-$1-2026"), timed = dashed.replace(/^(\S{10}),/gm, "$1 09:30:00,"), slashed = dashed.replace(/^2026-(\d\d)-(\d\d)/gm, "$1/$2/2026")
    const headed = `Date,Description,Withdrawals,Deposits,Balance\n${dashed}`
    for (const text of [dashed, signed, dayFirst, timed, slashed, headed]) {
      const read = file(text)
      expect([known(text), read.format, [...read.guess!.doubts], lines(read.rows)]).toEqual([undefined, "CSV", [], withBalances])
    }
    const second = file("2026-12-04,-4.50,-,POS Purchase,COFFEE SHOP\n2026-12-02,-200.00,-,Transfer,TO SAVINGS 9990001\n2026-12-01,-1650.00,-,Bill Payment,RENT MAPLE COURT\n2026-11-13,2480.12,-,Payroll Deposit,NORTHWIND LOGISTICS\n")
    expect([second.guess!.layout.amount, second.guess!.layout.description, second.rows[0]!.amount]).toEqual([1, [4], -450])
  })
  it("IM-13: one that would be misread in part isn't read by it at all", () => {
    const gym = "2026-12-05,IRON GYM,42.00,,4500********5560\n"
    for (const text of [
      `${gym}2026-12-03,FURNITURE BARN,"1 234.56",,4500********5560\n`, `${gym}2026/12/03,FURNITURE BARN,1234.56,,4500********5560\n`, `${gym}2026-12-03,FURNITURE BARN,1234.56\n`,
      `${gym}2026-12-03,FURNITURE BARN,12.00,12.00,4500********5560\n`
    ]) expect(known(text)).toBeUndefined()
    // Whole numbers that run with the amounts are balances. The guess wants cents, so it's refused.
    expect(whyNot("2026-11-13,PAYROLL NORTHWIND,,2480,3480\n2026-12-01,RENT MAPLE COURT,1650,,1830\n2026-12-04,STREAMING CO,17,,1813\n")).toContain("isn't a format the app knows yet")
    expect(whyNot("")).toBe("The file has no transactions in it.")
  })
  it("IM-18: a column named both ways is one of signed amounts", () => {
    const text = (name: string) => `Date,Description,${name},Balance\n2026-11-13,PAY,2480.12,3480.12\n2026-12-01,RENT,-1650.00,1830.12\n2026-12-04,GYM,-16.99,1813.13\n`
    for (const name of ["Debit/Credit", "Withdrawals / Deposits", "Débit/Crédit"]) {
      const { guess, rows } = file(text(name))
      expect([guess!.layout.amount, guess!.layout.debit, [...guess!.doubts], rows.map((r) => r.amount)]).toEqual([2, undefined, [], [248_012, -165_000, -1_699]])
    }
    const pair = file("Date,Description,Debit,Credit,Balance\n2026-11-13,PAY,,2480.12,3480.12\n2026-12-01,RENT,1650.00,,1830.12\n")
    expect([pair.guess!.layout.debit, pair.guess!.layout.credit]).toEqual([2, 3])
  })
  it("IM-02, IM-03: a layout an account keeps comes after the bank's own, and before the one without names", () => {
    const kept = [keeping("Chequing", dashed)], read = file(dashed, kept)
    expect([read.format, read.guess, lines(read.rows), read.rows.every((r) => r.account === ("Chequing" as AccountId))]).toEqual(["CSV", undefined, withBalances, true])
    expect(known(fullAccount, [...kept, keeping("Savings", fullAccount)])).toBe("Bank CSV")
    expect(known("2026-12-04,COFFEE SHOP,4.50,,4500********5560\n2026-12-01,PAYMENT,,500.00,4500********5560\n", [keeping("Chequing", chequing), keeping("Visa", purchasesPositive)])).toBe("Bank CSV without headings")
    expect(whyNot(chequing, [keeping("Everyday Chequing", chequing), keeping("Rewards Visa", card)])).toBe(
      "This file could be for Everyday Chequing or Rewards Visa: their statements are laid out the same way, and it doesn't say which account it's from.")
  })
  it("a file that names its accounts says whose it is, whoever keeps its layout", () => {
    const named = keeping("Chequing", severalAccounts), { account: _, ...bare } = named.layout
    const visa: KeptLayout = { account: "Visa" as AccountId, name: "Visa", layout: bare }
    const owners = () => new Map([["01234-5551234", "Chequing" as AccountId], ["4500000000005560", "Visa" as AccountId]])
    for (const kept of [[named, visa], [visa, named]]) {
      const { rows } = Result.getOrThrow(readBankFile(severalAccounts, kept, owners))
      expect([rows.some((r) => r.account !== undefined), rows[3]!.accountText]).toEqual([false, "4500000000005560"])
    }
    expect(file(severalAccounts, [visa]).rows.every((r) => r.account === visa.account)).toBe(true)
  })
})

const quiet = (balance: string) => `<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CCACCTFROM><ACCTID>4500000000004510</ACCTID></CCACCTFROM>
<BANKTRANLIST><DTSTART>20261107</DTSTART></BANKTRANLIST>${balance}</CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`

describe("OFX and QFX", () => {
  it("IM-05: reads the tagged form", () => {
    const { format, rows } = file(qfx)
    expect([format, lines(rows.toSorted((a, b) => b.index - a.index))]).toEqual(["QFX", [
      "2026-11-13 2480.12 PAYROLL NORTHWIND LOGISTICS", "2026-12-01 -1650 RENT MAPLE COURT", "2026-12-02 -200 Transfer to savings", "2026-12-04 -16.99 STREAMING & CO",
      "2026-12-04 -4.5 COFFEE SHOP"
    ].map((l, i) => `${l} [Checking 000-7781234]${i === 4 ? " = 3184.52" : ""}`)])
    expect([rows.at(-1)!.externalId, new Set(rows.map((r) => r.externalId)).size]).toEqual(["ofx|000-7781234|90001", 5])
  })
  it("IM-05: reads the XML form", () => {
    const { format, rows } = file(cardOfx), c = "Card 4500000000005560"
    expect([format, lines(rows), rows.map((r) => r.index)]).toEqual(["OFX", [
      `2026-12-05 -42 IRON GYM [${c}] = -1286.44`, `2026-12-03 -1234.56 FURNITURE <BARN> [${c}]`, `2026-11-20 500 PAYMENT - THANK YOU [${c}]`
    ], [0, 1, 2]])
  })
  it.each([
    ["CAF&#201; L&#x2019;&#xC9;TOILE", "CAFÉ L’ÉTOILE"], ["CAF&#201; L&#146;&#201;TOILE", "CAFÉ L’ÉTOILE"],
    ["A&amp;W &lt;DRIVE-IN&gt; &quot;N&apos; GO&quot;", "A&W <DRIVE-IN> \"N' GO\""], ["A&W; B & C &#; &#xZZ; &bogus;", "A&W; B & C &#; &#xZZ; &bogus;"],
    ["&amp;#201; &amp;lt; &amp;amp;", "&#201; &lt; &amp;"], ["&constructor; &#xD800;", "&constructor; &#xD800;"]
  ])("IM-06: a name written %s", (written, name) => expect(file(qfx.replace("<NAME>COFFEE SHOP", `<NAME>${written}`)).rows[0]!.description).toBe(name))
  it("nothing in a wrapped value is a reference", () => {
    expect(file(cardOfx.replace("FURNITURE <BARN>", "R&#201;NO &amp; <BARN>")).rows[1]!.description).toBe("R&#201;NO &amp; <BARN>")
  })
  it("IM-55: a closing balance keeps its own day, and goes on the newest row it covers", () => {
    const closing = (day: string) => file(qfx.replace("3184.52<DTASOF>20261204", `3184.52<DTASOF>${day}`)).rows.filter((r) => r.balance !== undefined).map((r) => [Days.toIso(r.day), Days.toIso(r.balanceDay!)])
    expect([closing("20261207120000.000[-7:MST]"), closing("20261202"), closing("20261001")]).toEqual([[["2026-12-04", "2026-12-07"]], [["2026-12-02", "2026-12-02"]], []])
  })
  it("IM-08, IM-09: a quiet month gives its balance alone, and anything less is refused", () => {
    expect(file(quiet("<LEDGERBAL><BALAMT>0.00</BALAMT><DTASOF>20261206</DTASOF></LEDGERBAL>")).rows).toEqual([{
      accountText: "Card 4500000000004510", day: Days.fromIso("2026-12-06"), balanceDay: Days.fromIso("2026-12-06"), description: "", amount: 0, balance: 0, isBalanceOnly: true, index: 0
    }])
    const noAmounts = cardOfx.replace(/<TRNAMT>[^<]*/g, "<TRNAMT>")
    for (const text of [quiet(""), quiet("<LEDGERBAL><BALAMT>0.00</BALAMT></LEDGERBAL>")]) expect(whyNot(text)).toBe("The file has no transactions in it.")
    expect(whyNot(noAmounts)).toBe("The IRON GYM transaction has no amount, so nothing was imported from this file.")
    // Never all but one of them.
    expect(whyNot(cardOfx.replace("<TRNAMT>-42,00", "<TRNAMT>n/a"))).toBe("The IRON GYM transaction's amount, n/a, isn't one Financy can read, so nothing was imported from this file.")
  })
  it("rows the bank gave no id, or the same one, are told apart", () => {
    const ids = file(qfx.replaceAll(/<FITID>\d+/g, "").replace("STREAMING &amp; CO", "COFFEE SHOP").replace("-16.99", "-4.50")).rows.map((r) => r.externalId)
    expect(ids.slice(0, 2)).toEqual(["ofx|000-7781234|2026-12-04|-450|COFFEE SHOP|1", "ofx|000-7781234|2026-12-04|-450|COFFEE SHOP"])
  })
  it("its days and amounts", () => {
    expect([ofxDay("2026130112"), ofxDay("20260230"), Days.toIso(ofxDay("20261204120000[-5:EST]")!)]).toEqual([undefined, undefined, "2026-12-04"])
    expect(["12,34", "+1,234.56", "-0.5", "n/a"].map(ofxAmount)).toEqual([1_234, 123_456, -50, undefined])
  })
})

describe("a day that doesn't exist", () => {
  const full = (date: string) => `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n"9990001",12/01/2026,"RENT",,1650.00,,1830.12\n"9990001",${date},"BAKERY",,42.00,,1788.12\n`
  const ofx = (date: string, asOf = "20261204") => qfx.replace("<DTPOSTED>20261202", `<DTPOSTED>${date}`).replace("<DTASOF>20261204</L", `<DTASOF>${asOf}</L`)
  const plain = (date: string) => `Date,Description,Amount,Balance\n2026-11-13,PAY,2480.12,3480.12\n2026-12-01,RENT,-1650.00,1830.12\n2026-12-02,TFR,-200.00,1630.12\n${date},BAKERY,-42.00,1588.12\n2026-12-04,STREAMING CO,-16.99,1571.13\n`
  it("IM-04: refuses the whole file, naming the row and the date as it's written", () => {
    const says = (row: string, date: string) => `${row}'s date, ${date}, isn't a real date, so nothing was imported from this file.`
    for (const date of ["11/31/2026", "02/29/2026", "13/05/2026", "12/00/2026"]) expect(whyNot(full(date))).toBe(says("Row 3", date))
    for (const date of ["20261131", "20260229", "20261305", "20261200"]) expect(whyNot(ofx(date))).toBe(says("The Transfer to savings transaction", date))
    for (const date of ["2026-11-31", "2026-02-29", "2026-13-05", "2026-12-00"]) expect(whyNot(plain(date))).toBe(says("Row 5", date))
    expect(whyNot(ofx("20261131<DTUSER>20261130"))).toBe(says("The Transfer to savings transaction", "20261131"))
    expect(whyNot(ofx("20261202", "20261131"))).toBe(says("The balance", "20261131"))
    expect([whyNot(full("")), whyNot(plain(""))]).toEqual(["Row 3 has no date, so nothing was imported from this file.", "Row 5 has no date, so nothing was imported from this file."])
  })
  it("a real one, and a row with neither a date nor an amount, are fine", () => {
    expect([file(full("02/29/2028")).rows.length, file(ofx("20280229")).rows.length, file(plain("2028-02-29")).rows.length]).toEqual([2, 5, 5])
    expect(file(`${full("12/03/2026")}"9990001",,"NOTE",,,,\n`).rows).toHaveLength(2)
  })
  it("by a kept layout: another width is another layout, and its own names are its own file", () => {
    const { layout } = guessLayout(chequing)!, headed = guessLayout(plain("2026-12-03"))!.layout
    const why = (l: typeof layout, text: string) => {
      const r = readByLayout(l, text)
      return Result.isFailure(r) ? r.failure.message : r.success?.length
    }
    expect(why(layout, `${chequing}\n11/31/2026,REFUND,,25.00,1638.13,EXTRA\n`)).toBeUndefined()
    expect(why(layout, `${chequing}\n11/31/2026,REFUND,,25.00,1638.13\n`)).toContain("Row 6's date, 11/31/2026")
    expect(why(headed, "Date,Description,Amount,Balance\n2026-11-31,BAKERY,-42.00,1588.12\n2026-02-30,BOOK NOOK,-17.50,1570.62\n")).toContain("Row 2's date, 2026-11-31")
  })
})

describe("the text of a file", () => {
  it("IM-01: reads the same however it was saved", () => {
    const french = qfx.replace("COFFEE SHOP", "CAFÉ L’ÉTOILE"), windows = Uint8Array.from(french, (c) => (c === "’" ? 0x92 : c.charCodeAt(0)))
    const utf16 = (isBig: boolean) => {
      const bytes = new Uint8Array(2 + french.length * 2), view = new DataView(bytes.buffer)
      for (const [i, c] of [..."\uFEFF", ...french].entries()) view.setUint16(i * 2, c.charCodeAt(0), !isBig)
      return bytes
    }
    const utf8 = new TextEncoder().encode(french), marked = Uint8Array.from([0xef, 0xbb, 0xbf, ...utf8])
    for (const bytes of [utf8, marked, windows, utf16(true), utf16(false)]) expect(textOf(bytes)).toBe(french)
    expect(file(textOf(Uint8Array.from([0xef, 0xbb, 0xbf, ...new TextEncoder().encode(fullAccount)]))).format).toBe("Bank CSV")
  })
})

it("the sums are exact", () => expect(Money.sum(file(chequing).rows.map((r) => r.amount))).toBe(60_863 as Cents))

describe("a FullAccount file", () => {
  const full = (...rows: ReadonlyArray<string>) => `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n${rows.join("\n")}\n`
  const rows = ['"cheq-0",12/01/2026,"RENT",,1000.00,,2000.00', '"cheq-0",12/04/2026,"COFFEE",,4.50,,1995.50', '"cheq-0",12/04/2026,"GROCER",,95.50,,1900.00']
  it("ends on its latest balance, whichever way it runs", () => {
    for (const some of [rows, rows.toReversed(), rows.slice(1), rows.slice(1).toReversed()]) {
      expect(newestBalance(file(full(...some)).rows, Days.day(2026, 12, 7))).toMatchObject({ amount: 190_000, day: Days.day(2026, 12, 4) })
    }
  })
  it("is refused for an amount that can't be read, never taken as nothing", () => {
    expect(whyNot(full(rows[0]!, '"cheq-0",12/02/2026,"SHOES",,CAD 5.00,,'))).toBe("Row 3's amount, CAD 5.00, isn't one Financy can read, so nothing was imported from this file.")
    expect(whyNot(full(rows[0]!, 'cheq-0,12/02/2026,SHOES,,25.00'))).toBe("Row 3 stops before its last column, so nothing was imported from this file.")
    expect(file(full(rows[0]!, "End of file,,", "Printed 12/07/2026")).rows.length).toBe(1)
  })
  it("nor is a file read by a kept layout", () => {
    const some = (last: string) => `Date,Description,Withdrawals,Deposits,Balance\n${[1, 2, 3, 4].map((n) => `2026-12-0${n},SHOP ${n},10.00,,${500 - n * 10}.00`).join("\n")}\n${last}\n`
    const kept = [keeping("Chequing", some("2026-12-05,SHOES,25.00,,435.00"))]
    expect(whyNot(some("2026-12-05,SHOES,n/a,,435.00"), kept)).toBe("Row 6's amount, n/a, isn't one Financy can read, so nothing was imported from this file.")
    expect(whyNot(some("2026-12-05,SHOES,25.00,,n/a"), kept)).toBe("Row 6's amount, n/a, isn't one Financy can read, so nothing was imported from this file.")
    expect(file(some("2026-12-05,Thank you for banking with us,,,"), kept).rows.length).toBe(4)
  })
  it("nor is a row left out that stops short, or whose day isn't one", () => {
    expect(whyNot(full(rows[0]!, '"cheq-0",12/02/2026'))).toBe("Row 3 stops before its last column, so nothing was imported from this file.")
    const some = (last: string) => `Date,Description,Withdrawals,Deposits,Balance\n${[1, 2, 3, 4].map((n) => `2026-12-0${n},SHOP ${n},10.00,,${500 - n * 10}.00`).join("\n")}\n${last}\n`
    const kept = [keeping("Chequing", some("2026-12-05,SHOES,25.00,,435.00"))]
    for (const last of ["2026-12-05", "2026-12-05,SHOES"]) {
      expect(whyNot(some(last), kept)).toBe("Row 6 stops before its last column, so nothing was imported from this file.")
    }
    expect(whyNot(some("31 Nov 2026,SHOES,25.00,,435.00"), kept)).toContain("31 Nov 2026")
    expect(file(some("Thank you"), kept).rows.length).toBe(4)
  })
  it("nor is a column that's named for money, because of a word in it", () => {
    const one = (last: string) => `Date,Description,Withdrawals,Deposits,Balance\n2026-12-01,SHOP,10.00,,490.00\n2026-12-02,CAFE,5.00,,485.00\n2026-12-03,MARKET,20.00,,465.00\n2026-12-03,BOOKS,9.00,,456.00\n${last}\n`
    for (const last of ["2026-12-04,PAY,,pending,456.00", "2026-12-04,SHOES,pending,,456.00"]) {
      expect(whyNot(one(last))).toBe("Row 6's amount, pending, isn't one Financy can read, so nothing was imported from this file.")
    }
    const typed = "Date,Description,Debit/Credit,Amount\n2026-12-01,SHOP,Debit,-10.00\n2026-12-02,PAY,Credit,25.00\n2026-12-03,CAFE,Debit,-5.00\n"
    expect(guessed(typed).amounts).toEqual([-10, 25, -5])
  })
})
