import { Clock, Effect, Equal, Layer, Ref, Result } from "effect"
import { HouseholdRepository } from "../../application/household-repository.ts"
import { ChangedElsewhere, NotSaved, type SaveRefusal, StoreFailed } from "../../application/refusals.ts"
import { fileVersion, type Household } from "../../contexts/household/index.ts"
import { read as readText, writeHousehold } from "./codec.ts"
import { Folder } from "./folder.ts"

export const fileName = "household.json"
export const backupName = "household.backup.json"

/** What this run knows about the file. */
interface Seen {
  /** What it last read or wrote, whole. Null: there was no file. */
  readonly text: string | null
  readonly household: Household | undefined
  /** It's from an older app: the first save here keeps it as it was, since that app can't read what's written then. */
  readonly isOlder: boolean
  /** The file or its backup couldn't be read, so neither is written over until both can be. */
  readonly unread: "file" | "backup" | undefined
}
const nothingSeen: Seen = { text: null, household: undefined, isOlder: false, unread: undefined }

/** "household (copy 2026-12-07 19.42) 2.json", for the copy's reason and time. */
const copyName = /^household \([a-z ]+ (\d{4}-\d\d-\d\d \d\d\.\d\d)\)(?: (\d{1,4}))?\.json$/
const newestFirst = (a: string, b: string): number => {
  const [x, y] = [copyName.exec(a), copyName.exec(b)]
  return (y?.[1] ?? "").localeCompare(x?.[1] ?? "") || Number(y?.[2] ?? 1) - Number(x?.[2] ?? 1)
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
    const seen = yield* Ref.make<Seen>(nothingSeen)

    /** Writes a copy under a name nothing has yet: "household (copy 2026-12-07 19.42).json", then " 2", " 3" and so on. */
    const writeCopy = Effect.fn("writeCopy")(function*(why: string, text: string) {
      const name = `household (${why} ${stamp(yield* Clock.currentTimeMillis)})`
      for (let n = 1; n <= mostCopies; n++) {
        const file = n === 1 ? `${name}.json` : `${name} ${n}.json`
        if (yield* folder.create(file, text)) return file
      }
      return yield* new StoreFailed({ detail: "there are too many copies in its folder" })
    })

    /** Whether there's a backup this app can't read. It could be a newer app's, so it's not this one's to replace. */
    const cannotReadBackup = Effect.map(folder.read(backupName), (b) => b !== null && Result.isFailure(readText(b)))

    /** Refuses while what couldn't be read still can't be. A backup is looked at again: it may have been repaired or taken away. */
    const refuseUnread = ({ unread }: Seen) =>
      Effect.gen(function*() {
        if (unread === "file" || (unread === "backup" && (yield* cannotReadBackup))) return yield* new NotSaved({ unread })
      })

    // Each opening starts afresh: what's refused is what's in the folder now, not what was there before.
    const open = Effect.gen(function*() {
      yield* Ref.set(seen, nothingSeen)
      const text = yield* folder.read(fileName)
      const unread = (yield* cannotReadBackup) ? "backup" as const : undefined
      if (text === null) {
        yield* Ref.set(seen, { ...nothingSeen, unread })
        return undefined
      }
      const { household, version } = yield* Effect.fromResult(readText(text)).pipe(
        Effect.tapError(() => Ref.set(seen, { ...nothingSeen, text, unread: "file" }))
      )
      yield* Ref.set(seen, { text, household, isOlder: version < fileVersion, unread })
      return household
    })

    const save = (household: Household): Effect.Effect<void, SaveRefusal> =>
      folder.alone(Effect.gen(function*() {
        const last = yield* Ref.get(seen)
        yield* refuseUnread(last)
        const text = writeHousehold(household)
        const now = yield* folder.read(fileName)
        if (now === null) {
          if (!(yield* folder.create(fileName, text))) {
            return yield* new ChangedElsewhere({ copy: yield* writeCopy("copy", text) })
          }
        } else {
          if (now !== last.text) return yield* new ChangedElsewhere({ copy: yield* writeCopy("copy", text) })
          if (now === text) return
          const keepsBackup = last.household !== undefined && onlyActivityChanged(last.household, household)
          // Another app can have written one since this file was opened.
          if (!keepsBackup && (yield* cannotReadBackup)) return yield* new NotSaved({ unread: "backup" })
          if (last.isOlder) yield* writeCopy("original", now)
          yield* folder.replace([...(keepsBackup ? [] : [{ name: backupName, text: now }]), { name: fileName, text }])
        }
        yield* Ref.set(seen, { text, household, isOlder: false, unread: undefined })
      }))

    return {
      open,
      save,
      putInPlace: (household) =>
        Effect.gen(function*() {
          const last = yield* Ref.get(seen)
          yield* refuseUnread(last)
          const copy = last.text === null ? undefined : yield* writeCopy("before opening another", last.text)
          yield* save(household)
          return copy
        }),
      copies: Effect.map(folder.list, (names) =>
        [...names.filter((n) => n === backupName), ...names.filter((n) => copyName.test(n)).toSorted(newestFirst)]),
      readCopy: (name) =>
        name === backupName || copyName.test(name) ? Effect.map(folder.read(name), (text) => text ?? undefined) : Effect.succeed(undefined),
      fileNow: Effect.gen(function*() {
        const { text, unread } = yield* Ref.get(seen)
        const now = yield* folder.read(fileName)
        return now === text ? "same" : now === null ? "gone" : unread ? "same" : "changed"
      }).pipe(Effect.orElseSucceed(() => "same" as const))
    }
  })
)
