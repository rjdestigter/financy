import type { KeptLines } from "./lines.ts"

const store = "lines"

const openDatabase = (name: string): Promise<IDBDatabase> =>
  new Promise((resolve, reject) => {
    const request = indexedDB.open(name, 1)
    request.onupgradeneeded = () => request.result.createObjectStore(store, { autoIncrement: true })
    request.onsuccess = () => resolve(request.result)
    request.onerror = () => reject(request.error)
  })

/** Lines in this browser's own storage, for this site only. Apart from the household's, so neither can harm the other. */
export const browserLines = (name = "financy-activity"): KeptLines => {
  let database: Promise<IDBDatabase> | undefined
  const write = async (work: (all: IDBObjectStore) => void): Promise<void> => {
    const t = (await opened()).transaction(store, "readwrite")
    work(t.objectStore(store))
    await new Promise<void>((resolve, reject) => {
      t.oncomplete = () => resolve()
      t.onabort = () => reject(t.error)
    })
  }
  const opened = (): Promise<IDBDatabase> => (database ??= openDatabase(name).catch((e) => {
    database = undefined
    throw e
  }))
  return {
    read: async () => {
      const request = (await opened()).transaction(store).objectStore(store).getAll()
      const found = await new Promise<ReadonlyArray<unknown>>((resolve, reject) => {
        request.onsuccess = () => resolve(request.result)
        request.onerror = () => reject(request.error)
      })
      return found.filter((line) => typeof line === "string")
    },
    add: (lines) => write((all) => lines.forEach((line) => all.add(line))),
    // In one go, so what another tab adds meanwhile stays.
    remove: (lines) => write((all) => {
      const gone = new Set<unknown>(lines), request = all.openCursor()
      request.onsuccess = () => {
        const at = request.result
        if (!at) return
        if (gone.has(at.value)) at.delete()
        at.continue()
      }
    }),
    clear: () => write((all) => void all.clear())
  }
}
