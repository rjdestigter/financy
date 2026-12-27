import { Days } from "../../../shared-kernel/index.ts"
import { bracketsOf, type ProvincialTax, type YearTables } from "./year-tables.ts"

/*
 * 2026. The year's own figures are from the 124th edition of T4127 (tables 8.22 to 8.28, chapter 4). What employers withheld
 * with before and after the July changes in British Columbia, Newfoundland and Labrador and Prince Edward Island is from the
 * 122nd and 123rd editions (tables 8.1 and 8.2). Seniors' amounts are from the year's TD1 forms.
 */

const bc2026: ProvincialTax = {
  brackets: bracketsOf([0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
    [0.056, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205],
    [0, 1_058, 3_878, 5_948, 9_332, 13_331, 23_156]),
  basic: { kind: "fixed", amount: 13_216 },
  reduction: { kind: "lessAsIncomeRises", amount: 690, from: 25_570, to: 44_952, rate: 0.0356 }
}

const nl2026: ProvincialTax = {
  brackets: bracketsOf([0, 44_678, 89_354, 159_528, 223_340, 285_319, 570_638, 1_141_275],
    [0.087, 0.145, 0.158, 0.178, 0.198, 0.208, 0.213, 0.218],
    [0, 2_591, 3_753, 6_943, 11_410, 14_263, 17_117, 22_823]),
  basic: { kind: "fixed", amount: 13_094 }
}

const pe2026: ProvincialTax = {
  brackets: bracketsOf([0, 33_928, 65_820, 106_890, 142_520, 200_000],
    [0.095, 0.1347, 0.166, 0.1762, 0.19, 0.20],
    [0, 1_347, 3_407, 4_497, 6_464, 8_464]),
  basic: { kind: "fixed", amount: 15_000 }
}

export const tables2026: YearTables = {
  year: 2026,
  federal: {
    brackets: bracketsOf([0, 58_523, 117_045, 181_440, 258_482], [0.14, 0.205, 0.26, 0.29, 0.33], [0, 3_804, 10_241, 15_685, 26_024]),
    basicMost: 16_452,
    basicLeast: 14_829,
    employmentAmount: 1_501
  },
  ceiling: 74_600,
  secondCeiling: 85_000,
  exemption: 3_500,
  canada: {
    rate: 0.0595, baseRate: 0.0495, most: 4_230.45, baseMost: 3_519.45, secondRate: 0.04, secondMost: 416, eiRate: 0.0163, eiMost: 1_123.07
  },
  // Retraite Québec's key data for 2026, and Quebec's EI premium from the EI Commission.
  quebec: {
    rate: 0.063, baseRate: 0.053, most: 4_479.30, baseMost: 3_768.30, secondRate: 0.04, secondMost: 416, eiRate: 0.013, eiMost: 895.70
  },
  provinces: {
    AB: {
      brackets: bracketsOf([0, 61_200, 154_259, 185_111, 246_813, 370_220],
        [0.08, 0.10, 0.12, 0.13, 0.14, 0.15],
        [0, 1_224, 4_309, 6_160, 8_628, 12_331]),
      basic: { kind: "fixed", amount: 22_769 },
      supplementalFrom: 0.08 * 61_200
    },
    BC: bc2026,
    MB: {
      brackets: bracketsOf([0, 47_000, 100_000],
        [0.108, 0.1275, 0.174],
        [0, 917, 5_567]),
      basic: { kind: "phasedOut", amount: 15_780, from: 200_000, to: 400_000 }
    },
    NB: {
      brackets: bracketsOf([0, 52_333, 104_666, 193_861],
        [0.094, 0.14, 0.16, 0.195],
        [0, 2_407, 4_501, 11_286]),
      basic: { kind: "fixed", amount: 13_664 }
    },
    NL: nl2026,
    NS: {
      brackets: bracketsOf([0, 30_995, 61_991, 97_417, 157_124],
        [0.0879, 0.1495, 0.1667, 0.175, 0.21],
        [0, 1_909, 2_976, 3_784, 9_283]),
      basic: { kind: "fixed", amount: 11_932 }
    },
    NT: {
      brackets: bracketsOf([0, 53_003, 106_009, 172_346],
        [0.059, 0.086, 0.122, 0.1405],
        [0, 1_431, 5_247, 8_436]),
      basic: { kind: "fixed", amount: 18_198 }
    },
    NU: {
      brackets: bracketsOf([0, 55_801, 111_602, 181_439],
        [0.04, 0.07, 0.09, 0.115],
        [0, 1_674, 3_906, 8_442]),
      basic: { kind: "fixed", amount: 19_659 }
    },
    ON: {
      brackets: bracketsOf([0, 53_891, 107_785, 150_000, 220_000],
        [0.0505, 0.0915, 0.1116, 0.1216, 0.1316],
        [0, 2_210, 4_376, 5_876, 8_076]),
      basic: { kind: "fixed", amount: 12_989 },
      surtax: [{ over: 5_818, rate: 0.20 }, { over: 7_446, rate: 0.36 }],
      hasHealthPremium: true,
      reduction: { kind: "twiceLessTax", amount: 300 }
    },
    PE: pe2026,
    SK: {
      brackets: bracketsOf([0, 54_532, 155_805],
        [0.105, 0.125, 0.145],
        [0, 1_091, 4_207]),
      basic: { kind: "fixed", amount: 20_381 }
    },
    YT: {
      brackets: bracketsOf([0, 58_523, 117_045, 181_440, 500_000],
        [0.064, 0.09, 0.109, 0.128, 0.15],
        [0, 1_522, 3_745, 7_193, 18_193]),
      basic: { kind: "federal" },
      employmentAmount: 1_501
    }
  },
  seniors: {
    federal: { age: 9_208, cutAbove: 46_432, pension: 2_000 },
    provinces: {
      AB: { age: 6_345, cutAbove: 47_234, pension: 1_753 },
      BC: { age: 5_927, cutAbove: 44_119, pension: 1_000 },
      MB: { age: 3_728, cutAbove: 27_749, pension: 1_000 },
      NB: { age: 6_158, cutAbove: 45_844, pension: 1_000 },
      NL: { age: 7_142, cutAbove: 39_138, pension: 1_000 },
      NS: { age: 5_826, cutAbove: 30_828, pension: 1_173 },
      NT: { age: 8_902, cutAbove: 46_432, pension: 1_000 },
      NU: { age: 12_550, cutAbove: 46_432, pension: 2_000 },
      ON: { age: 6_342, cutAbove: 47_210, pension: 1_796 },
      PE: { age: 6_510, cutAbove: 36_600, pension: 1_000 },
      SK: { age: 5_901, cutAbove: 43_927, pension: 1_000, supplementary: 2_569 },
      YT: { age: 9_208, cutAbove: 46_432, pension: 2_000 }
    }
  },
  withheld: [
    {
      from: Days.day(2026, 1, 1),
      provinces: {
        BC: {
          ...bc2026,
          brackets: bracketsOf([0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
            [0.0506, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205],
            [0, 1_330, 4_150, 6_220, 9_604, 13_603, 23_428]),
          reduction: { kind: "lessAsIncomeRises", amount: 575, from: 25_570, to: 41_722, rate: 0.0356 }
        },
        NL: { ...nl2026, basic: { kind: "fixed", amount: 11_188 } },
        // Its top bracket starts at $142,250, as the January edition first had it. That was corrected to $142,520 in May, but
        // the CRA's calculator still withholds with it for pay before July.
        PE: {
          ...pe2026,
          brackets: bracketsOf([0, 33_928, 65_820, 106_890, 142_250], [0.095, 0.1347, 0.166, 0.1762, 0.19], [0, 1_347, 3_407, 4_497, 6_460])
        }
      }
    },
    {
      from: Days.day(2026, 7, 1),
      provinces: {
        BC: {
          ...bc2026,
          brackets: bracketsOf([0, 50_363, 100_728, 115_648, 140_430, 190_405, 265_545],
            [0.0614, 0.077, 0.105, 0.1229, 0.147, 0.168, 0.205],
            [0, 786, 3_606, 5_676, 9_061, 13_059, 22_884]),
          reduction: { kind: "lessAsIncomeRises", amount: 805, from: 25_570, to: 44_952, rate: 0.0356 }
        },
        NL: { ...nl2026, basic: { kind: "fixed", amount: 15_000 } },
        PE: {
          ...pe2026,
          brackets: bracketsOf([0, 33_928, 65_820, 106_890, 142_520, 200_000],
            [0.095, 0.1347, 0.166, 0.1762, 0.19, 0.21],
            [0, 1_347, 3_407, 4_497, 6_464, 10_464])
        }
      }
    }
  ]
}
