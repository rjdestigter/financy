import { Result } from "effect"
import { useMemo, useState } from "react"
import { Button, Checkbox, Menu, MenuItem, MenuTrigger, Popover } from "react-aria-components"
import {
  archiveCategory, categoryRows, type CategoryView, categoryView, colourChoices, colourOf, deleteCategory, giveColour, howManyArchived, kindsOfMoney, mergeCategory, nudgeCategory, planMonthly, putInside, renameCategory,
  sayKindOfMoney, startCategory
} from "../application/categories.ts"
import { type CategoryId, Money } from "../shared-kernel/index.ts"
import { dotColour } from "./category-colour.ts"
import { dealNow, send } from "./dealing.tsx"
import { whenFocusIsLost } from "./focus.ts"
import { ArrowDown, ArrowUp, Plus } from "./icons.tsx"
import { AmountInPlace, TextInPlace } from "./in-place.tsx"
import { Picker } from "./picker.tsx"
import { useServices } from "./services.ts"
import type { OfSettings } from "./settings.tsx"
import { OpensInPlace } from "./settings-parts.tsx"

/* Settings › Categories: the tree, one opened at a time. */

const top = "none"
type OfCategory = OfSettings & { readonly view: CategoryView; readonly onOpen: (id: CategoryId | undefined) => void }

const MergeMenu = ({ household, onOpen, session, view: { canMergeInto, category } }: OfCategory) => (
  <MenuTrigger>
    <Button className="button small" isDisabled={canMergeInto.length === 0} aria-description={`Move everything filed under ${category.name} to another category, then remove ${category.name}`}>Merge into…</Button>
    <Popover className="popover list">
      <Menu aria-label={`Merge ${category.name} into`}>
        {canMergeInto.map(({ id, name }) => (
          <MenuItem
            key={id} id={id}
            onAction={() => {
              const dealt = mergeCategory(household, category.id, id)
              dealNow(session, dealt)
              if (Result.isSuccess(dealt)) onOpen(id)
            }}
          >
            {name}
          </MenuItem>
        ))}
      </Menu>
    </Popover>
  </MenuTrigger>
)

const buttonOf = (id: CategoryId, by: -1 | 1) => document.querySelector<HTMLButtonElement>(`#${by < 0 ? "up" : "down"}-${CSS.escape(id)}:enabled`)

const Editor = (of: OfCategory) => {
  const { household, onOpen, session, today, view } = of, { category, plan } = view, { id, name } = category, { fresh } = useServices()
  const nudge = (by: -1 | 1) => {
    dealNow(session, nudgeCategory(household, id, by))
    // The row went somewhere else, and at either end one of the two has nowhere to go.
    whenFocusIsLost(() => buttonOf(id, by) ?? buttonOf(id, by < 0 ? 1 : -1))
  }
  const archive = () => {
    dealNow(session, archiveCategory(household, id, category.archived !== true))
    whenFocusIsLost(() => document.getElementById(`row-${id}`) ?? document.getElementById("add-category"))
  }
  return (
    <>
      <div className="fields">
        <TextInPlace label="Name" value={name} onSave={(typed) => send(session, renameCategory(household, id, typed))} />
        <Picker
          label="Inside" value={category.kind === "inside" ? category.parent as string : top} options={[{ id: top, name: "Nothing (top level)" }, ...view.canGoIn.map((c) => ({ id: c.id as string, name: c.name }))]}
          hint="Up to three levels, like Utilities › Electricity › Usage." onPick={(to) => dealNow(session, putInside(household, id, to === top ? undefined : to as CategoryId))}
        />
        {category.kind === "top" && (
          <>
            <Picker label="Kind" value={view.money} options={kindsOfMoney} hint="Everything inside it is the same kind." onPick={(money) => dealNow(session, sayKindOfMoney(household, id, money))} />
            <div className="with-dot">
              <Picker label="Colour" value={colourOf(category.colorKey)} options={colourChoices} onPick={(key) => dealNow(session, giveColour(household, id, key))} />
              <span className="dot" style={{ background: dotColour(category.colorKey) }} aria-hidden="true" />
            </div>
          </>
        )}
        {plan?.kind === "typed" && <AmountInPlace label={plan.label} value={plan.amount} hint={plan.hint} onSave={(amount) => send(session, planMonthly(household, id, amount, today, fresh()))} />}
        {plan?.kind === "planned" && <div><span>Monthly budget</span><p className="mute">{plan.says}</p></div>}
      </div>
      <p className="mute">{view.usedBy}</p>
      <div className="buttons-row spread">
        {view.canHoldMore && (
          <Button
            className="link with-icon"
            onPress={() => {
              const dealt = startCategory(household, id, fresh())
              dealNow(session, dealt)
              if (Result.isSuccess(dealt)) onOpen(dealt.success.category)
            }}
          >
            <Plus />Add a category inside
          </Button>
        )}
        <span className="acts">
          <Button className="button small icon" id={`up-${id}`} aria-label="Move up" isDisabled={!view.canGoUp} onPress={() => nudge(-1)}><ArrowUp /></Button>
          <Button className="button small icon" id={`down-${id}`} aria-label="Move down" isDisabled={!view.canGoDown} onPress={() => nudge(1)}><ArrowDown /></Button>
          <MergeMenu {...of} />
          <Button className="button small" onPress={archive}>{category.archived ? "Restore" : "Archive"}</Button>
          <Button
            className="button small warn" isDisabled={view.stays !== undefined} {...(view.stays === undefined ? {} : { "aria-describedby": `stays-${id}` })}
            onPress={() => {
              dealNow(session, deleteCategory(household, id))
              onOpen(undefined)
            }}
          >
            Delete
          </Button>
        </span>
      </div>
      {view.stays !== undefined && <p className="hint why-stays" id={`stays-${id}`}>It can't be deleted. {view.stays}</p>}
    </>
  )
}

export const CategoriesEditor = (of: OfSettings) => {
  const { household, session, today } = of, { fresh } = useServices(), [open, setOpen] = useState<CategoryId>(), [showsArchived, setShowsArchived] = useState(false), archived = howManyArchived(household)
  const rows = useMemo(() => categoryRows(household, showsArchived, today), [household, showsArchived, today]), view = useMemo(() => (open === undefined ? undefined : categoryView(household, open, today)), [household, open, today])
  const show = (id: CategoryId | undefined) => {
    setOpen(id)
    whenFocusIsLost(() => document.getElementById(id === undefined ? "add-category" : `row-${id}`))
  }
  return (
    <>
      <ul className="opening-rows categories">
        {rows.map(({ category, level, monthly, tags, transactions }) => (
          <OpensInPlace
            key={category.id} id={category.id} level={level} className={category.archived ? "archived" : ""} isOpen={view?.category.id === category.id} onToggle={() => setOpen(open === category.id ? undefined : category.id)}
            editor={() => view && <Editor {...of} view={view} onOpen={show} />}
          >
            {category.kind === "top" && <span className="dot" style={{ background: dotColour(category.colorKey) }} aria-hidden="true" />}
            <span className="name">{category.name}</span>
            {tags.map((t) => <span key={t} className="chip">{t}</span>)}
            <span className="today">
              {transactions > 0 && <span className="hint">{transactions} transaction{transactions === 1 ? "" : "s"}</span>}
              {monthly !== undefined && <span className="monthly">{Money.formatMoney(monthly, { decimals: false })}/mo</span>}
            </span>
          </OpensInPlace>
        ))}
      </ul>
      <div className="buttons-row spread">
        <Button
          id="add-category" className="link with-icon"
          onPress={() => {
            const dealt = startCategory(household, undefined, fresh())
            dealNow(session, dealt)
            if (Result.isSuccess(dealt)) show(dealt.success.category)
          }}
        >
          <Plus />Add a top-level category
        </Button>
        {archived > 0 && <Checkbox className="checkbox" isSelected={showsArchived} onChange={setShowsArchived}><span className="box" aria-hidden="true" />Show archived ({archived})</Checkbox>}
      </div>
    </>
  )
}
