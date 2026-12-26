import { contextBridge, ipcRenderer } from "electron"
import type { Desktop } from "../src/desktop.d.ts"

/** The only door between the page and the computer: four things to do with the household's own folder. */
const desktop: Desktop = {
  folder: {
    read: (name) => ipcRenderer.invoke("folder:read", name),
    list: () => ipcRenderer.invoke("folder:list"),
    replace: (files) => ipcRenderer.invoke("folder:replace", files),
    create: (name, text) => ipcRenderer.invoke("folder:create", name, text)
  },
  beforeClosing: (work) => {
    ipcRenderer.on("closing", () => void work().then((isSaved) => ipcRenderer.send("closed", isSaved), () => ipcRenderer.send("closed", false)))
  }
}

contextBridge.exposeInMainWorld("financyDesktop", desktop)
