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
}
