/** Rounds the range out to friendly steps, so the gridlines land on round numbers, with a little room above. */
export const scaleOf = (values: ReadonlyArray<number>, lines = 4, least = 10_000) => {
  const low = Math.min(...values), high = Math.max(...values)
  const raw = Math.max(high - low, least) / lines
  const size = 10 ** Math.floor(Math.log10(raw))
  const step = [1, 2, 2.5, 5, 10].map((n) => n * size).find((n) => n >= raw) ?? raw
  const from = Math.floor(low / step) * step, to = Math.max(Math.ceil((high > 0 ? high + (high - Math.max(low, 0)) * 0.04 : high) / step) * step, from + step)
  return { from, to, lines: Array.from({ length: Math.round((to - from) / step) + 1 }, (_, i) => from + i * step) }
}
