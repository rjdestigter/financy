import { useEffect, useState, useSyncExternalStore } from "react"
import { Button, Disclosure, DisclosurePanel, Heading, Switch as Toggle } from "react-aria-components"
import type { Desk, DeskNow } from "../application/assistant/desk.ts"
import { clearHistory, whatTheyDid } from "../application/assistant/history.ts"
import { allowedBy, type Heard, isOn, type Presence, presence, presenceWords, type Switch, switchMeans, switchNames } from "../contexts/assistance/index.ts"
import type { Household } from "../contexts/household/index.ts"
import type { Moment } from "../shared-kernel/index.ts"
import { ConnectSheet } from "./connect-sheet.tsx"
import { Chevron, Eye, Pencil } from "./icons.tsx"
import { type Session, useServices, useToday } from "./services.ts"
import { useSheet } from "./use-sheet.ts"

/* What assistants may do here, which are there, and what they've done. */

/** What the desk has now. The screen follows it. */
export const useDesk = (desk: Desk): DeskNow =>
  useSyncExternalStore((told) => { const { unsubscribe } = desk.subscribe(told); return unsubscribe }, desk.now)

const lookedAtEvery = 10_000

const useHeard = (desk: Desk): readonly [Heard, Moment] => {
  const { now } = useServices(), { heard } = useDesk(desk), [at, setAt] = useState(now)
  useEffect(() => {
    const timer = setInterval(() => setAt(now()), lookedAtEvery)
    return () => clearInterval(timer)
  }, [now])
  // One that was heard from since is there already.
  return [heard, Math.max(at, ...heard.values()) as Moment]
}
/** Which assistants are there now. */
export const usePresence = (desk: Desk): Presence => presence(...useHeard(desk))

/** "Claude is connected." */
export const PresenceLine = ({ desk }: { readonly desk: Desk }) => <p className="presence" role="status">{presenceWords(...useHeard(desk))}</p>

const Allow = ({ household, session, which }: { readonly household: Household; readonly session: Session; readonly which: Switch }) => (
  <div className="allow">
    <Toggle
      className="switch" isSelected={isOn(household.assistance, which)}
      onChange={(on) => session.send({ type: "change", command: { domain: "assistance", command: { kind: "allow", which, isOn: on } }, says: `Turned ${on ? "on" : "off"} “${switchNames[which]}”.` })}
    >
      <span className="track" aria-hidden="true" />{switchNames[which]}
    </Toggle>
    <p className="hint">{switchMeans[which]}</p>
    <Disclosure>
      <Heading level={3}><Button slot="trigger" className="link"><Chevron />Everything it can {which === "reading" ? "see" : "change"}</Button></Heading>
      <DisclosurePanel><ul>{allowedBy(which).map((what) => <li key={what}>{what[0]!.toUpperCase()}{what.slice(1)}</li>)}</ul></DisclosurePanel>
    </Disclosure>
  </div>
)

/** The two switches a person has over every assistant. */
export const WhatTheyMay = (of: { readonly household: Household; readonly session: Session }) => (
  <>
    <Allow {...of} which="reading" />
    <Allow {...of} which="changing" />
  </>
)

const shownFirst = 10

const WhatTheyDid = ({ household, session }: { readonly household: Household; readonly session: Session }) => {
  const { dayOf, sayTime } = useServices(), today = useToday(), [showsAll, setShowsAll] = useState(false)
  const count = household.assistance.activity?.length ?? 0, days = whatTheyDid(household, showsAll ? count : shownFirst, today, dayOf)
  if (count === 0) return <p className="none">No assistant has used Financy yet.</p>
  return (
    <>
      <p className="hint">Shows what each assistant looked at or changed, never amounts or names. Financy keeps the latest 200.</p>
      {days.map(({ day, did, name }) => (
        <div key={day} className="did">
          <h3>{name}</h3>
          <ul>
            {did.map(({ at, id, isLook, says, since }) => (
              <li key={id}>
                {isLook ? <Eye /> : <Pencil />}<span className="unseen">{isLook ? "Looked: " : "Changed: "}</span>
                <span className="says">{says}</span><span className="time">{since !== undefined && sayTime(since) !== sayTime(at) ? `${sayTime(since)} – ` : ""}{sayTime(at)}</span>
              </li>
            ))}
          </ul>
        </div>
      ))}
      <div className="buttons-row start">
        {count > shownFirst && <Button className="button" onPress={() => setShowsAll(!showsAll)}>{showsAll ? "Show fewer" : `Show all ${count}`}</Button>}
        <Button className="button" onPress={() => session.send({ type: "change", ...clearHistory })}>Clear history</Button>
      </div>
    </>
  )
}

export const AssistantSettings = ({ household, session }: { readonly household: Household; readonly session: Session }) => {
  const { assistants } = useServices(), [connects, setConnects] = useSheet<true>(session)
  return (
    <>
      <section aria-labelledby="connect-assistant">
        <h2 id="connect-assistant">Connect an assistant</h2>
        {assistants
          ? (
            <>
              <PresenceLine desk={assistants.desk} />
              <div className="buttons-row start"><Button className="button" onPress={() => setConnects(true)}>Connect an Assistant…</Button></div>
              {connects && <ConnectSheet {...assistants} onClose={() => setConnects(undefined)} />}
            </>
          )
          : <p className="none">An assistant can only reach the Financy desktop app, not a browser.</p>}
      </section>
      <section aria-labelledby="assistant-may">
        <h2 id="assistant-may">What your assistant may do</h2>
        <WhatTheyMay household={household} session={session} />
      </section>
      <section aria-labelledby="assistants-did">
        <h2 id="assistants-did">What assistants have done</h2>
        <WhatTheyDid household={household} session={session} />
      </section>
    </>
  )
}
