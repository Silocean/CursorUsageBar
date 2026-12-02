import Foundation

enum UsageFormat {
    private static let money: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static let percent: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .percent
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 0
        return f
    }()

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f
    }()

    private static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    private static let timeOnly: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    static func dollars(cents: Int) -> String {
        money.string(from: NSNumber(value: Double(cents) / 100.0)) ?? "$0.00"
    }

    static func percentValue(_ value: Double) -> String {
        percent.string(from: NSNumber(value: value)) ?? "0%"
    }

    static func resetDate(_ date: Date?) -> String {
        guard let date else { return "—" }
        return shortDate.string(from: date)
    }

    static func resetCountdown(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "重置时间未知" }
        let interval = date.timeIntervalSince(now)
        if interval <= 0 {
            return "即将重置"
        }

        let totalMinutes = max(1, Int((interval / 60.0).rounded(.down)))
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        let clock = timeOnly.string(from: date)

        if days == 0 {
            if hours == 0 {
                return "还有 \(minutes) 分钟重置"
            }
            if minutes == 0 {
                return "还有 \(hours) 小时重置（\(clock)）"
            }
            return "还有 \(hours) 小时 \(minutes) 分钟重置（\(clock)）"
        }

        let calendar = Calendar.current
        let dayDelta = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day ?? days

        if dayDelta == 1 {
            return "明天 \(clock) 重置"
        }
        if dayDelta < 14 {
            return "还有 \(dayDelta) 天 · \(dateTime.string(from: date)) 重置"
        }
        return "\(dateTime.string(from: date)) 重置"
    }

    static func fetchedAt(_ date: Date) -> String {
        guard date != .distantPast else { return "尚未刷新" }
        return dateTime.string(from: date)
    }

    static func menuBarTitle(snapshot: UsageSnapshot?, signedIn: Bool) -> String {
        guard signedIn, let snapshot else { return "Usage" }
        return menuBarTitle(
            weeklyPercent: snapshot.weeklyPercent,
            creditCents: snapshot.creditAvailableCents
        )
    }

    static func menuBarTitle(weeklyPercent: Double, creditCents: Int) -> String {
        "\(percentValue(weeklyPercent)) · \(dollars(cents: creditCents))"
    }

    static func tokens(_ value: Int64) -> String {
        // Always express in millions (never B/K).
        String(format: "%.1fM", Double(value) / 1_000_000)
    }

    static func costDollars(_ value: Double) -> String {
        dollars(cents: Int((value * 100).rounded()))
    }

    static func tokensAndCost(tokens: Int64, cost: Double) -> String {
        "\(self.tokens(tokens)) · \(costDollars(cost))"
    }

    static func tokenCompositionDetail(_ summary: TokenUsageSummary) -> String {
        "Included \(tokens(summary.includedTokens)) · 额外 \(tokens(summary.additionalTokens))"
    }

    static func weekTrendCaption(points: [TokenDayPoint]) -> String {
        guard let peak = points.max(by: { $0.tokens < $1.tokens }), peak.tokens > 0 else {
            return "近7天趋势"
        }
        return "近7天趋势 · 峰值 \(resetDate(peak.dayStart)) \(tokens(peak.tokens))"
    }

    static func creditBillingSummary(snapshot: UsageSnapshot) -> String {
        var parts: [String] = ["可用于第三方模型与超额用量"]
        parts.append(snapshot.autoTopUpEnabled ? "自动补款开" : "自动补款关")
        if let limit = snapshot.monthlyLimitCents, limit > 0 {
            parts.append("月度上限 \(dollars(cents: limit))")
        } else {
            parts.append("月度上限未设")
        }
        return parts.joined(separator: " · ")
    }

    static func weeklyDetail(snapshot: UsageSnapshot) -> String {
        let used = dollars(cents: snapshot.weeklyUsedCents)
        let budget = dollars(cents: snapshot.weeklyBudgetCents)
        let remaining = dollars(cents: snapshot.weeklyRemainingCents)
        return "\(used) / \(budget) · 剩余 \(remaining) · \(resetCountdown(snapshot.weeklyResetsAt))"
    }

    static func monthlyDetail(snapshot: UsageSnapshot) -> String {
        if let limit = snapshot.monthlyLimitCents, limit > 0 {
            return "\(dollars(cents: snapshot.monthlyUsedCents)) / \(dollars(cents: limit)) · \(resetCountdown(snapshot.monthlyResetsAt))"
        }
        return "\(resetCountdown(snapshot.monthlyResetsAt))"
    }

    static func alertBanner(snapshot: UsageSnapshot) -> String? {
        if snapshot.additionalUsageOff {
            return "额外用量已暂停，本月超额请求暂不可用"
        }

        var messages: [String] = []
        switch snapshot.weeklyAlert {
        case .critical:
            messages.append("周用量已用 \(percentValue(snapshot.weeklyPercent))，\(resetCountdown(snapshot.weeklyResetsAt))")
        case .warning:
            messages.append("周用量 \(percentValue(snapshot.weeklyPercent))，接近耗尽")
        case .normal:
            break
        }

        switch snapshot.creditAlert {
        case .critical:
            messages.append("Credit 仅剩 \(dollars(cents: snapshot.creditAvailableCents))")
        case .warning:
            messages.append("Credit 余额偏低")
        case .normal:
            break
        }

        if let ratio = snapshot.monthlyLimitPercent {
            switch snapshot.monthlyAlert {
            case .critical:
                messages.append("月度上限已用 \(percentValue(ratio))")
            case .warning:
                messages.append("月度上限接近用完")
            case .normal:
                break
            }
        }

        guard !messages.isEmpty else { return nil }
        return messages.joined(separator: " · ")
    }
}
