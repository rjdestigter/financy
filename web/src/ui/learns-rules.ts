import type { Services } from "./services.ts"

/* Whether picking a category for a payee makes a rule. It's a choice for this computer, so it's kept outside the household. */

type Preferences = Services["preferences"]
export const learnsRules = (preferences: Preferences): boolean => preferences.read("learnRules") !== "off"
export const setLearnsRules = (preferences: Preferences, isOn: boolean): void => preferences.write("learnRules", isOn ? "on" : "off")
