import AppKit
import SwiftUI

/// Shared panel colors. Orange/red stay reserved for quota warnings.
private enum UsageChrome {
    static let brand = NSColor(calibratedRed: 0.22, green: 0.62, blue: 0.58, alpha: 1)
    /// Token Included — blue, distinct from warning orange.
    static let included = NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.86, alpha: 1)
    /// Token Extra — purple, so it doesn't collide with “即将耗尽” orange.
    static let extra = NSColor(calibratedRed: 0.56, green: 0.27, blue: 0.78, alpha: 1)
    static let quota = NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.86, alpha: 1)
}

@MainActor
final class UsagePanelView: NSView {
    var onRefresh: (() -> Void)?
    var onSignIn: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onQuit: (() -> Void)?

    private let brandIcon = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "Cursor Usage")
    private let subtitleLabel = NSTextField(labelWithString: "菜单栏查看账号用量")
    private let statusBadge = PillLabel(text: "正常", style: .status(.normal))
    private let planBadge = PillLabel(text: "—", style: .plan)

    private let creditCaption = NSTextField(labelWithString: "剩余额度")
    private let creditValue = CrossfadeLabelHost(
        text: "$0.00",
        size: 30,
        weight: .semibold,
        alignment: .leading
    )
    private let creditHint = NSTextField(labelWithString: "Additional usage credits")
    private let creditCard = RoundedPanel()

    private let tokenCaption = NSTextField(labelWithString: "Token 用量")
    private let tokenDayRow = MetricRowView(icon: "sun.max", title: "今日", showsProgress: false, showsComposition: true)
    private let tokenWeekRow = MetricRowView(icon: "calendar", title: "最近7天", showsProgress: false, showsComposition: true)
    private let tokenMonthRow = MetricRowView(icon: "calendar.badge.clock", title: "最近一月", showsProgress: false, showsComposition: true)
    private let trendCaption = NSTextField(labelWithString: "近7天趋势")
    private let trendSparkline = SparklineView()
    private let trendCard = RoundedPanel()

    private let weeklyRow = MetricRowView(
        icon: "gauge.with.dots.needle.67percent",
        title: "周用量",
        showsProgress: true
    )
    private let monthlyRow = MetricRowView(
        icon: "chart.line.uptrend.xyaxis",
        title: "本月额外",
        showsProgress: true
    )

    private let alertBanner = NSTextField(labelWithString: "")
    private let footerLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")

    private let refreshButton = NSButton()
    private let dashboardButton = NSButton()
    private let authButton = NSButton()
    private let moreButton = NSPopUpButton(frame: .zero, pullsDown: true)

    private let signedInStack = NSStackView()
    private let signedOutStack = NSStackView()
    private let metricsCard = RoundedPanel()
    private let tokenCard = RoundedPanel()
    private let rootStack = NSStackView()
    private let headerRow = NSStackView()
    private let actionsRow = NSStackView()
    private var showingSignedIn = false
    /// First paint stays instant; later refreshes use numericText crossfade.
    private var hasPresentedContent = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 336, height: NSView.noIntrinsicMetric)
    }

    /// NSPopover writes a non-zero bounds origin after contentSize changes.
    /// That offset sticks and draws every label left of the 16pt inset.
    override func setBoundsOrigin(_ newOrigin: NSPoint) {
        super.setBoundsOrigin(window == nil ? newOrigin : .zero)
    }

    override func layout() {
        super.layout()
        if window != nil, bounds.origin != .zero {
            super.setBoundsOrigin(.zero)
        }
    }

    /// Size popover to content; avoid a fixed tall frame that stretches the credit block.
    func preferredPopoverSize() -> NSSize {
        layoutSubtreeIfNeeded()

        var height: CGFloat = 32 // top + bottom padding
        var spaced = false
        func append(_ view: NSView, hidden: Bool = false) {
            guard !hidden else { return }
            if spaced { height += 12 }
            height += view.fittingSize.height
            spaced = true
        }

        append(headerRow)
        append(signedInStack, hidden: signedInStack.isHidden)
        append(signedOutStack, hidden: signedOutStack.isHidden)
        append(errorLabel, hidden: errorLabel.isHidden)
        append(actionsRow)
        return NSSize(width: 336, height: max(220, ceil(height)))
    }

    /// Apply usage state. Panel amounts use the same SwiftUI `numericText`
    /// crossfade as the menu bar (FinBook `Crossfade`).
    func apply(service: UsageService, animated: Bool = true) {
        let animateNumbers = animated && hasPresentedContent
        applyContent(service: service, animated: animateNumbers)
        hasPresentedContent = true
    }

    private func applyContent(service: UsageService, animated: Bool) {
        if service.isSignedIn, let snapshot = service.snapshot {
            signedInStack.isHidden = false
            signedOutStack.isHidden = true
            metricsCard.isHidden = false
            tokenCard.isHidden = false

            subtitleLabel.stringValue = snapshot.account.email
            statusBadge.setText(snapshot.statusBadgeText, style: .status(snapshot.primaryAlert))
            statusBadge.isHidden = false
            planBadge.setText(snapshot.account.planName.uppercased(), style: .plan)
            planBadge.isHidden = false

            creditValue.set(
                text: UsageFormat.dollars(cents: snapshot.creditAvailableCents),
                color: color(for: snapshot.creditAlert),
                animated: animated
            )
            creditHint.stringValue = UsageFormat.creditBillingSummary(snapshot: snapshot)
            creditCard.isHidden = false

            applyTokenRow(tokenDayRow, summary: snapshot.tokenBoard?.day, animated: animated)
            applyTokenRow(tokenWeekRow, summary: snapshot.tokenBoard?.week, animated: animated)
            applyTokenRow(tokenMonthRow, summary: snapshot.tokenBoard?.month, animated: animated)

            let weekPoints = snapshot.tokenBoard?.week.dailyPoints ?? []
            trendCaption.stringValue = UsageFormat.weekTrendCaption(points: weekPoints)
            trendSparkline.apply(points: weekPoints)
            trendCard.isHidden = weekPoints.isEmpty

            weeklyRow.apply(
                value: UsageFormat.percentValue(snapshot.weeklyPercent),
                detail: UsageFormat.weeklyDetail(snapshot: snapshot),
                progress: snapshot.weeklyPercent,
                alert: snapshot.weeklyAlert,
                animated: animated
            )

            monthlyRow.apply(
                value: UsageFormat.dollars(cents: snapshot.monthlyUsedCents),
                detail: UsageFormat.monthlyDetail(snapshot: snapshot),
                progress: snapshot.monthlyLimitPercent,
                alert: snapshot.monthlyAlert,
                animated: animated
            )

            if let banner = UsageFormat.alertBanner(snapshot: snapshot) {
                alertBanner.isHidden = false
                alertBanner.stringValue = banner
                alertBanner.textColor = color(for: snapshot.primaryAlert)
            } else {
                alertBanner.isHidden = true
                alertBanner.stringValue = ""
            }

            footerLabel.stringValue = "更新于 \(UsageFormat.fetchedAt(snapshot.fetchedAt))"
            authButton.isHidden = true
            showingSignedIn = true
        } else {
            signedInStack.isHidden = true
            signedOutStack.isHidden = false
            metricsCard.isHidden = true
            tokenCard.isHidden = true
            trendCard.isHidden = true
            creditCard.isHidden = true
            alertBanner.isHidden = true
            alertBanner.stringValue = ""
            statusBadge.isHidden = true
            planBadge.isHidden = true
            creditValue.set(text: "$0.00", color: .labelColor, animated: false)
            subtitleLabel.stringValue = "登录后显示周用量和 Credit 余额"
            footerLabel.stringValue = ""
            configureAuthButton(title: "登录账号", symbol: "person.crop.circle.badge.checkmark", action: #selector(signInClicked))
            authButton.isHidden = false
            showingSignedIn = false
        }

        rebuildMoreMenu()
        refreshButton.isEnabled = !service.isRefreshing && service.isSignedIn
        if service.isRefreshing {
            refreshButton.title = "刷新中"
            refreshButton.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        } else {
            refreshButton.title = "刷新"
            refreshButton.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        }

        if let error = service.lastError, !error.isEmpty {
            errorLabel.isHidden = false
            errorLabel.stringValue = error
        } else {
            errorLabel.isHidden = true
            errorLabel.stringValue = ""
        }
    }

    private func applyTokenRow(_ row: MetricRowView, summary: TokenUsageSummary?, animated: Bool) {
        guard let summary else {
            row.apply(value: "—", detail: "暂无数据", progress: nil, composition: nil, animated: animated)
            return
        }
        // Zero usage → empty gray track (not full orange from includedRatio 0).
        let composition: (included: Double, extra: Double) = summary.totalTokens <= 0
            ? (0, 0)
            : (
                included: summary.compositionIncludedRatio,
                extra: max(0, 1 - summary.compositionIncludedRatio)
            )
        row.apply(
            value: UsageFormat.tokensAndCost(tokens: summary.totalTokens, cost: summary.contractedCost),
            detail: UsageFormat.tokenCompositionDetail(summary),
            progress: nil,
            composition: composition,
            animated: animated
        )
    }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        brandIcon.image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: nil)
        brandIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        brandIcon.contentTintColor = UsageChrome.brand
        brandIcon.translatesAutoresizingMaskIntoConstraints = false
        brandIcon.widthAnchor.constraint(equalToConstant: 28).isActive = true
        brandIcon.heightAnchor.constraint(equalToConstant: 28).isActive = true

        let iconWell = RoundedPanel()
        iconWell.fillColor = UsageChrome.brand.withAlphaComponent(0.14)
        iconWell.cornerRadius = 10
        iconWell.translatesAutoresizingMaskIntoConstraints = false
        iconWell.addSubview(brandIcon)
        NSLayoutConstraint.activate([
            iconWell.widthAnchor.constraint(equalToConstant: 40),
            iconWell.heightAnchor.constraint(equalToConstant: 40),
            brandIcon.centerXAnchor.constraint(equalTo: iconWell.centerXAnchor),
            brandIcon.centerYAnchor.constraint(equalTo: iconWell.centerYAnchor)
        ])

        configureLabel(titleLabel, font: .systemFont(ofSize: 15, weight: .semibold), color: .labelColor)
        configureLabel(subtitleLabel, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        statusBadge.isHidden = true
        planBadge.isHidden = true
        statusBadge.setContentHuggingPriority(.required, for: .horizontal)
        statusBadge.setContentCompressionResistancePriority(.required, for: .horizontal)
        planBadge.setContentHuggingPriority(.required, for: .horizontal)
        planBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let titleColumn = column([titleLabel, subtitleLabel], spacing: 3)
        titleColumn.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleColumn.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let badgeStack = NSStackView(views: [statusBadge, planBadge])
        badgeStack.orientation = .horizontal
        badgeStack.alignment = .centerY
        badgeStack.spacing = 6
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeStack.setContentHuggingPriority(.required, for: .horizontal)

        [iconWell, titleColumn, badgeStack].forEach { headerRow.addArrangedSubview($0) }
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 12
        headerRow.distribution = .fill
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        iconWell.setContentHuggingPriority(.required, for: .horizontal)

        let accent = UsageChrome.brand
        configureLabel(creditCaption, font: .systemFont(ofSize: 11, weight: .semibold), color: accent)
        configureLabel(creditHint, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        creditCaption.alignment = .left
        creditHint.alignment = .left
        creditHint.maximumNumberOfLines = 2
        creditHint.lineBreakMode = .byWordWrapping
        // Full card text width (336 - 32 - 28). A smaller wrap width stacks the
        // hint into a narrow column under the amount.
        pinWrappingWidth(creditHint, width: 276)
        creditValue.setContentHuggingPriority(.defaultLow, for: .horizontal)
        creditValue.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        configureLabel(alertBanner, font: .systemFont(ofSize: 11, weight: .medium), color: .systemOrange)
        alertBanner.maximumNumberOfLines = 3
        alertBanner.lineBreakMode = .byWordWrapping
        pinWrappingWidth(alertBanner, width: 304)
        alertBanner.isHidden = true
        configureLabel(footerLabel, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor)
        configureLabel(errorLabel, font: .systemFont(ofSize: 11), color: .systemRed)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.lineBreakMode = .byWordWrapping
        pinWrappingWidth(errorLabel, width: 304)

        let creditBody = column([creditCaption, creditValue, creditHint], spacing: 3)
        creditBody.alignment = .leading
        creditBody.setContentHuggingPriority(.defaultLow, for: .horizontal)
        creditHint.widthAnchor.constraint(equalTo: creditBody.widthAnchor).isActive = true

        creditCard.contentView = creditBody
        creditCard.contentInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        creditCard.fillColor = accent.withAlphaComponent(0.08)
        creditCard.cornerRadius = 14

        [creditCaption, creditValue, creditHint, creditBody, creditCard, alertBanner].forEach {
            $0.setContentHuggingPriority(.required, for: .vertical)
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        configureLabel(tokenCaption, font: .systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor)
        tokenCaption.alignment = .left
        configureLabel(trendCaption, font: .systemFont(ofSize: 11, weight: .medium), color: .secondaryLabelColor)
        trendCaption.alignment = .left
        trendCaption.maximumNumberOfLines = 2
        trendCaption.lineBreakMode = .byWordWrapping
        pinWrappingWidth(trendCaption, width: 280)
        trendSparkline.translatesAutoresizingMaskIntoConstraints = false
        trendSparkline.heightAnchor.constraint(equalToConstant: 48).isActive = true

        let tokenDivider1 = Hairline()
        let tokenDivider2 = Hairline()
        let tokenColumn = NSView()
        tokenColumn.translatesAutoresizingMaskIntoConstraints = false
        [tokenCaption, tokenDayRow, tokenDivider1, tokenWeekRow, tokenDivider2, tokenMonthRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            tokenColumn.addSubview($0)
        }
        NSLayoutConstraint.activate([
            tokenCaption.topAnchor.constraint(equalTo: tokenColumn.topAnchor),
            tokenCaption.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenCaption.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),

            tokenDayRow.topAnchor.constraint(equalTo: tokenCaption.bottomAnchor, constant: 10),
            tokenDayRow.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenDayRow.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),

            tokenDivider1.topAnchor.constraint(equalTo: tokenDayRow.bottomAnchor, constant: 10),
            tokenDivider1.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenDivider1.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),

            tokenWeekRow.topAnchor.constraint(equalTo: tokenDivider1.bottomAnchor, constant: 10),
            tokenWeekRow.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenWeekRow.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),

            tokenDivider2.topAnchor.constraint(equalTo: tokenWeekRow.bottomAnchor, constant: 10),
            tokenDivider2.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenDivider2.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),

            tokenMonthRow.topAnchor.constraint(equalTo: tokenDivider2.bottomAnchor, constant: 10),
            tokenMonthRow.leadingAnchor.constraint(equalTo: tokenColumn.leadingAnchor),
            tokenMonthRow.trailingAnchor.constraint(equalTo: tokenColumn.trailingAnchor),
            tokenMonthRow.bottomAnchor.constraint(equalTo: tokenColumn.bottomAnchor)
        ])

        tokenCard.contentView = tokenColumn
        tokenCard.contentInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        tokenCard.fillColor = NSColor.labelColor.withAlphaComponent(0.06)
        tokenCard.cornerRadius = 12

        let trendBody = column([trendCaption, trendSparkline], spacing: 8)
        trendBody.alignment = .leading
        trendCard.contentView = trendBody
        trendCard.contentInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        trendCard.fillColor = NSColor.labelColor.withAlphaComponent(0.06)
        trendCard.cornerRadius = 12
        trendCard.isHidden = true
        trendSparkline.widthAnchor.constraint(equalTo: trendBody.widthAnchor).isActive = true

        let divider = Hairline()
        let metricsColumn = NSView()
        metricsColumn.translatesAutoresizingMaskIntoConstraints = false
        weeklyRow.translatesAutoresizingMaskIntoConstraints = false
        monthlyRow.translatesAutoresizingMaskIntoConstraints = false
        metricsColumn.addSubview(weeklyRow)
        metricsColumn.addSubview(divider)
        metricsColumn.addSubview(monthlyRow)
        NSLayoutConstraint.activate([
            weeklyRow.topAnchor.constraint(equalTo: metricsColumn.topAnchor),
            weeklyRow.leadingAnchor.constraint(equalTo: metricsColumn.leadingAnchor),
            weeklyRow.trailingAnchor.constraint(equalTo: metricsColumn.trailingAnchor),

            divider.topAnchor.constraint(equalTo: weeklyRow.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: metricsColumn.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: metricsColumn.trailingAnchor),

            monthlyRow.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: 12),
            monthlyRow.leadingAnchor.constraint(equalTo: metricsColumn.leadingAnchor),
            monthlyRow.trailingAnchor.constraint(equalTo: metricsColumn.trailingAnchor),
            monthlyRow.bottomAnchor.constraint(equalTo: metricsColumn.bottomAnchor)
        ])

        metricsCard.contentView = metricsColumn
        metricsCard.contentInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        metricsCard.fillColor = NSColor.labelColor.withAlphaComponent(0.06)
        metricsCard.cornerRadius = 12

        signedInStack.orientation = .vertical
        signedInStack.alignment = .leading
        signedInStack.spacing = 12
        signedInStack.translatesAutoresizingMaskIntoConstraints = false
        [creditCard, alertBanner, tokenCard, trendCard, metricsCard, footerLabel].forEach {
            signedInStack.addArrangedSubview($0)
        }
        creditCard.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tokenCard.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trendCard.setContentHuggingPriority(.defaultLow, for: .horizontal)
        metricsCard.setContentHuggingPriority(.defaultLow, for: .horizontal)
        alertBanner.setContentHuggingPriority(.defaultLow, for: .horizontal)
        [creditCard, alertBanner, tokenCard, trendCard, metricsCard, footerLabel].forEach {
            $0.setContentHuggingPriority(.required, for: .vertical)
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }

        let signedOutTitle = NSTextField(labelWithString: "尚未登录")
        configureLabel(signedOutTitle, font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        let signedOutBody = NSTextField(labelWithString: "登录后可在此查看周用量、本月额外消耗和剩余 Credit。")
        configureLabel(signedOutBody, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        signedOutBody.maximumNumberOfLines = 3
        signedOutBody.lineBreakMode = .byWordWrapping
        pinWrappingWidth(signedOutBody, width: 276)

        let signedOutCard = RoundedPanel()
        signedOutCard.contentView = column([signedOutTitle, signedOutBody], spacing: 6)
        signedOutCard.contentInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        signedOutCard.fillColor = NSColor.labelColor.withAlphaComponent(0.045)
        signedOutCard.cornerRadius = 12

        signedOutStack.orientation = .vertical
        signedOutStack.alignment = .leading
        signedOutStack.spacing = 0
        signedOutStack.translatesAutoresizingMaskIntoConstraints = false
        signedOutStack.addArrangedSubview(signedOutCard)

        styleSecondaryButton(refreshButton, title: "刷新", symbol: "arrow.clockwise", action: #selector(refreshClicked))
        styleSecondaryButton(dashboardButton, title: "网页", symbol: "safari", action: #selector(dashboardClicked))
        configureAuthButton(title: "登录账号", symbol: "person.crop.circle.badge.checkmark", action: #selector(signInClicked))
        configureMoreButton()

        let primaryActions = NSStackView(views: [refreshButton, dashboardButton, authButton])
        primaryActions.orientation = .horizontal
        primaryActions.spacing = 6
        primaryActions.distribution = .fillEqually
        primaryActions.translatesAutoresizingMaskIntoConstraints = false

        actionsRow.setViews([primaryActions, moreButton], in: .leading)
        actionsRow.orientation = .horizontal
        actionsRow.alignment = .centerY
        actionsRow.spacing = 8
        actionsRow.distribution = .fill
        actionsRow.translatesAutoresizingMaskIntoConstraints = false
        primaryActions.setContentHuggingPriority(.defaultLow, for: .horizontal)
        moreButton.setContentHuggingPriority(.required, for: .horizontal)

        // Absorbs any leftover vertical space so the credit block never stretches.
        let flexibleSpace = NSView()
        flexibleSpace.translatesAutoresizingMaskIntoConstraints = false
        flexibleSpace.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .vertical)
        flexibleSpace.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(1), for: .vertical)

        [headerRow, signedInStack, signedOutStack, errorLabel, flexibleSpace, actionsRow].forEach {
            rootStack.addArrangedSubview($0)
        }
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        // The spacer only absorbs leftover height. Default spacing on both
        // sides makes the fitted popover 12pt short, so the stack shifts up.
        rootStack.setCustomSpacing(0, after: flexibleSpace)
        rootStack.distribution = .fill
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rootStack)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 336),
            rootStack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),

            headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            signedInStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            signedOutStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            actionsRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            moreButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 72),
            moreButton.heightAnchor.constraint(equalToConstant: 28),
            metricsCard.widthAnchor.constraint(equalTo: signedInStack.widthAnchor),
            tokenCard.widthAnchor.constraint(equalTo: signedInStack.widthAnchor),
            trendCard.widthAnchor.constraint(equalTo: signedInStack.widthAnchor),
            creditCard.widthAnchor.constraint(equalTo: signedInStack.widthAnchor),
            signedOutCard.widthAnchor.constraint(equalTo: signedOutStack.widthAnchor),
            creditBody.widthAnchor.constraint(equalTo: creditCard.widthAnchor, constant: -28)
        ])

        [headerRow, signedInStack, signedOutStack, errorLabel, actionsRow].forEach {
            $0.setContentHuggingPriority(.required, for: .vertical)
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }
    }

    private func configureMoreButton() {
        moreButton.bezelStyle = .rounded
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.autoenablesItems = false
        if #available(macOS 14.0, *) {
            moreButton.controlSize = .regular
        }
        rebuildMoreMenu()
    }

    private func rebuildMoreMenu() {
        let menu = NSMenu()
        let titleItem = NSMenuItem(title: "更多", action: nil, keyEquivalent: "")
        titleItem.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "更多")
        menu.addItem(titleItem)

        if showingSignedIn {
            let signOutItem = NSMenuItem(
                title: "退出登录…",
                action: #selector(signOutClicked),
                keyEquivalent: ""
            )
            signOutItem.target = self
            signOutItem.image = NSImage(
                systemSymbolName: "rectangle.portrait.and.arrow.right",
                accessibilityDescription: nil
            )
            menu.addItem(signOutItem)
        }

        let quitItem = NSMenuItem(
            title: "退出应用…",
            action: #selector(quitClicked),
            keyEquivalent: ""
        )
        quitItem.target = self
        quitItem.image = NSImage(systemSymbolName: "xmark.circle", accessibilityDescription: nil)
        menu.addItem(quitItem)

        moreButton.menu = menu
        moreButton.selectItem(at: 0)
    }

    private func confirmDestructive(title: String, message: String, confirmTitle: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func configureAuthButton(title: String, symbol: String, action: Selector) {
        authButton.title = title
        authButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        authButton.target = self
        authButton.action = action
        authButton.imagePosition = .imageLeading
        authButton.bezelStyle = .rounded
        authButton.setButtonType(.momentaryPushIn)
        authButton.isBordered = true
        authButton.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 14.0, *) {
            authButton.controlSize = .regular
        }
    }

    /// Keep wrapping labels from reporting a single-line intrinsic width.
    private func pinWrappingWidth(_ label: NSTextField, width: CGFloat) {
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        label.preferredMaxLayoutWidth = width
    }

    private func configureLabel(_ label: NSTextField, font: NSFont, color: NSColor) {
        label.font = font
        label.textColor = color
        label.isEditable = false
        label.isBordered = false
        label.drawsBackground = false
        label.backgroundColor = .clear
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.defaultHigh, for: .vertical)
    }

    private func color(for alert: UsageAlertLevel) -> NSColor {
        switch alert {
        case .normal: return .labelColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }

    private func styleSecondaryButton(_ button: NSButton, title: String, symbol: String, action: Selector) {
        button.title = title
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    private func row(left: NSView, right: NSView, spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: [left, right])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        right.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return stack
    }

    private func column(_ views: [NSView], spacing: CGFloat = 4) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    @objc private func refreshClicked() { onRefresh?() }
    @objc private func signInClicked() { onSignIn?() }
    @objc private func dashboardClicked() { onOpenDashboard?() }

    @objc private func signOutClicked() {
        guard confirmDestructive(
            title: "退出登录？",
            message: "将清除本机保存的会话，之后需要重新登录才能查看用量。",
            confirmTitle: "退出登录"
        ) else { return }
        onSignOut?()
    }

    @objc private func quitClicked() {
        guard confirmDestructive(
            title: "退出应用？",
            message: "退出后菜单栏将不再显示用量信息。",
            confirmTitle: "退出"
        ) else { return }
        onQuit?()
    }
}

// MARK: - Supporting views

@MainActor
private final class MetricRowView: NSView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let valueLabel = CrossfadeLabelHost(
        text: "—",
        size: 13,
        weight: .semibold,
        alignment: .trailing
    )
    private let detailLabel = NSTextField(labelWithString: "")
    private let progress = ProgressTrackView()
    private let composition = IncludedExtraBar()
    private let showsProgress: Bool
    private let showsComposition: Bool
    private var barHeight: NSLayoutConstraint?
    private var barTopSpacing: NSLayoutConstraint?
    private var detailTopSpacing: NSLayoutConstraint?

    init(icon: String, title: String, showsProgress: Bool, showsComposition: Bool = false) {
        self.showsProgress = showsProgress
        self.showsComposition = showsComposition
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        iconView.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        iconView.contentTintColor = .secondaryLabelColor
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.stringValue = title
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.isBordered = false
        titleLabel.drawsBackground = false
        titleLabel.alignment = .left
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 72).isActive = true

        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .tertiaryLabelColor
        detailLabel.isBordered = false
        detailLabel.drawsBackground = false
        detailLabel.alignment = .left
        detailLabel.maximumNumberOfLines = 2
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        detailLabel.preferredMaxLayoutWidth = 280
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        progress.isHidden = true
        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)

        composition.isHidden = true
        composition.translatesAutoresizingMaskIntoConstraints = false
        composition.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let barHeight = progress.heightAnchor.constraint(equalToConstant: 0)
        let barTopSpacing = progress.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 0)
        let detailTopSpacing = detailLabel.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 6)
        self.barHeight = barHeight
        self.barTopSpacing = barTopSpacing
        self.detailTopSpacing = detailTopSpacing

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(valueLabel)
        addSubview(progress)
        addSubview(composition)
        addSubview(detailLabel)

        // Equal-height must be activated only after both views share a superview.
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            valueLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            valueLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            valueLabel.leadingAnchor.constraint(greaterThanOrEqualTo: titleLabel.trailingAnchor, constant: 8),

            barTopSpacing,
            progress.leadingAnchor.constraint(equalTo: leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: trailingAnchor),
            barHeight,

            composition.topAnchor.constraint(equalTo: progress.topAnchor),
            composition.leadingAnchor.constraint(equalTo: progress.leadingAnchor),
            composition.trailingAnchor.constraint(equalTo: progress.trailingAnchor),
            composition.heightAnchor.constraint(equalTo: progress.heightAnchor),

            detailTopSpacing,
            detailLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            detailLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(
        value: String,
        detail: String,
        progress fraction: Double?,
        composition parts: (included: Double, extra: Double)? = nil,
        alert: UsageAlertLevel = .normal,
        animated: Bool = false
    ) {
        let valueColor: NSColor
        switch alert {
        case .normal:
            valueColor = .labelColor
        case .warning:
            valueColor = .systemOrange
        case .critical:
            valueColor = .systemRed
        }
        valueLabel.set(text: value, color: valueColor, animated: animated)
        detailLabel.stringValue = detail

        let showBar: Bool
        if showsComposition, let parts {
            self.progress.isHidden = true
            self.composition.isHidden = false
            self.composition.includedRatio = parts.included
            self.composition.extraRatio = parts.extra
            showBar = true
        } else if showsProgress, let fraction {
            self.composition.isHidden = true
            self.progress.isHidden = false
            self.progress.progress = fraction
            showBar = true
        } else {
            self.progress.isHidden = true
            self.composition.isHidden = true
            showBar = false
        }
        barHeight?.constant = showBar ? 6 : 0
        barTopSpacing?.constant = showBar ? 8 : 0
        detailTopSpacing?.constant = 6
        needsLayout = true
    }
}

@MainActor
private final class ProgressTrackView: NSView {
    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds.insetBy(dx: 0, dy: 0)
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = bounds.height / 2

        // Track must stay visible on light popover backgrounds.
        NSColor.separatorColor.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let clamped = min(max(progress, 0), 1)
        guard clamped > 0 else { return }

        var fill = bounds
        fill.size.width = max(bounds.height, bounds.width * CGFloat(clamped))

        // Orange/red = warning only. Normal fill matches Included blue.
        let color: NSColor
        if clamped >= 0.9 {
            color = .systemRed
        } else if clamped >= 0.7 {
            color = .systemOrange
        } else {
            color = UsageChrome.quota
        }
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}

@MainActor
private final class RoundedPanel: NSView {
    var fillColor: NSColor = .clear {
        didSet { needsDisplay = true }
    }

    var cornerRadius: CGFloat = 12 {
        didSet { needsDisplay = true }
    }

    var contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) {
        didSet { updateContentConstraints() }
    }

    var contentView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            guard let contentView else { return }
            contentView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(contentView)
            updateContentConstraints()
        }
    }

    private var contentConstraints: [NSLayoutConstraint] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: cornerRadius, yRadius: cornerRadius).fill()
    }

    private func updateContentConstraints() {
        guard let contentView else { return }
        NSLayoutConstraint.deactivate(contentConstraints)
        contentConstraints = [
            contentView.topAnchor.constraint(equalTo: topAnchor, constant: contentInsets.top),
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: contentInsets.left),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -contentInsets.right),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -contentInsets.bottom)
        ]
        NSLayoutConstraint.activate(contentConstraints)
    }
}

@MainActor
private final class IncludedExtraBar: NSView {
    var includedRatio: Double = 0 {
        didSet { needsDisplay = true }
    }
    /// Explicit extra share so (0, 0) can mean "no usage" (empty track),
    /// instead of deriving extra as `1 - included` which paints full orange.
    var extraRatio: Double = 0 {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 6)
    }

    override func draw(_ dirtyRect: NSRect) {
        let bounds = self.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let radius = bounds.height / 2
        NSColor.separatorColor.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let included = min(max(includedRatio, 0), 1)
        let extra = min(max(extraRatio, 0), 1)
        guard included > 0 || extra > 0 else { return }

        if extra <= 0 {
            UsageChrome.included.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            return
        }

        let total = max(included + extra, .leastNonzeroMagnitude)
        let includedWidth = bounds.width * CGFloat(included / total)
        if includedWidth > 0 {
            var fill = bounds
            fill.size.width = includedWidth
            UsageChrome.included.setFill()
            NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
        }
        let extraWidth = bounds.width - includedWidth
        if extraWidth > 0.5 {
            var fill = bounds
            fill.origin.x = bounds.origin.x + includedWidth
            fill.size.width = extraWidth
            UsageChrome.extra.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
        }
    }
}

@MainActor
private final class SparklineView: NSView {
    private var points: [TokenDayPoint] = []
    private var values: [Double] = []
    private var peakIndex: Int?
    private var hoverIndex: Int?
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 48)
    }

    func apply(points: [TokenDayPoint]) {
        self.points = points
        values = points.map { Double($0.tokens) }
        if let maxValue = values.max(), maxValue > 0 {
            peakIndex = values.firstIndex(of: maxValue)
        } else {
            peakIndex = nil
        }
        hoverIndex = nil
        toolTip = nil
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let options: NSTrackingArea.Options = [
            .activeAlways,
            .mouseMoved,
            .mouseEnteredAndExited,
            .inVisibleRect
        ]
        let area = NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        let next = nearestIndex(at: location)
        guard next != hoverIndex else { return }
        hoverIndex = next
        if let next, next < points.count {
            let point = points[next]
            toolTip = "\(UsageFormat.resetDate(point.dayStart)) · \(UsageFormat.tokens(point.tokens))"
        } else {
            toolTip = nil
        }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard hoverIndex != nil else { return }
        hoverIndex = nil
        toolTip = nil
        needsDisplay = true
    }

    private func chartBounds() -> NSRect {
        bounds.insetBy(dx: 2, dy: 10)
    }

    private func nearestIndex(at location: NSPoint) -> Int? {
        let chart = chartBounds()
        guard values.count >= 2, chart.width > 0 else { return nil }
        let step = chart.width / CGFloat(values.count - 1)
        let raw = Int(round((location.x - chart.minX) / step))
        return min(max(raw, 0), values.count - 1)
    }

    private func point(at index: Int, in chart: NSRect, maxValue: Double) -> NSPoint {
        let step = chart.width / CGFloat(values.count - 1)
        let x = chart.minX + CGFloat(index) * step
        let y = chart.minY + chart.height * CGFloat(values[index] / maxValue)
        return NSPoint(x: x, y: y)
    }

    /// Catmull-Rom → cubic Bézier. Path must already be at `samples[0]`.
    private func appendSmoothSegments(to path: NSBezierPath, through samples: [NSPoint]) {
        guard samples.count >= 2 else { return }
        if samples.count == 2 {
            path.line(to: samples[1])
            return
        }
        let tension: CGFloat = 1.0 / 6.0
        for index in 0..<(samples.count - 1) {
            let p0 = samples[max(index - 1, 0)]
            let p1 = samples[index]
            let p2 = samples[index + 1]
            let p3 = samples[min(index + 2, samples.count - 1)]
            let cp1 = NSPoint(
                x: p1.x + (p2.x - p0.x) * tension,
                y: p1.y + (p2.y - p0.y) * tension
            )
            let cp2 = NSPoint(
                x: p2.x - (p3.x - p1.x) * tension,
                y: p2.y - (p3.y - p1.y) * tension
            )
            path.curve(to: p2, controlPoint1: cp1, controlPoint2: cp2)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let chart = chartBounds()
        guard chart.width > 0, chart.height > 0 else { return }

        NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
        let baseline = NSBezierPath()
        baseline.move(to: NSPoint(x: chart.minX, y: chart.minY))
        baseline.line(to: NSPoint(x: chart.maxX, y: chart.minY))
        baseline.lineWidth = 1
        baseline.stroke()

        guard values.count >= 2 else { return }
        let maxValue = max(values.max() ?? 1, 1)
        let samples = values.indices.map { point(at: $0, in: chart, maxValue: maxValue) }

        let line = NSBezierPath()
        line.move(to: samples[0])
        appendSmoothSegments(to: line, through: samples)

        let fill = NSBezierPath()
        fill.move(to: NSPoint(x: samples[0].x, y: chart.minY))
        fill.line(to: samples[0])
        appendSmoothSegments(to: fill, through: samples)
        fill.line(to: NSPoint(x: samples[samples.count - 1].x, y: chart.minY))
        fill.close()

        UsageChrome.included.withAlphaComponent(0.14).setFill()
        fill.fill()

        UsageChrome.included.setStroke()
        line.lineWidth = 1.8
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        line.stroke()

        if let peakIndex, peakIndex < values.count, hoverIndex == nil {
            let p = point(at: peakIndex, in: chart, maxValue: maxValue)
            let dot = NSRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)
            UsageChrome.extra.setFill()
            NSBezierPath(ovalIn: dot).fill()
        }

        guard let hoverIndex, hoverIndex < points.count else { return }
        let focus = point(at: hoverIndex, in: chart, maxValue: maxValue)

        NSColor.separatorColor.withAlphaComponent(0.55).setStroke()
        let guide = NSBezierPath()
        guide.move(to: NSPoint(x: focus.x, y: chart.minY))
        guide.line(to: NSPoint(x: focus.x, y: chart.maxY))
        guide.lineWidth = 1
        guide.stroke()

        let outer = NSRect(x: focus.x - 4.5, y: focus.y - 4.5, width: 9, height: 9)
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(ovalIn: outer).fill()
        UsageChrome.included.setFill()
        NSBezierPath(ovalIn: NSRect(x: focus.x - 3, y: focus.y - 3, width: 6, height: 6)).fill()

        let label = "\(UsageFormat.resetDate(points[hoverIndex].dayStart))  \(UsageFormat.tokens(points[hoverIndex].tokens))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let padding = NSSize(width: 8, height: 4)
        let boxSize = NSSize(width: textSize.width + padding.width * 2, height: textSize.height + padding.height * 2)
        var boxOrigin = NSPoint(
            x: focus.x - boxSize.width / 2,
            y: min(bounds.maxY - boxSize.height - 1, focus.y + 8)
        )
        boxOrigin.x = min(max(boxOrigin.x, bounds.minX + 1), bounds.maxX - boxSize.width - 1)
        if boxOrigin.y + boxSize.height > bounds.maxY - 1 {
            boxOrigin.y = max(bounds.minY + 1, focus.y - boxSize.height - 8)
        }
        let box = NSRect(origin: boxOrigin, size: boxSize)
        NSColor.controlBackgroundColor.withAlphaComponent(0.96).setFill()
        NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6).fill()
        NSColor.separatorColor.withAlphaComponent(0.5).setStroke()
        let border = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        border.lineWidth = 1
        border.stroke()
        (label as NSString).draw(
            at: NSPoint(x: box.minX + padding.width, y: box.minY + padding.height - 1),
            withAttributes: attrs
        )
    }
}

@MainActor
private final class PillLabel: NSView {
    enum Style {
        case plan
        case status(UsageAlertLevel)
    }

    private let label = NSTextField(labelWithString: "")
    private var style: Style = .plan

    init(text: String, style: Style = .plan) {
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        self.style = style

        label.stringValue = text
        label.font = .systemFont(ofSize: 10, weight: .semibold)
        label.isBordered = false
        label.drawsBackground = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        applyStyleColors()

        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        fillColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    func setText(_ text: String, style: Style? = nil) {
        label.stringValue = text
        if let style {
            self.style = style
            applyStyleColors()
        }
        needsDisplay = true
    }

    private var fillColor: NSColor {
        switch style {
        case .plan:
            return UsageChrome.brand.withAlphaComponent(0.16)
        case .status(.normal):
            return UsageChrome.brand.withAlphaComponent(0.16)
        case .status(.warning):
            return NSColor.systemOrange.withAlphaComponent(0.18)
        case .status(.critical):
            return NSColor.systemRed.withAlphaComponent(0.18)
        }
    }

    private func applyStyleColors() {
        switch style {
        case .plan, .status(.normal):
            label.textColor = NSColor(calibratedRed: 0.18, green: 0.45, blue: 0.42, alpha: 1)
        case .status(.warning):
            label.textColor = NSColor.systemOrange
        case .status(.critical):
            label.textColor = NSColor.systemRed
        }
    }
}

@MainActor
private final class Hairline: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 1).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.withAlphaComponent(0.7).setFill()
        bounds.fill()
    }
}
