import { Result } from "effect"
import { assistantInSentence } from "../../../contexts/assistance/index.ts"
import { change, type Household, type HouseholdCommand } from "../../../contexts/household/index.ts"
import type { FileRow } from "../../../contexts/importing/index.ts"
import { type Account, debtKinds, findAccount } from "../../../contexts/ledger/index.ts"
import { type AccountId, type Cents, type Day, Days, type EntryId, Money } from "../../../shared-kernel/index.ts"
import { NotDealt, refuse, together } from "../../dealing.ts"
import { isClosingNow, isSpendingMoney, withRows } from "../../import-file.ts"
import { day, type Given, group, listOf, money, needed, oneOf, text } from "../arguments.ts"
import { answers, type Asked, did, tool } from "../tool.ts"
import { accountSent, accountWords, statementKinds } from "../which-account.ts"
import { counted, formatMoney, iso, mediumDate } from "../words.ts"
import { opening } from "./accounts.ts"

/*
 * A bank or card statement that an assistant read off a page. It goes in as a downloaded file does, after a check that a file doesn't need: what was
 * read has to add up, the opening balance and the rows coming to the closing balance to the cent.
 */

const bothBalances = "It needs the statement's opening and closing balance."
const takes = {
  account: needed(group({
    name: needed(text("The account's name in the app when it's already there (get_finance_context lists them). Otherwise what to call it, e.g. “Chequing ••4567”."), "It needs the account's name, in `account.name`."),
    kind: needed(oneOf(statementKinds, "loan: a line of credit or a loan. A mortgage isn't added this way.")),
    lastDigits: text("The last four digits of the account or card number, when the statement shows them. Never the whole number.")
  }), "It needs the account's name, in `account.name`."),
  from: day("The statement's first day, yyyy-mm-dd."),
  to: needed(day("The statement's last day, yyyy-mm-dd: the day its closing balance is as of."), "It needs the statement's last day, in `to`."),
  openingBalance: needed(money("Dollars, as printed. On a credit card or loan, the amount owed, positive (negative only if the account is in credit)."), bothBalances),
  closingBalance: needed(money("Dollars, as printed, the same way round as the opening balance."), bothBalances),
  rows: needed(listOf(needed(group({
    date: needed(day("yyyy-mm-dd. The transaction date when the statement shows two. Mind the year on a statement that runs over New Year.")), description: needed(text("As printed.")),
    amount: needed(money("Dollars, signed as the account sees it: money in is positive, money out negative. On a credit card or loan a purchase, fee or interest is negative, and a payment or refund is positive."))
  })), "Every transaction on the statement, in its order. Not the opening or closing balance lines, and not running balances."), "It has no transactions. To set what an account holds without any, use set_balance."),
  source: text("e.g. the PDF's file name")
}
type Sent = Given<typeof takes>

/** The most taken at once: a year of a busy account. */
const mostRows = 3_000
const mostProblems = 8
/** A purchase can be dated before the statement it's on begins, but not long before. */
const earlyDays = 31

const problemsIn = ({ from, rows, to }: Sent): ReadonlyArray<string> => {
  const earliest = Days.addDays(from ?? Days.addMonths(to, -12), -earlyDays)
  return rows.flatMap(({ amount, date, description }) => {
    const what = `“${description}”`
    return amount === 0 ? [`${what} on ${iso(date)} needs an amount, positive for money in and negative for money out.`]
      : date > to ? [`${what} is dated ${iso(date)}, after the statement ends (${iso(to)}).`]
      : date < earliest ? [`${what} is dated ${iso(date)}, long before the statement ${from === undefined ? "ends" : "begins"}. Check the year.`] : []
  })
}

/** Why what was read isn't the whole statement, or undefined when it adds up. */
const doesntAddUp = ({ account, closingBalance: closing, openingBalance: opening, rows }: Sent): string | undefined => {
  const owes = debtKinds.has(account.kind), moved = Money.sum(rows.map((r) => r.amount)), reached = owes ? Money.subtract(opening, moved) : Money.add(opening, moved)
  if (reached === closing) return undefined
  const out = formatMoney(Math.abs(reached - closing) as Cents), signs = owes ? "a purchase, fee or interest is negative and a payment or refund positive" : "money in is positive and money out negative"
  return `It doesn't add up: the opening balance of ${formatMoney(opening)} and its ${counted(rows.length, "transaction")} come to ${formatMoney(reached)}${owes ? " owed" : ""}, not the closing balance of ${formatMoney(closing)}. That's ${out} out. Look for a row that was missed, read twice or misread, and check the signs (${signs}).`
}

const problem = (sent: Sent, today: Day): string | undefined => {
  const { from, rows, to } = sent
  if (to > today) return `The statement ends on ${mediumDate(to)}, which hasn't come yet (today is ${mediumDate(today)}). Check the year.`
  if (from !== undefined && from > to) return `\`from\` (${iso(from)}) is after \`to\` (${iso(to)}).`
  if (rows.length > mostRows) return `That's ${rows.length} transactions. Add ${mostRows} or fewer at a time, a statement at a time.`
  const problems = problemsIn(sent)
  return problems.length > 0 ? problems.slice(0, mostProblems).join(" ") : doesntAddUp(sent)
}

const balanceOf = (h: Household, account: AccountId) => {
  const a = findAccount(h.ledger, account)
  return a && { amount: a.known.amount, day: a.known.day, isWaiting: a.waitingForBalance === true }
}

const add = (sent: Sent, { assistant, fresh, household: h, today }: Asked) => Result.gen(function*() {
  const { account: { kind, lastDigits, name }, closingBalance, from, source, to } = sent
  // Only the end of the number is ever kept, whatever was sent.
  const ending = lastDigits?.replace(/\D/g, "").slice(-4), digits = ending?.length === 4 ? ending : undefined
  const there = yield* accountSent(h, { name, kind, digits }, { name: "account.name", digits: "account.lastDigits" })
  if (sent.rows.length === 0) {
    return yield* refuse(there ? `It has no transactions. To set what ${there.name} holds, use set_balance.`
      : "It has no transactions, and the app has no such account yet. To make the account without any, use add_account, with the statement's closing balance and last day as its balance.")
  }
  const wrong = problem(sent, today)
  if (wrong !== undefined) return yield* refuse(wrong)

  const known = { amount: debtKinds.has(kind) ? Money.negate(closingBalance) : closingBalance, day: to }
  const account: Account = there ?? { id: fresh.id() as AccountId, name, kind, includeInCash: isSpendingMoney(kind), known: { ...known, setAt: fresh.now } }
  const before: ReadonlyArray<HouseholdCommand> = there ? [] : [opening(account, digits, fresh.id() as EntryId)]
  const failed = Result.mapError(({ message }: { readonly message: string }) => new NotDealt({ message }))
  const ready = yield* failed(change(h, together(before))), closing = { account: account.id, known }, closes = isClosingNow(ready, closing)
  // Statements run oldest first.
  const rows = sent.rows.map(({ amount, date, description }, i): FileRow => ({ accountText: name, account: account.id, day: date, description, amount, index: sent.rows.length - i, isReadOff: true }))
  const { command, record } = withRows(ready, { format: "read", rows, closing }, { name: `${source ?? "Statement"}, read by ${assistantInSentence(assistant)}` }, there ? [] : [name], today, fresh)
  const all = together([...before, command]), after = yield* failed(change(h, all))

  const was = balanceOf(h, account.id), isSame = JSON.stringify(was) === JSON.stringify(balanceOf(after, account.id)), { added, duplicates, matched, needsReview } = record
  const span = `${mediumDate(from ?? sent.rows.map((r) => r.date).reduce(Days.earliest))} to ${mediumDate(to)}`, isNew = added > 0 || !there
  const others = h.ledger.accounts.filter((a) => a.kind === kind).map((a) => a.name)
  const says = [
    `${isNew ? "Added" : "Nothing new on"} the statement for ${account.name}, ${span}: ${[
      `${counted(added, "transaction")} added`, ...(duplicates > 0 ? [`${duplicates} already in the app`] : []), ...(matched > 0 ? [`${matched} matched to scheduled items`] : []),
      ...(needsReview > 0 ? [`${needsReview} with no category yet`] : [])
    ].join(", ")}. It added up to its closing balance.`,
    !there ? [
      `Made the account ${accountWords(account)} for it, at the statement's closing balance as of ${mediumDate(to)}.`, ...(digits === undefined ? [] : ["Later statements and downloads find it by its last four digits."]),
      ...(others.length === 0 ? [] : [`If it's really one that was already there (${others.join(", ")}), the person can undo this in the app; then add it again with that name in \`account.name\`.`])
    ].join(" ")
      : closes ? `${account.name} ${isSame ? "already" : "now"} shows the statement's closing balance, as of ${mediumDate(to)}.`
      : `${account.name}'s balance was left as it is: the app has a newer one, as of ${mediumDate(account.known.day)}.`,
    ...(added > 0 ? ["A download of the same days from the bank (CSV, OFX or QFX) won't add these again where its dates and amounts are the same."] : [])
  ].join("\n")
  return yield* !isNew && isSame ? answers(says) : did(all, says, `added a statement for ${account.name}, ${span}: ${counted(added, "transaction")}${there ? "" : ", and made the account"}.`)
})

export const addingStatements = {
  add_statement: tool("Adds a bank or credit card statement you've read, for when the person has it as a PDF or on paper: the account, its opening and closing balance, and every transaction on it. The transactions go in as a downloaded statement's do: filed by the person's payee rules, matched to what's scheduled, and matched to receipts waiting for them. The account is made if the app doesn't have it, and takes the closing balance. Refused, changing nothing, unless the opening balance and the rows come to the closing balance to the cent, so a missed or misread row is caught: fix it and send the statement again. A row the account already has (same date and amount) isn't added twice, so the same statement or an overlapping one is safe to send again. When the person can download the account's transactions from their bank as CSV, OFX or QFX, dropping that file on the app is better: nothing is retyped.", takes, add)
}
