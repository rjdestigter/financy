import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { change } from "../src/contexts/household/index.ts"
import { type Cents, Days, type EntryId } from "../src/shared-kernel/index.ts"
import { demo } from "./support/fixtures.ts"

describe("a household", () => {
  it("a new balance for the mortgage's account is the mortgage's too, as what's owed", () => {
    const household = demo(), day = Days.fromIso("2026-12-06")!
    const set = (account: typeof household.ledger.accounts[number]["id"]) => Result.getOrThrow(change(household, {
      domain: "ledger",
      command: {
        kind: "setKnownBalance", account, known: { amount: -31_000_000 as Cents, day }, today: day,
        adjustment: "00000000-0000-4000-8000-000000000001" as EntryId
      }
    })).mortgage
    expect(set(household.mortgage!.accountID)).toMatchObject({ balance: 31_000_000, balanceDate: day })
    expect(set(household.ledger.accounts[0]!.id)).toEqual(household.mortgage)
  })
})
