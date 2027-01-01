import { Checkbox } from "react-aria-components"
import type { FoundItem } from "../application/setup/reviewing.ts"
import { howItsKnown, whatItComesTo } from "../application/setup/words.ts"
import type { Household } from "../contexts/household/index.ts"
import { findAccount } from "../contexts/ledger/index.ts"
import { accountOf } from "../contexts/regularity/index.ts"
import type { CategoryId } from "../shared-kernel/index.ts"
import { categoryOptions, nowhere } from "./category-options.ts"
import { Picker } from "./picker.tsx"
import { StepHeading } from "./setup-parts.tsx"

/** Step 2: the pay and bills that repeat in the statements. The ticked ones are scheduled. */
export const SetupRegular = ({ found, hasFiles, household, onFile, onTurn }: {
  readonly found: ReadonlyArray<FoundItem>; readonly household: Household; readonly hasFiles: boolean; readonly onTurn: (one: FoundItem, isOn: boolean) => void
  readonly onFile: (one: FoundItem, category: CategoryId | undefined) => void
}) => (
  <>
    <StepHeading step={2} lead="Untick anything that isn't, and say what each is for, so your budget can count it.">These look regular. Keep the ones that are.</StepHeading>
    {found.length === 0
      ? (
        <div className="setup-box">
          <h2>{hasFiles ? "Nothing repeats yet" : "Nothing to find yet"}</h2>
          <p className="mute">
            {hasFiles ? "Older downloads find more. Go back and add them, or add your pay and bills later on Scheduled."
              : "Pay and bills are found in your downloads. Go back and add one, or add them later on Scheduled."}
          </p>
        </div>
      )
      : (
        <>
          <ul className="setup-rows">
            {found.map((f) => {
              const where = household.ledger.accounts.length > 1 ? ` · ${findAccount(household.ledger, accountOf(f.item))?.name}` : ""
              return (
                <li key={f.item.key} className="found">
                  <Checkbox className={`checkbox regular${f.isOn ? "" : " off"}`} isSelected={f.isOn} onChange={(isOn) => onTurn(f, isOn)}>
                    <span className="box" aria-hidden="true" />
                    <span className="what"><strong>{f.item.name}</strong> <span className="detail">{howItsKnown(f.item)}{where}</span></span>
                    <span className={`money${f.item.flow.kind === "income" ? " in" : ""}`}>{whatItComesTo(f.item)}</span>
                  </Checkbox>
                  {f.item.flow.kind === "transfer" ? <span className="picker hint">Between your accounts</span> : (
                    <Picker
                      hidesLabel searches label={`What ${f.item.name} is for`} isDisabled={!f.isOn} value={f.item.category ?? nowhere} options={categoryOptions(household, f.item.category, "Pick a category")}
                      onPick={(id) => onFile(f, id === nowhere ? undefined : id as CategoryId)}
                    />
                  )}
                </li>
              )
            })}
          </ul>
          <p className="hint" role="status">{found.filter((f) => f.isOn).length} of {found.length} will be scheduled. Add anything missing later on Scheduled.</p>
        </>
      )}
  </>
)
