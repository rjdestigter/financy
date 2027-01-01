import type { ReactNode } from "react"
import { Autocomplete, Button, Header, Input, ListBox, ListBoxItem, ListBoxSection, Popover, SearchField, Select, SelectValue, Label, FieldError, Text } from "react-aria-components"
import { isNamed } from "../application/find.ts"
import { Chevron } from "./icons.tsx"

export interface Option<T extends string> {
  readonly id: T
  readonly name: string
  /** The heading it's under. Those with the same one come together. */
  readonly under?: string
}

const Choice = ({ id, name }: Option<string>) => <ListBoxItem id={id} textValue={name}>{name}</ListBoxItem>

/** A long list with a field over it that narrows it down. The keyboard stays in the field: the arrows light one, and Return picks it. */
export const Searched = ({ children, label }: { readonly label: string; readonly children: ReactNode }) => (
  <Autocomplete filter={isNamed}>
    <SearchField className="narrows" aria-label={label} autoFocus><Input className="input" placeholder="Type to find one" /></SearchField>
    {children}
  </Autocomplete>
)
export const noneNamed = () => <p className="hint none-named">Nothing has that in its name.</p>

/** By their headings, in the order these first come. */
export const inSections = <T extends string>(options: ReadonlyArray<Option<T>>): ReadonlyArray<readonly [string | undefined, ReadonlyArray<Option<T>>]> => [...Map.groupBy(options, (o) => o.under)]

/** One of a list, picked from a menu. Typing jumps to it. Without a visible label it still says what it's for. */
export const Picker = <T extends string>({ hidesLabel = false, hint, isDisabled = false, label, onPick, options, problem, searches = false, value }: {
  readonly label: string
  readonly options: ReadonlyArray<Option<T>>
  readonly value: T | undefined
  readonly onPick: (id: T) => void
  readonly hidesLabel?: boolean
  readonly hint?: string | undefined
  readonly isDisabled?: boolean
  readonly problem?: string | undefined
  /** For a long list: what's typed is looked for anywhere in the names. */
  readonly searches?: boolean
}) => {
  const list = (
    <ListBox renderEmptyState={noneNamed}>
      {inSections(options).map(([under, some]) => (under === undefined
        ? some.map((o) => <Choice key={o.id} {...o} />)
        : <ListBoxSection key={`under ${under}`} id={`under ${under}`}><Header>{under}</Header>{some.map((o) => <Choice key={o.id} {...o} />)}</ListBoxSection>))}
    </ListBox>
  )
  return (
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
        {searches ? <Searched label={`Find: ${label}`}>{list}</Searched> : list}
      </Popover>
    </Select>
  )
}
