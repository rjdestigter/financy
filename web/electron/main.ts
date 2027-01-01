import { readFile } from "node:fs/promises"
import { dirname, extname, join, normalize, sep } from "node:path"
import { fileURLToPath } from "node:url"
import { app, BrowserWindow, dialog, ipcMain, type IpcMainEvent, type IpcMainInvokeEvent, nativeTheme, type OpenDialogOptions, protocol, session, shell } from "electron"
import { handleConnecting, letAssistantsIn } from "./assistants.ts"
import { showMenus, watchKeys } from "./menu.ts"
import { type MenuBarItem, showInMenuBar } from "./menu-bar.ts"
import { handleWealthsimple } from "./wealthsimple.ts"
import type { TextFile } from "../src/infrastructure/household-file/folder.ts"
import type { FileSeen } from "../src/application/downloads.ts"
import { disclaimer } from "../src/application/disclaimer.ts"
import type { Moving } from "../src/application/where-kept.ts"
import { documentKinds } from "../src/application/documents.ts"
import { nodeLines } from "../src/infrastructure/activity/node-lines.ts"
import { documentsFolder } from "../src/infrastructure/documents-folder.ts"
import { downloadsFolder } from "../src/infrastructure/downloads-folder.ts"
import { Days } from "../src/shared-kernel/index.ts"
import { type MovableFolder, movableFolder } from "../src/infrastructure/household-file/movable-folder.ts"

const page = "app://financy"
const web = join(dirname(fileURLToPath(import.meta.url)), "../web")

// A copy for checks runs on a folder and a day of its own, away from anyone's household. The app people install doesn't.
const testFolder = app.isPackaged ? undefined : process.env.FINANCY_FOLDER
const testDay = app.isPackaged ? undefined : process.env.FINANCY_TODAY
// A copy for checks has nothing in the menu bar unless it's asked to, and then it stays as it would on a Mac.
const showsMenuBar = testFolder ? process.env.FINANCY_MENU_BAR === "1" : true
/** Whether the app goes on without its window, as a Mac expects. */
const goesOnClosed = process.platform === "darwin" || (testFolder !== undefined && showsMenuBar)
if (testFolder) app.setPath("userData", join(testFolder, "browser"))

const household = join(testFolder ?? app.getPath("userData"), "household")
/** A connector opens the app with this, and nobody asked to see it. */
const inBackground = "--in-background", startsBehind = process.argv.includes(inBackground)

protocol.registerSchemesAsPrivileged([{ scheme: "app", privileges: { standard: true, secure: true, supportFetchAPI: true } }])

const types: Readonly<Record<string, string>> = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8"
}

/** Serves the built page, and nothing outside its folder. */
const servePage = async (request: Request): Promise<Response> => {
  try {
    const { host, pathname } = new URL(request.url)
    const file = normalize(join(web, pathname === "/" ? "index.html" : decodeURIComponent(pathname)))
    const type = types[extname(file)]
    if (host !== "financy" || !file.startsWith(web + sep) || !type) return new Response(null, { status: 404 })
    return new Response(await readFile(file), { headers: { "content-type": type } })
  } catch {
    return new Response(null, { status: 404 })
  }
}

/** The names the household's files can have. Anything else the page asks for is refused. */
const householdFile = /^household(\.backup| \([a-z ]+ \d{4}-\d\d-\d\d \d\d\.\d\d\)( \d{1,4})?)?\.json$/

const fromPage = <A>(work: (...asked: ReadonlyArray<unknown>) => Promise<A>) =>
  (event: IpcMainInvokeEvent, ...asked: ReadonlyArray<unknown>): Promise<A> => {
    if (!event.senderFrame?.url.startsWith(`${page}/`)) throw new Error("Only Financy's own page can use its folder.")
    return work(...asked)
  }

/** What was changed, on this computer only: it isn't in the household's folder, which can be one that's synced. */
const handleActivity = (): void => {
  const kept = nodeLines(join(testFolder ?? app.getPath("userData"), "activity", "activity.jsonl"))
  const lines = (given: unknown): ReadonlyArray<string> => {
    if (!Array.isArray(given) || !given.every((line) => typeof line === "string" && !line.includes("\n"))) throw new Error("Those aren't lines.")
    return given
  }
  ipcMain.handle("activity:read", fromPage(kept.read))
  ipcMain.handle("activity:add", fromPage(async (given) => kept.add(lines(given))))
  ipcMain.handle("activity:remove", fromPage(async (given) => kept.remove(lines(given))))
  ipcMain.handle("activity:clear", fromPage(kept.clear))
}

/** A copy for checks looks only in the folder it's given, never in someone's real one. */
const handleDownloads = (): void => {
  const downloads = downloadsFolder(app.isPackaged ? app.getPath("downloads") : process.env.FINANCES_DOWNLOADS || undefined)
  ipcMain.handle("downloads:list", fromPage(downloads.list))
  ipcMain.handle("downloads:read", fromPage(async (asked) => {
    const { modified, name, size } = (asked ?? {}) as Partial<Record<keyof FileSeen, unknown>>
    return typeof name === "string" && typeof modified === "number" && typeof size === "number" ? downloads.read({ name, modified, size }) : undefined
  }))
}

const handleDocuments = (): void => {
  const documents = documentsFolder(join(household, "Documents"))
  const name = (asked: unknown): string => {
    if (typeof asked !== "string") throw new Error("That isn't the name of a file.")
    return asked
  }
  ipcMain.handle("documents:keep", fromPage(async (from, as) => documents.keep(name(from), name(as))))
  ipcMain.handle("documents:choose", fromPage(async () => {
    // A copy for checks has nobody to pick one.
    if (testFolder) return process.env.FINANCY_DOCUMENT
    const window = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0], asks: OpenDialogOptions = { properties: ["openFile"], filters: [{ name: "PDF or picture", extensions: [...documentKinds] }] }
    const { filePaths } = await (window ? dialog.showOpenDialog(window, asks) : dialog.showOpenDialog(asks))
    return filePaths[0]
  }))
  ipcMain.handle("documents:open", fromPage(async (asked) => {
    const at = await documents.find(name(asked))
    // A copy for checks opens nothing on the screen.
    if (at !== undefined && !testFolder) await shell.openPath(at)
    return at !== undefined
  }))
}

const handleFolder = ({ folder }: MovableFolder): void => {
  const text = (t: unknown): string => {
    if (typeof t !== "string") throw new Error("That isn't text.")
    return t
  }
  const fileName = (name: unknown): string => {
    if (typeof name !== "string" || !householdFile.test(name)) throw new Error("That isn't one of the household's files.")
    return name
  }
  const file = (f: unknown): TextFile => {
    const { name = undefined, text: holds = undefined } = typeof f === "object" && f !== null ? f as Partial<Record<keyof TextFile, unknown>> : {}
    return { name: fileName(name), text: text(holds) }
  }
  ipcMain.handle("folder:list", fromPage(async () => (await folder.list()).filter((n) => householdFile.test(n))))
  ipcMain.handle("folder:read", fromPage(async (name) => folder.read(fileName(name))))
  ipcMain.handle("folder:create", fromPage(async (name, holds) => folder.create(fileName(name), text(holds))))
  ipcMain.handle("folder:replace", fromPage(async (files) => {
    if (!Array.isArray(files)) throw new Error("That isn't a list of files.")
    return folder.replace(files.map(file))
  }))
}

const askForFolder = async (): Promise<string | undefined> => {
  // A copy for checks has nobody to pick one.
  if (testFolder) return process.env.FINANCY_KEEP_IN
  const window = BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0]
  const asks: OpenDialogOptions = { properties: ["openDirectory", "createDirectory"], buttonLabel: "Use This Folder", message: "Choose a folder for the household's file, like one that Google Drive keeps in step." }
  const { filePaths } = await (window ? dialog.showOpenDialog(window, asks) : dialog.showOpenDialog(asks))
  return filePaths[0]
}

const handleWhereKept = (kept: MovableFolder): void => {
  // Everything the app keeps by itself is in one folder. A copy for checks may be in with other things, so only its household is shown.
  const everything = testFolder ? household : app.getPath("userData")
  /** What the person picked last. The page never names a folder. */
  let picked: string | undefined
  const there = (work: (folder: string) => Promise<Moving>) => async (): Promise<Moving> => (picked === undefined ? { isDone: false, message: "No folder was picked." } : work(picked).then((moved) => {
    // Each move is one the person asked for.
    if (moved.isDone) picked = undefined
    return moved
  }))
  ipcMain.handle("where-kept:look", fromPage(async () => ({ ...await kept.look(), everything })))
  ipcMain.handle("where-kept:show", fromPage(async (which) => {
    const at = which === "everything" ? everything : (await kept.look()).file
    // A copy for checks opens nothing on the screen.
    if (!testFolder) shell.showItemInFolder(at)
  }))
  ipcMain.handle("where-kept:choose", fromPage(async () => {
    picked = await askForFolder()
    return picked
  }))
  ipcMain.handle("where-kept:moveThere", fromPage(there(kept.moveTo)))
  ipcMain.handle("where-kept:useTheOneThere", fromPage(there(kept.useTheOneIn)))
  ipcMain.handle("where-kept:moveBack", fromPage(kept.moveBack))
  ipcMain.handle("where-kept:useCopyLeft", fromPage(kept.useCopyLeft))
}

/** The longest a closing window waits for its last save before it asks. */
const lastSaveWait = 5_000

/** Asks the page to save what isn't yet, and gives whether all of it is. */
const isAllSaved = (window: BrowserWindow): Promise<boolean> =>
  new Promise((resolve) => {
    const finish = (isSaved: boolean): void => {
      clearTimeout(timer)
      ipcMain.off("closed", answered)
      resolve(isSaved)
    }
    const answered = (event: IpcMainEvent, isSaved: unknown): void => {
      if (event.sender === window.webContents) finish(isSaved === true)
    }
    const timer = setTimeout(() => finish(false), lastSaveWait)
    ipcMain.on("closed", answered)
    window.webContents.send("closing")
  })

let menuBar: MenuBarItem | undefined
let isQuitting = false

/** Lets a window close once its changes are saved, or the person says to lose them. While the menu bar shows a figure it's only put out of sight. */
const saveBeforeClosing = (window: BrowserWindow): void => {
  let state: "open" | "asking" | "closing" = "open"
  window.on("close", (e) => {
    if (state === "closing" || window.webContents.isCrashed()) return
    e.preventDefault()
    if (state === "asking") return
    state = "asking"
    const asked = async (): Promise<"saved" | "discarded" | "keptOpen"> => {
      if (await isAllSaved(window)) return "saved"
      // Quitting can ask while it's out of sight.
      window.show()
      const { response } = await dialog.showMessageBox(window, {
        type: "warning",
        message: "Your last changes aren't saved.",
        detail: "Financy couldn't write them to the household's file. You can keep it open and try again, or export a copy.",
        buttons: ["Keep Financy Open", "Close Without Saving"],
        defaultId: 0,
        cancelId: 0
      })
      return response === 1 ? "discarded" : "keptOpen"
    }
    void asked().then((answer) => {
      // Looked at now: quitting may have been asked for while the page saved. Changes that were let go of would live on in a page that's only hidden.
      const may = answer !== "keptOpen", stays = answer === "saved" && goesOnClosed && !isQuitting && menuBar?.isShown() === true
      state = may && !stays ? "closing" : "open"
      if (!may) isQuitting = false
      else if (stays) window.hide()
      else window.close()
    })
  })
}

const openWindow = (): BrowserWindow => {
  const window = new BrowserWindow({
    width: 1360, height: 900, minWidth: 1080, minHeight: 700, title: "Financy", show: false,
    webPreferences: {
      preload: join(dirname(fileURLToPath(import.meta.url)), "preload.cjs"),
      contextIsolation: true, sandbox: true, nodeIntegration: false
    }
  })
  // Opened for an assistant, it stays behind what the person is doing.
  window.once("ready-to-show", () => (startsBehind ? window.showInactive() : window.show()))
  // Nothing opens in here. A bank's page goes to the person's own browser.
  window.webContents.setWindowOpenHandler(({ url }) => {
    const to = URL.canParse(url) ? new URL(url) : undefined
    if (to?.protocol === "https:" && to.username === "" && to.password === "") void shell.openExternal(to.href)
    return { action: "deny" }
  })
  window.webContents.on("will-navigate", (e) => e.preventDefault())
  watchKeys(window.webContents)

  // Its last figure would only grow old.
  window.webContents.on("render-process-gone", () => menuBar?.clear())

  saveBeforeClosing(window)
  void window.loadURL(`${page}/${testDay ? `?today=${encodeURIComponent(testDay)}` : ""}`)
  return window
}

/** The window in front, out of the Dock or opened again if need be. */
const bringForward = (): BrowserWindow => {
  const window = BrowserWindow.getAllWindows()[0] ?? openWindow()
  if (window.webContents.isCrashed()) window.reload()
  if (window.isMinimized()) window.restore()
  window.show()
  window.focus()
  return window
}

if (!app.requestSingleInstanceLock()) app.quit()
else {
  app.on("second-instance", (_, given) => {
    if (!given.includes(inBackground)) bringForward()
  })
  app.on("before-quit", () => {
    isQuitting = true
  })
  app.on("window-all-closed", () => app.quit())
  void app.whenReady().then(() => {
    protocol.handle("app", servePage)
    const isOwnPage = (url: string | undefined): boolean => url?.startsWith(`${page}/`) ?? false
    // The page needs no camera, location or network. What's read at Wealthsimple is asked for by the app, in a session of its own.
    // It may put text on the clipboard, when someone presses Copy.
    const copying = "clipboard-sanitized-write"
    session.defaultSession.setPermissionRequestHandler((page, what, answer) => answer(what === copying && isOwnPage(page.getURL())))
    session.defaultSession.setPermissionCheckHandler((_, what, from) => what === copying && isOwnPage(`${from}/`))
    session.defaultSession.webRequest.onBeforeRequest(({ url }, answer) =>
      answer({ cancel: !/^(app|blob|data|devtools):/.test(url) }))
    showMenus(isOwnPage)
    if (showsMenuBar) menuBar = showInMenuBar(isOwnPage, bringForward)
    const kept = movableFolder(household, () => new Date().toLocaleString("en-CA", { dateStyle: "long", timeStyle: "short" }))
    handleFolder(kept)
    handleDownloads()
    handleActivity()
    handleDocuments()
    handleWhereKept(kept)
    ipcMain.on("appearance:show", (event, asked: unknown) => {
      if (isOwnPage(event.senderFrame?.url)) nativeTheme.themeSource = asked === "light" || asked === "dark" ? asked : "system"
    })
    app.setAboutPanelOptions({ credits: disclaimer })
    // A copy for checks never comes near anyone's sign-in.
    handleWealthsimple(app.getPath("userData"), testFolder ? { standIn: process.env.FINANCY_WEALTHSIMPLE } : undefined, fromPage)
    letAssistantsIn({ household, isOwnPage, isQuitting: () => isQuitting, window: () => BrowserWindow.getAllWindows()[0] })
    handleConnecting(testFolder !== undefined, () => testDay ?? Days.toIso(Days.day(new Date().getFullYear(), new Date().getMonth() + 1, new Date().getDate())), fromPage)
    openWindow()
    app.on("activate", () => void bringForward())
  })
}
