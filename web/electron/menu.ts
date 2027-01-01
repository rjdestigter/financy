import { app, BrowserWindow, ipcMain, Menu, type MenuItemConstructorOptions, type WebContents } from "electron"
import { type Screen, screens } from "../src/application/arrangement.ts"

/* The menus. The page says which screens it shows and in what order, and hears what's chosen: it does the work. */

const isMac = process.platform === "darwin"

let isHeld = false
/** Knows whether the keys are only held down. A Mac's menu takes them too, and would go back through every change. */
export const watchKeys = (page: WebContents): void => void page.on("before-input-event", (_, { isAutoRepeat, type }) => { isHeld = type === "keyDown" && isAutoRepeat })

/** The page takes the keys itself, so on Windows and Linux the menu only shows them. */
const item = (label: string, command: string, enabled: boolean, accelerator?: string): MenuItemConstructorOptions => ({
  label, enabled, ...(accelerator ? { accelerator, registerAccelerator: false } : {}),
  click: (_, __, event: Electron.KeyboardEvent | undefined) => {
    if (event?.triggeredByAccelerator && isHeld && (command === "undo" || command === "redo")) return
    const page = (BrowserWindow.getFocusedWindow() ?? BrowserWindow.getAllWindows()[0])?.webContents
    // A page may only ask for files right after the person did something in it. Choosing from the menu counts.
    void page?.executeJavaScript("void 0", true).then(() => page.send("menu:chosen", command))
  }
})
const line: MenuItemConstructorOptions = { type: "separator" }

/** With no household open, what's done with one is there and can't be chosen. */
const build = (shown: ReadonlyArray<Screen>, hidden: ReadonlyArray<Screen>, isOpen: boolean): Menu => {
  const open = (id: Screen, i?: number) =>
    item(screens.find((s) => s.id === id)!.name, `open:${id}`, isOpen, i !== undefined && i < 9 ? `CmdOrCtrl+${i + 1}` : undefined)
  const settings = [item("Settings…", "open:settings", isOpen, "CmdOrCtrl+,"), item("AI Assistants…", "assistants", isOpen)]
  return Menu.buildFromTemplate([
    ...(isMac ? [{ label: app.name, submenu: [
      { role: "about" as const }, line, ...settings, line, { role: "services" as const }, line, { role: "hide" as const }, { role: "hideOthers" as const }, { role: "unhide" as const }, line, { role: "quit" as const }
    ] }] : []),
    { label: "File", submenu: [
      item("Record a Transaction…", "record", isOpen, "CmdOrCtrl+N"), item("Update Balance…", "updateBalance", isOpen, "CmdOrCtrl+Shift+B"), line,
      item("Import Statements…", "import", isOpen, "CmdOrCtrl+I"), line, ...(isMac ? [] : [...settings, line]), { role: isMac ? "close" : "quit" }
    ] },
    { label: "Edit", submenu: [
      item("Find a Transaction…", "find", isOpen, "CmdOrCtrl+F"), line,
      // With a household open the page decides: what was typed in a field, or else the last change. Before that there are only fields.
      ...(isOpen ? [item("Undo", "undo", true, "CmdOrCtrl+Z"), item("Redo", "redo", true, isMac ? "Shift+Cmd+Z" : "CmdOrCtrl+Y")] : [{ role: "undo" as const }, { role: "redo" as const }]), line,
      { role: "cut" }, { role: "copy" }, { role: "paste" }, { role: "selectAll" }
    ] },
    { label: "View", submenu: [
      item("Back", "back", isOpen, isMac ? "Cmd+[" : "Alt+Left"), item("Forward", "forward", isOpen, isMac ? "Cmd+]" : "Alt+Right"), line,
      ...shown.map(open), ...(hidden.length > 0 ? [line, ...hidden.map((id) => open(id))] : []), line,
      // Reloading and the developer's tools are for whoever is building it.
      ...(app.isPackaged ? [] : [{ role: "reload" as const }, { role: "toggleDevTools" as const }, line]),
      { role: "resetZoom" }, { role: "zoomIn" }, { role: "zoomOut" }, line, { role: "togglefullscreen" }
    ] },
    { role: "windowMenu" }
  ])
}

/** The screens the page named, without anything else it may have sent. */
const known = (given: unknown): ReadonlyArray<Screen> => screens.map((s) => s.id).filter((id) => Array.isArray(given) && given.includes(id))
  .toSorted((a, b) => (given as ReadonlyArray<unknown>).indexOf(a) - (given as ReadonlyArray<unknown>).indexOf(b))

export const showMenus = (isOwnPage: (url: string | undefined) => boolean): void => {
  const all = screens.map((s) => s.id)
  Menu.setApplicationMenu(build(all, [], false))
  ipcMain.on("menu:show", (event, given: unknown) => {
    if (!isOwnPage(event.senderFrame?.url)) return
    if (typeof given !== "object" || given === null) return Menu.setApplicationMenu(build(all, [], false))
    const { hidden, shown } = given as { readonly shown?: unknown; readonly hidden?: unknown }
    Menu.setApplicationMenu(build(known(shown), known(hidden), true))
  })
}
