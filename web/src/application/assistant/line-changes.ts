import type { TypedLine } from "../../contexts/ledger/index.ts"
import { formatMoney, listed } from "./words.ts"

const howMany = ({ line: { quantity, unit } }: TypedLine): string => [quantity, unit].filter((w) => w !== undefined && w !== "").join(" ") || "none"
/** How a transaction's lines changed, line by line. Empty when they didn't. */
export const lineChanges = (was: ReadonlyArray<TypedLine>, now: ReadonlyArray<TypedLine>): ReadonlyArray<string> => {
  const names = (all: ReadonlyArray<TypedLine>): string => listed(all.map((l) => `“${l.line.name}”`))
  const each = was.slice(0, now.length).flatMap((a, i) => {
    const b = now[i]!, what = [
      a.line.name === b.line.name ? undefined : `renamed “${a.line.name}” to “${b.line.name}”`, a.amount === b.amount ? undefined : `${formatMoney(a.amount)} to ${formatMoney(b.amount)}`,
      a.category === b.category ? undefined : "category changed", howMany(a) === howMany(b) ? undefined : `quantity ${howMany(a)} to ${howMany(b)}`,
      a.line.item === b.line.item || a.line.name !== b.line.name ? undefined : b.line.item === undefined ? "no longer linked to a catalogue item" : "linked to another catalogue item"
    ].filter((w) => w !== undefined)
    return what.length === 0 ? [] : [`“${b.line.name}”: ${what.join(", ")}`]
  })
  return [...each, ...(now.length > was.length ? [`added: ${names(now.slice(was.length))}`] : []), ...(was.length > now.length ? [`taken off: ${names(was.slice(now.length))}`] : [])]
}
