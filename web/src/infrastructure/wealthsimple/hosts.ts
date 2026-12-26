/* Wealthsimple's own addresses: the only ones that anything about a sign-in is sent to. */

/** `https`, at wealthsimple.com or a name of its own under it. Redirects and the sign-in page's script included. */
export const isWealthsimple = (address: string): boolean => {
  const url = URL.canParse(address) ? new URL(address) : undefined
  return url?.protocol === "https:" && (url.hostname === "wealthsimple.com" || url.hostname.endsWith(".wealthsimple.com"))
}

/** The script of Wealthsimple's web app that its sign-in page names. Undefined when it's kept anywhere else. */
export const appScript = (html: string, page: string): string | undefined => {
  const named = /<script[^>]*src="([^"]+\/app-[a-f0-9]+\.js)"/.exec(html)?.[1]
  const address = named !== undefined && URL.canParse(named, page) ? new URL(named, page).href : undefined
  return address !== undefined && isWealthsimple(address) ? address : undefined
}
