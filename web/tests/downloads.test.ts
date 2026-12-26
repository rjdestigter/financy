import { mkdir, mkdtemp, readFile, symlink, utimes, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { Result } from "effect"
import { describe, expect, it } from "vitest"
import { afterUndo, type DownloadsWatch, type FileSeen, importReady, keyOf, mostPerLook, newWatch, notOpened, readUndone, readyIn, setImportFromDownloads, settledAfter, writeUndone } from "../src/application/downloads.ts"
import { importByItself } from "../src/application/import-file.ts"
import { change, type Household } from "../src/contexts/household/index.ts"
import { balanceOn, register } from "../src/contexts/ledger/index.ts"
import { downloadsFolder } from "../src/infrastructure/downloads-folder.ts"
import { read, writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import type { Moment } from "../src/shared-kernel/index.ts"
import { $, d } from "./support/build.ts"
import { demo } from "./support/fixtures.ts"

/* Bank files picked up from Downloads, as the Mac app's own checks have it. Each folder is a temporary one, and everything is made up. */

const today = d("2026-12-07"), h = demo(), visa = h.importing.links.find((l) => l.importKey === "4510")!.account, chequing = h.importing.links.find((l) => l.importKey === "chq-4821")!.account
let made = 0
const fresh = () => ({ now: 900_000_000 as Moment, id: () => `FFFFFFFF-0000-4000-9000-${String(++made).padStart(12, "0")}` })
const ofx = ({ balance, last4 = "4510", rows = [["20261205", "-23.40", "MADE-UP BAKERY"], ["20261206", "-61.15", "MADE-UP HARDWARE"]] }: { last4?: string; rows?: ReadonlyArray<readonly [string, string, string]>; balance?: readonly [string, string] } = {}) =>
  `<?xml version="1.0" encoding="UTF-8"?>
<?OFX OFXHEADER="200" VERSION="211" SECURITY="NONE" OLDFILEUID="NONE" NEWFILEUID="NONE"?>
<OFX><CREDITCARDMSGSRSV1><CCSTMTTRNRS><CCSTMTRS><CURDEF>CAD</CURDEF><CCACCTFROM><ACCTID>45000000000${last4}</ACCTID></CCACCTFROM><BANKTRANLIST>
${rows.map(([day, amount, name], i) => `<STMTTRN><TRNTYPE>DEBIT</TRNTYPE><DTPOSTED>${day}</DTPOSTED><TRNAMT>${amount}</TRNAMT><FITID>DL-${last4}-${i}</FITID><NAME>${name}</NAME></STMTTRN>`).join("\n")}
</BANKTRANLIST>${balance ? `<LEDGERBAL><BALAMT>${balance[0]}</BALAMT><DTASOF>${balance[1]}</DTASOF></LEDGERBAL>` : ""}</CCSTMTRS></CCSTMTTRNRS></CREDITCARDMSGSRSV1></OFX>`
const heads = `"FullAccount",Date,"Description","ChequeNumber","DebitAmount","CreditAmount","Balance"\n`
const folder = () => mkdtemp(join(tmpdir(), "financy-downloads-"))

/** One look, as the app does it. */
const look = async (so: { readonly h: Household; readonly watch: DownloadsWatch }, dir: string, now: number) => {
  const from = downloadsFolder(dir), { ready, watch } = readyIn(so.watch, (await from.list())!, now)
  const files = await Promise.all(ready.map(async (file) => ({ file, text: (await from.read(file))! })))
  const { dealt, watch: after } = importReady(so.h, watch, files, today, fresh)
  return { h: dealt ? Result.getOrThrow(change(so.h, dealt.command)) : so.h, watch: after, says: dealt?.says }
}

describe("bank files in Downloads", () => {
  it("IM-115: one that matches is brought in once it has settled, once, and left where it is", async () => {
    const dir = await folder(), file = join(dir, "statement.ofx")
    await writeFile(file, ofx())
    const first = await look({ h, watch: newWatch() }, dir, 0), soon = await look(first, dir, 1_000), done = await look(soon, dir, settledAfter)
    expect([first.says, soon.says]).toEqual([undefined, undefined])
    expect(done.says).toMatch(/^From Downloads: statement\.ofx \(OFX\): 2 added to Rewards Visa/)
    const had = new Set(register(h.ledger).map((r) => r.posting.row)), added = register(done.h.ledger).filter((r) => !had.has(r.posting.row))
    expect(added.map((r) => [r.account, r.amount])).toEqual(expect.arrayContaining([[visa, $(-23.4)], [visa, $(-61.15)]]))
    expect(added).toHaveLength(2)
    expect(done.h.importing.history[0]).toMatchObject({ fileName: "statement.ofx", added: 2, accountIDs: [visa] })
    expect(done.h.ledger.accounts.map((a) => a.id)).toEqual(h.ledger.accounts.map((a) => a.id))
    const later = await look(done, dir, 10_000)
    expect([later.says, later.h]).toEqual([undefined, done.h])
    expect(await readFile(file, "utf8")).toBe(ofx())

    // Saved again, and a copy: its rows are here.
    await writeFile(join(dir, "statement (1).ofx"), ofx())
    await utimes(file, new Date(), new Date(Date.now() + 60_000))
    const copied = await look(await look(later, dir, 20_000), dir, 30_000)
    expect([copied.says, copied.h]).toEqual([undefined, done.h])
  })

  it("IM-117: once undone, neither it nor its copies come back, also after a restart, until it's saved again", async () => {
    const dir = await folder(), file = join(dir, "statement.ofx")
    await writeFile(file, ofx())
    await writeFile(join(dir, "statement (1).ofx"), ofx())
    const done = await look(await look({ h, watch: newWatch() }, dir, 0), dir, 5_000)
    expect(done.h.importing.history).toHaveLength(h.importing.history.length + 1)
    const { undone } = afterUndo(done.watch, done.h, h, Date.now())
    expect(undone.keys.size).toBe(2)
    const again = await look(await look({ h, watch: newWatch(readUndone(writeUndone(undone))) }, dir, 0), dir, 9_000)
    expect(again.h).toBe(h)
    await utimes(file, new Date(), new Date(Date.now() + 60_000))
    const saved = await look(await look(again, dir, 10_000), dir, 20_000)
    expect(saved.says).toContain("2 added")
    expect(saved.watch.undone.keys.size).toBe(1)
    // Taking back something else leaves them as they were.
    expect(afterUndo(done.watch, done.h, done.h, 0)).toBe(done.watch)
  })

  it("one that wasn't read yet stays out too when it holds what was undone, and others don't", async () => {
    const dir = await folder()
    for (let n = 0; n <= mostPerLook; n++) await writeFile(join(dir, `statement (${n}).ofx`), ofx())
    const done = await look(await look({ h, watch: newWatch() }, dir, 0), dir, 5_000), { undone } = afterUndo(done.watch, done.h, h, Date.now()), watch = newWatch(readUndone(writeUndone(undone)))
    expect(undone.keys.size).toBe(mostPerLook)
    await writeFile(join(dir, "another.ofx"), ofx({ rows: [["20261203", "-8.00", "MADE-UP KIOSK"]] }))
    const next = await look(await look({ h, watch }, dir, 6_000), dir, 20_000)
    expect(next.says).toMatch(/^From Downloads: another\.ofx \(OFX\): 1 added/)
    expect(next.watch.undone.keys.size).toBe(mostPerLook + 1)
  })

  it("forgives what it can't read of what was undone", () => {
    for (const text of [undefined, "", "{", "null", "[1]", `{"keys":1,"held":[1,["a"],["b","c"]]}`]) expect(readUndone(text), text).toEqual({ keys: new Set(), held: new Map() })
    expect(readUndone(`{"keys":["a",1],"held":[["b",2]]}`)).toEqual({ keys: new Set(["a"]), held: new Map([["b", 2]]) })
  })

  it("brings a later balance in once, with nothing added", () => {
    const start = Result.getOrThrow(change(h, { domain: "ledger", command: { kind: "setKnownBalance", account: visa, known: { amount: $(-1200), day: d("2026-12-01") }, adjustment: fresh().id() as never, today } })), taken = (h: Household, text: string) => importByItself(h, { name: "statement.ofx", text }, today, fresh())
    const first = taken(start, ofx())
    if (first.kind !== "imported") throw new Error(first.kind)
    expect(first.record.added).toBe(2)
    expect(taken(first.household, ofx({ balance: ["-1200.00", "20261201"] })).kind).toBe("alreadyHere")
    const later = taken(first.household, ofx({ balance: ["-1234.56", "20261207"] }))
    if (later.kind !== "imported") throw new Error(later.kind)
    expect(later.record.added).toBe(0)
    expect(balanceOn(later.household.ledger, visa, today)).toBe($(-1234.56))
    expect(register(later.household.ledger)).toHaveLength(register(first.household.ledger).length)
    const none = taken(start, ofx({ rows: [], balance: ["-1234.56", "20261207"] }))
    expect(none.kind === "imported" && none.record).toMatchObject({ added: 0, accountIDs: [visa] })
    expect(taken(later.household, ofx({ balance: ["-1234.56", "20261207"] })).kind).toBe("alreadyHere")
  })

  it("IM-116, UB-45: leaves any other alone, and never takes a part of one", () => {
    const row = (key: string, more = ",") => `"${key}",12/05/2026,"MADE-UP GROCER",,45.10,${more}\n`
    const others = {
      "unknown card": ofx({ last4: "9999" }), "another bank": "Date,Description,Withdrawals,Deposits,Balance\n2026-12-01,MADE-UP RENT,1650.00,,1830.12\n",
      unnamed: "2026-12-04,MADE-UP COFFEE,12.00,\n2026-12-05,MADE-UP BOOKS,18.40,\n", mixed: heads + row("chq-4821") + row("zzz-0000"),
      "a row that stops short": `${heads}${row("chq-4821")}"zzz-0000",12/05/2026,"MADE-UP CAFE",,4.50\n`, notes: "Just some notes.\n", empty: ""
    }
    for (const [name, text] of Object.entries(others)) expect(importByItself(h, { name, text }, today, fresh()), name).toEqual({ kind: "notOurs" })
    const whole = importByItself(h, { name: "all.csv", text: heads + row("chq-4821") }, today, fresh())
    expect(whole).toMatchObject({ kind: "imported", record: { added: 1, accountIDs: [chequing] } })

    // By the layout an account keeps, unless another keeps the same.
    const layout = { separator: ",", header: ["day", "what", "amount"], width: 3, date: 0, dateOrder: "monthFirst" as const, description: [1], amount: 2 }
    if (whole.kind !== "imported") throw new Error(whole.kind)
    const text = "Day,What,Amount\n12/05/2026,MADE-UP GROCER,-45.10\n11/28/2026,MADE-UP CAFE,-4.50\n"
    const keeping = (...ids: ReadonlyArray<string>): Household => ({ ...whole.household, importing: { ...whole.household.importing, links: whole.household.importing.links.map((l) => (ids.includes(l.account) ? { ...l, csv: layout } : l)) } })
    expect(importByItself(keeping(chequing), { name: "one.csv", text }, today, fresh())).toMatchObject({ kind: "imported", record: { added: 1, accountIDs: [chequing] } })
    expect(importByItself(keeping(chequing, visa), { name: "two.csv", text }, today, fresh())).toEqual({ kind: "notOurs" })
  })

  it("reads only the bank files right in the folder", async () => {
    const dir = await folder()
    await mkdir(join(dir, "Bank"))
    await mkdir(join(dir, "folder.csv"))
    await Promise.all([["Bank/statement.ofx", ofx()], [".statement.ofx", ofx()], ["statement.ofx.crdownload", ofx()], ["statement.pdf", ofx()], ["huge.csv", "x".repeat(10 * 1024 * 1024 + 1)], ["Other.QFX", ofx()]]
      .map(([name, text]) => writeFile(join(dir, name!), text!)))
    await symlink(join(dir, "Bank/statement.ofx"), join(dir, "link.ofx"))
    const files = downloadsFolder(dir), [other, ...more] = (await files.list())!
    expect([other!.name, more]).toEqual(["Other.QFX", []])
    expect(await files.read(other!)).toBe(ofx())
    for (const name of ["Bank/statement.ofx", "../x.ofx", ".statement.ofx", "statement.pdf", "huge.csv", "link.ofx", "folder.csv", "gone.csv"]) expect(await files.read({ ...other!, name }), name).toBeUndefined()
    // Written to since it was seen: as big as it was, or bigger.
    await writeFile(join(dir, "Other.QFX"), ofx({ rows: [["20261205", "-23.40", "MADE-UP BAKERY"], ["20261206", "-61.15", "MADE-UP HARDWAR!"]] }))
    await utimes(join(dir, "Other.QFX"), new Date(), new Date(other!.modified + 1_000))
    expect(await files.read(other!)).toBeUndefined()
    await writeFile(join(dir, "Other.QFX"), `${ofx()}\n`)
    expect(await files.read(other!)).toBeUndefined()
    expect(await downloadsFolder(join(dir, "gone")).list()).toBeUndefined()
    expect(await downloadsFolder(undefined).list()).toBeUndefined()
  })

  it("reads a few files in one look, the oldest first, and forgets those that are gone", () => {
    const files = Array.from({ length: 7 }, (_, i): FileSeen => ({ name: `s${i}.ofx`, modified: 1_000 - i, size: 100 })), names = (f: ReadonlyArray<FileSeen>) => f.map((x) => x.name)
    const looks = [0, 4_000, 10_000, 15_000, 20_000].reduce<{ watch: DownloadsWatch; got: ReadonlyArray<ReadonlyArray<string>> }>((so, now) => {
      const { ready, watch } = readyIn(so.watch, files, now)
      return { watch, got: [...so.got, names(ready)] }
    }, { watch: newWatch(), got: [] })
    expect(looks.got).toEqual([[], ["s6.ofx", "s5.ofx", "s4.ofx"], ["s3.ofx", "s2.ofx", "s1.ofx"], ["s0.ofx"], []])
    expect(looks.got[1]).toHaveLength(mostPerLook)
    const { watch } = readyIn(newWatch({ keys: new Set([keyOf(files[0]!), "gone.ofx|1|1"]), held: new Map() }), files, 0)
    expect([...watch.undone.keys]).toEqual([keyOf(files[0]!)])
  })

  it("tries one that couldn't be opened again in a minute, and doesn't hold up the others", () => {
    const [locked, ...others] = Array.from({ length: 5 }, (_, i): FileSeen => ({ name: `s${i}.ofx`, modified: i, size: 100 })), files = [locked!, ...others]
    const first = readyIn(readyIn(newWatch(), files, 0).watch, files, 4_000), after = notOpened(first.watch, [locked!], 4_000)
    const at = (now: number) => readyIn(readyIn(after, files, 10_000).watch, files, now).ready.map((f) => f.name)
    expect([first.ready.length, readyIn(after, files, 10_000).ready.map((f) => f.name), at(60_000), at(70_000)]).toEqual([3, ["s3.ofx", "s4.ofx"], [], ["s0.ofx"]])
  })

  it("IM-118: is off until it's turned on, which the household's file keeps", () => {
    expect(h.preferences.importFromDownloads).toBeUndefined()
    const on = Result.getOrThrow(change(h, setImportFromDownloads(true).command))
    expect(on.preferences.importFromDownloads).toBe(true)
    expect(Result.getOrThrow(read(writeHousehold(on))).household).toEqual(on)
    expect(Result.getOrThrow(change(on, setImportFromDownloads(false).command))).toEqual(h)
  })
})
