import { contextBridge, ipcRenderer } from "electron"
import type { Desktop } from "../src/desktop.d.ts"

/** The only door between the page and the computer: three things to do with the household's own folder. */
const desktop: Desktop = {
  folder: {
    read: (name) => ipcRenderer.invoke("folder:read", name),
    replace: (name, text) => ipcRenderer.invoke("folder:replace", name, text),
    create: (name, text) => ipcRenderer.invoke("folder:create", name, text)
  },
  beforeClosing: (work) => {
    ipcRenderer.on("closing", () => void work().finally(() => ipcRenderer.send("closed")))
  }
}

contextBridge.exposeInMainWorld("financyDesktop", desktop)
