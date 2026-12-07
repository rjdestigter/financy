// The two GraphQL queries the sync sends, copied as-is from ws-api (github.com/gboudreau/ws-api-python, GPL-3),
// which mirrors what Wealthsimple's own web app sends. Both only read.

enum WealthsimpleQueries {
    static let fetchAllAccountFinancials = #"""
query FetchAllAccountFinancials($identityId: ID!, $startDate: Date, $pageSize: Int = 25, $cursor: String) {
  identity(id: $identityId) {
    id
    ...AllAccountFinancials
    __typename
  }
}

fragment AllAccountFinancials on Identity {
  accounts(filter: {}, first: $pageSize, after: $cursor) {
    pageInfo {
      hasNextPage
      endCursor
      __typename
    }
    edges {
      cursor
      node {
        ...AccountWithFinancials
        __typename
      }
      __typename
    }
    __typename
  }
  __typename
}

fragment AccountWithFinancials on Account {
  ...AccountWithLink
  ...AccountFinancials
  __typename
}

fragment AccountWithLink on Account {
  ...Account
  linkedAccount {
    ...Account
    __typename
  }
  __typename
}

fragment Account on Account {
  ...AccountCore
  custodianAccounts {
    ...CustodianAccount
    __typename
  }
  __typename
}

fragment AccountCore on Account {
  id
  archivedAt
  branch
  closedAt
  createdAt
  cacheExpiredAt
  currency
  requiredIdentityVerification
  unifiedAccountType
  supportedCurrencies
  nickname
  status
  accountOwnerConfiguration
  accountFeatures {
    ...AccountFeature
    __typename
  }
  accountOwners {
    ...AccountOwner
    __typename
  }
  type
  __typename
}

fragment AccountFeature on AccountFeature {
  name
  enabled
  __typename
}

fragment AccountOwner on AccountOwner {
  accountId
  identityId
  accountNickname
  clientCanonicalId
  accountOpeningAgreementsSigned
  name
  email
  ownershipType
  activeInvitation {
    ...AccountOwnerInvitation
    __typename
  }
  sentInvitations {
    ...AccountOwnerInvitation
    __typename
  }
  __typename
}

fragment AccountOwnerInvitation on AccountOwnerInvitation {
  id
  createdAt
  inviteeName
  inviteeEmail
  inviterName
  inviterEmail
  updatedAt
  sentAt
  status
  __typename
}

fragment CustodianAccount on CustodianAccount {
  id
  branch
  custodian
  status
  updatedAt
  __typename
}

fragment AccountFinancials on Account {
  id
  custodianAccounts {
    id
    branch
    financials {
      current {
        ...CustodianAccountCurrentFinancialValues
        __typename
      }
      __typename
    }
    __typename
  }
  financials {
    currentCombined {
      id
      ...AccountCurrentFinancials
      __typename
    }
    __typename
  }
  __typename
}

fragment CustodianAccountCurrentFinancialValues on CustodianAccountCurrentFinancialValues {
  deposits {
    ...Money
    __typename
  }
  earnings {
    ...Money
    __typename
  }
  netDeposits {
    ...Money
    __typename
  }
  netLiquidationValue {
    ...Money
    __typename
  }
  withdrawals {
    ...Money
    __typename
  }
  __typename
}

fragment Money on Money {
  amount
  cents
  currency
  __typename
}

fragment AccountCurrentFinancials on AccountCurrentFinancials {
  id
  netLiquidationValue {
    ...Money
    __typename
  }
  netDeposits {
    ...Money
    __typename
  }
  simpleReturns(referenceDate: $startDate) {
    ...SimpleReturns
    __typename
  }
  totalDeposits {
    ...Money
    __typename
  }
  totalWithdrawals {
    ...Money
    __typename
  }
  __typename
}

fragment SimpleReturns on SimpleReturns {
  amount {
    ...Money
    __typename
  }
  asOf
  rate
  referenceDate
  __typename
}
"""#

    static let fetchActivityFeedItems = #"""
query FetchActivityFeedItems($first: Int, $cursor: Cursor, $condition: ActivityCondition, $orderBy: [ActivitiesOrderBy!] = OCCURRED_AT_DESC, $accountScope: AccountScope = OWN) {
  activityFeedItems(
    first: $first
    after: $cursor
    condition: $condition
    orderBy: $orderBy
    accountScope: $accountScope
  ) {
    edges {
      node {
        ...Activity
        __typename
      }
      __typename
    }
    pageInfo {
      hasNextPage
      endCursor
      __typename
    }
    __typename
  }
}

fragment Activity on ActivityFeedItem {
  accountId
  aftOriginatorName
  aftTransactionCategory
  aftTransactionType
  amount
  amountSign
  assetQuantity
  assetSymbol
  canonicalId
  currency
  eTransferEmail
  eTransferName
  externalCanonicalId
  groupId
  identityId
  institutionName
  occurredAt
  p2pHandle
  p2pMessage
  spendMerchant
  securityId
  billPayCompanyName
  billPayPayeeNickname
  redactedExternalAccountNumber
  opposingAccountId
  status
  subType
  type
  strikePrice
  contractType
  expiryDate
  chequeNumber
  provisionalCreditAmount
  primaryBlocker
  interestRate
  frequency
  counterAssetSymbol
  rewardProgram
  counterPartyCurrency
  counterPartyCurrencyAmount
  counterPartyName
  fxRate
  fees
  reference
  transferReason
  transferType
  optionStrategy
  rejectionReason
  resolvable
  withholdingTaxAmount
  announcementDate
  recordDate
  payableDate
  grossDividendRate
  unifiedStatus
  estimatedCompletionDate
  realizedPnl
  settlementIndicator
  __typename
}
"""#

    static let fetchAccountHistoricalFinancials = #"""
query FetchAccountHistoricalFinancials($id: ID!, $currency: Currency!, $startDate: Date, $resolution: DateResolution!, $endDate: Date, $first: Int, $cursor: String) {
          account(id: $id) {
            id
            financials {
              historicalDaily(
                currency: $currency
                startDate: $startDate
                resolution: $resolution
                endDate: $endDate
                first: $first
                after: $cursor
              ) {
                edges {
                  node {
                    ...AccountHistoricalFinancials
                    __typename
                  }
                  __typename
                }
                pageInfo {
                  hasNextPage
                  endCursor
                  __typename
                }
                __typename
              }
              __typename
            }
            __typename
          }
        }

        fragment AccountHistoricalFinancials on AccountHistoricalDailyFinancials {
          date
          netLiquidationValueV2 {
            ...Money
            __typename
          }
          netDepositsV2 {
            ...Money
            __typename
          }
          __typename
        }

        fragment Money on Money {
          amount
          cents
          currency
          __typename
        }
"""#

    static let fetchIdentityPositions = #"""
query FetchIdentityPositions($identityId: ID!, $currency: Currency!, $first: Int, $cursor: String, $accountIds: [ID!], $aggregated: Boolean, $currencyOverride: CurrencyOverride, $sort: PositionSort, $sortDirection: PositionSortDirection, $filter: PositionFilter, $since: PointInTime, $includeSecurity: Boolean = false, $includeAccountData: Boolean = false, $includeOneDayReturnsBaseline: Boolean = false) {
  identity(id: $identityId) {
    id
    financials(filter: {accounts: $accountIds}) {
      current(currency: $currency) {
        id
        positions(
          first: $first
          after: $cursor
          aggregated: $aggregated
          filter: $filter
          sort: $sort
          sortDirection: $sortDirection
        ) {
          edges {
            node {
              ...PositionV2
              __typename
            }
            __typename
          }
          pageInfo {
            hasNextPage
            endCursor
            __typename
          }
          totalCount
          status
          hasOptionsPosition
          hasCryptoPositionsOnly
          securityTypes
          securityCurrencies
          __typename
        }
        __typename
      }
      __typename
    }
    __typename
  }
}

fragment SecuritySummary on Security {
  ...SecuritySummaryDetails
  stock {
    ...StockSummary
    __typename
  }
  quoteV2(currency: null) {
    ...SecurityQuoteV2
    __typename
  }
  optionDetails {
    ...OptionSummary
    __typename
  }
  __typename
}

fragment SecuritySummaryDetails on Security {
  id
  currency
  inactiveDate
  status
  wsTradeEligible
  equityTradingSessionType
  securityType
  active
  securityGroups {
    id
    name
    __typename
  }
  features
  logoUrl
  __typename
}

fragment StockSummary on Stock {
  name
  symbol
  primaryMic
  primaryExchange
  __typename
}

fragment StreamedSecurityQuoteV2 on UnifiedQuote {
  __typename
  securityId
  ask
  bid
  currency
  price
  sessionPrice
  quotedAsOf
  ... on EquityQuote {
    marketStatus
    askSize
    bidSize
    close
    high
    last
    lastSize
    low
    open
    mid
    volume: vol
    referenceClose
    __typename
  }
  ... on OptionQuote {
    marketStatus
    askSize
    bidSize
    close
    high
    last
    lastSize
    low
    open
    mid
    volume: vol
    breakEven
    inTheMoney
    liquidityStatus
    openInterest
    underlyingSpot
    __typename
  }
}

fragment SecurityQuoteV2 on UnifiedQuote {
  ...StreamedSecurityQuoteV2
  previousBaseline
  __typename
}

fragment OptionSummary on Option {
  underlyingSecurity {
    ...UnderlyingSecuritySummary
    __typename
  }
  maturity
  osiSymbol
  expiryDate
  multiplier
  optionType
  strikePrice
  __typename
}

fragment UnderlyingSecuritySummary on Security {
  id
  stock {
    name
    primaryExchange
    primaryMic
    symbol
    __typename
  }
  __typename
}

fragment PositionLeg on PositionLeg {
  security {
    id
    ...SecuritySummary @include(if: $includeSecurity)
    __typename
  }
  quantity
  positionDirection
  bookValue {
    amount
    currency
    __typename
  }
  totalValue(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  averagePrice {
    amount
    currency
    __typename
  }
  percentageOfAccount
  unrealizedReturns(since: $since) {
    amount
    currency
    __typename
  }
  marketAveragePrice: averagePrice(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  marketBookValue: bookValue(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  marketUnrealizedReturns: unrealizedReturns(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  oneDayReturnsBaselineV2(currencyOverride: $currencyOverride) @include(if: $includeOneDayReturnsBaseline) {
    baseline {
      currency
      amount
      __typename
    }
    useDailyPriceChange
    __typename
  }
  __typename
}

fragment PositionV2 on PositionV2 {
  id
  quantity
  accounts @include(if: $includeAccountData) {
    id
    __typename
  }
  percentageOfAccount
  positionDirection
  bookValue {
    amount
    currency
    __typename
  }
  averagePrice {
    amount
    currency
    __typename
  }
  marketAveragePrice: averagePrice(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  marketBookValue: bookValue(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  totalValue(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  unrealizedReturns(since: $since) {
    amount
    currency
    __typename
  }
  marketUnrealizedReturns: unrealizedReturns(currencyOverride: $currencyOverride) {
    amount
    currency
    __typename
  }
  security {
    id
    ...SecuritySummary @include(if: $includeSecurity)
    __typename
  }
  oneDayReturnsBaselineV2(currencyOverride: $currencyOverride) @include(if: $includeOneDayReturnsBaseline) {
    baseline {
      currency
      amount
      __typename
    }
    useDailyPriceChange
    __typename
  }
  strategyType
  legs {
    ...PositionLeg
    __typename
  }
  __typename
}
"""#

}
