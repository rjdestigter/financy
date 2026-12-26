import { Clock, Effect, Equal, Layer, Ref, Result } from "effect"
import { HouseholdRepository } from "../../application/household-repository.ts"
import { ChangedElsewhere, NotSaved, type SaveRefusal, StoreFailed } from "../../application/refusals.ts"
import type { Household } from "../../contexts/household/index.ts"
import { read as readText, writeHousehold } from "./codec.ts"
import { Folder } from "./folder.ts"

export const fileName = "household.json"
export const backupName = "household.backup.json"

/** What this run knows about the file. */
interface Seen {
  /** What it last read or wrote, whole. Null: there was no file. */
  readonly text: string | null
  readonly household: Household | undefined
  /** The file or its backup couldn't be read, so neither is ever written over. */
  readonly refused: boolean
}

const mostCopies = 1_000
const two = (n: number): string => String(n).padStart(2, "0")

/** "2026-12-07 19.42", on this computer's clock. */
const stamp = (millis: number): string => {
  const t = new Date(millis)
  return `${t.getFullYear()}-${two(t.getMonth() + 1)}-${two(t.getDate())} ${two(t.getHours())}.${two(t.getMinutes())}`
}

/** An assistant only looked at something. That shouldn't push out the backup from the last real change. */
const onlyActivityChanged = (before: Household, after: Household): boolean => {
  const { activity: _, ...rest } = before.assistance
  const { activity: __, ...now } = after.assistance
  return Equal.equals({ ...before, assistance: rest }, { ...after, assistance: now })
}

/** Keeps a household in one JSON file with a backup beside it. */
export const fileRepository = Layer.effect(
  HouseholdRepository,
  Effect.gen(function*() {
    const folder = yield* Folder
    const seen = yield* Ref.make<Seen>({ text: null, household: undefined, refused: false })

    /** Writes a copy under a name nothing has yet: "household (copy 2026-12-07 19.42).json", then " 2", " 3" and so on. */
    const writeCopy = Effect.fn("writeCopy")(function*(why: string, text: string) {
      const name = `household (${why} ${stamp(yield* Clock.currentTimeMillis)})`
      for (let n = 1; n <= mostCopies; n++) {
        const file = n === 1 ? `${name}.json` : `${name} ${n}.json`
        if (yield* folder.create(file, text)) return file
      }
      return yield* new StoreFailed({ detail: "there are too many copies in its folder" })
    })

    const refuse = Ref.update(seen, (s): Seen => ({ ...s, refused: true }))

    const open = Effect.gen(function*() {
      const text = yield* folder.read(fileName)
      const backup = yield* folder.read(backupName)
      if (backup !== null && Result.isFailure(readText(backup))) yield* refuse
      if (text === null) {
        yield* Ref.update(seen, (s): Seen => ({ ...s, text: null, household: undefined }))
        return undefined
      }
      const { household } = yield* Effect.fromResult(readText(text))
      yield* Ref.update(seen, (s): Seen => ({ ...s, text, household }))
      return household
    }).pipe(Effect.tapError(() => refuse))

    const save = (household: Household): Effect.Effect<void, SaveRefusal> =>
      folder.alone(Effect.gen(function*() {
        const last = yield* Ref.get(seen)
        if (last.refused) return yield* new NotSaved()
        const text = writeHousehold(household)
        const now = yield* folder.read(fileName)
        if (now === null) {
          if (!(yield* folder.create(fileName, text))) {
            return yield* new ChangedElsewhere({ copy: yield* writeCopy("copy", text) })
          }
        } else {
          if (now !== last.text) return yield* new ChangedElsewhere({ copy: yield* writeCopy("copy", text) })
          if (now === text) return
          if (!last.household || !onlyActivityChanged(last.household, household)) yield* folder.replace(backupName, now)
          yield* folder.replace(fileName, text)
        }
        yield* Ref.set(seen, { text, household, refused: false })
      }))

    return {
      open,
      save,
      putInPlace: (household) =>
        Effect.gen(function*() {
          const { refused, text } = yield* Ref.get(seen)
          if (refused) return yield* new NotSaved()
          const copy = text === null ? undefined : yield* writeCopy("before opening another", text)
          yield* save(household)
          return copy
        }),
      changedElsewhere: Effect.gen(function*() {
        const { refused, text } = yield* Ref.get(seen)
        return !refused && (yield* folder.read(fileName)) !== text
      }).pipe(Effect.orElseSucceed(() => false))
    }
  })
)
