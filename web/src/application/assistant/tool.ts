import { Result } from "effect"
import { isOn, type Switch, switchNames, type ToolKind } from "../../contexts/assistance/index.ts"
import type { Household, HouseholdCommand } from "../../contexts/household/index.ts"
import type { Told } from "../../contexts/ledger/index.ts"
import type { Cents, Day, Moment } from "../../shared-kernel/index.ts"
import type { Fresh, NotDealt } from "../dealing.ts"
import type { Keeping } from "../documents.ts"
import type { Argument, Given, Takes } from "./arguments.ts"

/* What a tool is: what it takes, and what it makes of a household when an assistant calls it. It never changes anything itself. */

/** What was asked, and what there is to answer from. */
export interface Asked {
  readonly household: Household
  readonly today: Day
  readonly dayOf: (at: Moment) => Day
  readonly fresh: Fresh
  /** The assistant's name, when it gave one. */
  readonly assistant: string | undefined
  /** Whether filing a transaction makes a rule for its payee, as the person chose. */
  readonly learnsRules: boolean
  /** The copy of its document that's in place already: the name it was to have, and the one it has. */
  readonly copied?: { readonly wanted: string; readonly as: string } | undefined
}

/** What the copy of a document is called: as was wanted, unless another has that name. */
export const nameOfCopy = ({ copied }: Asked, { as }: Keeping): string => (copied?.wanted === as ? copied.as : as)

/** A transaction an assistant wants deleted, as it was then. */
export interface Deleting {
  readonly was: Told
  /** The app's own words for it, for the question. */
  readonly words: string
}

export interface Answer {
  /** For the assistant. With reading off, it holds no figure of the household's that the assistant didn't send. */
  readonly text: string
  readonly change?: {
    readonly command: HouseholdCommand
    /** For the person, after the assistant's name: "marked Telus as paid." They may see it all. */
    readonly did: string
  }
  /** A file of the person's that's copied in before the change is made. Without the copy there's no change. */
  readonly keeps?: Keeping | undefined
  /** A transaction the person is asked about before it's deleted. */
  readonly deletes?: Deleting
}
export type Answering = Result.Result<Answer, NotDealt>

export interface Tool {
  /** For an assistant, to find the right tool from ordinary words. What its switch means is added to it. */
  readonly description: string
  readonly takes: Takes
  readonly answer: (given: never, asked: Asked) => Answering
}
export const tool = <T extends Takes>(description: string, takes: T, answer: (given: Given<T>, asked: Asked) => Answering): Tool => ({ description, takes, answer })

/** For one that takes nothing. */
export const nothing: Readonly<Record<string, Argument<unknown>>> = {}

export const answers = (text: string): Answering => Result.succeed({ text })
/** Figures and names, for the assistant to put in words. What's undefined is left out. */
export const shows = (what: object): Answering => answers(JSON.stringify(what, null, 1))
export const did = (command: HouseholdCommand, text: string, did: string, keeps?: Keeping): Answering =>
  Result.succeed({ text, change: { command, did }, keeps })

/** As a number of dollars that prints exactly. */
export const dollars = (c: Cents): number => c / 100

export const mayRead = ({ household }: Pick<Asked, "household">): boolean => isOn(household.assistance, "reading")

/** Until the first-run setup is done, Settings can't be reached. */
export const whereSwitches = ({ preferences }: Pick<Household, "preferences">): string => preferences.setupPending
  ? "on Financy's setup screen, under “What your assistant may do” (the setup is still open, so Settings can't be reached yet)" : "in the Financy app, under Settings → AI assistants"
const whyOff: Readonly<Record<Switch, string>> = { reading: "Reading is turned off, so nothing was shown.", changing: "Making changes is turned off, so nothing was changed." }
export const turnedOff = (h: Pick<Household, "preferences">, which: Switch): string => `${whyOff[which]} To allow it, the user turns on "${switchNames[which]}" ${whereSwitches(h)}.`

const asks = "and Financy asks the user in its own window whether to turn it on."
/** What every tool of a kind says of its switch. */
export const aboutSwitch: Readonly<Partial<Record<ToolKind, string>>> = {
  sees: `Works only when the user has turned on "${switchNames.reading}" in the app; otherwise it says so, and where the switch is, ${asks}`,
  changes: `The user can undo it from the app's banner. Works only when the user has turned on "${switchNames.changing}" in the app; otherwise it changes nothing, says so and where the switch is, ${asks}`
}
