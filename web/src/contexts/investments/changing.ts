import { Match, Result, Schema } from "effect"
import type { AccountId, Cents, Day } from "../../shared-kernel/index.ts"
import { afterSync, newLink, type SyncedBy, type SyncRead } from "./syncing.ts"
import { type CostOf, mostCost } from "./costs.ts"
import type { Split, SplitOf } from "./made-of.ts"
import type { Investments, TradeLimits, WealthsimpleLink } from "./link.ts"

/* What changes in what's known of the investments: by hand, and by a sync. */

export type InvestmentsCommand =
  /** TFSA room as a year began, from CRA. Undefined when it isn't known any more. */
  | { readonly kind: "setTfsaRoom"; readonly year: number; readonly room: Cents | undefined }
  /** What a fund, or an account as one, costs a year, as a share. Undefined when it isn't known any more. */
  | { readonly kind: "setCost"; readonly rate: number | undefined; readonly on: Day } & CostOf
  /** How much of a fund, or of an account as one, is in stocks and in bonds. Undefined when it isn't known any more. */
  | { readonly kind: "setSplit"; readonly split: Split | undefined; readonly on: Day } & SplitOf
  /** What a trade is checked against. Each is as it's given; what's left out isn't a limit any more. */
  | { readonly kind: "setTradeLimits"; readonly limits: TradeLimits }
  /** This household is the one that a sign-in on this computer is for. */
  | { readonly kind: "connect"; readonly signIn: string; readonly email: string | undefined }
  /** What was read stays. */
  | { readonly kind: "disconnect" }
  /** The account here that one at Wealthsimple keeps up to date, or none. */
  | { readonly kind: "linkAccount"; readonly wealthsimple: string; readonly account: AccountId | undefined }
  /** Whether an account's deposits come off pay. */
  | { readonly kind: "setThroughPayroll"; readonly wealthsimple: string; readonly isOn: boolean }
  | { readonly kind: "bringInFrom"; readonly day: Day }
  | { readonly kind: "takeSync"; readonly read: SyncRead } & SyncedBy
  /** What the last sync came to, in words. */
  | { readonly kind: "noteSync"; readonly says: string; readonly clearedOtherIncome: boolean }

export class InvestmentsRefusal extends Schema.TaggedError<InvestmentsRefusal>()("InvestmentsRefusal", {
  reason: Schema.Literals(["notConnected", "badFigure"]),
  message: Schema.String
}) {}
const refuse = (reason: InvestmentsRefusal["reason"], message: string) => Result.fail(new InvestmentsRefusal({ reason, message }))

const notConnected = () => refuse("notConnected", "Connect Wealthsimple first.")
const connected = (
  investments: Investments, change: (link: WealthsimpleLink) => WealthsimpleLink, relink: (links: Investments["links"]) => Investments["links"] = (links) => links
): Result.Result<Investments, InvestmentsRefusal> =>
  investments.wealthsimple ? Result.succeed({ ...investments, wealthsimple: change(investments.wealthsimple), links: relink(investments.links) }) : notConnected()

export const handleInvestments = (investments: Investments, command: InvestmentsCommand): Result.Result<Investments, InvestmentsRefusal> =>
  Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    connect: ({ email, signIn }) => {
      const { email: _, ...link } = investments.wealthsimple ?? newLink
      return Result.succeed({ ...investments, wealthsimple: { ...link, signIn, ...(email === undefined ? {} : { email }) } })
    },
    disconnect: () => connected(investments, ({ email: _, signIn: __, ...link }) => link),
    linkAccount: ({ account, wealthsimple }) => connected(investments, (link) => link, (all) => [
      ...all.filter((l) => l.wealthsimple !== wealthsimple && l.account !== account), ...(account === undefined ? [] : [{ account, wealthsimple }])
    ]),
    setThroughPayroll: ({ isOn, wealthsimple }) => connected(investments, (link) => (
      { ...link, throughPayroll: [...link.throughPayroll.filter((id) => id !== wealthsimple), ...(isOn ? [wealthsimple] : [])] })),
    bringInFrom: ({ day }) => connected(investments, (link) => ({ ...link, importFrom: day })),
    takeSync: ({ read, ...by }) => connected(investments, (link) => afterSync(link, read, by)),
    noteSync: ({ clearedOtherIncome, says }) => connected(investments, (link) => ({ ...link, lastResult: says, ...(clearedOtherIncome ? { clearedOtherIncome } : {}) })),
    setCost: ({ id, of, on, rate }): Result.Result<Investments, InvestmentsRefusal> => {
      if (rate !== undefined && !(rate >= 0 && rate <= mostCost)) return refuse("badFigure", `Type a percentage from 0 to ${mostCost * 100}, such as 0.25.`)
      const { costs = [], ...others } = investments, kept = costs.filter((c) => c.of !== of || c.id !== id), now = rate === undefined ? kept : [...kept, { of, id, rate, on }]
      return Result.succeed({ ...others, ...(now.length > 0 ? { costs: now } : {}) })
    },
    setSplit: ({ id, of, on, split }): Result.Result<Investments, InvestmentsRefusal> => {
      if (split && !(split.stocks >= 0 && split.bonds >= 0)) return refuse("badFigure", "Stocks and bonds are zero or more each, such as 60/40.")
      if (split && split.stocks + split.bonds > 1 + 1e-9) return refuse("badFigure", "Stocks and bonds together can be 100% at most, such as 60/40.")
      const { splits = [], ...others } = investments, kept = splits.filter((s) => s.of !== of || s.id !== id), now = split ? [...kept, { of, id, ...split, on }] : kept
      return Result.succeed({ ...others, ...(now.length > 0 ? { splits: now } : {}) })
    },
    setTradeLimits: ({ limits: { mostInOne, wontBuy = [] } }): Result.Result<Investments, InvestmentsRefusal> => {
      if (mostInOne !== undefined && !(mostInOne > 0 && mostInOne <= 1)) return refuse("badFigure", "Type a percentage above 0 and up to 100, such as 5.")
      const { limits: _, ...others } = investments, limits = { ...(mostInOne === undefined ? {} : { mostInOne }), ...(wontBuy.length > 0 ? { wontBuy: [...new Set(wontBuy)] } : {}) }
      return Result.succeed({ ...others, ...(Object.keys(limits).length > 0 ? { limits } : {}) })
    },
    setTfsaRoom: ({ room, year }): Result.Result<Investments, InvestmentsRefusal> => {
      if (!investments.wealthsimple) return notConnected()
      if (room !== undefined && room < 0) return refuse("badFigure", "The amount should be zero or more.")
      const { tfsaRoom: _, tfsaRoomYear: __, ...link } = investments.wealthsimple
      return Result.succeed({ ...investments, wealthsimple: { ...link, ...(room === undefined ? {} : { tfsaRoom: room, tfsaRoomYear: year }) } })
    }
  }))
