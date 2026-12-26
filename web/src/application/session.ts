import { Result } from "effect"
import { assertEvent, assign, fromPromise, setup } from "xstate"
import { change, type Household, type HouseholdCommand, isSafe, type Undo, undoOf } from "../contexts/household/index.ts"

/** What the session needs done outside itself. Each fails with a refusal whose message the person can read. */
export interface SessionPorts {
  readonly open: () => Promise<Household | undefined>
  readonly save: (household: Household) => Promise<void>
  readonly putInPlace: (household: Household) => Promise<string | undefined>
  readonly changedElsewhere: () => Promise<boolean>
}

/** Something to tell the person. A problem stays until it's solved; news can be put away. */
export interface Notice {
  readonly kind: "news" | "problem"
  readonly text: string
}

export interface SessionContext {
  readonly ports: SessionPorts
  readonly household: Household | undefined
  /** What's in the file, as far as this session knows. */
  readonly saved: Household | undefined
  readonly undo: { readonly of: string; readonly change: Undo } | undefined
  readonly notice: Notice | undefined
}

export type SessionEvent =
  /** One change by the person, in words for the Undo beside it: "Everyday Chequing's balance is set". */
  | { readonly type: "change"; readonly command: HouseholdCommand; readonly says: string }
  | { readonly type: "undo" }
  | { readonly type: "adopt"; readonly household: Household }
  | { readonly type: "tell"; readonly notice: Notice }
  | { readonly type: "putNoticeAway" }
  /** Nothing is being typed in: a good moment to see whether the file changed elsewhere. */
  | { readonly type: "look" }
  /** The window is going away: save now. */
  | { readonly type: "saveNow" }
  | { readonly type: "tryAgain" }

/** How long after the last change it's saved, so a run of typing is one save. */
export const saveAfter = 400

const problem = (e: unknown): Notice => ({
  kind: "problem",
  text: e instanceof Error ? e.message : String(e)
})

/** Undo is offered only while it would take back that one change and nothing since. */
export const canUndo = ({ household, undo }: Pick<SessionContext, "household" | "undo">): boolean =>
  !!undo && !!household && isSafe(undo.change, household)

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
    input: {} as SessionPorts
  },
  actors: {
    open: fromPromise(({ input }: { input: SessionPorts }) => input.open()),
    save: fromPromise(async ({ input }: { input: SessionContext }) => {
      if (input.household) await input.ports.save(input.household)
      return input.household
    }),
    putInPlace: fromPromise(async ({ input }: { input: { ports: SessionPorts; household: Household } }) => {
      await input.ports.putInPlace(input.household)
      return input.household
    }),
    look: fromPromise(({ input }: { input: SessionPorts }) => input.changedElsewhere())
  },
  guards: {
    isSaved: ({ context }) => context.saved === context.household,
    canUndo: ({ context }) => canUndo(context)
  },
  actions: {
    change: assign(({ context, event }) => {
      assertEvent(event, "change")
      const before = context.household
      if (!before) return {}
      return Result.match(change(before, event.command), {
        onFailure: (refusal): Partial<SessionContext> => ({ notice: problem(refusal) }),
        onSuccess: (after) => ({
          household: after,
          undo: { of: event.says, change: undoOf(before, after) },
          notice: context.notice?.kind === "problem" ? undefined : context.notice
        })
      })
    }),
    undo: assign(({ context }) => ({ household: context.undo?.change.before, undo: undefined }))
  },
  delays: { saveAfter }
}).createMachine({
  id: "session",
  context: ({ input }) => ({ ports: input, household: undefined, saved: undefined, undo: undefined, notice: undefined }),
  initial: "opening",
  on: {
    tell: { actions: assign({ notice: ({ event }) => event.notice }) },
    putNoticeAway: { actions: assign({ notice: undefined }) }
  },
  states: {
    opening: {
      invoke: {
        src: "open",
        input: ({ context }) => context.ports,
        onDone: [
          {
            guard: ({ event }) => event.output !== undefined,
            target: "ready",
            // Undo goes: it was made from what the file held before.
            actions: assign(({ event }) => ({ household: event.output, saved: event.output, undo: undefined }))
          },
          { target: "welcome" }
        ],
        onError: { target: "refused", actions: assign({ notice: ({ event }) => problem(event.error) }) }
      }
    },
    /** There's no household here yet. */
    welcome: {
      entry: assign({ household: undefined, saved: undefined, undo: undefined }),
      on: { adopt: "adopting" }
    },
    /** Takes in a household from a file the person picked, or the sample. */
    adopting: {
      invoke: {
        src: "putInPlace",
        input: ({ context, event }) => {
          assertEvent(event, "adopt")
          return { ports: context.ports, household: event.household }
        },
        onDone: {
          target: "ready",
          actions: assign(({ context, event }) => ({
            household: event.output,
            saved: event.output,
            notice: undefined,
            undo: context.household && {
              of: "Opened another household",
              change: undoOf(context.household, event.output)
            }
          }))
        },
        onError: [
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
        undo: {
          target: ".waiting",
          guard: "canUndo",
          actions: "undo"
        }
      },
      states: {
        saved: { on: { look: "looking", adopt: "#session.adopting" } },
        looking: {
          invoke: {
            src: "look",
            input: ({ context }) => context.ports,
            onDone: [
              {
                guard: ({ event }) => event.output,
                target: "#session.opening",
                actions: assign({
                  notice: { kind: "news", text: "This file was changed somewhere else, so Financy opened those changes." }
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
          // A change made while this runs doesn't stop it: it's saved next.
          on: { change: { actions: "change" }, undo: { guard: "canUndo", actions: "undo" } },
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
              {
                guard: ({ event }) => isTagged(event.error, "ChangedElsewhere"),
                target: "#session.opening",
                actions: assign({ notice: ({ event }) => ({ ...problem(event.error), kind: "news" }) })
              },
              { target: "unsaved", actions: assign({ notice: ({ event }) => problem(event.error) }) }
            ]
          }
        },
        /** The last save didn't work. What's shown isn't in the file; the notice says why. */
        unsaved: { on: { tryAgain: "saving", saveNow: "saving" } }
      }
    }
  }
})
