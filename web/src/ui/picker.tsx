import { Button, ListBox, ListBoxItem, Popover, Select, SelectValue, Label, FieldError } from "react-aria-components"
import { Chevron } from "./icons.tsx"

export interface Option<T extends string> {
  readonly id: T
  readonly name: string
}

/** One of a list, picked from a menu. Typing jumps to it. Without a visible label it still says what it's for. */
export const Picker = <T extends string>({ hidesLabel = false, isDisabled = false, label, onPick, options, problem, value }: {
  readonly label: string
  readonly options: ReadonlyArray<Option<T>>
  readonly value: T | undefined
  readonly onPick: (id: T) => void
  readonly hidesLabel?: boolean
  readonly isDisabled?: boolean
  readonly problem?: string | undefined
}) => (
  <Select
    className="picker" value={value ?? null} isDisabled={isDisabled} isInvalid={problem !== undefined} placeholder="Pick one"
    {...(hidesLabel ? { "aria-label": label } : {})}
    onChange={(key) => {
      const picked = options.find((o) => o.id === key)
      if (picked) onPick(picked.id)
    }}
  >
    {!hidesLabel && <Label>{label}</Label>}
    <Button className="input"><SelectValue className="picked" /><Chevron /></Button>
    <FieldError className="field-error">{problem}</FieldError>
    <Popover className="popover list">
      <ListBox items={options}>{(o) => <ListBoxItem id={o.id} textValue={o.name}>{o.name}</ListBoxItem>}</ListBox>
    </Popover>
  </Select>
)
