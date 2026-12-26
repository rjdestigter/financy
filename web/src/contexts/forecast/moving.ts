import { type Day, Days } from "../../shared-kernel/index.ts"
import { keyText } from "./card-payments.ts"
import type { CardPaymentSlot, ForecastItem } from "./item.ts"

/*
 * Whether a card's payment can go on a day. Only the forecast knows: what bounds one is its statement, or the payments
 * beside it.
 */

const tooEarly = ({ earliest, earliestIs }: CardPaymentSlot): string => {
  const day = Days.mediumDate(earliest)
  return earliestIs === "charge" ? `It can't be paid before the charge it covers, on ${day}.`
    : earliestIs === "close" ? `It can't be paid before the statement closes, on ${day}.`
    : `It has to stay after the payment before it, on ${Days.mediumDate(Days.addDays(earliest, -1))}.`
}

const tooLate = ({ latest, latestIs }: CardPaymentSlot): string => {
  const next = Days.mediumDate(Days.addDays(latest, 1))
  return latestIs === "due" ? `The statement is due ${Days.mediumDate(latest)}: paying it later would be late.`
    : latestIs === "nextStatement" ? `It has to be paid before the next statement closes, on ${next}.`
    : `It has to stay before the next payment, on ${next}.`
}

/** Whether two forecasts mean the same payment. Two charges can have card payments with the same words on the same day. */
export const isSamePayment = (a: ForecastItem, b: ForecastItem): boolean =>
  a.id === b.id && a.account === b.account && !a.hasLeft === !b.hasLeft && (a.slot && keyText(a.slot.key)) === (b.slot && keyText(b.slot.key))

/** Why a card's payment can't go on a day, in words, or undefined when it can. */
export const whyNotOn = (slot: CardPaymentSlot, day: Day, today: Day): string | undefined =>
  day < today && day !== slot.planned ? "A payment can't be moved to a day that's already gone."
    // Its usual day too: the payment beside it can have been moved past it.
    : day < slot.earliest ? tooEarly(slot)
    : day > slot.latest ? tooLate(slot)
    : undefined
