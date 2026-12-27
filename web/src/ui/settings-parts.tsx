import type { ReactNode } from "react"
import { Button } from "react-aria-components"
import { placeNamed, type SettingsPlace, sharesHeading } from "../application/settings-groups.ts"
import { Chevron } from "./icons.tsx"

/** What a section is called in the page, for a link that lands on it. */
export const headingOf = (place: SettingsPlace): string => (sharesHeading(place) ? "settings-group" : `settings-${place}`)

export const SettingsSection = ({ about, children, place }: { readonly place: SettingsPlace; readonly about: string | undefined; readonly children: ReactNode }) => (
  <section aria-labelledby={headingOf(place)}>
    {!sharesHeading(place) && <h2 id={headingOf(place)} tabIndex={-1}>{placeNamed(place).name}</h2>}
    {about !== undefined && <p className="subtitle">{about}</p>}
    {children}
  </section>
)

/** A row that opens in place, with what can be changed under it. */
export const OpensInPlace = ({ children, className = "", editor, id, isOpen, level = 1, onToggle }: {
  readonly id: string; readonly className?: string; readonly isOpen: boolean; readonly level?: number
  readonly onToggle: () => void; readonly children: ReactNode; readonly editor: () => ReactNode
}) => (
  <li className={`opens level-${level} ${className}`}>
    <Button id={`row-${id}`} className="opens-row" aria-expanded={isOpen} onPress={onToggle}>{children}<Chevron /></Button>
    {isOpen && <div className="opened-in-place">{editor()}</div>}
  </li>
)
