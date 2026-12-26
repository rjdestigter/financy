import type { Cents, Day } from "../../shared-kernel/index.ts"
import type { BusinessCalendar } from "../calendar/index.ts"
import type { Schedule } from "../scheduling/index.ts"
import { type Bill, type Biller, hasTemplate } from "./bill.ts"
import { type Charge, chargesOn, estimate, grownBy, totalOfCharges } from "./estimate.ts"
import { billsByPayment } from "./terms.ts"

/** What one payment of a utility is expected to be. */
export interface ExpectedBill {
  readonly amount: Cents
  readonly charges: ReadonlyArray<Charge>
  /** The bill it pays, once that has come. */
  readonly bill: Bill | undefined
}

/**
 * What each payment comes to: the bill it pays once that's in, and an estimate until then. An estimate grows with prices; a bill that
 * came never does. Undefined when nothing says how the bills are made up.
 */
export const expectedBills = (biller: Biller, schedule: Schedule, calendar: BusinessCalendar): ((nominal: Day, growth?: number) => ExpectedBill) | undefined => {
  if (!hasTemplate(biller)) return undefined
  const { template } = biller, came = billsByPayment((biller as Biller).received ?? [], schedule, calendar)
  return (nominal, growth = 1) => {
    const bill = came.get(nominal), charges = bill ? chargesOn(bill, template) : grownBy(growth, estimate(template, nominal))
    return { amount: totalOfCharges(charges), charges, bill }
  }
}
