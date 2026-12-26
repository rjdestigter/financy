import { Schema } from "effect"

export const Province = Schema.Literals(["AB", "BC", "MB", "NB", "NL", "NT", "NS", "NU", "ON", "PE", "QC", "SK", "YT"])
export type Province = typeof Province.Type

export const provinceNames: Readonly<Record<Province, string>> = {
  AB: "Alberta",
  BC: "British Columbia",
  MB: "Manitoba",
  NB: "New Brunswick",
  NL: "Newfoundland and Labrador",
  NT: "Northwest Territories",
  NS: "Nova Scotia",
  NU: "Nunavut",
  ON: "Ontario",
  PE: "Prince Edward Island",
  QC: "Quebec",
  SK: "Saskatchewan",
  YT: "Yukon"
}

/** As it reads after "in": "the Northwest Territories". */
export const nameInASentence = (p: Province): string =>
  p === "NT" ? "the Northwest Territories" : provinceNames[p]

const zones: Readonly<Record<string, Province>> = {
  "America/St_Johns": "NL",
  "America/Goose_Bay": "NL",
  "America/Halifax": "NS",
  "America/Glace_Bay": "NS",
  "America/Moncton": "NB",
  "America/Blanc-Sablon": "QC",
  "America/Montreal": "QC",
  "America/Toronto": "ON",
  "America/Nipigon": "ON",
  "America/Thunder_Bay": "ON",
  "America/Atikokan": "ON",
  "America/Rainy_River": "ON",
  "America/Winnipeg": "MB",
  "America/Regina": "SK",
  "America/Swift_Current": "SK",
  "America/Edmonton": "AB",
  "America/Vancouver": "BC",
  "America/Dawson_Creek": "BC",
  "America/Fort_Nelson": "BC",
  "America/Creston": "BC",
  "America/Whitehorse": "YT",
  "America/Dawson": "YT",
  "America/Yellowknife": "NT",
  "America/Inuvik": "NT",
  "America/Iqaluit": "NU",
  "America/Pangnirtung": "NU",
  "America/Rankin_Inlet": "NU",
  "America/Resolute": "NU",
  "America/Cambridge_Bay": "NU"
}

/** A first guess at the province. A zone shared by two goes to the larger; none for a zone outside Canada. */
export const guessProvince = (timeZone: string): Province | undefined => zones[timeZone]
