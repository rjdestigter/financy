import type { Result } from "effect"
import { createContext, useContext, useEffect, useState } from "react"
export type { Session, SessionSnapshot } from "../application/session.ts"
import type { ConnectingApps } from "../application/assistant/connecting.ts"
import type { Activity } from "../application/activity/recording.ts"
import type { Desk } from "../application/assistant/desk.ts"
import type { Fresh } from "../application/dealing.ts"
import type { Documents } from "../application/documents.ts"
import type { DownloadsFolder } from "../application/downloads.ts"
import type { Wealthsimple } from "../application/investments/wealthsimple.ts"
import type { WhereKept } from "../application/where-kept.ts"
import type { Planner } from "../application/retirement/planner.ts"
import type { Province } from "../contexts/calendar/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Day, EntryId, Moment } from "../shared-kernel/index.ts"

export interface AssistantsHere { readonly desk: Desk; readonly connecting: ConnectingApps }

/** What the screens need from outside. They get it here, so they never reach for a clock, a disk or a file format. */
export interface Services {
  readonly today: () => Day
  readonly now: () => Moment
  /** The day a moment is on, where the person is. */
  readonly dayOf: (at: Moment) => Day
  /** A moment in words, where the person is: "Dec 5, 2026 at 6:12 PM". */
  readonly sayWhen: (at: Moment) => string
  /** The time of day of one: "6:12 PM". */
  readonly sayTime: (at: Moment) => string
  readonly newEntryId: () => EntryId
  /** The time and new ids, for what an entry is made of. */
  readonly fresh: () => Fresh
  /** Reads a household's file, of this version or an older app's. */
  readonly readFile: (file: Blob) => Promise<Result.Result<Household, { readonly message: string }>>
  /** The text of a bank's file, however it was saved. Undefined when it can't be opened, or is no statement by its size. */
  readonly readText: (file: Blob) => Promise<string | undefined>
  readonly writeFile: (household: Household) => Blob
  /** The names of the copies kept: the backup from before the last save, then the others, newest first. */
  readonly copies: () => Promise<ReadonlyArray<string>>
  readonly readCopy: (name: string) => Promise<Blob | undefined>
  /** The made-up household that comes with the app. */
  readonly sample: () => Promise<Household>
  /** What the person chose for this computer, kept outside the household. Only ever a convenience: it can be gone. */
  readonly preferences: { readonly read: (name: string) => string | undefined; readonly write: (name: string, text: string) => void }
  /** Where the computer puts what a browser downloads. Only the desktop app can look there. */
  readonly downloads?: DownloadsFolder
  /** Keeps copies of bills and pay statements. Only the desktop app can. */
  readonly documents?: Documents
  /** Signs in to Wealthsimple and reads there. Only the desktop app can. */
  readonly wealthsimple?: Wealthsimple
  /** Where assistants are answered, and what connects them. Only the desktop app has these. */
  readonly assistants?: AssistantsHere
  /** What was changed, by whom and when. */
  readonly activity: Activity
  /** Works out what a retirement plan does, away from the window. */
  readonly planner: Planner
  /** Where this computer's clock says it is, for a new household. */
  readonly guessedProvince: () => Province
  /** Where the household is kept, in words for the person. */
  readonly keptIn: string
  /** Its place among the computer's files. Only the desktop app has one to show. */
  readonly whereKept?: WhereKept
  /** Of the app: "0.1.0". */
  readonly version: string
}

export const ServicesContext = createContext<Services | undefined>(undefined)

export const useServices = (): Services => {
  const services = useContext(ServicesContext)
  if (!services) throw new Error("There are no services around this screen.")
  return services
}

/** Looked at this often, so a window that's open past midnight goes on to the new day. */
const dayLookedAtEvery = 30_000

export const useToday = (): Day => {
  const { today } = useServices(), [day, setDay] = useState(today)
  useEffect(() => {
    const look = () => setDay(today())
    const timer = setInterval(look, dayLookedAtEvery)
    addEventListener("focus", look)
    return () => {
      clearInterval(timer)
      removeEventListener("focus", look)
    }
  }, [today])
  return day
}
