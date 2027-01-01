import { Schema } from "effect"
import { AccountId, Cents, Day, Moment } from "../../shared-kernel/index.ts"

const opt = Schema.optionalKey

/** An account at Wealthsimple, as last seen. */
export const HeldAccount = Schema.Struct({
  id: Schema.String,
  name: Schema.String,
  /** As Wealthsimple's own app shows it. */
  number: opt(Schema.String),
  /** In Wealthsimple's words, such as "SELF_DIRECTED_RRSP". */
  type: Schema.String,
  currency: Schema.String,
  status: Schema.String,
  /** Missing when it isn't known, which isn't the same as nothing. */
  value: opt(Cents),
  /** Everything put in, less everything taken out. */
  netDeposits: opt(Cents)
})
export type HeldAccount = typeof HeldAccount.Type

/** What an account was worth one day of the week, and what had been put in by then, less what was taken out. */
export const HistoryPoint = Schema.Struct({ date: Day, value: Cents, netDeposits: Cents })
export type HistoryPoint = typeof HistoryPoint.Type
export const AccountHistory = Schema.Struct({ accountID: Schema.String, points: Schema.Array(HistoryPoint) })
export type AccountHistory = typeof AccountHistory.Type

export const Holding = Schema.Struct({
  accountID: Schema.String,
  securityID: Schema.String,
  symbol: Schema.String,
  name: Schema.String,
  /** In Wealthsimple's words, such as "EXCHANGE_TRADED_FUND". */
  securityType: Schema.String,
  quantity: Schema.Finite,
  /** In Canadian dollars, as what was paid for it is. */
  value: Cents,
  bookValue: opt(Cents),
  /** What it's traded in. */
  currency: Schema.String
})
export type Holding = typeof Holding.Type

/** What a year's activity comes to for the year's tax. */
export const TaxFigures = Schema.Struct({
  year: Schema.Int,
  /** On the person's own: not what came off pay. */
  rrspContributions: Cents,
  /** Outside registered accounts, as the dividends are. */
  interest: Cents,
  dividends: Cents,
  tfsaContributions: opt(Cents),
  tfsaWithdrawals: opt(Cents)
})
export type TaxFigures = typeof TaxFigures.Type

/** What the read-only Wealthsimple sync last saw. It never holds the sign-in. */
export const WealthsimpleLink = Schema.Struct({
  accounts: Schema.Array(HeldAccount),
  /** The ones whose deposits come off pay, so they're in the pays already. */
  throughPayroll: Schema.Array(Schema.String),
  tax: Schema.Array(TaxFigures),
  email: opt(Schema.String),
  /** Marks which sign-in, kept by the computer it was made on, is this household's. It opens nothing by itself. */
  signIn: opt(Schema.String),
  /** Who the last sync was for, by Wealthsimple's own id. Another sign-in of the same person has the same. */
  whose: opt(Schema.String),
  /** Activity from this day on is brought in. */
  importFrom: opt(Day),
  lastSync: opt(Moment),
  lastResult: opt(Schema.String),
  /** The other income typed on Pay stood for this investment income, and has been put to zero once. */
  clearedOtherIncome: opt(Schema.Boolean),
  history: opt(Schema.Array(AccountHistory)),
  holdings: opt(Schema.Array(Holding)),
  holdingsAsOf: opt(Moment),
  /** As the year began, from CRA. */
  tfsaRoom: opt(Cents),
  tfsaRoomYear: opt(Schema.Int),
  /** Every account ever listed, so a move from one that's gone is still told apart. */
  seen: opt(Schema.Array(Schema.Struct({
    id: Schema.String, type: Schema.String,
    /** What its activity came to in the years that had any, which still counts once it can't be read any more. */
    tax: opt(Schema.Array(TaxFigures))
  }))),
  /** From a file that had only totals: what came to those in accounts that are gone. Which one had what isn't known. */
  olderTax: opt(Schema.Array(TaxFigures))
})
export type WealthsimpleLink = typeof WealthsimpleLink.Type

/** What something costs to hold, which Wealthsimple doesn't say: typed from its fact sheet or statement. */
export const TypedCost = Schema.Struct({
  /** By Wealthsimple's own id: a fund, or an account whose holdings aren't listed. */
  of: Schema.Literals(["security", "account"]),
  id: Schema.String,
  /** As a share a year: 0.0019 is 0.19%. */
  rate: Schema.Finite,
  /** The day it was typed. */
  on: Day
})
export type TypedCost = typeof TypedCost.Type

/** How much of something is in stocks and in bonds, which Wealthsimple doesn't say: typed from its fact sheet or statement. */
export const TypedSplit = Schema.Struct({
  /** As for a cost. */
  of: Schema.Literals(["security", "account"]),
  id: Schema.String,
  /** As shares of it: 0.6 is 60%. What's in neither is cash or something else. */
  stocks: Schema.Finite,
  bonds: Schema.Finite,
  /** The day it was typed. */
  on: Day
})
export type TypedSplit = typeof TypedSplit.Type

/** What someone set for themselves, to check a trade against before it's made. */
export const TradeLimits = Schema.Struct({
  /** The most of everything that one company, or one of anything else that isn't a fund, may be: 0.05 is 5%. */
  mostInOne: opt(Schema.Finite),
  /** Kinds that aren't bought at all. */
  wontBuy: opt(Schema.Array(Schema.Literals(["company", "crypto", "option"])))
})
export type TradeLimits = typeof TradeLimits.Type

export const Investments = Schema.Struct({
  wealthsimple: opt(WealthsimpleLink),
  /** Which of the household's accounts each Wealthsimple one keeps up to date. */
  links: Schema.Array(Schema.Struct({ account: AccountId, wealthsimple: Schema.String })),
  /** Also of what isn't held any more: it may come back. */
  costs: opt(Schema.Array(TypedCost)),
  splits: opt(Schema.Array(TypedSplit)),
  limits: opt(TradeLimits)
})
export type Investments = typeof Investments.Type

/** Nothing keeps an account up to date that isn't there any more. */
export const withoutAccountLinked = (investments: Investments, account: AccountId): Investments => ({ ...investments, links: investments.links.filter((l) => l.account !== account) })
