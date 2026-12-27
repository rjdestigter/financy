import { Result } from "effect"
import { change, jobsOf } from "../../../contexts/household/index.ts"
import { employmentOn, PayLineKind, type PayStatement, totalOf } from "../../../contexts/payroll/index.ts"
import { type Cents, type Day, Days, Money } from "../../../shared-kernel/index.ts"
import { NotDealt, refuse } from "../../dealing.ts"
import { type Keeping, keptAs } from "../../documents.ts"
import { pensionName } from "../../pay/figures.ts"
import { calculatorWords, type FiledStatement, filedWords, filingStatement } from "../../pay/file-statement.ts"
import { setYearEnd } from "../../pay/job-changes.ts"
import { paysThrough } from "../../pay/job-pays.ts"
import { yearsTax } from "../../pay/year-tax.ts"
import { quebecRules } from "../../pay/year-tax-words.ts"
import { asSent, day, type Given, group, listOf, money, needed, number, oneOf, text, whole } from "../arguments.ts"
import { maybe } from "../finding.ts"
import { type Asked, did, mayRead, nameOfCopy, tool } from "../tool.ts"
import { formatMoney, listed, mediumDate } from "../words.ts"

/* A pay statement an assistant read, and what the year's tax rests on beside them. */

const paid = {
  employer: needed(text("As printed, e.g. “Acme Robotics Inc.”.")), payDate: needed(day()), from: day("Start of the pay period, yyyy-mm-dd."), to: day("End of the pay period, yyyy-mm-dd."),
  items: needed(listOf(needed(group({
    name: needed(text("As printed, in the statement's own language, e.g. “Regular”, “Federal Tax”, “Impôt provincial”, “EE RRSP $”, “Ltd”, “Er Rrsp”.")),
    kind: needed(oneOf(PayLineKind.literals, "earning: pay (regular, vacation, sabbatical, overtime, cash bonus). incomeTax: income tax withheld. Most statements have one line, federal and provincial together, often just called “Federal Tax”; a Quebec statement has two, federal and Quebec's own, and each is its own item of this kind. cpp: Canada Pension Plan, or the Quebec Pension Plan (QPP, RRQ) on a Quebec statement. cpp2: the second, additional contribution (CPP2, QPP2). ei: Employment Insurance (AE). qpip: Quebec Parental Insurance Plan (RQAP), on Quebec statements only. rrsp: your own RRSP (REER) contribution taken off. deduction: anything else taken off (benefit premiums, union dues, co-pay, LTD, a territory's payroll tax). benefit: a taxable benefit you don't get as cash (employer RRSP match, life insurance, gift cards).")),
    amount: needed(money("This pay, in dollars, positive (also for deductions), except an earning printed negative (unpaid leave, pay taken back), which stays negative. 0 when only a year-to-date figure is shown.")),
    yearToDate: money("The year-to-date figure, in dollars, positive, except a negative earning's."), hours: number()
  })), "Every line on the statement: earnings, deductions (statutory and others) and taxable benefits, including ones with only a year-to-date figure this time (amount 0). Statements from any province or territory work, in English or French.")),
  net: needed(money("Net pay deposited, in dollars. Earnings less deductions must equal it to the cent.")),
  deposit: text("The scheduled item the pay is deposited by, if its name isn't in the employer's name. Only needed for the first statement."),
  document: text("Optional: the full path of the statement's PDF on this computer, so the app keeps a copy you can open from it. Leave it out if you don't have the file on disk.")
}
type Sent = Given<typeof paid>

/** Only an earning keeps its sign: a negative one is pay taken back. The rest is taken off however it's printed. */
const printed = ({ amount, hours, kind, name, yearToDate }: Sent["items"][number]) => {
  const signed = (c: Cents): Cents => (kind === "earning" ? c : Money.cents(Math.abs(c)))
  return { name, kind, amount: signed(amount), ...(yearToDate === undefined ? {} : { yearToDate: signed(yearToDate) }), ...(hours === undefined ? {} : { hours }) }
}

/** How far ahead the next pay is looked for. */
const lookAhead = 45
const nextPay = ({ household: h, job, statement: s }: FiledStatement): string | undefined => {
  const ahead = paysThrough(h, job, Days.addDays(s.payDate, lookAhead)).filter((p) => p.working !== undefined && p.pay.payDate > s.payDate).map((p) => p.pay), [next] = ahead.toSorted((a, b) => a.payDate - b.payDate)
  if (!next) return undefined
  const at = employmentOn(s, job, h.daysOff.province), pension = totalOf(next, "cpp"), insurance = totalOf(next, "ei")
  return [
    `Next pay (${mediumDate(next.payDate)}) is expected to be ${formatMoney(next.net)}: income tax ${formatMoney(totalOf(next, "incomeTax"))}${pension + insurance > 0 ? `, ${pensionName(at)} ${formatMoney(pension)}, EI ${formatMoney(insurance)}` : ""}.`,
    // Said as the app says it elsewhere, so the assistant can pass it on.
    ...(at === "QC" ? [quebecRules] : [])
  ].join(" ")
}

const add = ({ deposit, document, employer, items, net, payDate, ...period }: Sent, asked: Asked) => Result.gen(function*() {
  const { fresh, household: h } = asked, keeps = yield* maybe(document, (path): Result.Result<Keeping, NotDealt> => keptAs(path, "pay statements", payDate))
  const statement: Omit<PayStatement, "id" | "items"> = { payDate, net, note: "", ...asSent(period), ...(keeps ? { document: nameOfCopy(asked, keeps) } : {}) }
  const filed = yield* filingStatement(h, { employer, ...(deposit === undefined ? {} : { deposit }), statement: { ...statement, items: items.map(printed) } }, fresh), next = nextPay(filed)
  return yield* did(filed.command, [
    `${filedWords(filed)}${keeps ? " Kept a copy of the document with it." : ""}`, mayRead(asked) ? filed.deposit.full : filed.deposit.withoutAmounts, calculatorWords(filed.household, filed.job, filed.statement),
    ...(next === undefined ? [] : [next])
  ].join("\n"), `filed your pay statement for ${mediumDate(payDate)} (${formatMoney(net)} deposited).`, keeps)
})

// ── The year's tax ──────────────────────────────────────────────────────────────────────────────────────────────────

const forTheYear = {
  otherIncome: money("Dollars expected this year outside the job (interest, dividends)."), extraRRSP: money("Dollars of RRSP contributions made outside payroll, deducted this year."),
  rrspRoom: money("RRSP deduction limit, in dollars, from the notice of assessment."), rrspRoomYear: whole("The year that limit is for.", 1990, 2200)
}
const inWhole = (c: Cents): string => formatMoney(c, { decimals: false })

const setDetails = ({ extraRRSP, otherIncome, rrspRoom, rrspRoomYear }: Given<typeof forTheYear>, asked: Asked) => Result.gen(function*() {
  const { household: h } = asked, [main] = jobsOf(h)
  if (!main) return yield* refuse("There are no pay statements yet; add one with add_pay_statement first.")
  if (otherIncome === undefined && extraRRSP === undefined && rrspRoom === undefined) {
    return yield* refuse(rrspRoomYear === undefined ? "Nothing to set: give otherIncome, extraRRSP or rrspRoom." : "`rrspRoomYear` says which year `rrspRoom` is for: give that too.")
  }
  const ofYear = rrspRoomYear ?? main.rrspRoomYear, set = [
    ...(otherIncome === undefined ? [] : [`other income ${formatMoney(otherIncome)}`]), ...(extraRRSP === undefined ? [] : [`RRSP outside payroll ${formatMoney(extraRRSP)}`]),
    ...(rrspRoom === undefined ? [] : [`RRSP limit ${inWhole(rrspRoom)}${ofYear === undefined ? "" : ` for ${ofYear}`}`])
  ]
  const { command } = yield* setYearEnd(h, { ...(otherIncome === undefined ? {} : { otherIncome }), ...(extraRRSP === undefined ? {} : { extraRRSP }), ...(rrspRoom === undefined ? {} : { rrspRoom, rrspRoomYear: ofYear }) })
  const after = yield* Result.mapError(change(h, command), ({ message }) => new NotDealt({ message }))
  const newest = main.statements.map((s) => s.payDate).reduce<Day | undefined>((a, b) => (a === undefined ? b : Days.latest(a, b)), undefined), { year } = Days.civil(newest ?? asked.today)
  const tax = mayRead(asked) ? yearsTax(after, year) : undefined
  const comes = tax && (tax.refund >= 0 ? `a refund of about ${inWhole(tax.refund)}` : `about ${inWhole(Money.negate(tax.refund))} owing`)
  return yield* did(command, `Set ${listed(set)}.${tax ? ` ${year} estimate: tax ${formatMoney(Money.add(tax.federal, tax.provincial))}, withheld ${formatMoney(tax.withheld)}, so ${comes}.` : ""}`, `updated your tax details: ${listed(set)}.`)
})

export const addingPay = {
  add_pay_statement: tool("Adds a pay statement from any province or territory. Its deposit is split into gross pay and what came off it (income tax, CPP or QPP, EI, RRSP, benefit premiums), each under its category, and the PDF is kept with it. The pay calculator learns the salary and RRSP rates from it; the answer says what the next pay is expected to be and, where the calculator has the province's rules (get_finance_context gives the province), whether it agrees with the statement's tax, CPP and EI. A statement with the same pay date replaces the earlier copy.", paid, add),
  set_tax_details: tool("Sets what the year-end tax estimate on the Pay screen needs beyond pay statements, e.g. from a notice of assessment or last year's return: other income expected for the year (interest, dividends), RRSP contributions made outside payroll, and the RRSP deduction limit. Only the fields given change. Needs pay statements first.", forTheYear, setDetails)
}
