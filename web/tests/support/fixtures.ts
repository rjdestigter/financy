import { readFileSync } from "node:fs"
import { Result } from "effect"
import { read } from "../../src/infrastructure/household-file/codec.ts"

const file = (path: string): string => readFileSync(new URL(`../${path}`, import.meta.url), "utf8")

/** The made-up household of the specification, as the Mac app wrote it. */
export const demoText = file("../src/sample/household.json")
/** A small made-up household that uses every kind of schedule, amount and link. */
export const everyShapeText = file("fixtures/every-shape.json")
export const demo = () => Result.getOrThrow(read(demoText)).household
export const golden = <T>(name: string): T => JSON.parse(file(`golden/${name}.json`)) as T
export const goldenText = (name: string): string => file(`golden/${name}.json`)
