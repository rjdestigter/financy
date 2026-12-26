import { useState } from "react"
import { Button, Checkbox } from "react-aria-components"
import { changeRule, newRule, reapplyRules, removeRule, type Suggestion, suggestions, takeSuggestion } from "../application/review.ts"
import type { Household } from "../contexts/household/index.ts"
import { isSameSuggestion, type PayeeRule, type SuggestedName, textsTyped } from "../contexts/importing/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import { type CategoryId, Days, type RowId } from "../shared-kernel/index.ts"
import { categoryOptions } from "./category-options.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Close } from "./icons.tsx"
import { TextInPlace, Tick } from "./in-place.tsx"
import { learnsRules, setLearnsRules } from "./learns-rules.ts"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { type Session, useServices } from "./services.ts"

/* What files payees by itself: the rules, and the ones a new name offers. */

interface Ruling {
  readonly household: Household
  readonly session: Session
}

// ── Suggested ───────────────────────────────────────────────────────────────────────────────────────────────────────

/** The next card, or the rules when it was the last one. */
const goOn = () => whenFocusIsLost(() => document.querySelector<HTMLElement>("[aria-labelledby=suggested] .buttons button") ?? document.getElementById("show-rules"))

const Suggested = ({ household, onLeave, session, suggestion: { isOnRule, others, suggested } }: Ruling & { readonly suggestion: Suggestion; readonly onLeave: () => void }) => {
  const { fresh } = useServices()
  const [keep, setKeep] = useState<ReadonlySet<RowId>>(new Set())
  const title = `Call “${suggested.words}” ${suggested.name}`
  return (
    <li className="whose" role="group" aria-label={title}>
      <h3>{title}</h3>
      <p className="subtitle">
        {others.length === 0 ? "Nothing else has these words yet, so only imports to come get the name."
          : `${others.length} more transaction${others.length === 1 ? " has" : "s have"} these words. Untick any that should keep the name they have.`}
      </p>
      {others.length > 0 && (
        <ul className="same-words">
          {others.map((r) => (
            <li key={r.row}>
              <Checkbox
                className="checkbox" isSelected={!keep.has(r.row)} aria-label={`Rename ${r.payee} on ${Days.mediumDate(r.day)}`}
                onChange={(isOn) => setKeep(new Set(isOn ? [...keep].filter((k) => k !== r.row) : [...keep, r.row]))}
              >
                <span className="box" aria-hidden="true" />
              </Checkbox>
              <span className="when">{Days.mediumDate(r.day)}</span>
              <span className="what"><span className="name">{r.payee}</span><span className="detail">{findAccount(household.ledger, r.account)?.name}</span></span>
              <MoneyText cents={r.amount} sign />
            </li>
          ))}
        </ul>
      )}
      <div className="buttons">
        <Button
          className="button"
          onPress={() => {
            onLeave()
            goOn()
          }}
        >
          Not now
        </Button>
        <Button
          className="button prominent"
          onPress={() => {
            dealNow(session, takeSuggestion(household, suggested, new Set(others.map((r) => r.row).filter((r) => !keep.has(r))), fresh()))
            goOn()
          }}
        >
          {isOnRule ? "Add this name to the rule" : "Make this rule"}
        </Button>
      </div>
    </li>
  )
}

export const SuggestedRules = ({ onLeave, suggested, ...ruling }: Ruling & { readonly suggested: ReadonlyArray<SuggestedName>; readonly onLeave: (s: SuggestedName) => void }) => {
  const shown = suggestions(ruling.household, suggested)
  if (shown.length === 0) return null
  return (
    <section aria-labelledby="suggested">
      <h2 id="suggested">Suggested rules</h2>
      <p className="subtitle">You renamed these payees. A rule gives them that name on every import from now on.</p>
      <ul>{shown.map((s) => <Suggested key={s.suggested.words.toLowerCase()} {...ruling} suggestion={s} onLeave={() => onLeave(s.suggested)} />)}</ul>
    </section>
  )
}

export const withoutSuggestion = (all: ReadonlyArray<SuggestedName>, s: SuggestedName): ReadonlyArray<SuggestedName> => all.filter((o) => !isSameSuggestion(o, s))

// ── The rules ───────────────────────────────────────────────────────────────────────────────────────────────────────

const unchosen = "none", transfer = "transfer"

const Rule = ({ household, n, onGone, rule, session }: Ruling & { readonly rule: PayeeRule; readonly n: number; readonly onGone: () => void }) => {
  const change = (some: Partial<PayeeRule>) => send(session, changeRule(household, { ...rule, ...some }))
  const place = (id: string) => {
    const { categoryID: _, ...rest } = rule
    return send(session, changeRule(household, id === unchosen || id === transfer ? { ...rest, isTransfer: id === transfer } : { ...rest, isTransfer: false, categoryID: id as CategoryId }))
  }
  const [none, ...categories] = categoryOptions(household, rule.categoryID, "Choose…"), account = rule.accountID && findAccount(household.ledger, rule.accountID)?.name
  return (
    <li className="rule" role="group" aria-label={`Rule ${n}`}>
      <Picker
        label="Matches" hidesLabel options={[{ id: "contains", name: "contains" }, { id: "whole", name: "is exactly" }]} value={rule.whole ? "whole" : "contains"}
        onPick={(way) => {
          const { whole: _, ...rest } = rule
          send(session, changeRule(household, way === "whole" ? { ...rest, whole: true } : rest))
        }}
      />
      <TextInPlace
        label="When the description" hidesLabel placeholder="e.g. superstore, no frills" value={rule.contains.join(", ")}
        hint={[...(rule.renameTo === undefined ? [] : [`Calls it ${rule.renameTo}`]), ...(account === undefined ? [] : [`Only in ${account}`])].join(". ") || undefined}
        onSave={(typed) => change({ contains: textsTyped(typed, rule.whole === true && rule.contains.length <= 1) })}
      />
      <Picker
        label="File it as" hidesLabel options={[none!, { id: transfer, name: "Transfer between my accounts" }, ...categories]}
        value={rule.categoryID ?? (rule.isTransfer ? transfer : unchosen)} onPick={place}
      />
      <Button
        className="button icon plain" aria-label={`Remove rule ${n}`}
        onPress={() => {
          dealNow(session, removeRule(household, rule))
          onGone()
        }}
      >
        <Close />
      </Button>
    </li>
  )
}

export const Rules = ({ household, session }: Ruling) => {
  const { fresh, preferences } = useServices()
  const [isOpen, setIsOpen] = useState(false), [learns, setLearns] = useState(() => learnsRules(preferences))
  const { payeeRules } = household.importing, n = payeeRules.length
  return (
    <section aria-labelledby="rules">
      <div className="section-title">
        <div>
          <h2 id="rules">Rules (advanced)</h2>
          <p className="subtitle">
            Rules file a payee for you on every import, so you only check it's right. {isOpen ? "Checked top to bottom; the first one that matches wins." : `You have ${n} rule${n === 1 ? "" : "s"}.`}
          </p>
        </div>
        <div className="links">
          {isOpen && <Button className="link" onPress={() => dealNow(session, reapplyRules(household))}>Re-apply to uncategorized</Button>}
          <Button id="show-rules" className="link" aria-expanded={isOpen} onPress={() => setIsOpen(!isOpen)}>{isOpen ? "Hide rules" : "Show rules"}</Button>
        </div>
      </div>
      <Tick
        label="Make a rule when I pick a category for a payee" isOn={learns}
        onChange={(isOn) => {
          setLearnsRules(preferences, isOn)
          setLearns(isOn)
        }}
      >
        The rule is for exactly what the bank calls it, and comes after all others.
      </Tick>
      {isOpen && (
        <>
          <p className="rule heads" aria-hidden="true"><span>When the description</span><span /><span>File it as</span><span /></p>
          <ol className="rules">
            {payeeRules.map((r, i) => (
              <Rule key={r.id} household={household} session={session} rule={r} n={i + 1} onGone={() => whenFocusIsLost(() => document.getElementById("add-rule"))} />
            ))}
          </ol>
          <Button id="add-rule" className="link" onPress={() => dealNow(session, newRule(household, fresh()))}>Add a rule</Button>
        </>
      )}
    </section>
  )
}
