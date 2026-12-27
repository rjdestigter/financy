import { Button, Checkbox, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import { type Arrangement, hiddenScreens, type Screen, toggled } from "../application/arrangement.ts"
import { disclaimer } from "../application/disclaimer.ts"
import { appearances, useAppearance } from "./appearance.ts"
import { whenFocusIsLost } from "./focus.ts"
import { useServices } from "./services.ts"
import { headingOf } from "./settings-parts.tsx"
import { screenName } from "./sidebar.tsx"
import type { MenuBar } from "./use-menu-bar.ts"

/* How Financy looks on this computer. None of it is in the household's file. */

export const LightOrDark = () => {
  const [appearance, setAppearance] = useAppearance()
  return (
    <ToggleButtonGroup
      className="segments" aria-label="Appearance" selectionMode="single" disallowEmptySelection selectedKeys={[appearance]}
      onSelectionChange={(keys) => {
        const picked = appearances.find((a) => keys.has(a.id))
        if (picked) setAppearance(picked.id)
      }}
    >
      {appearances.map((a) => <ToggleButton key={a.id} id={a.id}>{a.name}</ToggleButton>)}
    </ToggleButtonGroup>
  )
}

export const InTheMenuBar = ({ menuBar }: { readonly menuBar: MenuBar | undefined }) =>
  menuBar
    ? <Checkbox className="checkbox" isSelected={menuBar.isShown} onChange={menuBar.onShow}><span className="box" aria-hidden="true" />Show what's safe to spend in the menu bar</Checkbox>
    : <p className="none">Only the Financy desktop app has one.</p>

/** The sidebar as it's arranged, and how to change it from here. */
export interface SidebarHere {
  readonly screenOrder: Arrangement<Screen>
  readonly onArrange: (next: Arrangement<Screen>) => void
  readonly isUsual: boolean
  readonly onReset: () => void
}

export const HiddenScreens = ({ sidebar: { isUsual, onArrange, onReset, screenOrder } }: { readonly sidebar: SidebarHere }) => {
  /** The button that was pressed goes away, or can't be pressed again. */
  const toTheHeading = () => whenFocusIsLost(() => document.getElementById(headingOf("sidebar")))
  return (
    <>
      <ul className="hidden-screens">
        {hiddenScreens(screenOrder).map((id) => (
          <li key={id}>
            <span>{screenName(id)} is hidden</span>
            <Button
              className="button" aria-label={`Show ${screenName(id)} in the sidebar`}
              onPress={() => {
                onArrange(toggled(screenOrder, id))
                toTheHeading()
              }}
            >
              Show
            </Button>
          </li>
        ))}
      </ul>
      <div className="buttons-row start">
        <Button
          className="button" isDisabled={isUsual}
          onPress={() => {
            onReset()
            toTheHeading()
          }}
        >
          Reset to the usual order
        </Button>
      </div>
    </>
  )
}

export const About = () => {
  const { version } = useServices()
  return <><p className="version">Version {version}</p><p className="subtitle disclaimer">{disclaimer}</p></>
}
