const isTypedIn = (e: Element | null): boolean => e instanceof HTMLTextAreaElement || (e instanceof HTMLInputElement && !["checkbox", "radio"].includes(e.type))

/** Someone is in the middle of something: a sheet is open, or a field is being typed in. */
export const isBusy = (): boolean => document.querySelector("[role=dialog], [role=alertdialog]") !== null || isTypedIn(document.activeElement)
