import type { Cents, Day } from "../../shared-kernel/index.ts"
import { transferFee, wordsOf } from "./activity.ts"
import type { HeldAccount } from "./link.ts"

/* What happened in an account at Wealthsimple, as its feed has it, and what that is here. */

export interface FeedItem {
  /** Wealthsimple's own, and the same each time it's read. */
  readonly id: string
  readonly accountID: string
  /** In Wealthsimple's words, such as "DEPOSIT" and "E_TRANSFER". */
  readonly type: string
  readonly subType: string
  /** In lower case. */
  readonly status: string
  /** Above zero when it came in. */
  readonly amount: Cents
  readonly currency: string
  readonly day: Day
  /** What it's filed under here. */
  readonly words: string
  /** The other account of a move between two at Wealthsimple. */
  readonly otherAccountID?: string
  /** Who sent a direct deposit, such as an employer. */
  readonly sender?: string
}

const has = (words: ReadonlyArray<string>) => (text: string): boolean => words.some((w) => text.includes(w))
const isOneOf = (words: ReadonlyArray<string>) => (text: string): boolean => words.includes(text)

const neverHappened = has(["rejected", "cancelled", "canceled", "expired"])
/** It went nowhere, or it's a kind of transfer that the feed lists a second time. */
const isDropped = ({ status, type }: Pick<FeedItem, "status" | "type">): boolean => type === "LEGACY_TRANSFER" || neverHappened(status)

/** Money out, for one that doesn't say which way it went. */
export const isUsuallyOut = ({ subType, type }: Pick<FeedItem, "subType" | "type">): boolean =>
  isOneOf(["WITHDRAWAL", "FEE", "SPEND", "INTEREST_CHARGE", "NON_RESIDENT_TAX"])(type) || (isBetweenOwn({ type }) && subType === "SOURCE") || (type === "P2P_PAYMENT" && subType === "SEND")
    || (type === "CREDIT_CARD" && subType === "PURCHASE")
    || (type === "INSTITUTIONAL_TRANSFER_INTENT" && subType === "TRANSFER_OUT")

const hasntSettled = has(["authorized", "pending", "in_progress", "new", "submitted"])
/** Buying, selling, and what else happens inside an account. It's worth the same after it. */
const staysInside = (type: string): boolean => /_(BUY|SELL)$|(BUY|SELL)_/.test(type) || isOneOf([
  "FUNDS_CONVERSION", "CORPORATE_ACTION", "STOCK_DIVIDEND", "CRYPTO_STAKING_ACTION", "CRYPTO_TRANSFER", "OPTIONS_EXPIRY", "OPTIONS_ASSIGNMENT", "OPTIONS_EXERCISE"
])(type)
/** A managed account putting money to work that a deposit of its own brought in. */
const isManagedMove = has(["REBALANC", "FUNDING_INTENT"])
/** It came off pay, which has it already. */
const isGroupContribution = has(["GROUP_CONTRIBUTION", "GROUP_RRSP"])
const isMoveType = isOneOf(["INTERNAL_TRANSFER", "ASSET_MOVEMENT", "LEGACY_INTERNAL_TRANSFER", "INSTITUTIONAL_TRANSFER_INTENT", "CREDIT_CARD_PAYMENT"])

/** What becomes of it: nothing, money between accounts, income from investing, or a transaction like any other. */
export type FeedUse = "leftOut" | "move" | "income" | "ordinary"
export const useOf = ({ amount, currency, status, subType, type }: FeedItem): FeedUse =>
  isDropped({ status, type }) || currency !== "CAD" || amount === 0 || hasntSettled(status) || staysInside(type) || isManagedMove(type) ? "leftOut"
    : isGroupContribution(type) ? "move"
    : type === "INTEREST" || type === "DIVIDEND" ? "income"
    : isMoveType(type) || (type === "CREDIT_CARD" && subType === "PAYMENT") ? "move"
    : (type === "DEPOSIT" || type === "WITHDRAWAL") && (subType.includes("EFT") || subType === "PAYMENT_CARD_TRANSACTION") ? "move"
    : "ordinary"

/** Money that went from one account at Wealthsimple to another. */
export const isBetweenOwn = ({ type }: Pick<FeedItem, "type">): boolean => type === "INTERNAL_TRANSFER" || type === "ASSET_MOVEMENT"

// ── In words ────────────────────────────────────────────────────────────────────────────────────────────────────────

export interface Described extends Pick<FeedItem, "type" | "subType"> {
  readonly symbol?: string | undefined
  /** Who's on the other side. */
  readonly name?: string | undefined
  /** The other account of a move, when it's known. */
  readonly other?: Pick<HeldAccount, "name"> | undefined
}

const sentence = (text: string): string => text.slice(0, 1).toUpperCase() + text.slice(1)
const spelledOut = (type: string, subType: string): string => sentence([type, subType].filter((t) => t !== "").map((t) => t.replaceAll("_", " ").toLowerCase()).join(": "))

/** What it's filed under. Some of these words are how it's known later: see `readWords`. */
export const describe = ({ name, other, subType, symbol, type }: Described): string => {
  /** "Sent to Alex", or "Sent" when it doesn't say who. */
  const to = (words: string, joins: string): string => (name === undefined ? words : `${words} ${joins} ${name}`)
  const of = (words: string): string => (name === undefined ? words : `${words}: ${name}`)
  switch (type) {
    case "DEPOSIT":
      return subType.startsWith("E_TRANSFER") ? to("Interac e-Transfer", "from") : subType === "AFT" ? to("Direct deposit", "from")
        : subType === "PAYMENT_CARD_TRANSACTION" ? "Deposit: debit card funding" : subType.includes("EFT") ? "Deposit by bank transfer" : "Deposit"
    case "WITHDRAWAL":
      return subType === "E_TRANSFER" ? to("Interac e-Transfer", "to") : subType === "AFT" ? to("Pre-authorized debit", "to")
        : subType === "BILL_PAY" ? `Bill payment${name === undefined ? "" : ` ${name}`}` : subType.includes("EFT") ? "Withdrawal by bank transfer" : "Withdrawal"
    case "INTEREST": return wordsOf({ kind: subType === "FPL_INTEREST" ? "stockLending" : "interest" })
    case "DIVIDEND": return wordsOf({ kind: "dividend", ...(symbol === undefined ? {} : { fund: symbol }) })
    case "FEE": return wordsOf({ kind: subType === "MANAGEMENT_FEE" ? "managementFee" : "otherFee" })
    case "REFUND": return wordsOf({ kind: "reimbursement", ...(subType === "TRANSFER_FEE_REFUND" ? { of: transferFee } : {}) })
    case "REIMBURSEMENT": return subType === "CASHBACK" ? "Cash back" : wordsOf({ kind: "reimbursement" })
    case "NON_RESIDENT_TAX": return wordsOf({ kind: "nonResidentTax" })
    case "INTEREST_CHARGE": return "Interest charge"
    case "SPEND": return of("Purchase")
    case "CREDIT_CARD_PAYMENT": return "Credit card payment"
    case "CREDIT_CARD": return subType === "PURCHASE" ? of("Purchase") : subType === "REFUND" ? of("Refund") : subType === "PAYMENT" ? "Credit card payment" : spelledOut(type, subType)
    case "P2P_PAYMENT": return subType === "SEND" ? to("Sent", "to") : to("Received", "from")
    case "INSTITUTIONAL_TRANSFER_INTENT": return subType === "TRANSFER_OUT" ? to("Transfer out", "to") : `Transfer in from ${name ?? "another institution"}`
    case "PROMOTION":
    case "REFERRAL": return "Bonus"
    case "INTERNAL_TRANSFER":
    case "ASSET_MOVEMENT": return other ? `Transfer ${subType === "SOURCE" ? "to" : "from"} Wealthsimple ${other.name}` : spelledOut(type, subType)
    default: return spelledOut(type, subType)
  }
}
