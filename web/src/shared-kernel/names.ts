/** How names are compared: letters, digits, % and points, in lower case, with one space for anything else. */
export const nameKey = (text: string): string => text.toLowerCase().replace(/[^\p{L}\p{N}\p{M}%.]+/gu, " ").trim()
