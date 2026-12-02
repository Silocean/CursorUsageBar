import AppKit

@MainActor
final class UsagePanelView: NSView {
    var onRefresh: (() -> Void)?
    var onSignIn: (() -> Void)?
    var onSignOut: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onQuit: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "Cursor Usage")
    private let subtitleLabel = NSTextField(labelWithString: "菜单栏查看账号用量")
    private let weeklyTitle = NSTextField(labelWithString: "Weekly included")
    private let weeklyValue = NSTextField(labelWithString: "—")
    private let weeklyDetail = NSTextField(labelWithString: "")
    private let weeklyBar = NSProgressIndicator()
    private let monthlyTitle = NSTextField(labelWithString: "Additional usage")
    private let monthlyValue = NSTextField(labelWithString: "—")
    private let monthlyDetail = NSTextField(labelWithString: "")
    private let creditTitle = NSTextField(labelWithString: "Credit balance")
    private let creditValue = NSTextField(labelWithString: "—")
    private let creditDetail = NSTextField(labelWithString: "剩余额度")
    private let footerLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(labelWithString: "")

    private let refreshButton = NSButton(title: "刷新", target: nil, action: nil)
    private let dashboardButton = NSButton(title: "浏览器打开", target: nil, action: nil)
    private let authButton = NSButton(title: "登录账号", target: nil, action: nil)
    private let quitButton = NSButton(title: "退出", target: nil, action: nil)

    private let signedInStack = NSStackView()
    private let signedOutStack = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 320, height: 360)
    }

    func apply(service: UsageService) {
        if service.isSignedIn, let snapshot = service.snapshot {
            signedInStack.isHidden = false
            signedOutStack.isHidden = true
            subtitleLabel.stringValue = "\(snapshot.account.email) · \(snapshot.account.planName)"

            weeklyValue.stringValue = UsageFormat.percentValue(snapshot.weeklyPercent)
            weeklyDetail.stringValue =
                "\(UsageFormat.dollars(cents: snapshot.weeklyUsedCents)) / \(UsageFormat.dollars(cents: snapshot.weeklyBudgetCents)) · 重置 \(UsageFormat.resetDate(snapshot.weeklyResetsAt))"
            weeklyBar.doubleValue = snapshot.weeklyPercent * 100

            monthlyValue.stringValue = UsageFormat.dollars(cents: snapshot.monthlyUsedCents)
            monthlyDetail.stringValue = "本月已用 · 重置 \(UsageFormat.resetDate(snapshot.monthlyResetsAt))"

            creditValue.stringValue = UsageFormat.dollars(cents: snapshot.creditAvailableCents)
            creditDetail.stringValue = "剩余额度"
            footerLabel.stringValue = "更新于 \(UsageFormat.fetchedAt(snapshot.fetchedAt))"

            authButton.title = "退出登录"
            authButton.action = #selector(signOutClicked)
        } else {
            signedInStack.isHidden = true
            signedOutStack.isHidden = false
            subtitleLabel.stringValue = "登录后显示周用量和 Credit 余额"
            footerLabel.stringValue = ""
            authButton.title = "登录账号"
            authButton.action = #selector(signInClicked)
        }

        refreshButton.isEnabled = !service.isRefreshing && service.isSignedIn
        refreshButton.title = service.isRefreshing ? "刷新中…" : "刷新"
        dashboardButton.isEnabled = true

        if let error = service.lastError, !error.isEmpty {
            errorLabel.isHidden = false
            errorLabel.stringValue = error
        } else {
            errorLabel.isHidden = true
            errorLabel.stringValue = ""
        }
    }

    private func setup() {
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        configureLabel(titleLabel, font: .systemFont(ofSize: 15, weight: .semibold), color: .labelColor)
        configureLabel(subtitleLabel, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        configureLabel(weeklyTitle, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        configureLabel(weeklyValue, font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        configureLabel(weeklyDetail, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        configureLabel(monthlyTitle, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        configureLabel(monthlyValue, font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        configureLabel(monthlyDetail, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        configureLabel(creditTitle, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        configureLabel(creditValue, font: .monospacedDigitSystemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        configureLabel(creditDetail, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        configureLabel(footerLabel, font: .systemFont(ofSize: 11), color: .secondaryLabelColor)
        configureLabel(errorLabel, font: .systemFont(ofSize: 11), color: .systemRed)
        errorLabel.maximumNumberOfLines = 3
        errorLabel.lineBreakMode = .byWordWrapping
        weeklyDetail.maximumNumberOfLines = 2
        weeklyDetail.lineBreakMode = .byWordWrapping
        monthlyDetail.maximumNumberOfLines = 2
        monthlyDetail.lineBreakMode = .byWordWrapping

        weeklyBar.isIndeterminate = false
        weeklyBar.minValue = 0
        weeklyBar.maxValue = 100
        weeklyBar.doubleValue = 0
        weeklyBar.style = .bar
        weeklyBar.translatesAutoresizingMaskIntoConstraints = false
        weeklyBar.heightAnchor.constraint(equalToConstant: 8).isActive = true

        let header = row(left: iconView("chart.bar.xaxis"), right: column([titleLabel, subtitleLabel]), spacing: 10)

        let weeklyHeader = row(left: weeklyTitle, right: weeklyValue)
        let weeklyBlock = column([weeklyHeader, weeklyBar, weeklyDetail], spacing: 6)

        let monthlyHeader = row(left: monthlyTitle, right: monthlyValue)
        let monthlyBlock = column([monthlyHeader, monthlyDetail], spacing: 6)

        let creditHeader = row(left: creditTitle, right: creditValue)
        let creditBlock = column([creditHeader, creditDetail], spacing: 6)

        signedInStack.orientation = .vertical
        signedInStack.alignment = .leading
        signedInStack.spacing = 12
        signedInStack.translatesAutoresizingMaskIntoConstraints = false
        [weeklyBlock, monthlyBlock, creditBlock, footerLabel].forEach { signedInStack.addArrangedSubview($0) }

        let signedOutTitle = NSTextField(labelWithString: "尚未登录")
        configureLabel(signedOutTitle, font: .systemFont(ofSize: 13, weight: .semibold), color: .labelColor)
        let signedOutBody = NSTextField(labelWithString: "点击下方登录。登录窗口仅用于账号授权，日常查看请用这个下拉面板。")
        configureLabel(signedOutBody, font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
        signedOutBody.maximumNumberOfLines = 3
        signedOutBody.lineBreakMode = .byWordWrapping

        signedOutStack.orientation = .vertical
        signedOutStack.alignment = .leading
        signedOutStack.spacing = 8
        signedOutStack.translatesAutoresizingMaskIntoConstraints = false
        signedOutStack.addArrangedSubview(signedOutTitle)
        signedOutStack.addArrangedSubview(signedOutBody)

        styleButton(refreshButton, action: #selector(refreshClicked))
        styleButton(dashboardButton, action: #selector(dashboardClicked))
        styleButton(authButton, action: #selector(signInClicked))
        styleButton(quitButton, action: #selector(quitClicked))

        let topButtons = NSStackView(views: [refreshButton, dashboardButton])
        topButtons.orientation = .horizontal
        topButtons.spacing = 8
        topButtons.distribution = .fillEqually

        let bottomButtons = NSStackView(views: [authButton, quitButton])
        bottomButtons.orientation = .horizontal
        bottomButtons.spacing = 8
        bottomButtons.distribution = .fillEqually

        let root = NSStackView(views: [
            header,
            separator(),
            signedInStack,
            signedOutStack,
            errorLabel,
            separator(),
            topButtons,
            bottomButtons
        ])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            widthAnchor.constraint(equalToConstant: 320),
            topButtons.widthAnchor.constraint(equalTo: root.widthAnchor),
            bottomButtons.widthAnchor.constraint(equalTo: root.widthAnchor),
            weeklyBar.widthAnchor.constraint(equalTo: root.widthAnchor),
            signedInStack.widthAnchor.constraint(equalTo: root.widthAnchor),
            signedOutStack.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
    }

    private func configureLabel(_ label: NSTextField, font: NSFont, color: NSColor) {
        label.font = font
        label.textColor = color
        label.isEditable = false
        label.isBordered = false
        label.backgroundColor = .clear
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.defaultHigh, for: .vertical)
    }

    private func styleButton(_ button: NSButton, action: Selector) {
        button.target = self
        button.action = action
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    private func iconView(_ name: String) -> NSView {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        let view = NSImageView(image: image ?? NSImage())
        view.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        view.contentTintColor = .controlAccentColor
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 28).isActive = true
        view.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return view
    }

    private func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        return box
    }

    private func row(left: NSView, right: NSView, spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: [left, right])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        right.setContentHuggingPriority(.required, for: .horizontal)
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
    @objc private func signOutClicked() { onSignOut?() }
    @objc private func dashboardClicked() { onOpenDashboard?() }
    @objc private func quitClicked() { onQuit?() }
}
