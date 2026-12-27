import { bracketsOf, type YearTables } from "./year-tables.ts"

/*
 * 2027, from T4127's edition for January 2027.
 *
 * Seniors' amounts: the federal ones are the CRA's. The TD1 forms with those of the provinces and territories weren't out yet,
 * so theirs are estimates: 2026's, indexed by each one's own 2027 factor. Replace them once the forms are published.
 */
export const tables2027: YearTables = {
  year: 2027,
  federal: {
    brackets: bracketsOf([0, 60_044, 120_088, 186_157, 265_203], [0.14, 0.205, 0.26, 0.29, 0.33], [0, 3_903, 10_508, 16_092, 26_701]),
    basicMost: 16_879,
    basicLeast: 15_214,
    employmentAmount: 1_540
  },
  ceiling: 76_700,
  secondCeiling: 87_400,
  exemption: 3_500,
  canada: {
    rate: 0.0575, baseRate: 0.0475, most: 4_209, baseMost: 3_477, secondRate: 0.04, secondMost: 428, eiRate: 0.0164, eiMost: 1_161.12
  },
  // Retraite Québec's key data for 2027, and Quebec's EI premium from the EI Commission.
  quebec: {
    rate: 0.063, baseRate: 0.053, most: 4_611.60, baseMost: 3_879.60, secondRate: 0.04, secondMost: 428, eiRate: 0.0129, eiMost: 913.32
  },
  provinces: {
    AB: {
      brackets: bracketsOf([0, 62_424, 157_344, 188_813, 251_750, 377_625],
        [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
        [0, 1_248, 4_395, 6_283, 8_801, 12_577]),
      basic: { kind: "fixed", amount: 23_225 },
      supplementalFrom: 4_993.92
    },
    BC: {
      brackets: bracketsOf([0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
        [0.056, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205],
        [0, 1_058, 3_878, 5_948, 9_332, 13_331, 23_156]),
      basic: { kind: "fixed", amount: 13_216 },
      reduction: { kind: "lessAsIncomeRises", amount: 690, from: 25_570, to: 44_952, rate: 0.0356 }
    },
    MB: {
      brackets: bracketsOf([0, 47_000, 100_000],
        [0.108, 0.1275, 0.174],
        [0, 917, 5_567]),
      basic: { kind: "phasedOut", amount: 15_780, from: 200_000, to: 400_000 }
    },
    NB: {
      brackets: bracketsOf([0, 53_693, 107_388, 198_902],
        [0.094, 0.14, 0.16, 0.195],
        [0, 2_470, 4_618, 11_579]),
      basic: { kind: "fixed", amount: 14_019 }
    },
    NL: {
      brackets: bracketsOf([0, 46_152, 92_303, 164_792, 230_710, 294_734, 589_469, 1_178_938],
        [0.087, 0.145, 0.158, 0.178, 0.198, 0.208, 0.213, 0.218],
        [0, 2_677, 3_877, 7_173, 11_787, 14_734, 17_681, 23_576]),
      basic: { kind: "fixed", amount: 15_495 }
    },
    NS: {
      brackets: bracketsOf([0, 32_080, 64_160, 100_827, 162_624],
        [0.0879, 0.1495, 0.1667, 0.175, 0.21],
        [0, 1_976, 3_080, 3_917, 9_608]),
      basic: { kind: "fixed", amount: 12_350 }
    },
    NT: {
      brackets: bracketsOf([0, 54_381, 108_765, 176_827],
        [0.059, 0.086, 0.122, 0.1405],
        [0, 1_468, 5_384, 8_655]),
      basic: { kind: "fixed", amount: 18_672 }
    },
    NU: {
      brackets: bracketsOf([0, 57_252, 114_503, 186_156],
        [0.04, 0.07, 0.09, 0.115],
        [0, 1_718, 4_008, 8_662]),
      basic: { kind: "fixed", amount: 20_170 }
    },
    ON: {
      brackets: bracketsOf([0, 55_023, 110_049, 150_000, 220_000],
        [0.0505, 0.0915, 0.1116, 0.1216, 0.1316],
        [0, 2_256, 4_468, 5_968, 8_168]),
      basic: { kind: "fixed", amount: 13_261 },
      surtax: [{ over: 5_940, rate: 0.20 }, { over: 7_603, rate: 0.36 }],
      hasHealthPremium: true,
      reduction: { kind: "twiceLessTax", amount: 306 }
    },
    PE: {
      brackets: bracketsOf([0, 33_928, 65_820, 106_890, 142_520, 200_000],
        [0.095, 0.1347, 0.166, 0.1762, 0.19, 0.20],
        [0, 1_347, 3_407, 4_497, 6_464, 8_464]),
      basic: { kind: "fixed", amount: 15_000 }
    },
    SK: {
      brackets: bracketsOf([0, 55_950, 159_856],
        [0.105, 0.125, 0.145],
        [0, 1_119, 4_316]),
      basic: { kind: "fixed", amount: 21_411 }
    },
    YT: {
      brackets: bracketsOf([0, 60_044, 120_088, 186_157, 500_000],
        [0.064, 0.09, 0.109, 0.128, 0.15],
        [0, 1_561, 3_843, 7_380, 18_380]),
      basic: { kind: "federal" },
      employmentAmount: 1_540
    }
  },
  seniors: {
    federal: { age: 9_448, cutAbove: 47_639, pension: 2_000 },
    provinces: {
      AB: { age: 6_472, cutAbove: 48_179, pension: 1_788 },
      BC: { age: 5_927, cutAbove: 44_119, pension: 1_000 },
      MB: { age: 3_728, cutAbove: 27_749, pension: 1_000 },
      NB: { age: 6_318, cutAbove: 47_036, pension: 1_000 },
      NL: { age: 7_378, cutAbove: 40_429, pension: 1_000 },
      NS: { age: 6_030, cutAbove: 31_907, pension: 1_173 },
      NT: { age: 9_133, cutAbove: 47_639, pension: 1_000 },
      NU: { age: 12_876, cutAbove: 47_639, pension: 2_000 },
      ON: { age: 6_475, cutAbove: 48_202, pension: 1_834 },
      PE: { age: 6_510, cutAbove: 36_600, pension: 1_000 },
      SK: { age: 6_054, cutAbove: 45_069, pension: 1_000, supplementary: 2_636 },
      YT: { age: 9_448, cutAbove: 47_639, pension: 2_000 }
    }
  },
  withheld: []
}
