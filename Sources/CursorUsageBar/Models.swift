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

struct TokenUsageSummary: Equatable, Sendable {
    var period: TokenPeriod
    var totalTokens: Int64
    var includedTokens: Int64
    var rangeStart: Date
    var rangeEnd: Date

    var additionalTokens: Int64 {
        max(0, totalTokens - includedTokens)
    }

    static func empty(period: TokenPeriod, rangeStart: Date, rangeEnd: Date) -> TokenUsageSummary {
        TokenUsageSummary(
            period: period,
            totalTokens: 0,
            includedTokens: 0,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd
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

struct UsageSnapshot: Equatable, Sendable {
    var account: AccountProfile
    var weeklyUsedCents: Int
    var weeklyBudgetCents: Int
    var weeklyResetsAt: Date?
    var monthlyUsedCents: Int
    var monthlyResetsAt: Date?
    var creditAvailableCents: Int
    var creditSpentThisMonthCents: Int
    var tokenBoard: TokenUsageBoard?
    var fetchedAt: Date

    var weeklyPercent: Double {
        guard weeklyBudgetCents > 0 else { return 0 }
        return min(1, Double(weeklyUsedCents) / Double(weeklyBudgetCents))
    }

    static let empty = UsageSnapshot(
        account: AccountProfile(email: "", planName: "", subscriptionStatus: ""),
        weeklyUsedCents: 0,
        weeklyBudgetCents: 0,
        weeklyResetsAt: nil,
        monthlyUsedCents: 0,
        monthlyResetsAt: nil,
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
    case httpStatus(Int)
    case invalidResponse
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "尚未登录，请先登录 Grok / Cursor 账号"
        case .httpStatus(let code):
            return "请求失败（HTTP \(code)）"
        case .invalidResponse:
            return "无法解析用量数据"
        case .transport(let message):
            return message
        }
    }
}
