import { Result } from "effect"
import { type RefObject, useEffect, useMemo, useRef, useState } from "react"
import { Button, Form, Input, Menu, MenuItem, MenuTrigger, Popover, SearchField, TextField, ToggleButton, ToggleButtonGroup } from "react-aria-components"
import {
  addItem, countItemIn, deleteItem, dontWriteItemAs, fileItem, type ItemPeriod, type ItemRow, type ItemsHere, itemsHere, mergeItems, priceWords, quantityWords, renameItem, writeItemAs
} from "../application/items.ts"
import type { Household } from "../contexts/household/index.ts"
import type { CatalogueItem, ItemCategory, ItemOrder } from "../contexts/purchases/index.ts"
import { type CatalogueItemId, type CategoryId, type Day, Days, type RowId } from "../shared-kernel/index.ts"
import { dotColour } from "./category-colour.ts"
import { categoryOptions, nowhere } from "./category-options.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { Chevron, Close } from "./icons.tsx"
import { TextInPlace } from "./in-place.tsx"
import { MoneyText } from "./money.tsx"
import { Picker } from "./picker.tsx"
import { PriceChart } from "./price-chart.tsx"
import { type Session, useServices } from "./services.ts"
import { useKept } from "./kept.ts"

interface Shared {
  readonly household: Household
  readonly session: Session
}

const orders: ReadonlyArray<{ readonly id: ItemOrder; readonly name: string }> = [
  { id: "recent", name: "Recently bought" }, { id: "mostSpent", name: "Most spent" }, { id: "priceChange", name: "Price up or down" }
]
const byName = (items: ReadonlyArray<CatalogueItem>) => items.toSorted((a, b) => a.name.localeCompare(b.name))

const PickItem = ({ items, label, onPick, title }: { readonly title: string; readonly label: string; readonly items: ReadonlyArray<CatalogueItem>; readonly onPick: (item: CatalogueItem) => void }) => (
  <MenuTrigger>
    <Button className="link" aria-label={label} isDisabled={items.length === 0}>{title}</Button>
    <Popover className="popover list">
      <Menu aria-label={label}>{byName(items).map((i) => <MenuItem key={i.id} id={i.id} textValue={i.name} onAction={() => onPick(i)}>{i.name}</MenuItem>)}</Menu>
    </Popover>
  </MenuTrigger>
)

// ── One item ────────────────────────────────────────────────────────────────────────────────────────────────────────

const WrittenAs = ({ household, item, session }: Shared & { readonly item: CatalogueItem }) => {
  const [typed, setTyped] = useState(""), [problem, setProblem] = useState<string>(), field = useRef<HTMLInputElement>(null)
  return (
    <div className="written">
      <h4 id={`written-${item.id}`}>Written on receipts as</h4>
      {item.aliases.length === 0 ? <p className="hint">Only its name so far.</p> : (
        <ul className="tags" aria-labelledby={`written-${item.id}`}>
          {item.aliases.map((text) => (
            <li key={text} className="chip">
              {text}
              <Button
                aria-label={`Remove ${text}`}
                onPress={() => {
                  dealNow(session, dontWriteItemAs(household, item.id, text))
                  whenFocusIsLost(() => field.current)
                }}
              >
                <Close />
              </Button>
            </li>
          ))}
        </ul>
      )}
      <Form
        onSubmit={(e) => {
          e.preventDefault()
          const why = send(session, writeItemAs(household, item.id, typed))
          setProblem(why)
          if (why === undefined) setTyped("")
        }}
      >
        <TextField
          aria-label={`Another way ${item.name} is written`} value={typed} isInvalid={problem !== undefined}
          onChange={(text) => {
            setTyped(text)
            setProblem(undefined)
          }}
        >
          <Input ref={field} className="input" placeholder="Another way it's written, e.g. KS MLK 2% 4L" />
        </TextField>
        <Button className="button" type="submit" isDisabled={typed.trim() === ""}>Add</Button>
        {problem !== undefined && <p className="field-error" role="alert">{problem}</p>}
      </Form>
    </div>
  )
}

const Details = ({ household, onEdit, onGone, onMerged, row: { history, item }, session }: Shared & {
  readonly row: ItemRow; readonly onEdit: (row: RowId) => void; readonly onMerged: (into: CatalogueItemId) => void; readonly onGone: () => void
}) => (
  <div className="item-details" role="group" aria-label={item.name}>
    <div className="fields three">
      <TextInPlace label="Name" value={item.name} onSave={(typed) => send(session, renameItem(household, item.id, typed))} />
      <div>
        <Picker
          label="Category" searches value={item.categoryID ?? nowhere} options={categoryOptions(household, item.categoryID, "None")}
          onPick={(id) => dealNow(session, fileItem(household, item.id, id === nowhere ? undefined : id as CategoryId))}
        />
        <span className="hint">For its lines that don't have one</span>
      </div>
      <TextInPlace label="Unit" placeholder="each" hint="e.g. jug, kg, roll" value={item.unit ?? ""} onSave={(typed) => send(session, countItemIn(household, item.id, typed))} />
    </div>
    <WrittenAs household={household} session={session} item={item} />
    <PriceChart prices={history.prices} name={item.name} say={(p) => priceWords(p, item.unit)} />
    {history.all.length > 0 && (
      <ul className="purchases" aria-label={`Every time ${item.name} was bought`}>
        {history.all.toReversed().map((p) => (
          <li key={p.line}>
            <Button onPress={() => onEdit(p.row)}>
              <span className="when">{Days.mediumDate(p.day)}</span><span className="where">{p.payee || "No payee"}</span>
              <span className="how-many">{quantityWords(p)}</span><span className="each">{priceWords(p, item.unit)}</span><MoneyText cents={p.cost} />
            </Button>
          </li>
        ))}
      </ul>
    )}
    <div className="buttons">
      <PickItem
        title="Merge into…" label={`Merge ${item.name} into`} items={(household.purchases.catalogue ?? []).filter((i) => i.id !== item.id)}
        onPick={(into) => {
          const merged = mergeItems(household, item.id, into.id)
          dealNow(session, merged)
          if (Result.isSuccess(merged)) onMerged(into.id)
        }}
      />
      <Button
        className="link danger"
        onPress={() => {
          dealNow(session, deleteItem(household, item.id))
          onGone()
        }}
      >
        Delete
      </Button>
    </div>
    <p className="hint merging">Merge the same product under two names: its purchases and spellings move to the other item.</p>
  </div>
)

const Item = ({ isOpen, onToggle, row, ...rest }: Parameters<typeof Details>[0] & { readonly isOpen: boolean; readonly onToggle: () => void }) => {
  const { change, colour, detail, item, price, spent } = row
  return (
    <li>
      <Button id={`item-${item.id}`} className={`item-row${isOpen ? " open" : ""}`} aria-expanded={isOpen} onPress={onToggle}>
        <span className="dot" style={{ background: dotColour(colour) }} />
        <span className="what"><span className="name">{item.name}</span><span className="detail">{detail}</span></span>
        {change && <span className={`chip ${change.isUp ? "warn" : "accent"}`} title="Last price against the first">{change.text}</span>}
        <span className="price">{price}</span>
        <span className="spent">{spent !== undefined && <MoneyText cents={spent} />}</span>
        <Chevron />
      </Button>
      {isOpen && <Details row={row} {...rest} />}
    </li>
  )
}

// ── What isn't one yet ──────────────────────────────────────────────────────────────────────────────────────────────

const shownAtFirst = 15

const Unknown = ({ household, onAdd, pageTitle, session, unknown }: Shared & {
  readonly unknown: ItemsHere["unknown"]; readonly onAdd: (name: string, category: CategoryId | undefined) => void
  /** The keyboard goes on from there once this has nothing left and is gone. */
  readonly pageTitle: RefObject<HTMLHeadingElement | null>
}) => {
  const [showsAll, setShowsAll] = useState(false), title = useRef<HTMLHeadingElement>(null)
  if (unknown.length === 0) return null
  const goOn = () => whenFocusIsLost(() => title.current ?? pageTitle.current)
  return (
    <section aria-labelledby="unknown">
      <h2 id="unknown" ref={title} tabIndex={-1}>Not in the catalogue yet</h2>
      <p className="subtitle">Lines on split transactions that aren't linked to an item</p>
      <ul className="unknown">
        {(showsAll ? unknown : unknown.slice(0, shownAtFirst)).map((u) => (
          <li key={u.key}>
            <span className="dot" style={{ background: dotColour(u.colour) }} />
            <span className="what"><span className="name">{u.name}</span><span className="detail">{u.count} line{u.count === 1 ? "" : "s"}, last {Days.mediumDate(u.last)}</span></span>
            <MoneyText cents={u.total} quiet />
            <span className="ways">
              <PickItem
                title="Same as…" label={`${u.name} is the same as`} items={household.purchases.catalogue ?? []}
                onPick={(item) => {
                  dealNow(session, writeItemAs(household, item.id, u.name))
                  goOn()
                }}
              />
              <Button
                className="link" aria-label={`Add ${u.name} as an item`}
                onPress={() => {
                  onAdd(u.name, u.category)
                  goOn()
                }}
              >
                Add as an item
              </Button>
            </span>
          </li>
        ))}
      </ul>
      {unknown.length > shownAtFirst && <Button className="link" onPress={() => setShowsAll(!showsAll)}>{showsAll ? "Show fewer" : `Show all ${unknown.length}`}</Button>}
    </section>
  )
}

// ── The screen ──────────────────────────────────────────────────────────────────────────────────────────────────────

export const ItemsScreen = ({ household, onEdit, session, today }: Shared & { readonly today: Day; readonly onEdit: (row: RowId) => void }) => {
  const { fresh } = useServices()
  const [search, setSearch] = useKept("items.search", ""), [picked, setCategory] = useKept<ItemCategory>("items.category", "all"), [order, setOrder] = useKept<ItemOrder>("items.order", "recent")
  const [period, setPeriod] = useKept<ItemPeriod>("items.period", { kind: "month", back: 0 }), [open, setOpen] = useKept<CatalogueItemId | undefined>("items.open", undefined)
  /** The keyboard goes on from here: in the name of an item just added, or at the one that took another in. */
  const [goTo, setGoTo] = useState<{ readonly item: CatalogueItemId; readonly isNew: boolean }>(), title = useRef<HTMLHeadingElement>(null)
  const here = useMemo(() => itemsHere(household, { search, category: picked, order, period }, today), [household, search, picked, order, period, today])
  const showAll = () => {
    setSearch("")
    setCategory("all")
  }
  /** Opened wherever it's listed. */
  const openNow = (item: CatalogueItemId, isNew: boolean) => {
    showAll()
    setOrder("recent")
    setOpen(item)
    setGoTo({ item, isNew })
  }
  useEffect(() => {
    if (!goTo) return
    const row = document.getElementById(`item-${goTo.item}`), field = goTo.isNew ? row?.parentElement?.querySelector("input") : undefined
    // A menu that closes gives the focus back first.
    if (field) {
      field.focus()
      field.select()
    } else whenFocusIsLost(() => row)
    row?.scrollIntoView({ block: "nearest" })
    setGoTo(undefined)
  }, [goTo])
  const add = (name: string, category: CategoryId | undefined) => {
    const { doing, item } = addItem(household, name, category, fresh())
    if (doing) dealNow(session, doing)
    return item
  }
  const step = (by: -1 | 1) => setPeriod({ ...period, back: period.back - by })
  return (
    <div className="items-screen">
      <header className="page-header">
        <div>
          <h1 ref={title} tabIndex={-1}>Items</h1>
          <p className="subtitle">What you buy</p>
        </div>
        <div className="buttons-row">
          <ToggleButtonGroup
            className="segments" aria-label="Show" selectionMode="single" disallowEmptySelection selectedKeys={[period.kind]}
            onSelectionChange={(keys) => setPeriod({ kind: keys.has("year") ? "year" : "month", back: 0 })}
          >
            <ToggleButton id="month">Month</ToggleButton><ToggleButton id="year">Year</ToggleButton>
          </ToggleButtonGroup>
          <Button className="button icon back" aria-label={`Previous ${period.kind}`} onPress={() => step(-1)}><Chevron /></Button>
          <Button className="button icon" aria-label={`Next ${period.kind}`} isDisabled={period.back === 0} onPress={() => step(1)}><Chevron /></Button>
        </div>
      </header>
      <div className="controls">
        <SearchField aria-label="Search items" value={search} onChange={setSearch}><Input className="input" placeholder="Search items" /></SearchField>
        <span className="together"><Button className="button prominent" onPress={() => openNow(add(search, undefined), true)}>Add an item</Button></span>
      </div>
      <div className="controls">
        <Picker label="Category" hidesLabel searches options={here.categories} value={here.category} onPick={setCategory} />
        <ToggleButtonGroup
          className="segments" aria-label="Order" selectionMode="single" disallowEmptySelection selectedKeys={[order]}
          onSelectionChange={(keys) => setOrder((now) => orders.find((o) => keys.has(o.id))?.id ?? now)}
        >
          {orders.map((o) => <ToggleButton key={o.id} id={o.id}>{o.name}</ToggleButton>)}
        </ToggleButtonGroup>
      </div>
      <dl className="stats">
        {here.stats.map((s) => <div key={s.label}><dt className="label">{s.label}</dt><dd className="figure">{s.value}</dd><dd className="label">{s.note}</dd></div>)}
      </dl>
      <section aria-labelledby="items">
        <h2 id="items">Items</h2>
        <p className="subtitle" role="status">{here.says}</p>
        {here.isEmpty && <p className="none">Import a receipt file and its products come in as items, or add one here. Lines on split transactions with the same name link to it.</p>}
        {here.clears !== undefined && <Button className="link" onPress={showAll}>{here.clears}</Button>}
        <ul className="items">
          {here.rows.map((row) => (
            <Item
              key={row.item.id} row={row} household={household} session={session} onEdit={onEdit} isOpen={open === row.item.id}
              onToggle={() => setOpen(open === row.item.id ? undefined : row.item.id)} onMerged={(into) => openNow(into, false)}
              onGone={() => {
                setOpen(undefined)
                whenFocusIsLost(() => title.current)
              }}
            />
          ))}
          {here.notInCatalogue !== undefined && (
            <li className="item-row">
              <span className="dot" style={{ background: "var(--faint)" }} />
              <span className="what"><span className="name">Not in the catalogue</span><span className="detail">Lines on your transactions that aren't linked to an item</span></span>
              <span className="spent"><MoneyText cents={here.notInCatalogue} quiet /></span><span className="no-chevron" />
            </li>
          )}
        </ul>
      </section>
      <Unknown household={household} session={session} unknown={here.unknown} onAdd={add} pageTitle={title} />
    </div>
  )
}
