import { contextBridge, ipcRenderer } from "electron"
import type { Desktop } from "../src/desktop.d.ts"

/** The only door between the page and the computer: what to do with the household's own folder, the bank files in Downloads, the menus, and closing. */
const desktop: Desktop = {
  folder: {
    read: (name) => ipcRenderer.invoke("folder:read", name),
    list: () => ipcRenderer.invoke("folder:list"),
    replace: (files) => ipcRenderer.invoke("folder:replace", files),
    create: (name, text) => ipcRenderer.invoke("folder:create", name, text)
  },
  downloads: {
    list: () => ipcRenderer.invoke("downloads:list"),
    read: (seen) => ipcRenderer.invoke("downloads:read", seen)
  },
  menu: {
    show: (screens) => ipcRenderer.send("menu:show", screens),
    onChosen: (run) => {
      const chosen = (_: unknown, command: string) => run(command)
      ipcRenderer.on("menu:chosen", chosen)
      return () => ipcRenderer.off("menu:chosen", chosen)
    }
  },
  beforeClosing: (work) => {
    ipcRenderer.on("closing", () => void work().then((isSaved) => ipcRenderer.send("closed", isSaved), () => ipcRenderer.send("closed", false)))
  }
}

contextBridge.exposeInMainWorld("financyDesktop", desktop)
