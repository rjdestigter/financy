import { mkdir, mkdtemp, readdir, readFile, rename, stat, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { describe, expect, it } from "@effect/vitest"
import { Effect, Layer, Result } from "effect"
import { TestClock } from "effect/testing"
import { HouseholdRepository } from "../src/application/household-repository.ts"
import type { Household } from "../src/contexts/household/index.ts"
import { writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Folder } from "../src/infrastructure/household-file/folder.ts"
import { memoryFolder } from "../src/infrastructure/household-file/memory-folder.ts"
import { nodeFolder } from "../src/infrastructure/household-file/node-folder.ts"
import { fileRepository } from "../src/infrastructure/household-file/repository.ts"
import { everyShapeText } from "./support/fixtures.ts"
import { read } from "../src/infrastructure/household-file/codec.ts"

const main = "household.json", backup = "household.backup.json"
const household = Result.getOrThrow(read(everyShapeText)).household
/** The household after its nth change. */
const nth = (n: number): Household => ({ ...household, preferences: { ...household.preferences, lookAheadDays: n } })
const at = (day: string) => TestClock.setTime(new Date(`${day}`).getTime())

const using = (files: Map<string, string>) => {
  const layer = fileRepository.pipe(Layer.provide(Folder.from(memoryFolder(files))))
  return <A, E>(work: (r: HouseholdRepository["Service"]) => Effect.Effect<A, E>) =>
    Effect.gen(function*() { return yield* work(yield* HouseholdRepository) }).pipe(Effect.provide(layer))
}
const refusalOf = <A, E extends { readonly message: string }>(work: Effect.Effect<A, E>) =>
  Effect.flip(work).pipe(Effect.map((e) => e.message))
const notSaved =
  "Not saved: Financy couldn't read this data file when it opened it, so it doesn't change the file or its backup."

describe("saving", () => {
  it.effect("DM-23: with no file, the first save makes it, and there's no backup yet", () => {
    const files = new Map<string, string>()
    return using(files)((r) => Effect.gen(function*() {
      expect(yield* r.open).toBeUndefined()
      yield* r.save(nth(1))
      expect([...files]).toEqual([[main, writeHousehold(nth(1))]])
    }))
  })
  it.effect("DM-22, DM-29: the backup holds the version before the last save, and no copies are made", () => {
    const files = new Map([[main, writeHousehold(nth(0))]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      for (const n of [1, 2, 3]) yield* r.save(nth(n))
      expect(files.get(main)).toBe(writeHousehold(nth(3)))
      expect(files.get(backup)).toBe(writeHousehold(nth(2)))
      expect(files.size).toBe(2)
    }))
  })
  it.effect("DM-20: a damaged file and its backup are never written", () => {
    const files = new Map([[main, "{ damaged"], [backup, writeHousehold(nth(0))]])
    const before = new Map(files)
    return using(files)((r) => Effect.gen(function*() {
      expect(yield* refusalOf(r.open)).toBe("Financy couldn't read this data file. It may be damaged, or edited by hand. (it isn't whole)")
      for (const n of [1, 2, 3, 4, 5]) expect(yield* refusalOf(r.save(nth(n)))).toBe(notSaved)
      expect(yield* refusalOf(r.putInPlace(nth(6)))).toBe(notSaved)
      expect(files).toEqual(before)
    }))
  })
  it.effect("DM-11: a newer file stays as it is, with no backup made", () => {
    const files = new Map([[main, `{"version": 99}`]])
    return using(files)((r) => Effect.gen(function*() {
      expect(yield* refusalOf(r.open)).toContain("made by a newer Financy (file version 99")
      yield* refusalOf(r.save(nth(1)))
      expect([...files]).toEqual([[main, `{"version": 99}`]])
    }))
  })
  it.effect("DM-21: a backup from a newer version isn't replaced", () => {
    const files = new Map([[main, writeHousehold(nth(0))], [backup, `{"version": 99}`]])
    const before = new Map(files)
    return using(files)((r) => Effect.gen(function*() {
      expect(yield* r.open).toEqual(nth(0))
      expect(yield* refusalOf(r.save(nth(1)))).toContain("Not saved: Financy can't read the backup")
      expect(files).toEqual(before)
    }))
  })
  it.effect("DM-21: nor is one that was put there after the file was opened", () => {
    const files = new Map([[main, writeHousehold(nth(0))]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      files.set(backup, `{"version": 99}`)
      expect(yield* refusalOf(r.save(nth(1)))).toContain("Not saved: Financy can't read the backup")
      expect([files.get(main), files.get(backup)]).toEqual([writeHousehold(nth(0)), `{"version": 99}`])
    }))
  })
  it.effect("a backup that was put right, or taken away, is no longer in the way", () => {
    const files = new Map([[main, writeHousehold(nth(0))], [backup, `{"version": 99}`]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      yield* refusalOf(r.save(nth(1)))
      files.delete(backup)
      yield* r.save(nth(1))
      expect([files.get(main), files.get(backup)]).toEqual([writeHousehold(nth(1)), writeHousehold(nth(0))])
    }))
  })
  it.effect("a file that was put right can be opened again, and saved", () => {
    const files = new Map([[main, "{ damaged"]])
    return using(files)((r) => Effect.gen(function*() {
      yield* refusalOf(r.open)
      files.set(main, writeHousehold(nth(0)))
      expect(yield* r.open).toEqual(nth(0))
      yield* r.save(nth(1))
      expect(files.get(main)).toBe(writeHousehold(nth(1)))
    }))
  })
  it.effect("a save that fails halfway leaves the file and its backup as they were", () => {
    const files = new Map([[main, writeHousehold(nth(1))], [backup, writeHousehold(nth(0))]])
    const before = new Map(files)
    const full = { ...memoryFolder(files), replace: async () => { throw new Error("disk full") } }
    return Effect.gen(function*() {
      const r = yield* HouseholdRepository
      yield* r.open
      expect(yield* refusalOf(r.save(nth(2)))).toContain("disk full")
      expect(files).toEqual(before)
    }).pipe(Effect.provide(fileRepository.pipe(Layer.provide(Folder.from(full)))))
  })
  it.effect("a file from an older app is kept as it was, once, and copies can be read back", () => {
    const files = new Map([[main, everyShapeText]])
    return using(files)((r) => Effect.gen(function*() {
      yield* at("2026-12-07T19:42:10")
      yield* r.open
      for (const n of [1, 2, 3]) yield* r.save(nth(n))
      expect(yield* r.copies).toEqual([backup, "household (original 2026-12-07 19.42).json"])
      expect(yield* r.readCopy(backup)).toBe(files.get(backup))
      expect(yield* r.readCopy("household (original 2026-12-07 19.42).json")).toBe(everyShapeText)
      expect(yield* r.readCopy(main)).toBeUndefined()
    }))
  })
  it.effect("DM-24: a save that only notes what an assistant looked at keeps the backup", () => {
    const files = new Map([[main, writeHousehold(nth(0))]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      yield* r.save(nth(1))
      yield* r.save({ ...nth(1), assistance: { ...household.assistance, activity: [] } })
      expect(files.get(backup)).toBe(writeHousehold(nth(0)))
    }))
  })
  it.effect("DM-28, DM-30: a file changed elsewhere is left alone, and each copy gets a name of its own", () => {
    const theirs = writeHousehold(nth(50))
    const taken = "household (copy 2026-12-07 19.42).json"
    const files = new Map([[main, writeHousehold(nth(0))], [taken, "mine"]])
    return using(files)((r) => Effect.gen(function*() {
      yield* at("2026-12-07T19:42:10")
      yield* r.open
      expect(yield* r.fileNow).toBe("same")
      files.set(main, theirs)
      expect(yield* r.fileNow).toBe("changed")
      files.delete(main)
      expect(yield* r.fileNow).toBe("gone")
      files.set(main, theirs)
      for (const n of [2, 3, 4]) {
        const copy = `household (copy 2026-12-07 19.42) ${n}.json`
        expect(yield* refusalOf(r.save(nth(n)))).toContain(`kept in a copy: ${copy}.`)
        expect(files.get(copy)).toBe(writeHousehold(nth(n)))
      }
      expect([files.get(main), files.get(taken), files.has(backup)]).toEqual([theirs, "mine", false])
      expect(yield* r.open).toEqual(nth(50))
      yield* r.save(nth(51))
      expect(files.get(main)).toBe(writeHousehold(nth(51)))
    }))
  })
  it.effect("a file deleted elsewhere is made again", () => {
    const files = new Map([[main, writeHousehold(nth(0))]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      files.clear()
      yield* r.save(nth(1))
      expect(files.get(main)).toBe(writeHousehold(nth(1)))
    }))
  })
  it.effect("opening another household keeps the one that was here", () => {
    const files = new Map([[main, writeHousehold(nth(0))]])
    return using(files)((r) => Effect.gen(function*() {
      yield* r.open
      const copy = yield* r.putInPlace(nth(1))
      expect(files.get(copy!)).toBe(writeHousehold(nth(0)))
      expect(files.get(main)).toBe(writeHousehold(nth(1)))
    }))
  })
})

describe("a folder on disk", () => {
  it("only its owner can open it, a taken name isn't written over, and no scraps are left", async () => {
    const path = join(await mkdtemp(join(tmpdir(), "financy-")), "Financy")
    const folder = nodeFolder(path)
    expect(await folder.read("a.json")).toBeNull()
    expect(await folder.create("a.json", "one")).toBe(true)
    expect(await folder.create("a.json", "two")).toBe(false)
    expect(await folder.read("a.json")).toBe("one")
    await folder.replace([{ name: "a.json", text: "é 😀" }])
    expect(await readFile(join(path, "a.json"), "utf8")).toBe("é 😀")
    expect((await stat(path)).mode & 0o777).toBe(0o700)
    expect((await stat(join(path, "a.json"))).mode & 0o777).toBe(0o600)
    expect(await readdir(path)).toEqual(["a.json"])
    expect(await folder.list()).toEqual(["a.json"])
    // A name that's a folder can't be replaced, so the file before it gets its old text back.
    await mkdir(join(path, "b.json", "in"), { recursive: true })
    await expect(folder.replace([{ name: "a.json", text: "new" }, { name: "c.json", text: "new" }, { name: "b.json", text: "new" }])).rejects.toThrow()
    expect(await folder.read("a.json")).toBe("é 😀")
    expect((await readdir(path)).toSorted()).toEqual(["a.json", "b.json"])
    await writeFile(join(path, "bad.json"), Uint8Array.of(0x7b, 0xff))
    await expect(folder.read("bad.json")).rejects.toThrow()
  })
  it("what couldn't be put back is kept, and said where, while the rest is put back", async () => {
    const path = await mkdtemp(join(tmpdir(), "financy-"))
    for (const name of ["a", "b", "c"]) await writeFile(join(path, name), `old ${name}`)
    let moves = 0
    // The third file can't be replaced, and then the first can't be put back.
    const folder = nodeFolder(path, { move: async (from, to) => {
      if (++moves === 3) throw new Error("The disk went away")
      if (moves > 3 && to === join(path, "a")) throw new Error("Still away")
      await rename(from, to)
    } })
    const failed: unknown = await folder.replace(["a", "b", "c"].map((name) => ({ name, text: `new ${name}` }))).catch((e: unknown) => e)
    const scraps = (await readdir(path)).filter((n) => n.startsWith("."))
    expect(scraps).toHaveLength(1)
    expect(String(failed)).toContain(`The disk went away. What was there before is kept in ${join(path, scraps[0]!)}`)
    expect(await readFile(join(path, scraps[0]!), "utf8")).toBe("old a")
    expect(await Promise.all(["a", "b", "c"].map(folder.read))).toEqual(["new a", "old b", "old c"])
  })
})
