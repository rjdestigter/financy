/*
 * What's asked of Wealthsimple's GraphQL, which its own web app uses. It isn't published and can change without notice. All of
 * these only read.
 */

const money = "{ amount cents currency }"
const page = "pageInfo { hasNextPage endCursor }"

export interface Query {
  readonly name: string
  readonly text: string
  /** Where its pages are in the answer. */
  readonly path: ReadonlyArray<string>
}

export const accountsQuery: Query = {
  name: "FetchAllAccountFinancials", path: ["identity", "accounts"],
  text: `query FetchAllAccountFinancials($identityId: ID!, $pageSize: Int, $cursor: String) {
  identity(id: $identityId) {
    id
    accounts(filter: {}, first: $pageSize, after: $cursor) {
      ${page}
      edges { node {
        id type unifiedAccountType nickname currency status accountOwnerConfiguration
        custodianAccounts { id branch status }
        financials { currentCombined { id netLiquidationValue ${money} netDeposits ${money} } }
      } }
    }
  }
}`
}

export const feedQuery: Query = {
  name: "FetchActivityFeedItems", path: ["activityFeedItems"],
  text: `query FetchActivityFeedItems($first: Int, $cursor: Cursor, $condition: ActivityCondition, $orderBy: [ActivitiesOrderBy!]) {
  activityFeedItems(first: $first, after: $cursor, condition: $condition, orderBy: $orderBy) {
    ${page}
    edges { node {
      canonicalId externalCanonicalId accountId opposingAccountId type subType status amount amountSign currency occurredAt assetSymbol
      spendMerchant billPayCompanyName eTransferName counterPartyName p2pHandle aftOriginatorName institutionName
    } }
  }
}`
}

export const historyQuery: Query = {
  name: "FetchAccountHistoricalFinancials", path: ["account", "financials", "historicalDaily"],
  text: `query FetchAccountHistoricalFinancials($id: ID!, $currency: Currency!, $startDate: Date, $resolution: DateResolution!, $first: Int, $cursor: String) {
  account(id: $id) {
    id
    financials {
      historicalDaily(currency: $currency, startDate: $startDate, resolution: $resolution, first: $first, after: $cursor) {
        ${page}
        edges { node { date netLiquidationValueV2 ${money} netDepositsV2 ${money} } }
      }
    }
  }
}`
}

export const holdingsQuery: Query = {
  name: "FetchIdentityPositions", path: ["identity", "financials", "current", "positions"],
  text: `query FetchIdentityPositions($identityId: ID!, $currency: Currency!, $first: Int, $cursor: String, $accountIds: [ID!], $includeSecurity: Boolean = false) {
  identity(id: $identityId) {
    id
    financials(filter: { accounts: $accountIds }) {
      current(currency: $currency) {
        id
        positions(first: $first, after: $cursor) {
          ${page}
          edges { node {
            id quantity percentageOfAccount totalValue { amount currency } bookValue { amount currency }
            security { id ... on Security @include(if: $includeSecurity) { currency securityType stock { symbol name } } }
          } }
        }
      }
    }
  }
}`
}
