/* Settings is in groups, each with its sections. Every one is listed here once, so a link from anywhere lands on it. */

export const settingsGroups = [
  { id: "accounts", name: "Accounts" }, { id: "alerts", name: "Alerts and forecast" }, { id: "categories", name: "Categories" },
  { id: "whereYouLive", name: "Where you live" }, { id: "assistants", name: "AI assistants" },
  { id: "privacy", name: "Privacy and data" }, { id: "look", name: "Look and feel" }, { id: "about", name: "About Financy" }
] as const satisfies ReadonlyArray<{ readonly id: string; readonly name: string }>
export type SettingsGroup = (typeof settingsGroups)[number]["id"]

export const settingsPlaces = [
  { id: "accounts", group: "accounts", name: "Accounts" }, { id: "wealthsimple", group: "accounts", name: "Wealthsimple" },
  { id: "lowBalances", group: "alerts", name: "Low-balance alerts" }, { id: "howFarAhead", group: "alerts", name: "How far ahead" },
  { id: "categories", group: "categories", name: "Categories" },
  { id: "province", group: "whereYouLive", name: "Province" }, { id: "holidays", group: "whereYouLive", name: "Holidays" },
  { id: "connectAssistant", group: "assistants", name: "Connect an assistant" }, { id: "assistantSwitches", group: "assistants", name: "What your assistant may do" },
  { id: "assistantHistory", group: "assistants", name: "What assistants have done" },
  { id: "whoCanSee", group: "privacy", name: "Who can see your data" }, { id: "dataFile", group: "privacy", name: "Where it's kept" }, { id: "copies", group: "privacy", name: "Take a copy out" },
  { id: "startOver", group: "privacy", name: "Start over" },
  { id: "appearance", group: "look", name: "Appearance" }, { id: "menuBar", group: "look", name: "Menu bar" }, { id: "sidebar", group: "look", name: "Sidebar" },
  { id: "about", group: "about", name: "About Financy" }
] as const satisfies ReadonlyArray<{ readonly id: string; readonly group: SettingsGroup; readonly name: string }>
export type SettingsPlace = (typeof settingsPlaces)[number]["id"]

export const placeNamed = (id: SettingsPlace) => settingsPlaces.find((p) => p.id === id)!
export const groupNamed = (id: SettingsGroup) => settingsGroups.find((g) => g.id === id)!
export const placesIn = (group: SettingsGroup) => settingsPlaces.filter((p) => p.group === group)
/** The group's own heading and line stand for a section that's named as its group is. */
export const sharesHeading = (id: SettingsPlace): boolean => placeNamed(id).name === groupNamed(placeNamed(id).group).name

/** How to say where it is: "Settings › Accounts › Wealthsimple". */
export const pathTo = (id: SettingsPlace): string =>
  ["Settings", groupNamed(placeNamed(id).group).name, ...(sharesHeading(id) ? [] : [placeNamed(id).name])].join(" › ")

/** Everywhere in the app that opens Settings on something in particular, and what it opens. */
export const linksToSettings = {
  /** Before there's an account. */
  firstAccount: "accounts",
  /** An interest or growth line in the forecast, which opens its account. */
  accountRate: "accounts",
  planAccounts: "accounts",
  connectWealthsimple: "wealthsimple",
  /** What a trade that's checked leaves in an account. */
  tradeAlerts: "lowBalances",
  editCategories: "categories",
  /** The notice that a province's own tax isn't built. */
  provinceRules: "province",
  mortgageAssistant: "connectAssistant",
  assistantsMenu: "connectAssistant",
  /** Back from the privacy page, to the line that opened it. */
  privacyBack: "whoCanSee"
} as const satisfies Readonly<Record<string, SettingsPlace>>
export type LinkToSettings = keyof typeof linksToSettings

/** The group that was open last on this computer, or the first. */
export const groupFrom = (kept: string | undefined): SettingsGroup => settingsGroups.find((g) => g.id === kept)?.id ?? settingsGroups[0].id
