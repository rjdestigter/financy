import { Result } from "effect"
import { type ActorRefFrom, and, assertEvent, assign, enqueueActions, fromPromise, setup, type SnapshotFrom, waitFor } from "xstate"
import { assistantInSentence, nameOf } from "../contexts/assistance/index.ts"
import { change, type Household, type HouseholdCommand, isSafe, plannedIn, type Undo, undoOf } from "../contexts/household/index.ts"
import type { FileNow } from "./household-repository.ts"
import type { Follows } from "./what-follows.ts"

/** What the session needs done outside itself. Each fails with a refusal whose message the person can read. */
export interface SessionPorts {
  readonly open: () => Promise<Household | undefined>
  readonly save: (household: Household) => Promise<void>
  readonly putInPlace: (household: Household) => Promise<string | undefined>
  readonly fileNow: () => Promise<FileNow>
  /** What follows from a change by itself. It's one with it, and goes with it when that's undone. */
  readonly whatFollows: (before: Household, after: Household) => Follows | undefined
}

/** Something to tell the person. A problem stays until it's solved; news can be put away. */
export interface Notice {
  readonly kind: "news" | "problem"
  readonly text: string
}

/** Changes to what's planned that someone is trying. They're made and saved like any other: this is the way back. */
export interface Trial {
  readonly before: Household
  /** In words that follow "You changed". */
  readonly changes: ReadonlyArray<string>
}

export interface SessionContext {
  readonly ports: SessionPorts
  readonly household: Household | undefined
  /** Counts each household that takes the place of the one before, so what was begun for one isn't finished in another. */
  readonly opened: number
  /** What's in the file, as far as this session knows. */
  readonly saved: Household | undefined
  /** What the save that's running, or the last one that ran, was given. */
  readonly saving: Household | undefined
  readonly undo: {
    readonly of: string
    readonly change: Undo
    readonly opensAnother?: {
      /** What was being tried in the one before. */
      readonly trial: Trial | undefined
    }
    /** An assistant's changes one after another, which it takes back together. */
    readonly run?: { readonly by: string | undefined; readonly count: number }
  } | undefined
  readonly notice: Notice | undefined
  readonly trial: Trial | undefined
}

export type SessionEvent =
  /** One change by the person, in words for the Undo beside it: "Everyday Chequing's balance is set". */
  | { readonly type: "change"; readonly command: HouseholdCommand; readonly says: string }
  /** What an assistant changed when the person asked it to, in words that follow its name: "marked Telus as paid." */
  | { readonly type: "assisted"; readonly command: HouseholdCommand; readonly by: string | undefined; readonly did: string }
  /**
   * What the app does by itself, which would only be done again if it were undone. With no words, it isn't worth saying.
   * `asked` is for what the person did that needs no Undo: it's told in the activity, not on the screen.
   */
  | { readonly type: "keepUp"; readonly command: HouseholdCommand; readonly says?: string | undefined; readonly asked?: string }
  /** A change to what's planned, to see what it does: it's kept or put back later, with the others tried. */
  | { readonly type: "try"; readonly command: HouseholdCommand; readonly what: string }
  | { readonly type: "keepTrial" }
  | { readonly type: "putBack" }
  | { readonly type: "undo" }
  /** Another household takes this one's place. `says` is what that did, when it wasn't to open another. */
  | { readonly type: "adopt"; readonly household: Household; readonly says?: string }
  /** Back to where a household is set up. The one that's here has nothing in it yet, and its file is there until another takes its place. */
  | { readonly type: "startOver" }
  /** The household's file is another one now, picked by the person. `says` is what they're told of it. */
  | { readonly type: "reopen"; readonly says: string }
  | { readonly type: "tell"; readonly notice: Notice }
  | { readonly type: "putNoticeAway" }
  /** Nothing is being typed in: a good moment to see whether the file changed elsewhere. */
  | { readonly type: "look" }
  /** The window is going away: save now. */
  | { readonly type: "saveNow" }
  | { readonly type: "tryAgain" }

/** Told once, when a change is taken back: `from` is how it was with it, `to` without. */
export interface Undone {
  readonly type: "undone"
  readonly from: Household
  readonly to: Household
}

/** How long after the last change it's saved, so a run of typing is one save. */
export const saveAfter = 400

const problem = (e: unknown): Notice => ({
  kind: "problem",
  text: e instanceof Error ? e.message : String(e)
})

/** A change with what follows from it, and what that adds to its words. */
const withWhatFollows = ({ whatFollows }: SessionPorts, before: Household, changed: Household): { readonly after: Household; readonly more: string } => {
  const follows = whatFollows(before, changed)
  return follows === undefined ? { after: changed, more: "" } : Result.match(change(changed, follows.command), {
    onFailure: () => ({ after: changed, more: "" }), onSuccess: (after) => ({ after, more: follows.says === undefined ? "" : ` ${follows.says}` })
  })
}

/** Undo is offered only while it would take back that one change and nothing since. */
export const canUndo = ({ household, undo }: Pick<SessionContext, "household" | "undo">): boolean =>
  !!undo && !!household && isSafe(undo.change, household)

/** An Undo for an assistant's change. It takes back the ones the same assistant made just before, too. */
const undoAssisted = ({ household, undo }: SessionContext, by: string | undefined, did: string, before: Household, after: Household): SessionContext["undo"] => {
  const run = undo?.run?.by === by && canUndo({ household, undo }) ? undo?.run : undefined, count = (run?.count ?? 0) + 1
  const all = count === 1 ? "" : ` Undo takes back all ${count} changes ${assistantInSentence(by)} just made.`
  return { of: `${nameOf(by)} ${did}${all}`, change: undoOf(run && undo ? undo.change.before : before, after), run: { by, count } }
}

/** The last change's Undo after something that isn't worth saying: going back keeps that. */
const undoAfter = ({ household, undo }: SessionContext, command: HouseholdCommand, after: Household): SessionContext["undo"] =>
  undo === undefined || !canUndo({ household, undo }) ? undefined : Result.match(change(undo.change.before, command), {
    onFailure: () => undefined,
    onSuccess: (before) => ({ ...undo, change: undoOf(before, after) })
  })

/** Trying something that was so already is no change. */
const isPlannedAlike = (a: Household, b: Household): boolean =>
  JSON.stringify([a.retirement, a.scheduling.items]) === JSON.stringify([b.retirement, b.scheduling.items])

const isTagged = (e: unknown, tag: string): boolean => typeof e === "object" && e !== null && "_tag" in e && e._tag === tag

/**
 * One household open in one window: from finding its file to saving each change. The states are the promises the app
 * makes: nothing is shown before it's read, nothing is saved over a file that couldn't be read, and a change is never
 * dropped because another save was under way.
 */
export const sessionMachine = setup({
  types: {
    context: {} as SessionContext,
    events: {} as SessionEvent,
    emitted: {} as Undone,
    input: {} as SessionPorts
  },
  actors: {
    open: fromPromise(({ input }: { input: SessionPorts }) => input.open()),
    save: fromPromise(async ({ input }: { input: SessionContext }) => {
      if (input.household) await input.ports.save(input.household)
      return input.household
    }),
    putInPlace: fromPromise(async ({ input: { household, ports, says = "Opened another household." } }: { input: { ports: SessionPorts; household: Household; says?: string } }) => {
      return { household, says, copy: await ports.putInPlace(household) }
    }),
    look: fromPromise(({ input }: { input: SessionPorts }) => input.fileNow())
  },
  guards: {
    isSaved: ({ context }) => context.saved === context.household,
    canUndo: ({ context }) => canUndo(context),
    changedWhileSaving: ({ context }) => context.saving !== context.household
  },
  actions: {
    change: assign(({ context, event }) => {
      assertEvent(event, "change")
      const before = context.household
      if (!before) return {}
      return Result.match(change(before, event.command), {
        onFailure: (refusal): Partial<SessionContext> => ({ notice: problem(refusal) }),
        onSuccess: (changed) => {
          const { after, more } = withWhatFollows(context.ports, before, changed)
          return {
            household: after,
            undo: { of: `${event.says}${more}`, change: undoOf(before, after) },
            // What it says now is this change, with its Undo.
            notice: undefined,
            // Without a plan there's nothing left to try.
            ...(after.retirement ? {} : { trial: undefined })
          }
        }
      })
    }),
    assisted: assign(({ context, event }) => {
      assertEvent(event, "assisted")
      const before = context.household
      return before === undefined ? {} : Result.match(change(before, event.command), {
        // Whoever sent it looked first, and tells the assistant.
        onFailure: (): Partial<SessionContext> => ({}),
        onSuccess: (changed) => {
          const { after, more } = withWhatFollows(context.ports, before, changed)
          return { household: after, undo: undoAssisted(context, event.by, `${event.did}${more}`, before, after), notice: undefined, ...(after.retirement ? {} : { trial: undefined }) }
        }
      })
    }),
    try: assign(({ context, event }) => {
      assertEvent(event, "try")
      const { household: before, trial } = context
      return before === undefined ? {} : Result.match(change(before, event.command), {
        onFailure: (refusal): Partial<SessionContext> => ({ notice: problem(refusal) }),
        onSuccess: (changed) => isPlannedAlike(before, changed) ? {} : {
          household: withWhatFollows(context.ports, before, changed).after, undo: undefined, notice: undefined,
          trial: { before: trial?.before ?? before, changes: trial?.changes.at(-1) === event.what ? trial.changes : [...trial?.changes ?? [], event.what] }
        }
      })
    }),
    putBack: assign(({ context: { household, trial } }) => household === undefined || trial === undefined ? {} : Result.match(change(household, { domain: "planned", was: plannedIn(trial.before) }), {
      onFailure: (refusal): Partial<SessionContext> => ({ notice: problem(refusal) }),
      onSuccess: (back) => ({ household: back, trial: undefined, notice: undefined, undo: { of: "Your plan is as it was before what you tried.", change: undoOf(household, back) } })
    })),
    keepUp: assign(({ context, event }) => {
      assertEvent(event, "keepUp")
      return context.household === undefined ? {} : Result.match(change(context.household, event.command), {
        // It's worked out again after the next change, or the next day.
        onFailure: (): Partial<SessionContext> => ({}),
        onSuccess: (household) => ({
          household,
          undo: event.says === undefined ? undoAfter(context, event.command, household) : undefined,
          ...(event.says === undefined || context.notice?.kind === "problem" ? {} : { notice: { kind: "news" as const, text: event.says } })
        })
      })
    }),
    /** Nothing asked for is dropped without a word. */
    sayNotNow: assign({
      // News, so it stays when that save is done.
      notice: { kind: "news", text: "Financy was still opening or saving the household's file, so that wasn't done. Try it again." }
    }),
    sayReopened: assign(({ event }) => {
      assertEvent(event, "reopen")
      return { notice: { kind: "news" as const, text: event.says } }
    }),
    undo: enqueueActions(({ context: { household, opened, undo }, enqueue }) => {
      if (household && undo) enqueue.emit({ type: "undone", from: household, to: undo.change.before })
      enqueue.assign({ household: undo?.change.before, undo: undefined, opened: undo?.opensAnother ? opened + 1 : opened, ...(undo?.opensAnother ? { trial: undo.opensAnother.trial } : {}) })
    })
  },
  delays: { saveAfter }
}).createMachine({
  id: "session",
  context: ({ input }) => ({ ports: input, household: undefined, opened: 0, saved: undefined, saving: undefined, undo: undefined, notice: undefined, trial: undefined }),
  initial: "opening",
  on: {
    tell: { actions: assign({ notice: ({ event }) => event.notice }) },
    putNoticeAway: { actions: assign({ notice: undefined }) }
  },
  states: {
    opening: {
      on: { change: { actions: "sayNotNow" }, try: { actions: "sayNotNow" }, putBack: { actions: "sayNotNow" }, undo: { actions: "sayNotNow" }, adopt: { actions: "sayNotNow" } },
      invoke: {
        src: "open",
        input: ({ context }) => context.ports,
        onDone: [
          {
            guard: ({ event }) => event.output !== undefined,
            target: "ready",
            // Undo goes: it was made from what the file held before.
            actions: assign(({ context, event }) => ({ household: event.output, opened: context.opened + 1, saved: event.output, undo: undefined, trial: undefined }))
          },
          { target: "welcome" }
        ],
        onError: { target: "refused", actions: assign({ notice: ({ event }) => problem(event.error) }) }
      }
    },
    /** There's no household here yet. */
    welcome: {
      entry: assign({ household: undefined, saved: undefined, undo: undefined, trial: undefined }),
      on: { adopt: "adopting" }
    },
    /** Takes in a household from a file the person picked, or the sample. */
    adopting: {
      on: { change: { actions: "sayNotNow" }, try: { actions: "sayNotNow" }, putBack: { actions: "sayNotNow" }, undo: { actions: "sayNotNow" }, adopt: { actions: "sayNotNow" } },
      invoke: {
        src: "putInPlace",
        input: ({ context, event }) => {
          assertEvent(event, "adopt")
          return { ports: context.ports, household: event.household, ...(event.says === undefined ? {} : { says: event.says }) }
        },
        onDone: {
          target: "ready",
          actions: assign(({ context, event }) => ({
            household: event.output.household,
            opened: context.opened + 1,
            saved: event.output.household,
            notice: undefined, trial: undefined,
            undo: context.household && {
              of: `${event.output.says}${event.output.copy ? " The one before is under Kept copies, in the menu." : ""}`,
              change: undoOf(context.household, event.output.household), opensAnother: { trial: context.trial }
            }
          }))
        },
        onError: [
          // Another tab was first: what it put there is opened, and this one is in a copy.
          {
            guard: ({ event }) => isTagged(event.error, "ChangedElsewhere"),
            target: "opening",
            actions: assign({ notice: ({ event }) => ({ ...problem(event.error), kind: "news" }) })
          },
          {
            guard: ({ context }) => context.household === undefined,
            target: "welcome",
            actions: assign({ notice: ({ event }) => problem(event.error) })
          },
          { target: "ready", actions: assign({ notice: ({ event }) => problem(event.error) }) }
        ]
      }
    },
    /** The file couldn't be read. Nothing here can write to it. */
    refused: { on: { tryAgain: { target: "opening", actions: assign({ notice: undefined }) } } },
    ready: {
      initial: "saved",
      on: {
        change: {
          target: ".waiting",
          actions: "change"
        },
        assisted: { target: ".waiting", actions: "assisted" },
        try: { target: ".waiting", actions: "try" },
        putBack: { target: ".waiting", actions: "putBack" },
        keepTrial: { actions: assign({ trial: undefined }) },
        keepUp: { target: ".waiting", actions: "keepUp" },
        undo: {
          target: ".waiting",
          guard: "canUndo",
          actions: "undo"
        },
        // Only what's in the file is kept as a copy, so changes that aren't yet would go.
        adopt: { actions: "sayNotNow" },
        startOver: { actions: "sayNotNow" }
      },
      states: {
        saved: { on: { look: "looking", reopen: { target: "#session.opening", actions: "sayReopened" }, adopt: "#session.adopting", startOver: "#session.welcome" } },
        looking: {
          on: { adopt: "#session.adopting", reopen: { target: "#session.opening", actions: "sayReopened" } },
          invoke: {
            src: "look",
            input: ({ context }) => context.ports,
            onDone: [
              {
                guard: ({ event }) => event.output === "changed",
                target: "#session.opening",
                actions: assign({
                  notice: { kind: "news", text: "This file was changed somewhere else, so Financy opened those changes." }
                })
              },
              // What's shown is all there is of it now, so it stays.
              {
                guard: ({ event }) => event.output === "gone",
                target: "unsaved",
                actions: assign({
                  saved: undefined,
                  notice: { kind: "problem", text: "This household's file isn't there any more. What you see here is still complete: try again to save it to a new file." }
                })
              },
              { target: "saved" }
            ],
            onError: "saved"
          }
        },
        waiting: {
          always: { guard: "isSaved", target: "saved" },
          on: { saveNow: "saving" },
          after: { saveAfter: "saving" }
        },
        saving: {
          entry: assign({ saving: ({ context }) => context.household }),
          // A change made while this runs doesn't stop it: it's saved next.
          on: { change: { actions: "change" }, assisted: { actions: "assisted" }, try: { actions: "try" }, putBack: { actions: "putBack" }, keepUp: { actions: "keepUp" }, undo: { guard: "canUndo", actions: "undo" } },
          invoke: {
            src: "save",
            input: ({ context }) => context,
            onDone: {
              target: "waiting",
              actions: assign(({ context, event }) => ({
                saved: event.output,
                notice: context.notice?.kind === "problem" ? undefined : context.notice
              }))
            },
            onError: [
              // The copy it made is without what was changed since, so that's kept in one too.
              {
                guard: and([({ event }) => isTagged(event.error, "ChangedElsewhere"), "changedWhileSaving"]),
                target: "saving",
                reenter: true
              },
              {
                guard: ({ event }) => isTagged(event.error, "ChangedElsewhere"),
                target: "#session.opening",
                actions: assign({ notice: ({ event }) => ({ ...problem(event.error), kind: "news" }) })
              },
              { target: "unsaved", actions: assign({ notice: ({ event }) => problem(event.error) }) }
            ]
          }
        },
        /** The last save didn't work, or its file is gone. What's shown isn't in the file; the notice says why. */
        unsaved: { on: { keepUp: {}, tryAgain: "saving", saveNow: "saving" } }
      }
    }
  }
})

export type Session = ActorRefFrom<typeof sessionMachine>
export type SessionSnapshot = SnapshotFrom<typeof sessionMachine>

const isWaiting = (s: SessionSnapshot): boolean => s.matches({ ready: "waiting" })
const isAtRest = (s: SessionSnapshot): boolean =>
  s.matches("welcome") || s.matches("refused") || s.matches({ ready: "saved" }) || s.matches({ ready: "unsaved" })

/** Whether a change is on its way to the file. */
export const isSaving = (s: SessionSnapshot): boolean => isWaiting(s) || s.matches({ ready: "saving" })

/** Whether closing now would lose something. */
export const hasUnsaved = (s: SessionSnapshot): boolean =>
  s.matches("adopting") || isSaving(s) || s.matches({ ready: "unsaved" })

/** Saves what isn't yet, without the usual wait, and says whether everything is in the file. */
export const finishSaving = async (session: Session): Promise<boolean> => {
  session.send({ type: "saveNow" })
  for (;;) {
    const s = await waitFor(session, (now) => isWaiting(now) || isAtRest(now))
    if (!isWaiting(s)) return !s.matches({ ready: "unsaved" })
    session.send({ type: "saveNow" })
  }
}
