import { Result } from "effect"
import { type Cents, type Day, Days, Money } from "../../shared-kernel/index.ts"
import { compactDay, plainAmount } from "./cells.ts"
import { empty, type FileRow, illegible, misdated, oneSpaced, type Read } from "./file-row.ts"

/*
 * OFX and QFX, which nearly every bank can export. The older tagged form, where a value has no closing tag, and the XML
 * form are read the same way.
 */

export const isOfx = (text: string): boolean => /<OFX>|OFXHEADER/i.test(text.slice(0, 4000))
/** "QFX" is OFX with Intuit's additions. */
export const ofxFormat = (text: string): "OFX" | "QFX" => (/<INTU\./i.test(text) ? "QFX" : "OFX")

// ── Tags ────────────────────────────────────────────────────────────────────────────────────────────────────────────

/** Wrapped values, which may hold < and &, as plain ones. */
const unwrapped = (text: string): string =>
  text.replace(/<!\[CDATA\[([\s\S]*?)(?:\]\]>|$)/g, (_, body: string) => body.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;"))

const named: Readonly<Record<string, string>> = { lt: "<", gt: ">", amp: "&", quot: '"', apos: "'", nbsp: "\u00A0" }
/** What Windows has at 128 to 159, which exports mean by those numbers. */
const windows = "€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008DŽ\u008F\u0090‘’“”•–—˜™š›œ\u009DžŸ"
const reference = (name: string): string | undefined => {
  const numbered = /^#(?:x([\da-f]+)|(\d+))$/i.exec(name)
  if (!numbered) return Object.hasOwn(named, name.toLowerCase()) ? named[name.toLowerCase()] : undefined
  const code = numbered[1] === undefined ? Number(numbered[2]) : Number.parseInt(numbered[1], 16)
  if (code >= 0x80 && code <= 0x9f) return windows[code - 0x80]
  return code === 0 || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff) ? undefined : String.fromCodePoint(code)
}
/** Each reference once, so text that was itself escaped is decoded no further. An "&" by itself, as in "A&W", stays. */
const decoded = (text: string): string => text.trim().replace(/&([^;&]{1,9});/g, (all, name: string) => reference(name) ?? all)

interface Tag {
  readonly name: string
  readonly isClosing: boolean
  readonly value: string
}
const tagsOf = (text: string): ReadonlyArray<Tag> =>
  [...unwrapped(text).matchAll(/<([^<>]*)>([^<]*)/g)].flatMap(([, inside = "", value = ""]) => {
    const tag = inside.trim().toUpperCase()
    if (/^[?!]/.test(tag) || tag.endsWith("/")) return []
    return [{ name: tag.replace(/^\//, "").split(/\s/)[0] ?? "", isClosing: tag.startsWith("/"), value: decoded(value) }]
  })

// ── Statements ──────────────────────────────────────────────────────────────────────────────────────────────────────

type Fields = Readonly<Record<string, string>>
interface Statement {
  readonly isCard: boolean
  readonly account: Fields
  readonly balance: Fields
  readonly transactions: ReadonlyArray<Fields>
}

/** What's between a tag and its closing one, or the next of its kind: older files leave closing tags out. */
const blocks = (tags: ReadonlyArray<Tag>, names: ReadonlyArray<string>): ReadonlyArray<{ readonly name: string; readonly inside: ReadonlyArray<Tag> }> => {
  const at = tags.flatMap((t, i) => (names.includes(t.name) ? [i] : []))
  return at.flatMap((i, n) => (tags[i]!.isClosing ? [] : [{ name: tags[i]!.name, inside: tags.slice(i + 1, at[n + 1] ?? tags.length) }]))
}
/** The first value of each. */
const fieldsOf = (tags: ReadonlyArray<Tag>): Fields =>
  Object.fromEntries(tags.filter((t) => !t.isClosing && t.value !== "").map((t) => [t.name, t.value] as const).toReversed())

const others = ["BANKACCTTO", "CCACCTTO", "PAYEE"]
/** The account or payee it went to has fields of its own. Of those only the name counts, where the transaction has none. */
const transactionOf = (tags: ReadonlyArray<Tag>): Fields => {
  let depth = 0
  const own: Array<Tag> = [], theirs: Array<Tag> = []
  for (const t of tags) {
    if (others.includes(t.name)) depth = Math.max(0, depth + (t.isClosing ? -1 : 1))
    else if (depth === 0) own.push(t)
    else if (t.name === "NAME") theirs.push(t)
  }
  return { ...fieldsOf(theirs), ...fieldsOf(own) }
}

const statementsOf = (text: string): ReadonlyArray<Statement> =>
  blocks(tagsOf(text), ["STMTRS", "CCSTMTRS"]).map(({ inside, name }) => {
    const transactions = blocks(inside, ["STMTTRN"]).map((b) => transactionOf(b.inside))
    const first = (...names: ReadonlyArray<string>): Fields => fieldsOf(blocks(inside, names)[0]?.inside ?? [])
    return { isCard: name === "CCSTMTRS", account: first("BANKACCTFROM", "CCACCTFROM"), balance: first("LEDGERBAL"), transactions }
  })

/** "-12.34", "+1,234.56", or "12,34" as some French exports write it. */
export const ofxAmount = (written: string): Cents | undefined => {
  const text = written.replace(/\s/g, "").replace(/^\+/, "")
  return plainAmount(text.includes(".") ? text : text.replaceAll(",", "."))
}
/** "20261204120000.000[-7:MST]" is December 4, 2026. */
export const ofxDay = (written: string): Day | undefined => compactDay(written.slice(0, 8))

const rowsOf = ({ account, balance, isCard, transactions }: Statement): Read<ReadonlyArray<Omit<FileRow, "index">>> => Result.gen(function*() {
  const type = isCard ? "Card" : (account["ACCTTYPE"] ?? "").toLowerCase().replace(/^./, (c) => c.toUpperCase())
  const number = account["ACCTID"] ?? "", accountText = [type, number].filter((t) => t !== "").join(" ") || "OFX"
  const dated = (written: string, row: string): Read<Day> => {
    const day = ofxDay(written)
    return day === undefined ? misdated(row, written) : Result.succeed(day)
  }
  const said = balance["BALAMT"], closing = said === undefined ? undefined : ofxAmount(said), asOf = balance["DTASOF"]
  if (said !== undefined && closing === undefined) return yield* illegible("The balance", said)
  const balanceDay = closing === undefined || asOf === undefined ? undefined : yield* dated(asOf, "The balance")

  const seen = new Map<string, number>()
  const rows: Array<Omit<FileRow, "index">> = []
  for (const t of transactions) {
    const written = t["TRNAMT"] ?? "", amount = ofxAmount(written), description = oneSpaced(t["NAME"] ?? t["MEMO"] ?? t["TRNTYPE"] ?? "")
    const called = description === "" ? "A transaction" : `The ${description} transaction`
    // Left out, it would be money gone without a word, and the closing balance has it.
    if (amount === undefined) return yield* illegible(called, written)
    const day = yield* dated(t["DTPOSTED"] ?? t["DTUSER"] ?? "", called)
    // Without an id from the bank, what the row says stands in for it.
    const own = t["FITID"] ?? `${Days.toIso(day)}|${amount}|${description}`, times = seen.get(own) ?? 0
    seen.set(own, times + 1)
    rows.push({ accountText, day, description, amount, externalId: `ofx|${number}|${own}${times > 0 ? `|${times}` : ""}` })
  }
  if (rows.length === 0) {
    // A quiet month still says where the account stands. Transactions that couldn't be read aren't a quiet month.
    return transactions.length === 0 && closing !== undefined && balanceDay !== undefined
      ? [{ accountText, day: balanceDay, description: "", amount: Money.zero, balance: closing, balanceDay, isBalanceOnly: true as const }] : []
  }
  const newestFirst = rows[0]!.day <= rows.at(-1)!.day ? rows.toReversed() : rows
  // The closing balance goes on the newest one it covers. One from before them all isn't the balance after any.
  const covered = newestFirst.filter((r) => balanceDay === undefined || r.day <= balanceDay)
  const newest = covered.reduce<(typeof covered)[number] | undefined>((best, r) => (best === undefined || r.day > best.day ? r : best), undefined)
  return newestFirst.map((r) => (r === newest && closing !== undefined ? { ...r, balance: closing, ...(balanceDay === undefined ? {} : { balanceDay }) } : r))
})

/** Its rows, numbered newest first. */
export const readOfx = (text: string): Read<ReadonlyArray<FileRow>> => Result.gen(function*() {
  const rows: Array<Omit<FileRow, "index">> = []
  for (const s of statementsOf(text)) rows.push(...yield* rowsOf(s))
  return rows.length === 0 ? yield* empty() : rows.map((r, index) => ({ ...r, index }))
})
