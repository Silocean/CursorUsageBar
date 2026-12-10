import Foundation

actor GrokUsageClient {
    static let shared = GrokUsageClient()

    private let baseURL = URL(string: "https://grok.com")!
    private let session: URLSession
    private var cookies: [PersistedCookie] = []

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)
        cookies = Self.usableCookies(SessionStore.loadCookies())
        if cookies.isEmpty {
            SessionStore.clear()
        }
    }

    var hasSession: Bool {
        Self.hasGrokSessionCookies(cookies)
    }

    /// Install cookies and persist immediately so quit/relaunch keeps the session
    /// even if a later refresh fails.
    func installCookies(_ cookies: [PersistedCookie]) throws {
        let filtered = Self.usableCookies(cookies)
        guard Self.hasGrokSessionCookies(filtered) else {
            throw UsageClientError.notSignedIn
        }
        self.cookies = filtered
        try SessionStore.saveCookies(filtered)
    }

    func persistCurrentSession() throws {
        guard Self.hasGrokSessionCookies(cookies) else {
            throw UsageClientError.notSignedIn
        }
        try SessionStore.saveCookies(cookies)
    }

    func clearSession() {
        cookies = []
        SessionStore.clear()
    }

    func fetchSnapshot() async throws -> UsageSnapshot {
        guard Self.hasGrokSessionCookies(cookies) else { throw UsageClientError.notSignedIn }

        async let meTask: AuthMeResponse = get("/dashboard/api/auth/me")
        async let stripeTask: StripeResponse = get("/dashboard/api/auth/stripe")
        async let usageTask: UsageStatusResponse = get("/dashboard/api/dashboard/v2/usage-status?scope=user")
        async let prepaidTask: PrepaidResponse = post(
            "/dashboard/api/dashboard/get-user-prepaid-billing",
            body: ["limit": 50, "skipBalanceCache": false, "skipCardCheck": true]
        )
        async let tokenTask = fetchTokenBoard()

        let me = try await meTask
        let stripe = try await stripeTask
        let usage = try await usageTask
        let prepaid = try await prepaidTask
        let tokenBoard = try await tokenTask

        // Auth succeeded — persist before interpreting usage availability so a
        // temporary "unavailable" response cannot wipe the next launch session.
        try persistCurrentSession()

        guard usage.availability == "available" else {
            throw UsageClientError.usageUnavailable
        }

        let plan = stripe.planAccess?.cursorPlanId
            ?? stripe.membershipType
            ?? "unknown"

        return UsageSnapshot(
            account: AccountProfile(
                email: me.email,
                planName: plan.capitalized,
                subscriptionStatus: stripe.subscriptionStatus ?? "unknown"
            ),
            weeklyUsedCents: usage.weeklyIncludedUsage?.usedCents ?? 0,
            weeklyBudgetCents: usage.weeklyIncludedUsage?.budgetCents ?? 0,
            weeklyResetsAt: ISO8601DateParser.date(from: usage.weeklyIncludedUsage?.resetsAt),
            monthlyUsedCents: usage.monthlyUsage?.usedCents ?? 0,
            monthlyLimitCents: usage.monthlyUsage?.limitCents,
            monthlyResetsAt: ISO8601DateParser.date(from: usage.monthlyUsage?.resetsAt),
            additionalUsageOff: usage.monthlyUsage?.additionalUsageOff ?? false,
            autoTopUpEnabled: stripe.isOnBillableAuto ?? false,
            creditAvailableCents: Int(prepaid.availableCents ?? "0") ?? 0,
            creditSpentThisMonthCents: Int(prepaid.spentThisMonthCents ?? "0")
                ?? usage.monthlyUsage?.usedCents
                ?? 0,
            tokenBoard: tokenBoard,
            fetchedAt: Date()
        )
    }

    func fetchTokenBoard() async throws -> TokenUsageBoard {
        async let day = fetchTokenUsage(period: .day)
        async let week = fetchTokenUsage(period: .week)
        async let month = fetchTokenUsage(period: .month)
        return try await TokenUsageBoard(day: day, week: week, month: month)
    }

    func fetchTokenUsage(period: TokenPeriod) async throws -> TokenUsageSummary {
        guard Self.hasGrokSessionCookies(cookies) else { throw UsageClientError.notSignedIn }

        let range = TokenRange.make(for: period)
        var totalTokens: Int64 = 0
        var includedTokens: Int64 = 0
        var contractedCost: Double = 0
        var pointsByDay: [Date: TokenDayPoint] = [:]

        // API rejects ranges longer than 31 days; day/week/month fit in one request.
        let chunks = range.chunks(maxDays: 30)
        guard !chunks.isEmpty else {
            return TokenUsageSummary.empty(
                period: period,
                rangeStart: range.displayStart,
                rangeEnd: range.displayEnd
            )
        }

        for chunk in chunks {
            let response: DailyUsageResponse = try await post(
                "/dashboard/api/dashboard/v2/query-daily-usage",
                body: [
                    "scope": "user",
                    "startTime": ISO8601DateParser.string(from: chunk.start),
                    "endTime": ISO8601DateParser.string(from: chunk.end)
                ]
            )
            totalTokens += response.totalTokens ?? 0
            includedTokens += response.totalIncludedTokens ?? 0
            contractedCost += response.totalContractedCost?.value ?? 0

            for series in response.series ?? [] {
                for point in series.points ?? [] {
                    guard let day = ISO8601DateParser.date(from: point.dayStartTime) else { continue }
                    let dayStart = Calendar.current.startOfDay(for: day)
                    let tokens = point.tokens ?? 0
                    let included = point.includedTokens ?? 0
                    let cost = point.contractedCost?.value ?? 0
                    if let existing = pointsByDay[dayStart] {
                        pointsByDay[dayStart] = TokenDayPoint(
                            dayStart: dayStart,
                            tokens: existing.tokens + tokens,
                            includedTokens: existing.includedTokens + included,
                            contractedCost: existing.contractedCost + cost
                        )
                    } else {
                        pointsByDay[dayStart] = TokenDayPoint(
                            dayStart: dayStart,
                            tokens: tokens,
                            includedTokens: included,
                            contractedCost: cost
                        )
                    }
                }
            }
        }

        // Keep only local display days. The API often returns a truncated UTC day
        // just before queryStart (e.g. 12/3 = 0) when local midnight is 16:00Z.
        let dailyPoints = range.alignedDailyPoints(from: pointsByDay)
        return TokenUsageSummary(
            period: period,
            totalTokens: totalTokens,
            includedTokens: includedTokens,
            contractedCost: contractedCost,
            rangeStart: range.displayStart,
            rangeEnd: range.displayEnd,
            dailyPoints: dailyPoints
        )
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let request = try makeRequest(path: path, method: "GET")
        return try await send(request)
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        var request = try makeRequest(path: path, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private func makeRequest(path: String, method: String) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw UsageClientError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://grok.com", forHTTPHeaderField: "Origin")
        request.setValue("https://grok.com/dashboard/usage", forHTTPHeaderField: "Referer")
        request.setValue(cookieHeader(for: url), forHTTPHeaderField: "Cookie")
        if let csrf = cookies.first(where: { $0.name == "cursor-csrf-token" })?.value {
            request.setValue(csrf, forHTTPHeaderField: "x-cursor-csrf-token")
        }
        return request
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw UsageClientError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw UsageClientError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw UsageClientError.notSignedIn
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UsageClientError.httpStatus(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw UsageClientError.invalidResponse
        }
    }

    private func cookieHeader(for url: URL) -> String {
        let host = url.host ?? "grok.com"
        return cookies
            .filter { cookieMatches($0, host: host) }
            .map { "\($0.name)=\($0.value)" }
            .joined(separator: "; ")
    }

    private func cookieMatches(_ cookie: PersistedCookie, host: String) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return host == domain || host.hasSuffix(".\(domain)")
    }

    static func usableCookies(_ cookies: [PersistedCookie]) -> [PersistedCookie] {
        cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            return domain.contains("grok.com")
                || domain.contains("x.ai")
                || domain.contains("cursor.com")
                || domain.contains("cursor.sh")
        }
    }

    static func hasGrokSessionCookies(_ cookies: [PersistedCookie]) -> Bool {
        let sessionNames: Set<String> = [
            "sso",
            "sso-rw",
            "WorkosCursorSessionToken"
        ]
        return cookies.contains { cookie in
            sessionNames.contains(cookie.name)
                && cookie.domain.lowercased().contains("grok.com")
        }
    }

    static func relevantCookies(_ cookies: [PersistedCookie]) -> [PersistedCookie] {
        usableCookies(cookies)
    }
}

private enum ISO8601DateParser {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let apiFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"
        return f
    }()

    static func date(from string: String?) -> Date? {
        guard let string else { return nil }
        return withFraction.date(from: string) ?? plain.date(from: string)
    }

    static func string(from date: Date) -> String {
        apiFormatter.string(from: date)
    }
}

private struct TokenRange {
    var displayStart: Date
    var displayEnd: Date
    var queryStart: Date
    var queryEndExclusive: Date

    static func make(for period: TokenPeriod, now: Date = Date(), calendar: Calendar = .current) -> TokenRange {
        let startOfToday = calendar.startOfDay(for: now)
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now

        switch period {
        case .day:
            return TokenRange(
                displayStart: startOfToday,
                displayEnd: startOfToday,
                queryStart: startOfToday,
                queryEndExclusive: endExclusive
            )
        case .week:
            // Rolling last 7 days (including today).
            let start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return TokenRange(
                displayStart: start,
                displayEnd: startOfToday,
                queryStart: start,
                queryEndExclusive: endExclusive
            )
        case .month:
            // Rolling last 30 days (including today); API max range is 31 days.
            let start = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            return TokenRange(
                displayStart: start,
                displayEnd: startOfToday,
                queryStart: start,
                queryEndExclusive: endExclusive
            )
        }
    }

    func chunks(maxDays: Int, calendar: Calendar = .current) -> [(start: Date, end: Date)] {
        var result: [(start: Date, end: Date)] = []
        var cursor = queryStart
        while cursor < queryEndExclusive {
            let proposed = calendar.date(byAdding: .day, value: maxDays, to: cursor) ?? queryEndExclusive
            let end = min(proposed, queryEndExclusive)
            result.append((cursor, end))
            cursor = end
        }
        return result
    }

    /// Drop partial UTC buckets outside the local window; fill missing days with zeros.
    func alignedDailyPoints(
        from pointsByDay: [Date: TokenDayPoint],
        calendar: Calendar = .current
    ) -> [TokenDayPoint] {
        var result: [TokenDayPoint] = []
        var cursor = displayStart
        while cursor <= displayEnd {
            if let existing = pointsByDay[cursor] {
                result.append(existing)
            } else {
                result.append(
                    TokenDayPoint(
                        dayStart: cursor,
                        tokens: 0,
                        includedTokens: 0,
                        contractedCost: 0
                    )
                )
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }
}

private struct AuthMeResponse: Decodable {
    var email: String
}

private struct StripeResponse: Decodable {
    var membershipType: String?
    var subscriptionStatus: String?
    var isOnBillableAuto: Bool?
    var planAccess: PlanAccess?

    struct PlanAccess: Decodable {
        var cursorPlanId: String?
        var primaryPlan: String?
    }
}

private struct UsageStatusResponse: Decodable {
    var availability: String?
    var monthlyUsage: MonthlyUsage?
    var weeklyIncludedUsage: WeeklyUsage?

    struct MonthlyUsage: Decodable {
        var usedCents: Int?
        var limitCents: Int?
        var additionalUsageOff: Bool?
        var creditsUsedCents: Int?
        var resetsAt: String?
    }

    struct WeeklyUsage: Decodable {
        var usedCents: Int?
        var budgetCents: Int?
        var resetsAt: String?
    }
}

private struct PrepaidResponse: Decodable {
    var availableCents: String?
    var spentThisMonthCents: String?
}

private struct DailyUsageResponse: Decodable {
    var totalTokens: Int64?
    var totalIncludedTokens: Int64?
    var totalContractedCost: FlexibleDouble?
    var series: [DailyUsageSeries]?
    var other: DailyUsageSeries?
}

private struct DailyUsageSeries: Decodable {
    var points: [DailyUsagePoint]?
    var totalTokens: Int64?
    var totalIncludedTokens: Int64?
    var totalContractedCost: FlexibleDouble?
}

private struct DailyUsagePoint: Decodable {
    var dayStartTime: String?
    var tokens: Int64?
    var includedTokens: Int64?
    var contractedCost: FlexibleDouble?
}

private struct FlexibleDouble: Decodable {
    var value: Double

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = number
        } else if let string = try? container.decode(String.self), let number = Double(string) {
            value = number
        } else {
            value = 0
        }
    }
}
