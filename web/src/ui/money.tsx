import { type Cents, Money } from "../shared-kernel/index.ts"

/** An amount with its cents smaller and quieter. Money in is in the accent colour when its sign is shown. */
export const MoneyText = ({ cents, sign = false, quiet = false }: {
  readonly cents: Cents; readonly sign?: boolean; readonly quiet?: boolean
}) => {
  const text = Money.formatMoney(cents, { sign })
  const point = text.lastIndexOf(".")
  return (
    <span className={`money${sign && cents > 0 ? " in" : ""}${quiet ? " quiet" : ""}`}>
      {text.slice(0, point)}
      <span className="cents">{text.slice(point)}</span>
    </span>
  )
}
