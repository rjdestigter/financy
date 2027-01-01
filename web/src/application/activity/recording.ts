import { type ActivityEntry, difference, type Doer, didWhat, isOver, type RecordChange, theOnlyOne } from "../../contexts/activity/index.ts"
import { nameOf } from "../../contexts/assistance/index.ts"
import { fileVersion, type Household, type HouseholdCommand } from "../../contexts/household/index.ts"
import type { PartId } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import type { SessionEvent, SessionSnapshot, Step as UndoStep } from "../session.ts"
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
    return of[0]!.id === theOnlyOne ? `${did} ${name}` : of.length === 1 ? `${did} the ${what} “${name}”` : `${did} ${of.length} ${what.endsWith("y") ? `${what.slice(0, -1)}ies` : what.endsWith("s") ? what : `${what}s`}`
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
    : e.type === "keepUp" && e.asked === undefined ? { kind: "app" } : { kind: "you" }

const sentence = (text: string): string => (/[.!?]$/.test(text) ? text : `${text}.`)
const saidOf = (e: Asked, changes: ReadonlyArray<RecordChange>): string =>
  e.type === "assisted" ? `${nameOf(e.by)} ${e.did}` : e.type === "try" ? `Tried ${sentence(e.what)}` : e.says ?? (e.type === "keepUp" ? e.asked : undefined) ?? inShort(changes)

export const undoneWords = (undo: UndoStep): string =>
  undo.opensAnother ? "Went back to the household that was open before."
    : undo.run && undo.run.count > 1 ? `Undid ${undo.run.count} changes ${undo.run.by ?? "an assistant"} made.`
    : `Undid: ${sentence(undo.of)}`

const redoneWords = ({ of, run }: UndoStep): string =>
  run && run.count > 1 ? `Redid ${run.count} changes ${run.by ?? "an assistant"} made.` : `Redid: ${sentence(of)}`

// ── What happened ───────────────────────────────────────────────────────────────────────────────────────────────────

/** What's written of a change, still without the time and an id. */
type Happened = Omit<ActivityEntry, "id" | "at" | "version">

const you: Doer = { kind: "you" }
/** Another household is no change to the one before: it's one line, without what's in it. */
const opened = (says: string, action = "session/open", by: Doer = you): Happened => ({ actions: [action], by, says, changes: [] })
/** None of the accounts are the same ones. */
const isAnother = ({ ledger: { accounts: were } }: Household, { ledger: { accounts: are } }: Household): boolean => were.length > 0 && !were.some((a) => are.some((b) => b.id === a.id))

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
    const was = before.context.saved ?? from
    if (isAnother(was, to)) return opened("Another household was put in this one's file somewhere else, and Financy opened it.", "session/changedElsewhere", { kind: "elsewhere" })
    const changes = differ(was)
    return changes.length === 0 ? undefined : { actions: ["session/changedElsewhere"], by: { kind: "elsewhere" }, says: "The file was changed somewhere else, and Financy opened those changes.", changes }
  }
  if (from === undefined) return undefined
  if (e.type === "undo") {
    const { undo } = before.context
    return undo?.opensAnother ? opened(undoneWords(undo), "session/undo") : { actions: ["session/undo"], by: you, says: undo ? undoneWords(undo) : "Undid the last change.", changes: differ(from) }
  }
  if (e.type === "redo") {
    const step = before.context.undone.at(-1)
    return step?.opensAnother ? opened("Went back to the household that was opened after.", "session/redo") : { actions: ["session/redo"], by: you, says: step ? redoneWords(step) : "Did it again.", changes: differ(from) }
  }
  if (e.type === "putBack") return { actions: ["session/putBack"], by: you, says: "Put your plan back as it was before what you tried.", changes: differ(from) }
  if (!isAsked(e)) return undefined
  const changes = differ(from), actions = actionsIn(e.command)
  return changes.length === 0 ? undefined : { actions, by: whoFor(e, actions), says: saidOf(e, changes) || "Kept things up to date.", changes }
}

// ── Beside the session ──────────────────────────────────────────────────────────────────────────────────────────────

/** A household as it became, with what's to be told of that. */
interface Step {
  readonly made: Household
  readonly entry: ActivityEntry | undefined
}
/** What's still to be written: only what's in the household's file is. */
export interface Following {
  readonly last: SessionSnapshot | undefined
  readonly waiting: ReadonlyArray<Step>
  readonly reopened: string | undefined
}
export const atTheStart: Following = { last: undefined, waiting: [], reopened: undefined }

/** One event further. `write` is what got into the household's file, and goes in the activity. */
export const followed = ({ last, reopened, waiting }: Following, event: { readonly type: string }, now: SessionSnapshot, fresh: Fresh): { readonly next: Following; readonly write: ReadonlyArray<ActivityEntry> } => {
  const { household, saved } = now.context, what = last && happened(last, event, now, reopened)
  // What the file was opened over never got there.
  const before = last?.matches("opening") && now.matches("ready") ? [] : waiting
  const all: ReadonlyArray<Step> = household === undefined || household === last?.context.household ? before
    : [...before, { made: household, entry: what && { id: fresh.id() as PartId, at: fresh.now, version: fileVersion, ...what } }]
  // A save has what was made up to it. More can have been changed while it was under way.
  const written = saved === undefined ? 0 : all.findLastIndex((s) => s.made === saved) + 1
  return {
    write: all.slice(0, written).flatMap(({ entry }) => entry ?? []),
    next: {
      last: now, waiting: all.slice(written),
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
  /** Reads it, with what other windows added. */
  readonly look: () => void
  readonly clear: () => Promise<void>
}

/** What the session tells of each event once it's dealt with. */
export interface SessionStep {
  readonly event: { readonly type: string }
  readonly snapshot: SessionSnapshot
}

/** Writes down what the session does. Nothing here can stop or change that: trouble with the activity is only told on its page. */
export const recordActivity = ({ fresh, isShared = false, log }: {
  readonly log: ActivityLog
  readonly fresh: () => Fresh
  /** Whoever else changes the household's file writes in this same activity, as another tab does, so it isn't told twice. */
  readonly isShared?: boolean
}): Activity & {
  readonly take: (step: SessionStep) => void
  /** Lets go of what's past its time. */
  readonly tidy: () => void
  /** When all that's been taken is written. */
  readonly settled: () => Promise<void>
} => {
  let following = atTheStart
  /** What couldn't be written yet. It's tried again with the next. */
  let unwritten: ReadonlyArray<ActivityEntry> = []
  let now: ActivityNow = { entries: undefined, hasTrouble: false }
  let work: Promise<void> = Promise.resolve()
  const listeners = new Set<() => void>()
  const show = (next: Partial<ActivityNow>) => {
    now = { ...now, ...next }
    listeners.forEach((run) => run())
  }
  /** One at a time, in the order asked. */
  const inTurn = (job: () => Promise<void>): Promise<void> => (work = work.then(job).catch(() => show({ hasTrouble: true })))
  const look = () => void inTurn(async () => {
    try {
      const all = await log.read(), over = isOver(all, fresh().now)
      show({ entries: [...all.filter((e) => !over(e)), ...unwritten] })
      if (all.some(over)) await log.forget(over)
    } catch (e) {
      show({ entries: now.entries ?? unwritten })
      throw e
    }
  })

  return {
    now: () => now,
    onChange: (run) => {
      listeners.add(run)
      return () => void listeners.delete(run)
    },
    look,
    tidy: () => void inTurn(async () => {
      const all = await log.read(), over = isOver(all, fresh().now)
      if (all.some(over)) await log.forget(over)
    }),
    clear: () => inTurn(async () => {
      await log.clear()
      unwritten = []
      following = { ...following, waiting: following.waiting.map(({ made }) => ({ made, entry: undefined })) }
      show({ entries: [], hasTrouble: false })
    }),
    take: ({ event, snapshot }) => {
      try {
        const { next, write } = followed(following, event, snapshot, fresh())
        following = next
        const mine = write.filter((e) => !isShared || e.by.kind !== "elsewhere")
        if (mine.length < write.length && now.entries) look()
        if (mine.length === 0) return
        unwritten = [...unwritten, ...mine]
        if (now.entries) show({ entries: [...now.entries, ...mine] })
        void inTurn(async () => {
          const all = unwritten
          if (all.length === 0) return
          await log.add(all)
          unwritten = unwritten.slice(all.length)
          if (now.hasTrouble) show({ hasTrouble: false })
        })
      } catch {
        // A change is worth more than its line in the activity.
        following = { ...following, last: snapshot }
        show({ hasTrouble: true })
      }
    },
    settled: () => work
  }
}
