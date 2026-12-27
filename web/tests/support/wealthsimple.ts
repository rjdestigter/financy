/*
 * What stands in for Wealthsimple in the checks: it answers each request as the server does, from made-up accounts and
 * activity. Nothing here reaches the real one.
 */

export interface MadeAccount {
  readonly id: string
  readonly type?: string
  readonly name?: string
  /** Dollars. */
  readonly value?: number
  readonly put?: number
  readonly status?: string
  readonly currency?: string
}
export interface MadeItem {
  readonly id: string
  readonly account: string
  /** "DEPOSIT/EFT". */
  readonly type: string
  readonly dollars: number
  readonly day: string
  readonly status?: string
  readonly currency?: string
  readonly other?: string
  readonly sender?: string
  readonly symbol?: string
}
export interface World {
  accounts: ReadonlyArray<MadeAccount>
  feed: ReadonlyArray<MadeItem>
  /** By account. */
  history?: Readonly<Record<string, ReadonlyArray<readonly [day: string, value: number, put: number]>>>
  holdings?: Readonly<Record<string, ReadonlyArray<unknown>>>
  /** Asked for after a password. */
  code?: string
  /** Who signs in. */
  whose?: string
  password?: string
  /** What a sign-in gives, when that isn't what was asked for. */
  grants?: unknown
  /** What the approval in Wealthsimple's app says each time it's asked, the last one from then on. */
  approvals?: Array<string>
  /** The tokens that still open something. */
  isRefreshable?: boolean
  /** Names of what's asked that isn't answered. */
  fails?: ReadonlyArray<string>
  pageSize?: number
}
export interface Asked { readonly address: string; readonly method: string; readonly headers: Headers; readonly body: Record<string, unknown> | undefined }

const amount = (dollars: number) => ({ amount: dollars.toFixed(2), cents: Math.round(dollars * 100), currency: "CAD" })
const reply = (body: unknown, status = 200) => new Response(typeof body === "string" ? body : JSON.stringify(body), { status })

export const standIn = (world: World) => {
  const asked: Array<Asked> = []
  let made = 0, live = "", refresh = ""
  const tokens = (scope: string) => {
    made += 1
    live = `access-${made}`
    refresh = `refresh-${made}`
    return { access_token: live, refresh_token: refresh, scope: world.grants ?? scope }
  }
  const paged = (nodes: ReadonlyArray<unknown>, variables: Record<string, unknown>) => {
    const size = world.pageSize ?? 50, from = Number(variables.cursor ?? 0)
    return { edges: nodes.slice(from, from + size).map((node) => ({ node })), pageInfo: { hasNextPage: from + size < nodes.length, endCursor: String(from + size) } }
  }
  const data = (name: string, variables: Record<string, unknown>): unknown => {
    if (name === "FetchAllAccountFinancials") {
      return { identity: { accounts: paged(world.accounts.map(({ currency = "CAD", id, name, put, status = "open", type = "CASH", value }) => ({
        id, unifiedAccountType: type === "" ? null : type, nickname: name ?? null, currency, status, custodianAccounts: [{ id: `HQ-${id}`, branch: "WS", status: "open" }],
        financials: { currentCombined: { netLiquidationValue: value === undefined ? null : amount(value), netDeposits: put === undefined ? null : amount(put) } }
      })), variables) } }
    }
    if (name === "FetchActivityFeedItems") {
      const { accountIds, endDate, startDate } = variables.condition as { accountIds: ReadonlyArray<string>; startDate: string; endDate: string }
      return { activityFeedItems: paged(world.feed.filter((f) => accountIds.includes(f.account) && f.day >= startDate && f.day <= endDate).map((f) => {
        const [type, subType] = f.type.split("/")
        return {
          canonicalId: f.id, accountId: f.account, type, subType: subType ?? null, status: f.status ?? "settled", amount: Math.abs(f.dollars).toFixed(2), amountSign: f.dollars < 0 ? "negative" : "positive",
          currency: f.currency ?? "CAD", occurredAt: `${f.day}T18:00:00.000000+00:00`, opposingAccountId: f.other ?? null, aftOriginatorName: f.sender ?? null, assetSymbol: f.symbol ?? null
        }
      }), variables) }
    }
    if (name === "FetchAccountHistoricalFinancials") {
      const points = (world.history?.[variables.id as string] ?? []).filter(([day]) => day >= ((variables.startDate as string | undefined) ?? ""))
      return { account: { financials: { historicalDaily: paged(points.map(([date, value, put]) => ({ date, netLiquidationValueV2: amount(value), netDepositsV2: amount(put) })), variables) } } }
    }
    return { identity: { financials: { current: { positions: paged(world.holdings?.[(variables.accountIds as ReadonlyArray<string>)[0]!] ?? [], variables) } } } }
  }
  const answer = ({ address, body = {}, headers }: Asked): Response => {
    const { hostname, pathname } = new URL(address)
    if (hostname === "my.wealthsimple.com" && pathname === "/app/login") return reply(`<script src="https://cdn.wealthsimple.com/app-0a1b.js"></script>`)
    if (pathname === "/app-0a1b.js") return reply(`{"production":{x:1,clientId:"abc123"}}`)
    if (pathname.endsWith("/token/info")) return reply({ identity_canonical_id: world.whose ?? "identity-1" })
    if (pathname.endsWith("/authentication/options")) return reply({ options: { challenge: "sign-this", allowCredentials: [{ type: "public-key", id: "a" }], rpId: "wealthsimple.com" }, challenge_key: "key-1" })
    if (pathname.endsWith("/login_challenge")) return reply({ status: (world.approvals?.length ?? 0) > 1 ? world.approvals!.shift() : world.approvals?.[0] })
    if (pathname.endsWith("/token")) {
      if (body.grant_type === "client_credentials") return reply({ access_token: "app-token" })
      if (body.grant_type === "refresh_token") return world.isRefreshable === false || body.refresh_token !== refresh ? reply({ error: "invalid_grant" }, 400) : reply(tokens(""))
      if (body.grant_type === "password") {
        const code = headers.get("x-wealthsimple-otp")
        if (body.password !== (world.password ?? "right") || (world.code !== undefined && code !== `${world.code};remember=true`)) return reply({ error: "invalid_grant" }, 401)
        if (world.approvals && headers.get("x-wealthsimple-login-challenge-id") === null) return reply({ error: "login_challenge_required", login_challenge_id: "challenge-1" }, 401)
      }
      return reply(tokens(String(body.scope)))
    }
    if (pathname === "/graphql") {
      if (headers.get("authorization") !== `Bearer ${live}`) return reply({ errors: [{ message: "Not Authorized.", extensions: { code: "UNAUTHENTICATED" } }] })
      const name = String(body.operationName)
      return world.fails?.includes(name) ? reply({ errors: [{ message: "Something broke" }] }) : reply({ data: data(name, body.variables as Record<string, unknown>) })
    }
    return reply({ message: "not found" }, 404)
  }
  return {
    asked,
    /** The token it takes from now on isn't the one it gave. */
    expire: () => { live = "expired" },
    fetch: async (address: string, init: RequestInit): Promise<Response> => {
      const one: Asked = { address, method: init.method ?? "GET", headers: new Headers(init.headers), body: typeof init.body === "string" ? JSON.parse(init.body) as Record<string, unknown> : undefined }
      asked.push(one)
      return answer(one)
    }
  }
}
