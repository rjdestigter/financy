import { type ReactNode, useEffect } from "react"
import { Button } from "react-aria-components"
import type { Desk } from "../application/assistant/desk.ts"
import { nameOf, questionMeans, questionWords } from "../contexts/assistance/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { useDesk } from "./assistants.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { useSettled } from "./use-settled.ts"
import { Hand, Trash } from "./icons.tsx"

/** How often one that's stood for too long is looked for. */
const lookedAtEvery = 30_000

const Question = ({ detail, icon, no, onNo, onYes, place, says, yes }: {
  readonly icon: ReactNode; readonly says: string; readonly detail: string; readonly no: string; readonly yes: string; readonly onNo: () => void; readonly onYes: () => void
  /** What it's about and where it is. When that changes, it waits again. */
  readonly place: string
}) => {
  const isSettled = useSettled(place)
  return (
    <div className="banner asks" role="group" aria-label={says}>
      {icon}
      <div className="message"><p className="asked" role="status">{says}</p><p className="hint">{detail}</p></div>
      <Button className="button" onPress={onNo}>{no}</Button>
      <Button className="button prominent" isDisabled={!isSettled} onPress={onYes}>{yes}</Button>
    </div>
  )
}

/** The question goes once it's answered, and the keyboard goes on from the screen it was above. */
const then = (answer: () => void) => (): void => {
  answer()
  whenFocusIsLost(() => document.querySelector<HTMLElement>("main h1[tabindex]") ?? document.querySelector<HTMLElement>("main"))
}

/** What assistants asked for that only the person decides. It's above whatever screen is up, and stops no work. */
export const AssistantQuestions = ({ desk, household }: { readonly desk: Desk; readonly household: Household }) => {
  const { questions: { deletes, switches } } = useDesk(desk)
  // A switch can be turned on elsewhere too, or another household opened, and then there's nothing left to ask.
  useEffect(() => {
    desk.look()
    const timer = setInterval(desk.look, lookedAtEvery)
    return () => clearInterval(timer)
  }, [desk, household])
  const off = household.preferences.setupPending ? "under “What your assistant may do” on the setup's assistant screen" : "in Settings → AI assistants"
  return (
    <>
      {switches.map((q, i) => (
        <Question
          key={q.which} icon={<Hand />} place={`${i} ${q.tool} ${q.at}`} says={questionWords(q)} detail={`${questionMeans(q)} You can turn it off again ${off}.`}
          no="Not Now" yes="Turn On" onNo={then(() => desk.leaveOff(q))} onYes={then(() => desk.turnOn(q))}
        />
      ))}
      {deletes.map((q, i) => (
        <Question
          key={q.about} icon={<Trash />} place={`${switches.length + i} ${q.at}`} says={`${nameOf(q.assistant)} asked to delete ${q.what.words}.`} detail="It's deleted only if you choose Delete, and you can undo it."
          no="Keep" yes="Delete" onNo={then(() => desk.keep(q))} onYes={then(() => desk.delete(q))}
        />
      ))}
    </>
  )
}
