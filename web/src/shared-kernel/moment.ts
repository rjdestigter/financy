import { Schema } from "effect"

/** A point in time: seconds since 2001-01-01 00:00 UTC, not 1970. Kept so moments in a version 5 file stay exact. */
export const Moment = Schema.Finite.pipe(Schema.brand("Moment"))
export type Moment = typeof Moment.Type

const from1970 = 978_307_200

export const momentFromDate = (date: Date): Moment => (date.getTime() / 1000 - from1970) as Moment
export const dateFromMoment = (m: Moment): Date => new Date((m + from1970) * 1000)
