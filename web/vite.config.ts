import react from "@vitejs/plugin-react"
import { defineConfig, type Plugin } from "vite"

/** The built app talks to nobody: scripts, styles and requests only from where the page itself came. */
const policy = [
  "default-src 'none'", "script-src 'self'", "style-src 'self' 'unsafe-inline'", "img-src 'self' data: blob:",
  "connect-src 'self'", "base-uri 'none'", "form-action 'none'"
].join("; ")

const contentPolicy: Plugin = {
  name: "financy-content-policy",
  apply: "build",
  transformIndexHtml: () => [
    { tag: "meta", attrs: { "http-equiv": "Content-Security-Policy", content: policy }, injectTo: "head-prepend" }
  ]
}

export default defineConfig({ base: "./", plugins: [react(), contentPolicy], build: { outDir: "dist/web", emptyOutDir: true } })
