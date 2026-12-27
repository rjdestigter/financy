import { randomUUID } from "node:crypto"
import { readdir, readFile, realpath, rename, rm, stat, writeFile } from "node:fs/promises"
import { join, sep } from "node:path"
import { Result } from "effect"
import type { Moving, Place } from "../../application/where-kept.ts"
import { momentFromDate, type Moment } from "../../shared-kernel/index.ts"
import { read as readText } from "./codec.ts"
import type { RawFolder } from "./folder.ts"
import { isCode, isFolder, nodeFolder, writeNew } from "./node-folder.ts"
import { backupName, fileName } from "./repository.ts"

/*
 * The household's file, in Financy's own folder or in one a person picked, such as one that Google Drive keeps in step. Only the file and its
 * backup go there: copies of bills stay. Nothing is lost on the way: a move copies the file, reads the copy back, notes the new place, and only
 * then gives the old file another name.
 */

/** In Financy's own folder: where the file is, when it isn't there. */
const placeName = "kept-in.json"
const noteName = "Where your data went.txt"
const mostNames = 1_000

const present = (path: string): Promise<string | undefined> => readFile(path, "utf8").catch((e: unknown) => {
  if (isCode(e, "ENOENT")) return undefined
  throw e
})
const savedAt = (path: string): Promise<Moment | undefined> => stat(path).then((s) => momentFromDate(s.mtime), () => undefined)
const real = (path: string): Promise<string> => realpath(path).catch(() => path)

/** Said to the person. Nothing has changed. */
class Refused extends Error {
  constructor(message: string, readonly there?: Moment) {
    super(message)
  }
}

interface Copied {
  readonly from: string
  readonly text: string
  readonly made: ReadonlyArray<string>
}

/** Makes a file where there's none, and reads it back. */
const make = async (folder: string, name: string, text: string): Promise<string> => {
  const at = join(folder, name)
  await writeNew(at, text)
  if ((await present(at)) === text) return at
  await rm(at, { force: true })
  throw new Refused(`The copy in ${folder} didn't read back the same, so it was taken away and nothing moved.`)
}
const takeAway = async (made: ReadonlyArray<string>): Promise<void> => {
  await Promise.all(made.map((f) => rm(f, { force: true })))
}

const refuseUnreadable = (text: string): void => {
  const household = readText(text)
  if (Result.isFailure(household)) throw new Refused(household.failure.message)
}

/** Copies the file and its backup from one folder to another that has neither. */
const copied = async (from: string, to: string): Promise<Copied> => {
  const text = await present(join(from, fileName))
  if (text === undefined) throw new Refused(`There's no Financy file at ${join(from, fileName)}.`)
  refuseUnreadable(text)
  if ((await present(join(to, fileName))) !== undefined) throw new Refused(`There's already a Financy file in ${to}.`, await savedAt(join(to, fileName)))
  if ((await savedAt(join(to, backupName))) !== undefined) throw new Refused(`There's already a ${backupName} in ${to}. Financy won't save over it: move it away or pick another folder.`)
  const backup = await present(join(from, backupName)).catch(() => {
    throw new Refused(`Financy couldn't read ${join(from, backupName)}, so nothing moved.`)
  })
  const file = await make(to, fileName, text)
  try {
    return { from: join(from, fileName), text, made: [file, ...(backup === undefined ? [] : [await make(to, backupName, backup)])] }
  } catch (e) {
    await takeAway([file])
    throw e
  }
}

/** Gives a file the name "household (before move).json", numbered when that's taken. */
const setAside = async (folder: string, name: string, why: string): Promise<string> => {
  const stem = name.replace(/\.json$/, ""), taken = new Set(await readdir(folder))
  const free = Array.from({ length: mostNames }, (_, i) => `${stem} (${why}${i === 0 ? "" : ` ${i + 1}`}).json`).find((n) => !taken.has(n))
  if (free === undefined) throw new Error("there are too many copies in it")
  await rename(join(folder, name), join(folder, free))
  return free
}
const leftBehind = /^household \(before move(?: \d+)?\)\.json$/

export interface MovableFolder {
  /** The folder the file is in now, one thing after another, so nothing is saved halfway through a move. */
  readonly folder: Omit<RawFolder, "alone">
  readonly look: () => Promise<Omit<Place, "everything">>
  readonly moveTo: (folder: string) => Promise<Moving>
  readonly useTheOneIn: (folder: string) => Promise<Moving>
  readonly moveBack: () => Promise<Moving>
  readonly useCopyLeft: () => Promise<Moving>
}

export const movableFolder = (own: string, saysWhen: () => string): MovableFolder => {
  let last: Promise<unknown> = Promise.resolve()
  const inTurn = <A>(work: () => Promise<A>): Promise<A> => {
    const run = last.then(work, work)
    last = run.catch(() => undefined)
    return run
  }

  /** Until the file in a picked folder has been read once, that it isn't there says something is wrong with the folder, not that there's no household. */
  let hasRead = false
  const picked = async (): Promise<string | undefined> => {
    const text = await present(join(own, placeName))
    if (text === undefined) return undefined
    const { folder } = JSON.parse(text) as { readonly folder?: unknown }
    if (typeof folder !== "string" || folder === "") throw new Error(`${join(own, placeName)} doesn't say which folder the file is in`)
    return folder
  }
  const now = async (): Promise<RawFolder> => {
    const folder = await picked()
    return folder === undefined ? nodeFolder(own) : nodeFolder(folder, { isPicked: true })
  }
  /** Notes the new place, as long as what was copied is still what's in the file. */
  const pointAt = async (folder: string | undefined, copy?: Copied): Promise<void> => {
    try {
      if (copy && (await present(copy.from)) !== copy.text) throw new Refused(`${fileName} was changed somewhere else while Financy was copying it, so nothing moved. Try again.`)
      if (folder === undefined) await rm(join(own, placeName), { force: true })
      else {
        const fresh = join(own, `.${randomUUID()}.tmp`)
        await writeNew(fresh, JSON.stringify({ folder }))
        await rename(fresh, join(own, placeName))
      }
    } catch (e) {
      await takeAway(copy?.made ?? [])
      throw e
    }
  }
  /** What's left where the file was is out of the way, with a note. The move is done by then, so what goes wrong here is only told. */
  const leave = async (from: string, why: string, to: string): Promise<Moving> => {
    try {
      if ((await savedAt(join(from, fileName))) === undefined) return { isDone: true }
      const name = await setAside(from, fileName, why)
      if ((await savedAt(join(from, backupName))) !== undefined) await setAside(from, backupName, why)
      await writeFile(join(from, noteName), `Financy keeps this household's file in another folder since ${saysWhen()}:\n${join(to, fileName)}\n\nThe copy from just before is kept here as “${name}”. Financy doesn't open it or change it.\n`)
      return { isDone: true }
    } catch (e) {
      return { isDone: true, problem: `The file is in ${to} now. Financy couldn't rename the old one in ${from}, so move it away yourself: ${e instanceof Error ? e.message : String(e)}` }
    }
  }
  const moving = (work: () => Promise<Moving>): Promise<Moving> => inTurn(() => work().catch((e: unknown): Moving => {
    if (e instanceof Refused) return { isDone: false, message: e.message, ...(e.there === undefined ? {} : { there: e.there }) }
    return { isDone: false, message: `Nothing moved. ${e instanceof Error ? e.message : String(e)}` }
  }))
  const refuseFolder = async (folder: string): Promise<void> => {
    if (!(await isFolder(folder))) throw new Refused(`Financy can't find the folder ${folder}.`)
    const [here, mine] = [await real(folder), await real(own)], current = await picked()
    if (here === (await real(current ?? own))) throw new Refused("This household's file is already kept in that folder.")
    if (here === mine || here.startsWith(mine + sep)) throw new Refused("That's where Financy keeps this household's file on this computer. Use “Keep it on this computer again”.")
  }
  const copyLeft = async (): Promise<{ readonly name: string; readonly at: Moment } | undefined> => {
    const names = (await readdir(own).catch(() => [])).filter((n) => leftBehind.test(n))
    const all = (await Promise.all(names.map(async (name) => ({ name, at: await savedAt(join(own, name)) })))).flatMap(({ at, name }) => (at === undefined ? [] : [{ name, at }]))
    return all.toSorted((a, b) => b.at - a.at)[0]
  }

  return {
    folder: {
      list: () => inTurn(async () => (await now()).list()),
      read: (name) => inTurn(async () => {
        const text = await (await now()).read(name)
        if (name !== fileName) return text
        if (text === null && !hasRead) {
          const folder = await picked()
          if (folder !== undefined) throw new Error(`There's no Financy file at ${join(folder, fileName)}.`)
        }
        if (text !== null) hasRead = true
        return text
      }),
      create: (name, text) => inTurn(async () => (await now()).create(name, text)),
      replace: (files) => inTurn(async () => (await now()).replace(files))
    },
    look: () => inTurn(async () => {
      const folder = await picked()
      if (folder === undefined) return { file: join(own, fileName), isMissing: false }
      const isMissing = (await savedAt(join(folder, fileName))) === undefined, copy = await copyLeft()
      return { file: join(folder, fileName), folder, isMissing, ...(copy ? { copyLeft: copy.at } : {}) }
    }),
    moveTo: (folder) => moving(async () => {
      await refuseFolder(folder)
      const from = (await picked()) ?? own
      await pointAt(folder, await copied(from, folder))
      return leave(from, "before move", folder)
    }),
    useTheOneIn: (folder) => moving(async () => {
      const from = await picked()
      // The one that was gone is back.
      if (from !== undefined && (await real(from)) === (await real(folder)) && (await savedAt(join(folder, fileName))) !== undefined) return { isDone: true }
      await refuseFolder(folder)
      const text = await present(join(folder, fileName))
      if (text === undefined) throw new Refused(`There's no Financy file at ${join(folder, fileName)}.`)
      refuseUnreadable(text)
      await pointAt(folder)
      return leave(from ?? own, "before move", folder)
    }),
    moveBack: () => moving(async () => {
      const from = await picked()
      if (from === undefined) throw new Refused("This household's file is already kept on this computer.")
      if (!(await isFolder(from))) throw new Refused(`Financy can't find the folder ${from}.`)
      await pointAt(undefined, await copied(from, own))
      return leave(from, "moved back to computer", own)
    }),
    useCopyLeft: () => moving(async () => {
      const copy = await copyLeft()
      if (!copy) throw new Refused("There's no copy left on this computer.")
      if ((await savedAt(join(own, fileName))) !== undefined) throw new Refused(`There's already a Financy file in ${own}.`)
      const from = join(own, copy.name), text = (await present(from)) ?? ""
      refuseUnreadable(text)
      await pointAt(undefined, { from, text, made: [await make(own, fileName, text)] })
      return { isDone: true }
    })
  }
}
