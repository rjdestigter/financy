import { type ReactNode, useEffect, useState } from "react"
import { Button } from "react-aria-components"
import type { Desk } from "../application/assistant/desk.ts"
import { nameOf, questionMeans, questionWords } from "../contexts/assistance/index.ts"
import type { Household } from "../contexts/household/index.ts"
import { useDesk } from "./assistants.tsx"
import { Hand, Trash } from "./icons.tsx"

/** How long a question is in its place before a click can say yes: one that was meant for what was there can't. */
const settlesIn = 1_000
/** How often one that's stood for too long is looked for. */
const lookedAtEvery = 30_000

const Question = ({ detail, icon, no, onNo, onYes, place, says, yes }: {
  readonly icon: ReactNode; readonly says: string; readonly detail: string; readonly no: string; readonly yes: string; readonly onNo: () => void; readonly onYes: () => void
  /** What it's about and where it is. When that changes, it waits again. */
  readonly place: string
}) => {
  const [settled, setSettled] = useState<string>()
  useEffect(() => {
    const timer = setTimeout(() => setSettled(place), settlesIn)
    return () => clearTimeout(timer)
  }, [place])
  return (
    <div className="banner asks" role="group" aria-label={says}>
      {icon}
      <div className="message"><p className="asked" role="status">{says}</p><p className="hint">{detail}</p></div>
      <Button className="button" onPress={onNo}>{no}</Button>
      <Button className="button prominent" isDisabled={settled !== place} onPress={onYes}>{yes}</Button>
    </div>
  )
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
          no="Not Now" yes="Turn On" onNo={() => desk.leaveOff(q)} onYes={() => desk.turnOn(q)}
        />
      ))}
      {deletes.map((q, i) => (
        <Question
          key={q.about} icon={<Trash />} place={`${switches.length + i} ${q.at}`} says={`${nameOf(q.assistant)} asked to delete ${q.what.words}.`} detail="It's deleted only if you choose Delete, and you can undo it."
          no="Keep" yes="Delete" onNo={() => desk.keep(q)} onYes={() => desk.delete(q)}
        />
      ))}
    </>
  )
}
