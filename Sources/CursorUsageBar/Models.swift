import Foundation

struct AccountProfile: Equatable, Sendable {
    var email: String
    var planName: String
    var subscriptionStatus: String
}

enum TokenPeriod: String, CaseIterable, Sendable {
    case day
    case week
    case month

    var title: String {
        switch self {
        case .day: return "今日"
        case .week: return "最近7天"
        case .month: return "最近一月"
        }
    }
}

struct TokenDayPoint: Equatable, Sendable {
    var dayStart: Date
    var tokens: Int64
    var includedTokens: Int64
    var contractedCost: Double

    var additionalTokens: Int64 {
        max(0, tokens - includedTokens)
    }
}

struct TokenUsageSummary: Equatable, Sendable {
    var period: TokenPeriod
    var totalTokens: Int64
    var includedTokens: Int64
    var contractedCost: Double
    var rangeStart: Date
    var rangeEnd: Date
    var dailyPoints: [TokenDayPoint]

    var additionalTokens: Int64 {
        max(0, totalTokens - includedTokens)
    }

    var includedRatio: Double {
        guard totalTokens > 0 else { return 0 }
        return min(1, Double(includedTokens) / Double(totalTokens))
    }

    /// Ratio used by the composition bar. Matches `UsageFormat.tokens`, which
    /// rounds values below 0.05M to `0.0M` — otherwise a tiny non-included
    /// remainder still paints a visible orange tip while the label says 0.0M.
    /// Callers must pass `(0, 0)` when `totalTokens == 0` so the bar stays empty.
    var compositionIncludedRatio: Double {
        guard totalTokens > 0 else { return 0 }
        if additionalTokens < 50_000 { return 1 }
        return includedRatio
    }

    var peakDay: TokenDayPoint? {
        dailyPoints.max(by: { $0.tokens < $1.tokens })
    }

    static func empty(period: TokenPeriod, rangeStart: Date, rangeEnd: Date) -> TokenUsageSummary {
        TokenUsageSummary(
            period: period,
            totalTokens: 0,
            includedTokens: 0,
            contractedCost: 0,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            dailyPoints: []
        )
    }
}

struct TokenUsageBoard: Equatable, Sendable {
    var day: TokenUsageSummary
    var week: TokenUsageSummary
    var month: TokenUsageSummary

    func summary(for period: TokenPeriod) -> TokenUsageSummary {
        switch period {
        case .day: return day
        case .week: return week
        case .month: return month
        }
    }
}

enum UsageAlertLevel: Equatable, Sendable {
    case normal
    case warning
    case critical

    static func forRatio(_ ratio: Double) -> UsageAlertLevel {
        if ratio >= 0.9 { return .critical }
        if ratio >= 0.7 { return .warning }
        return .normal
    }

    static func forCreditCents(_ cents: Int) -> UsageAlertLevel {
        if cents <= 300 { return .critical } // ≤ $3
        if cents <= 1000 { return .warning } // ≤ $10
        return .normal
    }
}

struct UsageSnapshot: Equatable, Sendable {
    var account: AccountProfile
    var weeklyUsedCents: Int
    var weeklyBudgetCents: Int
    var weeklyResetsAt: Date?
    var monthlyUsedCents: Int
    var monthlyLimitCents: Int?
    var monthlyResetsAt: Date?
    var additionalUsageOff: Bool
    var autoTopUpEnabled: Bool
    var creditAvailableCents: Int
    var creditSpentThisMonthCents: Int
    var tokenBoard: TokenUsageBoard?
    var fetchedAt: Date

    var weeklyPercent: Double {
        guard weeklyBudgetCents > 0 else { return 0 }
        return min(1, Double(weeklyUsedCents) / Double(weeklyBudgetCents))
    }

    var weeklyRemainingCents: Int {
        max(0, weeklyBudgetCents - weeklyUsedCents)
    }

    var monthlyLimitPercent: Double? {
        guard let limit = monthlyLimitCents, limit > 0 else { return nil }
        return min(1, Double(monthlyUsedCents) / Double(limit))
    }

    var weeklyAlert: UsageAlertLevel {
        UsageAlertLevel.forRatio(weeklyPercent)
    }

    var creditAlert: UsageAlertLevel {
        UsageAlertLevel.forCreditCents(creditAvailableCents)
    }

    var monthlyAlert: UsageAlertLevel {
        guard let ratio = monthlyLimitPercent else { return .normal }
        return UsageAlertLevel.forRatio(ratio)
    }

    var primaryAlert: UsageAlertLevel {
        if additionalUsageOff { return .critical }
        let levels = [weeklyAlert, creditAlert, monthlyAlert]
        if levels.contains(.critical) { return .critical }
        if levels.contains(.warning) { return .warning }
        return .normal
    }

    var statusBadgeText: String {
        if additionalUsageOff { return "已暂停" }
        switch primaryAlert {
        case .critical:
            if creditAlert == .critical { return "额度低" }
            if weeklyAlert == .critical { return "周池高" }
            if monthlyAlert == .critical { return "月限高" }
            return "告警"
        case .warning:
            if weeklyAlert == .warning { return "周池偏高" }
            if creditAlert == .warning { return "额度偏低" }
            if monthlyAlert == .warning { return "月限偏高" }
            return "偏高"
        case .normal:
            return "正常"
        }
    }

    static let empty = UsageSnapshot(
        account: AccountProfile(email: "", planName: "", subscriptionStatus: ""),
        weeklyUsedCents: 0,
        weeklyBudgetCents: 0,
        weeklyResetsAt: nil,
        monthlyUsedCents: 0,
        monthlyLimitCents: nil,
        monthlyResetsAt: nil,
        additionalUsageOff: false,
        autoTopUpEnabled: false,
        creditAvailableCents: 0,
        creditSpentThisMonthCents: 0,
        tokenBoard: nil,
        fetchedAt: .distantPast
    )
}

struct PersistedCookie: Codable, Equatable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var isSecure: Bool
    var expiresDate: Date?
}

enum UsageClientError: LocalizedError, Equatable {
    case notSignedIn
    case usageUnavailable
    case httpStatus(Int)
    case invalidResponse
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "尚未登录，请先登录 Grok / Cursor 账号"
        case .usageUnavailable:
            return "用量暂不可用，请稍后重试"
        case .httpStatus(let code):
            return "请求失败（HTTP \(code)）"
        case .invalidResponse:
            return "无法解析用量数据"
        case .transport(let message):
            return message
        }
    }
}
