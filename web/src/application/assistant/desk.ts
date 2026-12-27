import { Result } from "effect"
import { createActor, fromTransition, type Subscription, waitFor } from "xstate"
import {
  askedFor, askedToDelete, type DeleteQuestion, deleteAnswered, type Heard, heardFrom, isQuiet, nobody, noQuestions, notNow, onlyLooks, type Questions, standing, type Switch, type SwitchQuestion, switchNames,
  type ToolName
} from "../../contexts/assistance/index.ts"
import type { Household } from "../../contexts/household/index.ts"
import type { Day, Moment, PartId } from "../../shared-kernel/index.ts"
import type { Fresh } from "../dealing.ts"
import type { Documents } from "../documents.ts"
import { finishSaving, type Session } from "../session.ts"
import { deleteTransaction, openTransaction } from "../transactions.ts"
import { callTool, withNothingChanged } from "./calling.ts"
import { catalogue } from "./catalogue.ts"
import { receiptMoves } from "./receipt-moves.ts"
import { listLine, no, type Said, saidLine, tooOld, unreadable } from "./relay.ts"
import { requestIn } from "./request.ts"
import type { Answer, Asked, Deleting } from "./tool.ts"

/*
 * Where assistants are answered. Each call is run on the household that's open, one at a time, and what it changes goes in like the person's own
 * changes, saved before the assistant hears of it. What only the person may decide, this asks them.
 */

/** A connector on this computer, and what the app can do for one. */
export interface AssistantLine {
  /** `answer` gives one line for each line asked. Gives the way to stop. */
  readonly onAsked: (answer: (line: string) => Promise<string>) => () => void
  /** Tells when no connector can reach the app, and why. Gives the way to stop. */
  readonly onTrouble: (tell: (why: string) => void) => () => void
  /** Says quietly that there's something to look at, when the person is in another app. */
  readonly callForAttention: () => void
}

export interface DeskPorts {
  readonly session: Session
  readonly today: () => Day
  readonly dayOf: (at: Moment) => Day
  readonly fresh: () => Fresh
  readonly learnsRules: () => boolean
  readonly callForAttention: () => void
  readonly keepDocument: Documents["keep"]
}

/** What there is to ask the person, and who's there. It's about now, so it's kept nowhere. */
export interface DeskNow {
  readonly questions: Questions<Deleting>
  readonly heard: Heard
  /** Which household they're about, as the session counts them. */
  readonly opened: number
}
type DeskEvent =
  | { readonly type: "heard"; readonly assistant: string | undefined; readonly at: Moment }
  | { readonly type: "wants"; readonly tool: ToolName; readonly assistant: string | undefined; readonly at: Moment; readonly opened: number }
  | { readonly type: "wantsDeleted"; readonly question: DeleteQuestion<Deleting>; readonly opened: number }
  | { readonly type: "notNow"; readonly which: Switch; readonly at: Moment }
  | { readonly type: "answered"; readonly about: string }
  | { readonly type: "looked"; readonly household: Household; readonly at: Moment; readonly opened: number }

/** What was asked about one household is no question about another. "Not now" still counts: a file that changed elsewhere is opened anew too. */
const about = (now: DeskNow, opened: number): DeskNow => (now.opened === opened ? now : { ...now, opened, questions: { ...now.questions, switches: [], deletes: [] } })

const next = (now: DeskNow, event: DeskEvent): DeskNow => {
  const { heard, questions } = "opened" in event ? about(now, event.opened) : now
  switch (event.type) {
    case "heard": return { ...now, heard: heardFrom(heard, event.assistant, event.at) }
    case "wants": return { ...now, opened: event.opened, questions: askedFor(questions, event.tool, event.assistant, event.at) }
    case "wantsDeleted": return { ...now, opened: event.opened, questions: askedToDelete(questions, event.question) }
    case "notNow": return { ...now, questions: notNow(questions, event.which, event.at) }
    case "answered": return { ...now, questions: deleteAnswered(questions, event.about) }
    case "looked": {
      const still = standing(questions, { assistance: event.household.assistance, now: event.at })
      return still === now.questions ? now : { ...now, opened: event.opened, questions: still }
    }
  }
}

export interface Desk {
  readonly now: () => DeskNow
  readonly subscribe: (told: () => void) => Subscription
  /** One line of what a connector asked, answered. */
  readonly answer: (line: string) => Promise<string>
  /** Lets go of questions that don't stand any more. */
  readonly look: () => void
  readonly turnOn: (question: SwitchQuestion) => void
  readonly leaveOff: (question: SwitchQuestion) => void
  readonly delete: (question: DeleteQuestion<Deleting>) => void
  readonly keep: (question: DeleteQuestion<Deleting>) => void
}

const asksNow = "Financy is asking them now, in its own window, whether to turn it on: tell them, and try again once they say they have."
const askedLately = "Financy asked them a little while ago and they chose Not now, so it isn't asking again yet."

export const openDesk = ({ callForAttention, dayOf, fresh, keepDocument, learnsRules, session, today }: DeskPorts): Desk => {
  const at = createActor(fromTransition(next, { questions: noQuestions, heard: nobody, opened: 0 })).start()
  const remember = (tool: string, assistant: string | undefined): void => {
    const { id, now } = fresh()
    session.send({ type: "keepUp", command: { domain: "assistance", command: { kind: "remember", id: id() as PartId, tool, at: now, assistant } } })
  }

  /** The household to answer from, or why there's none. */
  const opened = async (): Promise<Household | Said> => {
    const s = await waitFor(session, (now) => now.matches("ready") || now.matches("refused") || now.matches("welcome"))
    const { household, notice } = s.context
    if (s.matches("refused")) return no(`${notice?.text ?? "The household's file couldn't be opened."} Financy is showing why in its window, and isn't reading or changing anything until it's opened on a file it can read.`)
    return household ?? no("There's no household in Financy yet. The user sets one up in the app's own window first.")
  }

  const make = async ({ text }: Answer, { command, did }: NonNullable<Answer["change"]>, tool: ToolName, assistant: string | undefined, before: Household): Promise<Said> => {
    const { opened: which, household: was } = session.getSnapshot().context
    session.send({ type: "assisted", command, by: assistant, did })
    const after = session.getSnapshot().context.household
    // Between two states of the app nothing is taken, and what no longer fits is left.
    if (after === undefined || after === was) return no(withNothingChanged(tool, "What it was about changed in the app meanwhile. Look again, and ask once more if it's still wanted."))
    const isSaved = await finishSaving(session)
    if (session.getSnapshot().context.opened !== which) {
      return no("Not done: this data file was just changed somewhere else, so Financy opened those changes instead. Ask again to make the change on them.")
    }
    if (!isSaved) return no("Financy made the change in its window, but couldn't save the household's file, and is showing why there. Tell the user to look before asking again.")
    // Only now: what was turned away didn't happen.
    remember(tool, assistant)
    const moved = ["add_receipt", "remove_receipt"].includes(tool) ? undefined : receiptMoves(before, after)
    return { ok: true, text: moved === undefined ? text : `${text}\n${moved}` }
  }

  const call = async (tool: string, sent: unknown, assistant: string | undefined, copied?: Asked["copied"]): Promise<Said> => {
    const household = await opened()
    if ("ok" in household) return household
    const { opened: which } = session.getSnapshot().context
    const called = callTool(tool, sent, { household, today: today(), dayOf, fresh: fresh(), learnsRules: learnsRules(), assistant, copied })
    if (called.kind === "refused") return no(called.text)
    const { now } = fresh()
    if (called.kind === "off") {
      if (isQuiet(at.getSnapshot().context.questions, called.which, now)) return no(`${called.text} ${askedLately}`)
      at.send({ type: "wants", tool: called.tool, assistant, at: now, opened: which })
      callForAttention()
      return no(`${called.text} ${asksNow}`)
    }
    const { answer } = called
    if (answer.deletes) {
      at.send({ type: "wantsDeleted", question: { about: answer.deletes.was.row, assistant, at: now, what: answer.deletes }, opened: which })
      callForAttention()
    }
    // First, so that a bill never says it has a copy that isn't there.
    if (answer.keeps && answer.keeps.as !== copied?.wanted) {
      const { as: wanted, from } = answer.keeps, copy = await keepDocument(from, wanted)
      if ("problem" in copy) return no(withNothingChanged(called.tool, copy.problem))
      // Copying takes a while. What changed in the household meanwhile is worked with, but what was asked of it isn't done to another.
      const still = await opened()
      if ("ok" in still) return still
      if (session.getSnapshot().context.opened !== which) return no(withNothingChanged(called.tool, "Financy opened another copy of the household while the document was copied. Look again, and ask once more if it's still wanted."))
      if (still !== household || copy.as !== wanted) return call(tool, sent, assistant, { wanted, as: copy.as })
    }
    if (answer.change) return make(answer, answer.change, called.tool, assistant, household)
    if (onlyLooks(called.tool)) remember(called.tool, assistant)
    return { ok: true, text: answer.text }
  }

  let before: Promise<unknown> = Promise.resolve()
  /** One at a time, so each is answered from what the one before left. */
  const inTurn = (work: () => Promise<Said>): Promise<Said> => {
    const mine = before.then(work).catch((e: unknown) => {
      // What went wrong can have a figure in it, so it's for whoever looks into it, not for the assistant.
      console.error(e)
      return no("Financy couldn't do that, because something went wrong in the app itself.")
    })
    before = mine
    return mine
  }

  const answer = async (line: string): Promise<string> => {
    const asked = requestIn(line)
    if (!asked) return saidLine(unreadable, catalogue)
    if (asked.kind === "tooOld") return saidLine(tooOld, catalogue)
    at.send({ type: "heard", assistant: asked.assistant, at: fresh().now })
    if (asked.kind === "list") return listLine(catalogue)
    return saidLine(await inTurn(() => call(asked.tool, asked.sent, asked.assistant)), catalogue, asked.relay)
  }

  const look = (): void => {
    const { household, opened } = session.getSnapshot().context
    if (household) at.send({ type: "looked", household, opened, at: fresh().now })
  }
  /** Whether it's still asked, about the household that's open now. */
  const stands = (question: SwitchQuestion | DeleteQuestion<Deleting>): boolean => {
    look()
    const { deletes, switches } = at.getSnapshot().context.questions
    return [...switches, ...deletes].includes(question)
  }

  return {
    answer,
    now: () => at.getSnapshot().context,
    subscribe: (told) => at.subscribe(told),
    look,
    turnOn: (question) => {
      if (!stands(question)) return
      const { assistant, which } = question
      session.send({
        type: "change", command: { domain: "assistance", command: { kind: "allow", which, isOn: true } },
        says: `Turned on “${switchNames[which]}”. Let ${assistant ?? "your assistant"} know, and it can try again.`
      })
    },
    leaveOff: (question) => {
      if (stands(question)) at.send({ type: "notNow", which: question.which, at: fresh().now })
    },
    delete: (question) => {
      if (!stands(question)) return
      at.send({ type: "answered", about: question.about })
      const { household } = session.getSnapshot().context
      if (!household) return
      const { was, words } = question.what, who = question.assistant ?? "your assistant"
      Result.match(deleteTransaction(household, was, fresh()), {
        onFailure: () => session.send({
          type: "tell",
          notice: {
            kind: "news",
            text: openTransaction(household, was.row)
              ? `That transaction changed after ${who} asked, so nothing was deleted. It can ask again.`
              : "That transaction isn't there any more, so nothing was deleted."
          }
        }),
        onSuccess: ({ command }) => {
          session.send({ type: "change", command, says: `Deleted ${words}, as ${who} asked.` })
          remember("delete_transaction", question.assistant)
        }
      })
    },
    keep: ({ about }) => at.send({ type: "answered", about })
  }
}
