import { readFile } from "node:fs/promises"
import { dirname, extname, join, normalize, sep } from "node:path"
import { fileURLToPath } from "node:url"
import { app, BrowserWindow, ipcMain, type IpcMainInvokeEvent, Menu, protocol, session } from "electron"
import { nodeFolder } from "../src/infrastructure/household-file/node-folder.ts"

const page = "app://financy"
const web = join(dirname(fileURLToPath(import.meta.url)), "../web")

// A copy for checks runs on a folder and a day of its own, away from anyone's household.
const testFolder = process.env.FINANCY_FOLDER
const testDay = process.env.FINANCY_TODAY
if (testFolder) app.setPath("userData", join(testFolder, "browser"))

protocol.registerSchemesAsPrivileged([{ scheme: "app", privileges: { standard: true, secure: true, supportFetchAPI: true } }])

const types: Readonly<Record<string, string>> = {
  ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8"
}

/** Serves the built page, and nothing outside its folder. */
const servePage = async (request: Request): Promise<Response> => {
  const { host, pathname } = new URL(request.url)
  const file = normalize(join(web, pathname === "/" ? "index.html" : decodeURIComponent(pathname)))
  const type = types[extname(file)]
  if (host !== "financy" || !file.startsWith(web + sep) || !type) return new Response(null, { status: 404 })
  try {
    return new Response(await readFile(file), { headers: { "content-type": type } })
  } catch {
    return new Response(null, { status: 404 })
  }
}

/** The names the household's files can have. Anything else the page asks for is refused. */
const householdFile = /^household(\.backup| \([a-z ]+ \d{4}-\d\d-\d\d \d\d\.\d\d\)( \d{1,4})?)?\.json$/

const handleFolder = (): void => {
  const folder = nodeFolder(testFolder ? join(testFolder, "household") : join(app.getPath("userData"), "household"))
  const checked = <A>(work: (name: string, text: string) => Promise<A>) =>
    (event: IpcMainInvokeEvent, name: unknown, text: unknown = ""): Promise<A> => {
      if (!event.senderFrame?.url.startsWith(`${page}/`)) throw new Error("Only Financy's own page can use its folder.")
      if (typeof name !== "string" || !householdFile.test(name) || typeof text !== "string") {
        throw new Error("That isn't one of the household's files.")
      }
      return work(name, text)
    }
  ipcMain.handle("folder:read", checked((name) => folder.read(name)))
  ipcMain.handle("folder:replace", checked((name, text) => folder.replace(name, text)))
  ipcMain.handle("folder:create", checked((name, text) => folder.create(name, text)))
}

/** The longest a closing window waits for its last save. */
const lastSaveWait = 5_000

const openWindow = (): void => {
  const window = new BrowserWindow({
    width: 1360, height: 900, minWidth: 1080, minHeight: 700, title: "Financy", show: false,
    webPreferences: {
      preload: join(dirname(fileURLToPath(import.meta.url)), "preload.cjs"),
      contextIsolation: true, sandbox: true, nodeIntegration: false
    }
  })
  window.once("ready-to-show", () => window.show())
  window.webContents.setWindowOpenHandler(() => ({ action: "deny" }))
  window.webContents.on("will-navigate", (e) => e.preventDefault())

  let saved = false
  window.on("close", (e) => {
    if (saved || window.webContents.isCrashed()) return
    e.preventDefault()
    const close = () => {
      if (saved) return
      saved = true
      window.close()
    }
    ipcMain.once("closed", close)
    setTimeout(close, lastSaveWait)
    window.webContents.send("closing")
  })
  void window.loadURL(`${page}/${testDay ? `?today=${encodeURIComponent(testDay)}` : ""}`)
}

if (!app.requestSingleInstanceLock()) app.quit()
else {
  app.on("second-instance", () => {
    const [window] = BrowserWindow.getAllWindows()
    if (window?.isMinimized()) window.restore()
    window?.focus()
  })
  app.on("window-all-closed", () => app.quit())
  void app.whenReady().then(() => {
    protocol.handle("app", servePage)
    // Nothing here needs a camera, a location or the network.
    session.defaultSession.setPermissionRequestHandler((_, __, answer) => answer(false))
    session.defaultSession.webRequest.onBeforeRequest(({ url }, answer) =>
      answer({ cancel: !/^(app|blob|data|devtools):/.test(url) }))
    Menu.setApplicationMenu(Menu.buildFromTemplate([
      ...(process.platform === "darwin" ? [{ role: "appMenu" as const }] : [{ role: "fileMenu" as const }]),
      { role: "editMenu" }, { role: "viewMenu" }, { role: "windowMenu" }
    ]))
    handleFolder()
    openWindow()
  })
}
