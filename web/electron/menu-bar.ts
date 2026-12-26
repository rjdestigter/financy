import { type BrowserWindow, ipcMain, Menu, type MenuItemConstructorOptions, nativeImage, nativeTheme, type NativeImage, Tray } from "electron"
import type { InMenuBar, MenuBarLine } from "../src/desktop.d.ts"

/* What's safe to spend, in the Mac's menu bar or by the clock elsewhere. The page works it out and hears what's chosen. */

const isMac = process.platform === "darwin"

// 18 by 18, twice as fine on a sharp screen: a banknote, and a triangle that warns.
const drawn = {
  note: (x: number, y: number): boolean => {
    const isEdge = x >= 1 && x < 17 && y >= 4 && y < 14 && !(x >= 2.5 && x < 15.5 && y >= 5.5 && y < 12.5), from = Math.hypot(x - 9, y - 9)
    return isEdge || (from < 2.4 && from >= 1.1) || (Math.abs(y - 9) < 0.7 && (Math.abs(x - 4.4) < 0.7 || Math.abs(x - 13.6) < 0.7))
  },
  warning: (x: number, y: number): boolean => {
    const half = (y - 2) * 0.58, isIn = y >= 2 && y < 16 && Math.abs(x - 9) <= half
    return isIn && !(Math.abs(x - 9) < 0.8 && ((y >= 7 && y < 11.5) || (y >= 12.6 && y < 14.1)))
  }
}

/** Black where the system colours it itself, and otherwise what shows on its bar. */
const iconOf = (isIn: (x: number, y: number) => boolean): NativeImage => {
  const shade = !isMac && nativeTheme.shouldUseDarkColors ? 255 : 0, image = nativeImage.createEmpty()
  for (const scaleFactor of [1, 2]) {
    const side = 18 * scaleFactor, dots = Buffer.alloc(side * side * 4)
    for (let i = 0; i < side * side; i++) {
      // Each dot is as dark as the part of it that's in the picture. Its colour is multiplied by that already.
      const hits = [0.125, 0.375, 0.625, 0.875].flatMap((dy) => [0.125, 0.375, 0.625, 0.875].map((dx) => isIn((i % side + dx) / scaleFactor, (Math.floor(i / side) + dy) / scaleFactor))).filter(Boolean).length
      const alpha = Math.round(hits * 255 / 16), ink = Math.round(shade * alpha / 255)
      dots.set([ink, ink, ink, alpha], i * 4)
    }
    image.addRepresentation({ scaleFactor, width: side, height: side, buffer: nativeImage.createFromBitmap(dots, { width: side, height: side, scaleFactor }).toPNG() })
  }
  image.setTemplateImage(isMac)
  return image
}

const longest = 300, mostLines = 200
const words = (t: unknown): t is string => typeof t === "string" && t.length <= longest
const isLine = (l: unknown): l is MenuBarLine => {
  const { command, isWarning, text } = (l ?? {}) as Partial<Record<keyof MenuBarLine, unknown>>
  return words(text) && words(command) && typeof isWarning === "boolean"
}
/** What the page sent, if it's what it should be. */
const known = (given: unknown): InMenuBar | undefined => {
  const { groups, heading, isWarning, title } = (given ?? {}) as Partial<Record<keyof InMenuBar, unknown>>
  if (!words(title) || !words(heading) || typeof isWarning !== "boolean" || !Array.isArray(groups)) return undefined
  const all = groups as ReadonlyArray<{ readonly name?: unknown; readonly lines?: unknown } | null>
  const isAll = all.every((g) => (g?.name === undefined || words(g.name)) && Array.isArray(g?.lines) && g.lines.length <= mostLines && g.lines.every(isLine))
  return isAll ? given as InMenuBar : undefined
}

export interface MenuBarItem {
  readonly isShown: () => boolean
  readonly clear: () => void
}

/** `bringForward` gives the window, in front and opened again if it was closed. */
export const showInMenuBar = (
  isOwnPage: (url: string | undefined) => boolean, bringForward: () => BrowserWindow
): MenuBarItem => {
  let tray: Tray | undefined, last: InMenuBar | undefined
  const run = (command: string): void => bringForward().webContents.send("menu:chosen", command)
  const menuOf = ({ groups, heading }: InMenuBar): Menu => {
    const line = ({ command, isWarning, text }: MenuBarLine): MenuItemConstructorOptions => (
      { label: `${isWarning ? "⚠ " : ""}${text}`.replaceAll("&", "&&"), click: () => run(command) })
    return Menu.buildFromTemplate([
      { label: heading.replaceAll("&", "&&"), enabled: false },
      ...groups.flatMap(({ lines, name }, i): ReadonlyArray<MenuItemConstructorOptions> => [
        ...(i > 0 ? [{ type: "separator" as const }] : []), ...(name === undefined ? [] : [{ label: name.replaceAll("&", "&&"), enabled: false }]), ...lines.map(line)
      ]),
      { type: "separator" }, { label: "Open Financy", click: () => void bringForward() }
    ])
  }
  const show = (now: InMenuBar | undefined): void => {
    last = now
    if (!now) {
      tray?.destroy()
      tray = undefined
      return
    }
    const icon = iconOf(now.isWarning ? drawn.warning : drawn.note)
    tray ? tray.setImage(icon) : tray = new Tray(icon)
    tray.setToolTip(`${now.heading}: ${now.title}`)
    if (isMac) tray.setTitle(now.title)
    tray.setContextMenu(menuOf(now))
  }
  ipcMain.on("menu-bar:show", (event, given: unknown) => {
    if (isOwnPage(event.senderFrame?.url)) show(known(given))
  })
  nativeTheme.on("updated", () => show(last))
  return { isShown: () => tray !== undefined, clear: () => show(undefined) }
}
