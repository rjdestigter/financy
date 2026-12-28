import type { HeldAccount, TaxFigures, WealthsimpleLink } from "./link.ts"

/* What Wealthsimple's words for an account say about it. */

const isAnyOf = (words: ReadonlyArray<string>) => (type: string): boolean => words.some((w) => type.includes(w))

/** The plans with rules of their own, in the order they're looked for. */
const registrations = [["TFSA", "tfsa"], ["RRSP", "rrsp"], ["RRIF", "rrif"], ["FHSA", "fhsa"], ["LIRA", "lira"], ["LIF", "lif"]] as const
export type HeldRegistration = (typeof registrations)[number][1]
export const heldRegistration = ({ type }: Pick<HeldAccount, "type">): HeldRegistration | undefined => registrations.find(([word]) => type.includes(word))?.[1]

export const isGroup = ({ id, type }: Pick<HeldAccount, "id" | "type">): boolean => type.includes("GROUP") || id.startsWith("group-")
export const isCredit = ({ type }: Pick<HeldAccount, "type">): boolean => type.includes("CREDIT")
/** Its interest and dividends count as income. */
const untaxed = isAnyOf(["RRSP", "TFSA", "FHSA", "RRIF", "LIRA", "LIF", "RESP", "CREDIT_CARD", "LINE_OF_CREDIT"])
export const isTaxed = ({ type }: Pick<HeldAccount, "type">): boolean => !untaxed(type)
/** In Canadian dollars, and not money that's owed: what the reports are about. */
export const isInvested = (a: HeldAccount): boolean => a.currency === "CAD" && !isCredit(a)
/** Wealthsimple picks its funds, and doesn't say how much is in each. */
export const isManaged = ({ type }: Pick<HeldAccount, "type">): boolean => isAnyOf(["MANAGED", "PORTFOLIO"])(type) && !isAnyOf(["HISA", "CREDIT"])(type)

/** It holds money, not investments. */
export const isSavings = isAnyOf(["HISA", "CASH"])
/** Wealthsimple charges a fee for managing only what it manages. */
export const isOwnChoice = (type: string): boolean => type.includes("SELF_DIRECTED") || isSavings(type)

const typeNames: Readonly<Record<string, string>> = {
  SELF_DIRECTED_RRSP: "RRSP: self-directed", MANAGED_RRSP: "RRSP: managed", SELF_DIRECTED_SPOUSAL_RRSP: "RRSP: self-directed spousal", MANAGED_SPOUSAL_RRSP: "RRSP: managed spousal",
  MANAGED_PORTFOLIO_RRSP: "RRSP: managed portfolio", HISA_RRSP: "RRSP: high-interest savings", SELF_DIRECTED_TFSA: "TFSA: self-directed", MANAGED_TFSA: "TFSA: managed",
  MANAGED_PORTFOLIO_TFSA: "TFSA: managed portfolio", CUSTOM_PORTFOLIO_TFSA: "TFSA: custom portfolio", HISA_TFSA: "TFSA: high-interest savings", SELF_DIRECTED_FHSA: "FHSA: self-directed", MANAGED_FHSA: "FHSA: managed",
  SELF_DIRECTED_LIRA: "LIRA: self-directed", MANAGED_LIRA: "LIRA: managed", SELF_DIRECTED_RRIF: "RRIF: self-directed", SELF_DIRECTED_NON_REGISTERED: "Non-registered: self-directed",
  SELF_DIRECTED_JOINT_NON_REGISTERED: "Non-registered: self-directed, joint", SELF_DIRECTED_NON_REGISTERED_MARGIN: "Non-registered: self-directed margin", MANAGED_NON_REGISTERED: "Non-registered: managed",
  MANAGED_JOINT: "Non-registered: managed, joint", SELF_DIRECTED_CRYPTO: "Crypto", CASH: "Cash", CREDIT_CARD: "Credit card", PORTFOLIO_LINE_OF_CREDIT: "Portfolio line of credit"
}
const plans = new Set([...registrations.map(([word]) => word as string), "RESP"])
/** "GROUP_RRSP" is "Group RRSP" when nothing better is known. */
const spelledOut = (words: string): string => words.split("_").map((w, i) => (plans.has(w) ? w : i === 0 ? w.slice(0, 1) + w.slice(1).toLowerCase() : w.toLowerCase())).join(" ")
export const typeName = (type: string): string => typeNames[type] ?? spelledOut(type)

export const taxFiguresOf = (link: WealthsimpleLink | undefined, year: number): TaxFigures | undefined => link?.tax.find((t) => t.year === year)
