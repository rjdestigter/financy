import { Schema } from "effect"

/** Whose an account or an income is. Missing is yours. */
export const Owner = Schema.Literals(["you", "partner", "joint"])
export type Owner = typeof Owner.Type
