import type { ReactNode } from "react"
import { Button, FileTrigger } from "react-aria-components"
import { Tray } from "./icons.tsx"

/* What the steps of setting up have in common. */

export const StepHeading = ({ children, lead, step }: { readonly step: number; readonly children: ReactNode; readonly lead?: ReactNode }) => (
  <header>
    <p className="eyebrow">Step {step} of 3</p>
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
