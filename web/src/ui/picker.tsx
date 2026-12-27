import { Button, Header, ListBox, ListBoxItem, ListBoxSection, Popover, Select, SelectValue, Label, FieldError, Text } from "react-aria-components"
import { Chevron } from "./icons.tsx"

export interface Option<T extends string> {
  readonly id: T
  readonly name: string
  /** The heading it's under. Those with the same one come together. */
  readonly under?: string
}

const Choice = ({ id, name }: Option<string>) => <ListBoxItem id={id} textValue={name}>{name}</ListBoxItem>

/** One of a list, picked from a menu. Typing jumps to it. Without a visible label it still says what it's for. */
export const Picker = <T extends string>({ hidesLabel = false, hint, isDisabled = false, label, onPick, options, problem, value }: {
  readonly label: string
  readonly options: ReadonlyArray<Option<T>>
  readonly value: T | undefined
  readonly onPick: (id: T) => void
  readonly hidesLabel?: boolean
  readonly hint?: string | undefined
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
    {hint && <Text slot="description" className="hint">{hint}</Text>}
    <FieldError className="field-error">{problem}</FieldError>
    <Popover className="popover list">
      <ListBox>
        {[...Map.groupBy(options, (o) => o.under)].map(([under, some]) => (under === undefined
          ? some.map((o) => <Choice key={o.id} {...o} />)
          : <ListBoxSection key={`under ${under}`} id={`under ${under}`}><Header>{under}</Header>{some.map((o) => <Choice key={o.id} {...o} />)}</ListBoxSection>))}
      </ListBox>
    </Popover>
  </Select>
)
