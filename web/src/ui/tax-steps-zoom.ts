/* What part of a year's taxable income the steps show, in dollars. */

export interface Shown {
  readonly from: number
  readonly to: number
}
const narrowest = 200

/** From one amount to another, at least $200 of it, inside the steps. Undefined when that's all of them. */
export const zoomedTo = (a: number, b: number, end: number): Shown | undefined => {
  const from = Math.min(Math.max(0, a), end), to = Math.max(Math.min(end, b), from), middle = (from + to) / 2
  const start = to - from < narrowest ? Math.max(0, Math.min(middle - narrowest / 2, end - narrowest)) : from, stop = to - from < narrowest ? Math.min(end, start + narrowest) : to
  return start <= 0 && stop >= end ? undefined : { from: start, to: stop }
}

/** Closer by `times`, or further away, with what's under the fingers staying there. `share` is how far along that is. */
export const pinched = ({ from, to }: Shown, share: number, times: number, end: number): Shown | undefined => {
  const at = from + (to - from) * share, span = (to - from) / Math.max(times, 0.05)
  return zoomedTo(at - span * share, at + span * (1 - share), end)
}

const sizes = [100, 200, 250, 500, 1000, 2000, 2500, 5000, 10_000, 20_000, 25_000, 50_000, 100_000]
/** Round amounts along the bottom, seven spaces between them at most. */
export const marksOf = ({ from, to }: Shown): ReadonlyArray<number> => {
  const size = sizes.find((s) => (to - from) / s <= 7) ?? 100_000 * Math.ceil((to - from) / 700_000), first = Math.ceil(from / size)
  return Array.from({ length: Math.max(0, Math.floor((to + 0.5) / size) - first + 1) }, (_, i) => (first + i) * size)
}
