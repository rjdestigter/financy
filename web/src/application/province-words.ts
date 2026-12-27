import { type Province, provinceNames } from "../contexts/calendar/index.ts"

/* What isn't built yet for where someone lives. That's Quebec's own tax return, and nothing anywhere else. */

const quebecPay = "Income tax is worked out with Alberta's rules for now: Quebec's own tax return isn't built yet, so your real tax will differ, and by more than in other provinces. QPP and EI come off at Quebec's rates; QPIP as on your statements."
export const quebecPlan = "The retirement plan works out tax with Alberta's rules for now. Quebec's own tax return and QPP aren't built into it yet, so its tax figures will differ."

export const notBuiltFor = (p: Province): string | undefined => (p === "QC" ? `${quebecPay} ${quebecPlan}` : undefined)
/** "Ontario.", with what isn't built for it. */
export const provinceWords = (p: Province): string => [`${provinceNames[p]}.`, notBuiltFor(p) ?? []].flat().join(" ")
