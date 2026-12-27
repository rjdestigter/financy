import { Days } from "../shared-kernel/index.ts"

export const count = (n: number, one: string): string => `${n} ${one}${n === 1 ? "" : "s"}`
export const range = (from: Days.Day, to: Days.Day): string => (from === to ? Days.mediumDate(from) : `${Days.mediumDate(from)} – ${Days.mediumDate(to)}`)
