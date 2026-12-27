import { Effect } from "effect"
import { access, chmod, link, mkdir, mkdtemp, readdir, readFile, rename, stat, symlink, utimes, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { describe, expect, it } from "vitest"
import type { Moving } from "../src/application/where-kept.ts"
import { HouseholdRepository } from "../src/application/household-repository.ts"
import { writeHousehold } from "../src/infrastructure/household-file/codec.ts"
import { Folder } from "../src/infrastructure/household-file/folder.ts"
import { movableFolder } from "../src/infrastructure/household-file/movable-folder.ts"
import { alsoCalled, nodeFolder } from "../src/infrastructure/household-file/node-folder.ts"
import { fileRepository } from "../src/infrastructure/household-file/repository.ts"
import { demo } from "./support/fixtures.ts"

/* The household's file in a folder someone picked: taken there and back without losing anything, never over a file that's there. */

const temp = () => mkdtemp(join(tmpdir(), "financy-"))
const text = (path: string) => readFile(path, "utf8").catch(() => undefined)
const names = async (folder: string) => (await readdir(folder)).toSorted()
const [saved, before, theirs] = [45, 30, 9].map((lookAheadDays) => writeHousehold({ ...demo(), preferences: { ...demo().preferences, lookAheadDays } })) as [string, string, string]

const written = async (path: string, holds: string): Promise<string> => {
  await writeFile(path, holds)
  return path
}

const start = async () => {
  const own = await temp(), there = await temp(), open = () => movableFolder(own, () => "December 7, 2026 at 7:42 p.m.")
  await writeFile(join(own, "household.json"), saved)
  await writeFile(join(own, "household.backup.json"), before)
  return { own, there, open, kept: open() }
}
const refusal = (m: Moving) => (m.isDone ? undefined : m.message)

describe("the household's file in a folder someone picked", () => {
  it("DM-32: goes there and back, whole each time, and what it came from is kept under another name", async () => {
    const { kept, open, own, there } = await start()
    expect(await kept.moveTo(there)).toEqual({ isDone: true })
    expect([await names(there), await text(join(there, "household.json")), await text(join(there, "household.backup.json"))]).toEqual([["household.backup.json", "household.json"], saved, before])
    expect(await names(own)).toEqual(["Where your data went.txt", "household (before move).json", "household.backup (before move).json", "kept-in.json"])
    expect(await text(join(own, "household (before move).json"))).toBe(saved)
    expect(await text(join(own, "Where your data went.txt"))).toContain(join(there, "household.json"))
    // The one that was open goes on there, and so does the next start.
    await kept.folder.replace([{ name: "household.json", text: theirs }])
    expect([await open().folder.read("household.json"), await text(join(own, "household.json"))]).toEqual([theirs, undefined])
    expect(await kept.look()).toMatchObject({ folder: there, file: join(there, "household.json"), isMissing: false })

    expect(await kept.moveBack()).toEqual({ isDone: true })
    expect([await open().folder.read("household.json"), await open().look()]).toEqual([theirs, { file: join(own, "household.json"), isMissing: false, before: [there] }])
    expect(await names(there)).toEqual(["Where your data went.txt", "household (moved back to computer).json", "household.backup (moved back to computer).json"])
    await kept.moveTo(there)
    expect(await names(own)).toContain("household (before move 2).json")
  })
  it("DM-33, UB-52: a folder with a file, or only a backup, is refused, and nothing changes", async () => {
    const { kept, own, there } = await start(), all = await names(own)
    await writeFile(join(there, "household.backup.json"), theirs)
    expect(refusal(await kept.moveTo(there))).toBe(`There's already a household.backup.json in ${there}. Financy won't save over it: move it away or pick another folder.`)
    await writeFile(join(there, "household.json"), theirs)
    expect(await kept.moveTo(there)).toMatchObject({ isDone: false, message: `There's already a Financy file in ${there}.`, there: expect.any(Number) as number })
    expect([await names(own), await text(join(own, "household.json")), await text(join(there, "household.json"))]).toEqual([all, saved, theirs])
    // That one can be taken instead, and then this one is kept.
    expect(await kept.useTheOneIn(there)).toEqual({ isDone: true })
    expect([await kept.folder.read("household.json"), await text(join(own, "household (before move).json"))]).toEqual([theirs, saved])
  })
  it("a file that can't be read, or is from a newer Financy, isn't taken", async () => {
    const { kept, there } = await start()
    for (const [holds, says] of [["{ not a file", "couldn't read this data file"], [`{"version": 99}`, "made by a newer Financy"]] as const) {
      await writeFile(join(there, "household.json"), holds)
      expect(refusal(await kept.useTheOneIn(there))).toContain(says)
    }
    expect(await kept.folder.read("household.json")).toBe(saved)
  })
  it("DM-35: refuses the folder it's in, Financy's own and one that isn't there", async () => {
    const { kept, own, there } = await start(), gone = join(there, "gone"), alias = join(there, "alias"), inside = join(own, "Documents")
    await symlink(own, alias)
    await mkdir(inside)
    expect(refusal(await kept.moveBack())).toBe("This household's file is already kept on this computer.")
    expect(refusal(await kept.moveTo(alias))).toBe("This household's file is already kept in that folder.")
    expect(refusal(await kept.moveTo(inside))).toContain("That's where Financy keeps this household's file on this computer.")
    expect(refusal(await kept.moveTo(gone))).toBe(`Financy can't find the folder ${gone}.`)
    await expect(access(gone)).rejects.toThrow()
    const other = await temp()
    await kept.moveTo(other)
    expect(refusal(await kept.moveTo(other))).toBe("This household's file is already kept in that folder.")
    expect(refusal(await kept.moveTo(own))).toContain("Use “Keep it on this computer again”")
  })
  it("DM-34, UB-66: a folder that's gone is named, nothing is made in its place, and the copy that was left can be taken up", async () => {
    const { kept, open, own, there } = await start()
    await kept.moveTo(there)
    await rename(there, `${there}-offline`)
    const later = open(), using = Folder.from({ ...later.folder, alone: (work) => work() })
    const said = await Effect.runPromise(Effect.gen(function*() {
      const repository = yield* HouseholdRepository
      return [yield* Effect.flip(repository.open), yield* Effect.flip(repository.save(demo()))].map((e) => e.message)
    }).pipe(Effect.provide(fileRepository), Effect.provide(using)))
    expect(said.every((s) => s.includes(there))).toBe(true)
    await expect(access(there)).rejects.toThrow()
    expect([await names(own), await later.look()]).toMatchObject([expect.not.arrayContaining(["household.json"]) as string[], { folder: there, isMissing: true, copyLeft: expect.any(Number) as number }])
    expect(refusal(await later.moveBack())).toBe(`Financy can't find the folder ${there}.`)
    expect(await later.useCopyLeft()).toEqual({ isDone: true })
    expect([await later.folder.read("household.json"), await text(join(own, "household (before move).json")), (await later.look()).folder]).toEqual([saved, saved, undefined])
  })
  it("a folder that's there without the file yet isn't a new household, and is found again when it's back", async () => {
    const { kept, open, there } = await start()
    await kept.moveTo(there)
    await rename(join(there, "household.json"), join(there, "later"))
    const later = open()
    await expect(later.folder.read("household.json")).rejects.toThrow("There's no Financy file at")
    expect((await later.look()).isMissing).toBe(true)
    await rename(join(there, "later"), join(there, "household.json"))
    expect(await later.useTheOneIn(there)).toEqual({ isDone: true })
    expect(await later.folder.read("household.json")).toBe(saved)
  })
  it("the newest of the copies that were left is the one offered", async () => {
    const { kept, own, there } = await start()
    await kept.moveTo(there)
    await writeFile(join(own, "household (before move 2).json"), theirs)
    await utimes(join(own, "household (before move 2).json"), new Date("2020-01-01"), new Date("2020-01-01"))
    await kept.useCopyLeft()
    expect(await text(join(own, "household.json"))).toBe(saved)
  })
  it("a move that fails halfway leaves nothing there, and can be done again", async () => {
    const { own, there } = await start(), all = await names(own)
    let links = 0
    const failing = movableFolder(own, () => "", (from, to) => (++links === 2 ? Promise.reject(Object.assign(new Error("no room left"), { code: "EEXIST" })) : link(from, to)))
    expect(refusal(await failing.moveTo(there))).toBe("Nothing moved. no room left")
    expect([await names(there), await names(own)]).toEqual([[], all])
    expect(await failing.moveTo(there)).toEqual({ isDone: true })
  })
  it("a copy that can't be read back is taken away, so the move can be done again", async () => {
    const { own, there } = await start(), all = await names(own)
    let links = 0
    const failing = movableFolder(own, () => "", (from, to) => (++links === 1 ? symlink(to, to) : link(from, to)))
    expect(refusal(await failing.moveTo(there))).toContain("didn't read back the same, so it was taken away and nothing moved.")
    expect([await names(there), await names(own)]).toEqual([[], all])
    expect(await failing.moveTo(there)).toEqual({ isDone: true })
  })
  it("a newer file that a sync put in the copy's place stays, and nothing moves", async () => {
    const { own, there } = await start(), all = await names(own), at = join(there, "household.json")
    const replaced = movableFolder(own, () => "", async (from, to) => {
      await link(from, to)
      if (to === at) await rename(await written(join(there, "synced"), theirs), at)
    })
    expect(refusal(await replaced.moveTo(there))).toContain("Another file took the place of the copy")
    expect([await text(at), await names(own)]).toEqual([theirs, all])
  })
  it("a file that's taken out of the folder while Financy runs is missed, and never made again", async () => {
    const { kept, there } = await start()
    await kept.moveTo(there)
    expect(await kept.folder.read("household.json")).toBe(saved)
    await rename(join(there, "household.json"), join(there, "household (moved back to computer).json"))
    await expect(kept.folder.read("household.json")).rejects.toThrow("There's no Financy file at")
  })
  it("what a move that was cut off left in Financy's own folder isn't in the way, and is kept", async () => {
    const { kept, own, there } = await start()
    await kept.moveTo(there)
    await writeFile(join(own, "household.json"), theirs)
    expect(await kept.moveBack()).toEqual({ isDone: true })
    expect([await kept.folder.read("household.json"), await text(join(own, "household (left over).json"))]).toEqual([saved, theirs])
  })
  it("names every folder that still has an older copy", async () => {
    const { kept, there } = await start(), second = await temp()
    await kept.moveTo(there)
    await kept.moveTo(second)
    expect((await kept.look()).before).toEqual([there])
    await kept.moveBack()
    expect((await kept.look()).before).toEqual([there, second])
    for (const n of await names(there)) await rename(join(there, n), join(there, `x ${n}`))
    expect((await kept.look()).before).toEqual([second])
  })
  it("copies a backup byte for byte, also one that isn't text", async () => {
    const { kept, own, there } = await start(), bytes = Buffer.from([0x7b, 0xe9, 0x7d])
    await writeFile(join(own, "household.backup.json"), bytes)
    await kept.moveTo(there)
    expect(await readFile(join(there, "household.backup.json"))).toEqual(bytes)
  })
  it("a note of the place that can't be read isn't taken for no place", async () => {
    const { kept, own } = await start()
    await writeFile(join(own, "kept-in.json"), "{}")
    await expect(kept.folder.read("household.json")).rejects.toThrow("doesn't say which folder")
  })
})

describe("a folder that's synced", () => {
  const noLinks = () => Promise.reject(Object.assign(new Error("not supported"), { code: "ENOTSUP" }))
  it("saves without second names for files, which it may not have", async () => {
    const path = await temp(), folder = nodeFolder(path, { isPicked: true, hardLink: noLinks })
    expect([await folder.create("a", "one"), await folder.create("a", "two"), await folder.read("a")]).toEqual([true, false, "one"])
    await folder.replace([{ name: "a", text: "three" }, { name: "b", text: "new" }])
    expect([await names(path), await folder.read("a")]).toEqual([["a", "b"], "three"])
    let moves = 0
    const failing = nodeFolder(path, { isPicked: true, hardLink: noLinks, move: (from, to) => (++moves === 2 ? Promise.reject(new Error("full")) : rename(from, to)) })
    await expect(failing.replace([{ name: "a", text: "x" }, { name: "b", text: "y" }])).rejects.toThrow("full")
    expect([await names(path), await folder.read("a"), await folder.read("b")]).toEqual([["a", "b"], "three", "new"])
  })
  it("never takes away a file that was there, also when the one to copy is gone", async () => {
    const path = await temp(), there = join(path, "b")
    await writeFile(there, "theirs")
    await expect(alsoCalled(join(path, "gone"), there, noLinks)).rejects.toThrow("ENOENT")
    await writeFile(join(path, "a"), "ours")
    await expect(alsoCalled(join(path, "a"), there, noLinks)).rejects.toThrow("EEXIST")
    expect([await text(there), await names(path)]).toEqual(["theirs", ["a", "b"]])
  })
  it("keeps the folder as open to others as it was", async () => {
    const path = await temp()
    await chmod(path, 0o755)
    await nodeFolder(path, { isPicked: true }).create("a", "one")
    expect((await stat(path)).mode & 0o777).toBe(0o755)
  })
})
