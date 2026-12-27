import { Match, Result, Schema } from "effect"
import type { Cents } from "../../shared-kernel/index.ts"
import type { Investments } from "./link.ts"

/* What can be said of the investments by hand. The rest comes from the sync. */

export type InvestmentsCommand =
  /** TFSA room as a year began, from CRA. Undefined when it isn't known any more. */
  | { readonly kind: "setTfsaRoom"; readonly year: number; readonly room: Cents | undefined }

export class InvestmentsRefusal extends Schema.TaggedError<InvestmentsRefusal>()("InvestmentsRefusal", {
  reason: Schema.Literals(["notConnected", "badFigure"]),
  message: Schema.String
}) {}
const refuse = (reason: InvestmentsRefusal["reason"], message: string) => Result.fail(new InvestmentsRefusal({ reason, message }))

export const handleInvestments = (investments: Investments, command: InvestmentsCommand): Result.Result<Investments, InvestmentsRefusal> =>
  Match.value(command).pipe(Match.discriminatorsExhaustive("kind")({
    setTfsaRoom: ({ room, year }): Result.Result<Investments, InvestmentsRefusal> => {
      if (!investments.wealthsimple) return refuse("notConnected", "Connect Wealthsimple first.")
      if (room !== undefined && room < 0) return refuse("badFigure", "The amount should be zero or more.")
      const { tfsaRoom: _, tfsaRoomYear: __, ...link } = investments.wealthsimple
      return Result.succeed({ ...investments, wealthsimple: { ...link, ...(room === undefined ? {} : { tfsaRoom: room, tfsaRoomYear: year }) } })
    }
  }))
