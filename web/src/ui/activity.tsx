import { useDeferredValue, useEffect, useMemo, useState, useSyncExternalStore } from "react"
import { Button, Dialog, Disclosure, DisclosurePanel, Heading, Input, Modal, SearchField } from "react-aria-components"
import { type Glimpse, lookedBack, type ShownChange, type ShownLine, type WhoChoice, whoChoices } from "../application/activity/looking-back.ts"
import { type Fact, monthsKept } from "../contexts/activity/index.ts"
import { Chevron } from "./icons.tsx"
import { Segments } from "./plan-parts.tsx"
import { useServices, useToday } from "./services.ts"
import { useKept } from "./kept.ts"

const none = "nothing"
const FromTo = ({ fact: { after, before } }: { readonly fact: Fact }) => (
  <><span className="unseen">from </span><del>{before ?? none}</del> <span aria-hidden="true">→</span><span className="unseen"> to </span> <ins>{after ?? none}</ins></>
)

const Glimpsed = ({ of }: { readonly of: Glimpse }) => (
  <p className="glimpse">{of.kind === "text" ? of.text : of.facts.map((f) => <span key={f.label}>{f.label}: <FromTo fact={f} /></span>)}</p>
)

const Changed = ({ change: c }: { readonly change: ShownChange }) => (
  <li>
    <p><span className="did-what">{c.did}</span> <strong>{c.name}</strong></p>
    {c.short !== undefined ? <p className="glimpse">{c.short}</p> : c.facts.length > 0 && (
      <dl>{c.facts.map((f) => <div key={f.label}><dt>{f.label}</dt><dd>{c.isChanged ? <FromTo fact={f} /> : f.after ?? f.before}</dd></div>)}</dl>
    )}
  </li>
)

const changesAtOnce = 50

const Opened = ({ line }: { readonly line: ShownLine }) => {
  const [most, setMost] = useState(changesAtOnce), count = line.parts.reduce((n, p) => n + p.changes.length, 0)
  // An import can bring hundreds.
  const shown = line.parts.map((p, i) => ({ ...p, changes: p.changes.slice(0, Math.max(0, most - line.parts.slice(0, i).reduce((n, q) => n + q.changes.length, 0))) }))
  return (
    <div className="opened">
      {shown.map((p) => (
        <div key={p.id}>
          {p.says !== undefined && <h4>{p.says}</h4>}
          {p.changes.length > 0 && <ul>{p.changes.map((c) => <Changed key={c.key} change={c} />)}</ul>}
        </div>
      ))}
      {count > most && <Button className="link" onPress={() => setMost(most + changesAtOnce)}>Show more ({(count - most).toLocaleString("en-CA")} left)</Button>}
    </div>
  )
}

const Line = ({ line }: { readonly line: ShownLine }) => {
  const { sayTime } = useServices(), [isOpen, setIsOpen] = useState(false), opens = line.parts.some((p) => p.changes.length > 0)
  const says = <span className="what">{line.says}</span>
  return (
    <li>
      <span className="time">{sayTime(line.at)}</span><span className="who">{line.who}</span>
      <div>
        {opens
          ? (
            <Disclosure isExpanded={isOpen} onExpandedChange={setIsOpen}>
              <Heading level={3}><Button slot="trigger">{says}<Chevron /></Button></Heading>
              {!isOpen && line.glimpse && <Glimpsed of={line.glimpse} />}
              <DisclosurePanel>{isOpen && <Opened line={line} />}</DisclosurePanel>
            </Disclosure>
          )
          : <h3>{says}</h3>}
      </div>
    </li>
  )
}

const Clear = ({ onClose }: { readonly onClose: () => void }) => {
  const { activity } = useServices()
  return (
    <Modal className="sheet" isOpen isDismissable onOpenChange={(open) => !open && onClose()}>
      <Dialog role="alertdialog">
        <Heading slot="title">Clear all activity?</Heading>
        <p className="subtitle">The list of what was changed is deleted from this computer, and can't be brought back. Your accounts, transactions, budget and plan stay as they are.</p>
        <div className="buttons">
          <Button className="button" autoFocus onPress={onClose}>Cancel</Button>
          <Button className="button danger" onPress={() => void activity.clear().then(onClose)}>Clear activity</Button>
        </div>
      </Dialog>
    </Modal>
  )
}

const linesFirst = 100

export const ActivityScreen = () => {
  const { activity, dayOf } = useServices(), today = useToday(), { entries, hasTrouble } = useSyncExternalStore(activity.onChange, activity.now)
  const [who, setWho] = useKept<WhoChoice>("activity.who", "everything"), [search, setSearch] = useKept("activity.search", ""), [most, setMost] = useKept("activity.most", linesFirst), [isClearing, setIsClearing] = useState(false)
  const looksFor = useDeferredValue(search)
  useEffect(activity.look, [activity])
  const { days, hasMore } = useMemo(() => lookedBack(entries ?? [], { who, search: looksFor, most }, today, dayOf), [entries, who, looksFor, most, today, dayOf])
  return (
    <div className="activity">
      <h1>Activity</h1>
      <p className="subtitle">Every change to your household, newest first. Kept on this computer only.</p>
      {hasTrouble && <p className="hint warn" role="status">Financy couldn't read or save some of this list. Your household isn't affected.</p>}
      <div className="controls">
        <Segments label="Whose changes" options={whoChoices} value={who} onPick={(id) => { setWho(id); setMost(linesFirst) }} />
        <SearchField aria-label="Search activity" value={search} onChange={(text) => { setSearch(text); setMost(linesFirst) }}><Input className="input" placeholder="Search payee, item, account…" /></SearchField>
      </div>
      {entries && days.length === 0 && (
        <p className="none" role="status">{entries.length === 0 ? "Nothing yet. What you, an assistant, an import or a sync changes from now on is listed here." : "Nothing here matches that."}</p>
      )}
      {days.map((d) => (
        <section key={d.day} aria-label={d.name}>
          <h2>{d.name}</h2>
          <ul className="happened">{d.lines.map((l) => <Line key={l.id} line={l} />)}</ul>
        </section>
      ))}
      {hasMore && <Button className="button" onPress={() => setMost(most + linesFirst)}>Show older changes</Button>}
      {entries && entries.length > 0 && <p className="hint">Kept for {monthsKept} months. <Button className="link" onPress={() => setIsClearing(true)}>Clear activity…</Button></p>}
      {isClearing && <Clear onClose={() => setIsClearing(false)} />}
    </div>
  )
}
