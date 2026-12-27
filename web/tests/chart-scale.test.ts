import { describe, expect, it } from "vitest"
import { scaleOf } from "../src/ui/chart-scale.ts"

describe("a chart's scale", () => {
  it("begins near the lowest and ends just above the highest, on round numbers", () => {
    expect(scaleOf([0, 100_000])).toEqual({ from: 0, to: 125_000, lines: [0, 25_000, 50_000, 75_000, 100_000, 125_000] })
    expect(scaleOf([-50_000, 40_000])).toMatchObject({ from: -50_000, to: 50_000 })
  })
  it("has a handful of lines however large and flat the amounts are", () => {
    for (const flat of [0, 100_000_000, 100_000_001, 98_765_432_100]) {
      const { from, lines, to } = scaleOf([flat, flat])
      expect(lines.length).toBeLessThan(8)
      expect(from <= flat && flat <= to && from < to).toBe(true)
    }
  })
})
