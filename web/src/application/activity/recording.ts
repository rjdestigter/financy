import { type ActivityEntry, difference, type Doer, didWhat, type RecordChange, stillKept } from "../../contexts/activity/index.ts"
import { nameOf } from "../../contexts/assistance/index.ts"
import { fileVersion, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import type { PartId } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import type { SessionEvent, SessionSnapshot } from "../session.ts"
import type { ActivityLog } from "./activity-log.ts"
import { householdRecords } from "./household-records.ts"

/*
 * Every change goes to the session as an event that carries a command: an action by name, with its details. This stands
 * beside it, as middleware does in Redux: it sees the state before, the event and the state after, and writes down what
 * happened. It never changes anything itself, so the household is the same with or without it.
 */

// ── In words ────────────────────────────────────────────────────────────────────────────────────────────────────────

const actionsIn = (c: HouseholdCommand): ReadonlyArray<string> =>
  c.domain === "together" ? [...new Set(c.commands.flatMap(actionsIn))] : c.domain === "planned" ? ["planned/putBack"] : [`${c.domain}/${c.command.kind}`]

/** "Added 2 transactions and changed 1 account." */
export const inShort = (changes: ReadonlyArray<RecordChange>): string => {
  const told = changes.filter((c) => !c.isAside), kinds = Map.groupBy(told, (c) => `${didWhat(c)} ${c.what}`)
  const all = [...kinds.values()].map((of) => {
    const { name, what } = of[0]!, did = didWhat(of[0]!)
    return of.length === 1 ? `${did} the ${what} “${name}”` : `${did} ${of.length} ${what.endsWith("y") ? `${what.slice(0, -1)}ies` : what.endsWith("s") ? what : `${what}s`}`
  })
  const said = all.length < 2 ? all.join("") : `${all.slice(0, -1).join(", ")} and ${all.at(-1)}`
  return said === "" ? "" : `${said[0]!.toUpperCase()}${said.slice(1)}.`
}

/** The app's own events that change a household. */
type Asked = Extract<SessionEvent, { readonly command: HouseholdCommand }>
const isAsked = (e: SessionEvent): e is Asked => "command" in e

const whoFor = (e: Asked, actions: ReadonlyArray<string>): Doer =>
  e.type === "assisted" ? { kind: "assistant", ...(e.by === undefined ? {} : { name: e.by }) }
    : actions.includes("importing/keepRecord") ? { kind: "import" }
    : actions.includes("investments/takeSync") ? { kind: "sync" }
    : e.type === "keepUp" ? { kind: "app" } : { kind: "you" }

const sentence = (text: string): string => (/[.!?]$/.test(text) ? text : `${text}.`)
const saidOf = (e: Asked, changes: ReadonlyArray<RecordChange>): string =>
  e.type === "assisted" ? `${nameOf(e.by)} ${e.did}` : e.type === "try" ? `Tried ${sentence(e.what)}` : e.says ?? inShort(changes)

const saysUndone = (undo: NonNullable<SessionSnapshot["context"]["undo"]>): string =>
  undo.opensAnother ? "Went back to the household that was open before."
    : undo.run && undo.run.count > 1 ? `Undid ${undo.run.count} changes ${undo.run.by ?? "an assistant"} made.`
    : `Undid: ${sentence(undo.of)}`

// ── What happened ───────────────────────────────────────────────────────────────────────────────────────────────────

/** What's written of a change, still without the time and an id. */
type Happened = Omit<ActivityEntry, "id" | "at" | "version">

const you: Doer = { kind: "you" }
/** Another household is no change to the one before: it's one line, without what's in it. */
const opened = (says: string, action = "session/open"): Happened => ({ actions: [action], by: you, says, changes: [] })

/** The household a snapshot shows, and what became of it by an event. Undefined when there's nothing to tell. */
export const happened = (before: SessionSnapshot, event: { readonly type: string }, after: SessionSnapshot, reopened: string | undefined): Happened | undefined => {
  const from = before.context.household, to = after.context.household
  if (to === undefined || from === to) return undefined
  const e = event as SessionEvent, differ = (was: Household) => difference(householdRecords, was, to)
  if (before.matches("adopting")) {
    const output = (event as { readonly output?: { readonly says?: string } }).output
    if (!after.matches("ready")) return undefined
    return opened(from === undefined ? "Opened a household here." : output?.says ?? "Opened another household.")
  }
  if (before.matches("opening")) {
    // The first look at the file. After that, what was in it last is what it's compared with.
    if (from === undefined) return undefined
    if (reopened !== undefined) return opened(reopened)
    const changes = differ(before.context.saved ?? from)
    return changes.length === 0 ? undefined : { actions: ["session/changedElsewhere"], by: { kind: "elsewhere" }, says: "The file was changed somewhere else, and Financy opened those changes.", changes }
  }
  if (from === undefined) return undefined
  if (e.type === "undo") {
    const { undo } = before.context
    return undo?.opensAnother ? opened(saysUndone(undo), "session/undo") : { actions: ["session/undo"], by: you, says: undo ? saysUndone(undo) : "Undid the last change.", changes: differ(from) }
  }
  if (e.type === "putBack") return { actions: ["session/putBack"], by: you, says: "Put your plan back as it was before what you tried.", changes: differ(from) }
  if (!isAsked(e)) return undefined
  const changes = differ(from), actions = actionsIn(e.command)
  return changes.length === 0 ? undefined : { actions, by: whoFor(e, actions), says: saidOf(e, changes) || "Kept things up to date.", changes }
}

// ── Beside the session ──────────────────────────────────────────────────────────────────────────────────────────────

/** What's still to be written: only what's in the household's file is. */
interface Following {
  readonly last: SessionSnapshot | undefined
  readonly waiting: ReadonlyArray<ActivityEntry>
  readonly reopened: string | undefined
}

/** One event further. `write` is what's in the household's file now, and goes in the activity. */
export const followed = ({ last, reopened, waiting }: Following, event: { readonly type: string }, now: SessionSnapshot, fresh: Fresh): { readonly next: Following; readonly write: ReadonlyArray<ActivityEntry> } => {
  const what = last && happened(last, event, now, reopened)
  // What the file was opened over never got there.
  const before = last?.matches("opening") && now.matches("ready") ? [] : waiting
  const all = what ? [...before, { id: fresh.id() as PartId, at: fresh.now, version: fileVersion, ...what }] : before
  const isWritten = now.context.household !== undefined && now.context.saved === now.context.household
  return {
    write: isWritten ? all : [],
    next: {
      last: now, waiting: isWritten ? [] : all,
      reopened: event.type === "reopen" && now.matches("opening") ? (event as Extract<SessionEvent, { type: "reopen" }>).says : now.matches("opening") ? reopened : undefined
    }
  }
}

export interface ActivityNow {
  /** Oldest first. Undefined until it's read. */
  readonly entries: ReadonlyArray<ActivityEntry> | undefined
  /** Some of it couldn't be read, or written. */
  readonly hasTrouble: boolean
}

/** The activity, for the page to look at. */
export interface Activity {
  readonly now: () => ActivityNow
  readonly onChange: (run: () => void) => () => void
  /** Reads it, the first time. */
  readonly look: () => void
  readonly clear: () => Promise<void>
}

/** What the session tells of each event once it's dealt with. */
export interface SessionStep {
  readonly event: { readonly type: string }
  readonly snapshot: SessionSnapshot
}

/** Writes down what the session does. Nothing here can stop or change that: trouble with the activity is only told on its page. */
export const recordActivity = (log: ActivityLog, fresh: () => Fresh): Activity & {
  readonly take: (step: SessionStep) => void
  /** When all that's been taken is written. */
  readonly settled: () => Promise<void>
} => {
  let following: Following = { last: undefined, waiting: [], reopened: undefined }
  /** What couldn't be written yet. It's tried again with the next. */
  let unwritten: ReadonlyArray<ActivityEntry> = []
  let now: ActivityNow = { entries: undefined, hasTrouble: false }
  let work: Promise<void> = Promise.resolve()
  let isRead = false
  const listeners = new Set<() => void>()
  const show = (next: Partial<ActivityNow>) => {
    now = { ...now, ...next }
    listeners.forEach((run) => run())
  }
  /** One at a time, in the order asked. */
  const inTurn = (job: () => Promise<void>): Promise<void> => (work = work.then(job).catch(() => show({ hasTrouble: true })))

  return {
    now: () => now,
    onChange: (run) => {
      listeners.add(run)
      return () => void listeners.delete(run)
    },
    look: () => {
      if (isRead) return
      isRead = true
      void inTurn(async () => {
        try {
          const all = await log.read(), kept = stillKept(all, fresh().now)
          show({ entries: [...kept, ...unwritten] })
          if (kept.length < all.length) await log.keepOnly(kept)
        } catch (e) {
          isRead = false
          show({ entries: now.entries ?? unwritten })
          throw e
        }
      })
    },
    clear: async () => {
      await (work = work.then(async () => {
        await log.keepOnly([])
        unwritten = []
        show({ entries: [], hasTrouble: false })
      }).catch(() => show({ hasTrouble: true })))
    },
    take: ({ event, snapshot }) => {
      try {
        const { next, write } = followed(following, event, snapshot, fresh())
        following = next
        if (write.length === 0) return
        unwritten = [...unwritten, ...write]
        if (now.entries) show({ entries: [...now.entries, ...write] })
        void inTurn(async () => {
          const all = unwritten
          if (all.length === 0) return
          await log.add(all)
          unwritten = unwritten.slice(all.length)
          if (now.hasTrouble) show({ hasTrouble: false })
        })
      } catch {
        // A change is worth more than its line in the activity.
        following = { last: snapshot, waiting: [], reopened: undefined }
        show({ hasTrouble: true })
      }
    },
    settled: () => work
  }
}

