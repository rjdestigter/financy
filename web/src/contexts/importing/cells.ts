import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"

/* The cells of a bank's CSV, whatever its habits: what separates them, and the dates and amounts in them. */

export const separators = [";", "\t", ","] as const
export type Separator = (typeof separators)[number]
export type Row = ReadonlyArray<string>

/** The cell in a column, or "" where the row stops short of it. */
export const cell = (row: Row, column: number): string => row[column] ?? ""
export const hasLetters = (text: string): boolean => /\p{L}/u.test(text)

/** The one that splits the most lines into the same number of columns, three or more. With commas for decimals, the semicolons between columns win as they give more of them. */
export const separatorOf = (text: string): Separator => {
  const lines = text.split(/[\n\r\u0085\u2028\u2029]+/).filter((l) => l !== "").slice(0, 40).map((l) => l.replace(/"[^"]*("|$)/g, ""))
  const usual = separators.map((mark) => {
    const counts = lines.map((l) => l.split(mark).length - 1).filter((n) => n >= 2)
    const often = [...new Set(counts)].map((n) => ({ marks: n, lines: counts.filter((x) => x === n).length }))
    return { mark, ...(often.toSorted((a, b) => b.lines - a.lines || b.marks - a.marks)[0] ?? { marks: 0, lines: 0 }) }
  })
  const best = usual.reduce((a, b) => (b.lines > a.lines || (b.lines === a.lines && b.marks > a.marks) ? b : a))
  return best.lines === 0 ? "," : best.mark
}

export interface Sheet {
  readonly rows: ReadonlyArray<Row>
  /** Where a quoted cell runs on past its end, taking the rows after it into itself. */
  readonly runsOn: number | undefined
}

/**
 * The file as rows of cells, without the space around each. A quoted cell can hold the separator, a line end, and quotes written
 * twice. A quote anywhere else is a mark like any other, as in 12" PIPE.
 */
export const sheetIn = (text: string, separator: Separator): Sheet => {
  const rows: Array<Array<string>> = []
  let row: Array<string> = [], field = "", isQuoted = false, opened = 0, hasMark = false, hasLineEnd = false, runsOn: number | undefined
  const endField = () => {
    row.push(field.trim())
    field = ""
  }
  /** Whether nothing but space stands between a quote and the end of its cell. */
  const isAtEnd = (from: number): boolean => {
    let i = from
    while (text[i] === " " || text[i] === "\r") i++
    return i >= text.length || text[i] === separator || text[i] === "\n"
  }
  for (let i = 0; i < text.length; i++) {
    const c = text[i]!
    if (isQuoted) {
      if (c !== '"') {
        field += c
        hasLineEnd ||= c === "\n"
      } else if (text[i + 1] === '"') {
        field += '"'
        i++
      } else if (isAtEnd(i + 1)) {
        isQuoted = false
        // A cell over more than one line, with a quote inside it: that quote opened the next cell, and this one never closed.
        if (hasMark && hasLineEnd) runsOn ??= opened
      } else {
        field += c
        hasMark = true
      }
    } else if (c === '"' && field.trim() === "") {
      ;[isQuoted, hasMark, hasLineEnd, opened] = [true, false, false, rows.length + 1]
    }
    else if (c === separator) endField()
    else if (c === "\n") {
      endField()
      rows.push(row)
      row = []
    } else if (c !== "\r") field += c
  }
  if (field !== "" || row.length > 0) {
    endField()
    rows.push(row)
  }
  return { rows: rows.filter((r) => r.length > 1 || cell(r, 0) !== ""), runsOn: isQuoted ? runsOn ?? opened : runsOn }
}
export const table = (text: string, separator: Separator): ReadonlyArray<Row> => sheetIn(text, separator).rows

const plain = (text: string): string => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase()
/** A column's name as it's compared: "Date Posted", " date-posted" and "DATE POSTED" are one. */
export const tidy = (name: string): string => plain(name).split(/[^\p{L}\p{N}$]+/u).filter((w) => w !== "").join(" ")

// ── Dates ───────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Whether 12/04/2026 is December 4 or April 12. */
export type DateOrder = "monthFirst" | "dayFirst"

const monthStarts = [
  ["jan", 1], ["feb", 2], ["fev", 2], ["mar", 3], ["apr", 4], ["avr", 4], ["may", 5], ["mai", 5], ["juin", 6], ["jun", 6], ["juil", 7], ["jul", 7],
  ["aug", 8], ["aou", 8], ["sep", 9], ["oct", 10], ["nov", 11], ["dec", 12]
] as const
/** In English or French: "Dec", "déc", "juillet". */
const monthNamed = (text: string): number | undefined => {
  const name = plain(text)
  return /^\p{L}{3,}$/u.test(name) ? monthStarts.find(([start]) => name.startsWith(start))?.[1] : undefined
}
const real = (year: number, month: number, date: number): Day | undefined =>
  year >= 1990 && year <= 2100 && month >= 1 && month <= 12 && date >= 1 && date <= Days.daysInMonth(year, month) ? Days.day(year, month, date) : undefined

/** "20261204" */
export const compactDay = (text: string): Day | undefined =>
  /^\d{8}$/.test(text) ? real(Number(text.slice(0, 4)), Number(text.slice(4, 6)), Number(text.slice(6))) : undefined

/** "2026-12-04", "20261204", "12/4/2026", "04 Dec 2026", "Dec. 4, 2026" or "4 déc. 2026", also with a time after it. */
export const dayIn = (written: string, order: DateOrder = "monthFirst"): Day | undefined => {
  const text = written.trim()
  if (text.length < 6 || text.length > 40 || !/^[\p{L}\p{N}]/u.test(text)) return undefined
  if (/^\d{8}$/.test(text)) return compactDay(text)
  const [a = "", b = "", c = "", ...after] = (text[10] === "T" ? text.slice(0, 10) : text).split(/[ /\-.,]+/).filter((t) => t !== "")
  // Only a time may follow.
  if (c === "" || after.length > 4 || !after.every((t) => /^([\d:]+|am|pm)$/i.test(t))) return undefined
  const number = (t: string, digits: number): number => (/^\d+$/.test(t) && t.length <= digits ? Number(t) : Number.NaN)
  const year = (t: string): number => (t.length === 4 ? number(t, 4) : t.length === 2 ? 2000 + number(t, 2) : Number.NaN)
  const isYearFirst = a.length === 4, named = monthNamed(b) ?? monthNamed(a)
  const [y, m, d] = monthNamed(b) !== undefined ? (isYearFirst ? [number(a, 4), named!, number(c, 2)] : [year(c), named!, number(a, 2)])
    : named !== undefined ? [year(c), named, number(b, 2)]
    : isYearFirst ? [number(a, 4), number(b, 2), number(c, 2)]
    : order === "monthFirst" ? [year(c), number(a, 2), number(b, 2)] : [year(c), number(b, 2), number(a, 2)]
  return real(y, m, d)
}
/** Written as a day with its month's name, whether or not there is such a day: "31 Nov 2026". */
export const namesAMonth = (written: string): boolean => {
  const parts = written.trim().split(/[ /\-.,]+/).filter((t) => t !== "")
  return parts.length >= 3 && parts.slice(0, 3).filter((t) => /^\d{1,4}$/.test(t)).length === 2 && parts.slice(0, 2).some((t) => monthNamed(t) !== undefined)
}
/**
 * Written the way a day is, whether or not there is such a day: "11/31/2026", "20261131". A row that starts like one is a
 * transaction, however little is left of it.
 */
export const isWrittenAsDay = (written: string): boolean =>
  /^(\d{4}[/\-. ]\d{1,2}[/\-. ]\d{1,2}|\d{1,2}[/\-. ]\d{1,2}[/\-. ](\d{4}|\d{2}))(?![\d/\-.])/.test(written.trim()) || /^(19|20)\d\d(0\d|1[0-3])[0-3]\d$/.test(written.trim()) || namesAMonth(written)
export const isDay = (text: string): boolean => dayIn(text, "monthFirst") !== undefined || dayIn(text, "dayFirst") !== undefined

// ── Amounts ─────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface Figure {
  /** Missing when it's more than money here can be, as a long account number is. */
  readonly cents: Cents | undefined
  /** How many digits follow the decimal mark. Amounts nearly always have two; cheque numbers have none. */
  readonly decimals: number
}

/** "$1,234.56", "-1234.5", "(12.00)", "12.00-", "+5", "1 234,56" or "1.234,56". Nothing for what isn't a number. */
export const figure = (written: string): Figure | undefined => {
  let text = written.replace(/[\s$]/g, ""), isNegative = false
  const minus = (without: string) => {
    isNegative = true
    text = without
  }
  if (/^\(.*\)$/.test(text)) minus(text.slice(1, -1))
  if (/^[-−]/.test(text)) minus(text.slice(1))
  else if (text.startsWith("+")) text = text.slice(1)
  if (text.endsWith("-")) minus(text.slice(0, -1))
  // A comma is the decimal mark when one or two digits follow the last one, and no period does.
  const digits = /,[^,.]{1,2}$/.test(text)
    ? `${text.slice(0, text.lastIndexOf(",")).replace(/[.,]/g, "")}.${text.slice(text.lastIndexOf(",") + 1)}` : text.replaceAll(",", "")
  const read = /^(\d*)(?:\.(\d*))?$/.exec(digits)
  if (!read || digits.length > 16 || !/\d/.test(digits)) return undefined
  const cents = Money.centsFromDollars(Number(digits))
  return { cents: cents === undefined ? undefined : isNegative ? Money.negate(cents) : cents, decimals: read[2]?.length ?? 0 }
}
export const amountIn = (written: string): Cents | undefined => figure(written)?.cents

/** An amount in one of the layouts the app has always known, where a comma is only ever between thousands. */
export const plainAmount = (written: string): Cents | undefined => {
  const text = written.trim(), isBracketed = /^\(.*\)$/.test(text), inside = isBracketed ? text.slice(1, -1) : text
  const isNegative = /^[-−]/.test(inside), digits = (isNegative ? inside.slice(1) : inside).replace(/[$,]/g, "")
  if (!/^(\d+\.?\d*|\.\d+)$/.test(digits)) return undefined
  const cents = Money.centsFromDollars(Number(digits))
  return cents !== undefined && (isBracketed || isNegative) ? Money.negate(cents) : cents
}
