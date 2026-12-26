import type { Result } from "effect"
import { createContext, useContext } from "react"
import type { ActorRefFrom, SnapshotFrom } from "xstate"
import type { sessionMachine } from "../application/session.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Day, EntryId, Moment } from "../shared-kernel/index.ts"

export type Session = ActorRefFrom<typeof sessionMachine>
export type SessionSnapshot = SnapshotFrom<typeof sessionMachine>

/** What the screens need from outside. They get it here, so they never reach for a clock, a disk or a file format. */
export interface Services {
  readonly today: () => Day
  readonly now: () => Moment
  readonly newEntryId: () => EntryId
  /** Reads a household's file, of this version or an older app's. */
  readonly readFile: (file: Blob) => Promise<Result.Result<Household, { readonly message: string }>>
  readonly writeFile: (household: Household) => Blob
  /** The made-up household that comes with the app. */
  readonly sample: () => Promise<Household>
  /** Where the household is kept, in words for the person. */
  readonly keptIn: string
}

export const ServicesContext = createContext<Services | undefined>(undefined)

export const useServices = (): Services => {
  const services = useContext(ServicesContext)
  if (!services) throw new Error("There are no services around this screen.")
  return services
}
