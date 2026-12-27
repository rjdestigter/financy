import type { ReactNode } from "react"
import { Button, FileTrigger } from "react-aria-components"
import { Check, Lock, Tray } from "./icons.tsx"

/* What the steps of setting up have in common. */

export const StepHeading = ({ children, lead, step }: { readonly step: number | string; readonly children: ReactNode; readonly lead?: ReactNode }) => (
  <header>
    <p className="eyebrow">{typeof step === "number" ? `Step ${step} of 3` : step}</p>
    <h1 tabIndex={-1}>{children}</h1>
    {lead && <p className="lead">{lead}</p>}
  </header>
)

export const DropZone = ({ detail, isLarge = false, onFiles, title }: {
  readonly title: string; readonly detail: string; readonly isLarge?: boolean; readonly onFiles: (files: ReadonlyArray<File>) => void
}) => (
  <FileTrigger allowsMultiple onSelect={(files) => files && onFiles([...files])}>
    <Button className={`setup-drop${isLarge ? " large" : ""}`}><Tray /><strong>{title}</strong><span>{detail}</span></Button>
  </FileTrigger>
)

/** The steps, and what stays private here. */
export const SetupRail = <S extends string>({ children, isOff, onStep, step, steps }: {
  readonly steps: ReadonlyArray<{ readonly id: S; readonly name: string; readonly isOff?: boolean }>
  /** The one that's on screen. Before the first, none is. */
  readonly step: string
  readonly isOff: boolean; readonly onStep: (step: S) => void; readonly children: ReactNode
}) => {
  const at = steps.findIndex((s) => s.id === step)
  return (
    <nav className="setup-rail" aria-label="Setting up">
      <p className="app-name">Financy</p>
      <ol>
        {steps.map(({ id, isOff: isLater = false, name }, i) => {
          const isDone = at > i
          return (
            <li key={id}>
              <Button className={isDone ? "done" : ""} isDisabled={isOff || isLater} aria-label={`Step ${i + 1}: ${name}${isDone ? ", done" : ""}`} {...(at === i ? { "aria-current": "step" } : {})} onPress={() => onStep(id)}>
                <span className="number" aria-hidden="true">{isDone ? <Check /> : i + 1}</span>{name}
              </Button>
            </li>
          )
        })}
      </ol>
      <p className="hint private"><Lock />{children}</p>
    </nav>
  )
}
