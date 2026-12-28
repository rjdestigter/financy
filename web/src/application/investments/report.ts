import type { Household } from "../../contexts/household/index.ts"
import {
  type AccountCost, type ActivityRow, type CombinedHolding, type Costs, costsOf, fundsPaying, type HeldAccount, type HistoryPoint, type Holdings, holdingsOf, inOnePlace, type InOnePlace, isGroup, isListed, isOwnChoice, type Performance, performances, taxFiguresOf, typeName, type WealthsimpleLink, wholeHistory, withLastWorth, yearlyFeeRate, yearsIncome, type YearsIncome
} from "../../contexts/investments/index.ts"
import { findAccount, register, type RegisterRow } from "../../contexts/ledger/index.ts"
import { jobsIn } from "../../contexts/payroll/index.ts"
import { type AccountId, type Cents, type Day, Days, type Moment, Money } from "../../shared-kernel/index.ts"
import { type Dealing, doing } from "../dealing.ts"
import { costsToType, type CostToType } from "./costs.ts"
import { rrspUsed } from "../pay/year-tax.ts"

/* The Investments screen: Wealthsimple's figures, by the names the household uses. */

/** The household's account that a Wealthsimple one keeps up to date. */
const keptBy = (h: Household, { id }: Pick<HeldAccount, "id">): AccountId | undefined => h.investments.links.find((l) => l.wealthsimple === id)?.account
export const nameOf = (h: Household, a: HeldAccount): string => { const id = keptBy(h, a); return (id && findAccount(h.ledger, id)?.name) ?? a.name }

/** Rows that a sync brought in carry Wealthsimple's own id. */
const isSynced = ({ posting }: RegisterRow): boolean => posting.bank?.fingerprint?.startsWith("ext|ws:") === true
const activity = ({ amount, day, payee }: RegisterRow): ActivityRow => ({ amount, day, words: payee })

export interface PerformanceRow {
  readonly id: string
  readonly name: string
  readonly note?: string
  readonly performance: Performance
  /** Zero when its activity has no such fee. Missing when that can't be told: for a managed one without enough of its activity, and for a group plan, which can be charged elsewhere. */
  readonly fees?: number | undefined
}

export interface GroupRow { readonly account: HeldAccount; readonly name: string; readonly growth: Cents | undefined }
export interface ManagedRow { readonly account: HeldAccount; readonly name: string; readonly funds: ReadonlyArray<string>; readonly growth: Cents | undefined }

export interface CostRow extends AccountCost { readonly name: string; /** Its funds without a cost, by name. */ readonly without: ReadonlyArray<string> }

export interface InvestmentReport {
  /** Everything together. Missing when there's nothing in Canadian dollars. */
  readonly whole: Performance | undefined
  /** Everything first, where that's more than one account, then each that's worth listing. */
  readonly rows: ReadonlyArray<PerformanceRow>
  readonly history: ReadonlyArray<HistoryPoint>
  /** Accounts by name that aren't counted, as nobody said what they're worth, and those that the history is without. */
  readonly untold: ReadonlyArray<string>
  readonly withoutHistory: ReadonlyArray<string>
  readonly holdings: Omit<Holdings, "each" | "managed" | "group"> & { /** With their accounts by name. */ readonly each: ReadonlyArray<CombinedHolding>; readonly managed: ReadonlyArray<ManagedRow>; readonly group: ReadonlyArray<GroupRow> }
  readonly inOnePlace: ReadonlyArray<InOnePlace>
  readonly costs: Omit<Costs, "each"> & { readonly each: ReadonlyArray<CostRow>; readonly toType: ReadonlyArray<CostToType> }
}

const reportOf = (h: Household, given: WealthsimpleLink, today: Day, syncedOn: Day | undefined): InvestmentReport => {
  const { asOf, link } = withLastWorth(given), { each, together, untold, withoutHistory } = performances(link, today, syncedOn), holdings = holdingsOf(link), growthOf = (a: HeldAccount) => each.find((p) => p.account.id === a.id)?.growth, named = new Map(link.accounts.map((a) => [a.id, nameOf(h, a)]))
  const byAccount = Map.groupBy(register(h.ledger), (r) => r.account), rowsOf = (a: HeldAccount) => { const id = keptBy(h, a); return ((id && byAccount.get(id)) ?? []).filter(isSynced).map(activity) }
  const feesOf = (a: HeldAccount): number | undefined => {
    const rate = yearlyFeeRate(a, link.history?.find((x) => x.accountID === a.id), rowsOf(a), today, link.importFrom)
    return isGroup(a) ? rate || undefined : rate ?? (isOwnChoice(a.type) ? 0 : undefined)
  }
  const costs = costsOf(link, holdings, h.investments.costs ?? [], feesOf), made = costs.each.flatMap((c) => c.made)
  const toType = costsToType(h, holdings, (a) => nameOf(h, a)).filter((t) => made.some((m) => m.of === t.of && m.id === t.id))
  return {
    whole: together ?? each[0],
    rows: [
      ...(together ? [{ id: "all", name: "All accounts", performance: together }] : []),
      ...each.filter(isListed).map(({ account, ...performance }) => ({
        id: account.id, name: nameOf(h, account), note: [typeName(account.type), ...(asOf.has(account.id) ? [`worth as of ${Days.mediumDate(asOf.get(account.id)!)}`] : [])].join(", "), performance,
        fees: feesOf(account)
      }))
    ],
    history: wholeHistory(link, syncedOn), untold: untold.map((a) => nameOf(h, a)), withoutHistory: withoutHistory.map((a) => nameOf(h, a)),
    holdings: {
      ...holdings, each: holdings.each.map((x) => ({ ...x, accounts: x.accounts.map((id) => named.get(id) ?? id).toSorted() })),
      managed: holdings.managed.map((account) => ({ account, name: nameOf(h, account), funds: fundsPaying(rowsOf(account), today), growth: growthOf(account) })),
      group: holdings.group.map((account) => ({ account, name: nameOf(h, account), growth: growthOf(account) }))
    },
    inOnePlace: inOnePlace(holdings),
    costs: { ...costs, toType, each: costs.each.map((c) => ({ ...c, name: nameOf(h, c.account), without: c.untyped.flatMap((u) => toType.find((t) => t.of === u.of && t.id === u.id)?.name ?? []) })) }
  }
}

/** Undefined until Wealthsimple is connected and has listed an account. Once all of them are gone, what they did is still told. */
export const investmentReport = (h: Household, today: Day, dayOf: (at: Moment) => Day): InvestmentReport | undefined => {
  const link = h.investments.wealthsimple
  return !link || (link.accounts.length === 0 && (link.history ?? []).length === 0) ? undefined : reportOf(h, link, today, link.lastSync === undefined ? undefined : dayOf(link.lastSync))
}

/** Paid and charged in a year, in the accounts that are kept up to date. */
export const investmentIncome = (h: Household, year: number): YearsIncome => {
  const linked = new Set(h.investments.links.map((l) => l.account))
  return yearsIncome(register(h.ledger).filter((r) => linked.has(r.account) && isSynced(r)).map(activity), year)
}
/** The years to pick from: the first with activity, last year and this one. */
export const incomeYears = (h: Household, today: Day): ReadonlyArray<number> => {
  const { year } = Days.civil(today), from = h.investments.wealthsimple?.importFrom, first = from === undefined ? year : Days.civil(from).year
  return [...new Set([first, year - 1, year])].filter((y) => y === year || (y >= first && y < year)).toSorted((a, b) => a - b)
}
/** The day a year's activity begins, when the year isn't whole. */
export const activitySince = (h: Household, year: number): Day | undefined => {
  const from = h.investments.wealthsimple?.importFrom
  return from !== undefined && from > Days.day(year, 1, 1) ? from : undefined
}

export interface Room { readonly room: Cents | undefined; readonly used: Cents; readonly left: Cents | undefined }
export interface ContributionRoom { readonly rrsp: Room; readonly tfsa: Room; readonly takenOut: Cents; readonly hasPay: boolean }

/** A limit of $0 for an RRSP is one that isn't known, as on Pay. */
const roomOf = (room: Cents | undefined, used: Cents): Room => ({ room, used, left: room === undefined ? undefined : Money.subtract(room, used) })
export const contributionRoom = (h: Household, year: number): ContributionRoom => {
  const [main] = jobsIn(h.payroll), link = h.investments.wealthsimple, figures = taxFiguresOf(link, year)
  return {
    rrsp: roomOf(main?.rrspRoomYear === year ? main.rrspRoom || undefined : undefined, rrspUsed(h, year)),
    tfsa: roomOf(link?.tfsaRoomYear === year ? link.tfsaRoom : undefined, figures?.tfsaContributions ?? Money.zero),
    takenOut: figures?.tfsaWithdrawals ?? Money.zero, hasPay: main !== undefined
  }
}

export const setTfsaRoom = (h: Household, year: number, room: Cents | undefined): Dealing =>
  doing(h, { domain: "investments", command: { kind: "setTfsaRoom", year, room } }, room === undefined ? "Removed your TFSA room." : "Changed your TFSA room.")
