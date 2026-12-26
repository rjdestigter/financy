import { Context, type Effect } from "effect"
import type { Household } from "../contexts/household/index.ts"
import type { OpenRefusal, SaveRefusal, StoreFailed } from "./refusals.ts"

/** Whether something else changed the file, or took it away. */
export type FileNow = "same" | "changed" | "gone"

export interface HouseholdRepositoryShape {
  /** The household kept here, or undefined when there's none yet. */
  readonly open: Effect.Effect<Household | undefined, OpenRefusal>
  /** Saves it, keeping the version before as the backup. It never writes over a file it couldn't read or hasn't seen. */
  readonly save: (household: Household) => Effect.Effect<void, SaveRefusal>
  /** Saves another household in this one's place. The one that was here stays, in a copy under the name it gives. */
  readonly putInPlace: (household: Household) => Effect.Effect<string | undefined, SaveRefusal>
  /** The names of the copies kept: the backup from before the last save, then the others, newest first. */
  readonly copies: Effect.Effect<ReadonlyArray<string>, StoreFailed>
  /** What a copy holds, or undefined when it isn't there. */
  readonly readCopy: (name: string) => Effect.Effect<string | undefined, StoreFailed>
  /** What became of the file since it was last read or written here. */
  readonly fileNow: Effect.Effect<FileNow>
}

/** Where the one household this app has open is kept. */
export class HouseholdRepository extends Context.Service<HouseholdRepository, HouseholdRepositoryShape>()(
  "financy/HouseholdRepository"
) {}
