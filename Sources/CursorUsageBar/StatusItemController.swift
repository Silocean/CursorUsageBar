import AppKit

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let panelView = UsagePanelView(frame: .zero)
    private let service = UsageService.shared
    private let loginController = LoginWindowController()
    private var isLoggingIn = false
    private var eventMonitor: Any?
    private var displayedWeeklyPercent: Double?
    private var displayedCreditCents: Int?
    private var titleAnimationTask: Task<Void, Never>?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        configureStatusItem()
        configurePopover()
        bindPanelActions()
        service.onChange = { [weak self] in
            self?.render()
        }
        service.bootstrap()
        render()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        button.imagePosition = .noImage
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    private func configurePopover() {
        // Root view of a popover must use frame-based layout for sizing.
        panelView.translatesAutoresizingMaskIntoConstraints = true
        let size = panelView.preferredPopoverSize()
        panelView.frame = NSRect(origin: .zero, size: size)
        let controller = NSViewController()
        controller.view = panelView
        popover.contentViewController = controller
        popover.contentSize = size
        // semitransient keeps the panel interactive while switching token periods.
        popover.behavior = .semitransient
        popover.animates = true
        popover.delegate = self
    }

    private func bindPanelActions() {
        panelView.onRefresh = { [weak self] in
            Task { await self?.service.refresh() }
        }
        panelView.onSignIn = { [weak self] in
            self?.startSignIn()
        }
        panelView.onSignOut = { [weak self] in
            self?.service.signOut()
        }
        panelView.onOpenDashboard = { [weak self] in
            self?.openDashboardInBrowser()
        }
        panelView.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func render() {
        if let snapshot = service.snapshot, service.isSignedIn {
            let dayTokens = snapshot.tokenBoard.map { UsageFormat.tokens($0.day.totalTokens) } ?? "—"
            var tip = """
            \(snapshot.account.email)
            周用量 \(UsageFormat.percentValue(snapshot.weeklyPercent)) · 剩余 \(UsageFormat.dollars(cents: snapshot.weeklyRemainingCents))
            \(UsageFormat.resetCountdown(snapshot.weeklyResetsAt))
            剩余额度 \(UsageFormat.dollars(cents: snapshot.creditAvailableCents))
            今日 Token \(dayTokens)
            """
            if let banner = UsageFormat.alertBanner(snapshot: snapshot) {
                tip += "\n\(banner)"
            }
            statusItem.button?.toolTip = tip
        } else {
            statusItem.button?.toolTip = "Cursor Usage — 点击查看"
        }
        panelView.apply(service: service)
        resizePopoverToFitContent()
        updateMenuBarTitle(animated: true)
    }

    private func resizePopoverToFitContent() {
        let size = panelView.preferredPopoverSize()
        if abs(panelView.frame.height - size.height) > 0.5
            || abs(popover.contentSize.height - size.height) > 0.5 {
            panelView.frame = NSRect(origin: .zero, size: size)
            popover.contentSize = size
        }
    }

    private func updateMenuBarTitle(animated: Bool) {
        guard let button = statusItem.button else { return }

        guard service.isSignedIn, let snapshot = service.snapshot else {
            titleAnimationTask?.cancel()
            titleAnimationTask = nil
            displayedWeeklyPercent = nil
            displayedCreditCents = nil
            button.title = "Usage"
            return
        }

        let targetPercent = snapshot.weeklyPercent
        let targetCents = snapshot.creditAvailableCents
        let fromPercent = displayedWeeklyPercent ?? targetPercent
        let fromCents = displayedCreditCents ?? targetCents
        let percentDelta = abs(targetPercent - fromPercent)
        let centsDelta = abs(targetCents - fromCents)

        // First paint or no meaningful change — set immediately.
        let shouldAnimate = animated
            && displayedWeeklyPercent != nil
            && (percentDelta >= 0.0005 || centsDelta >= 1)

        guard shouldAnimate else {
            titleAnimationTask?.cancel()
            titleAnimationTask = nil
            displayedWeeklyPercent = targetPercent
            displayedCreditCents = targetCents
            button.title = UsageFormat.menuBarTitle(
                weeklyPercent: targetPercent,
                creditCents: targetCents
            )
            return
        }

        titleAnimationTask?.cancel()
        titleAnimationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let duration: CFTimeInterval = 0.55
            let start = CACurrentMediaTime()

            while !Task.isCancelled {
                let progress = min(1, (CACurrentMediaTime() - start) / duration)
                let eased = 1 - pow(1 - progress, 3) // easeOutCubic
                let percent = fromPercent + (targetPercent - fromPercent) * eased
                let cents = Int((Double(fromCents) + Double(targetCents - fromCents) * eased).rounded())

                button.title = UsageFormat.menuBarTitle(
                    weeklyPercent: percent,
                    creditCents: cents
                )
                self.displayedWeeklyPercent = percent
                self.displayedCreditCents = cents

                if progress >= 1 { break }
                try? await Task.sleep(nanoseconds: 16_666_667)
            }

            guard !Task.isCancelled else { return }
            self.displayedWeeklyPercent = targetPercent
            self.displayedCreditCents = targetCents
            button.title = UsageFormat.menuBarTitle(
                weeklyPercent: targetPercent,
                creditCents: targetCents
            )
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            render()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            focusPopover()
            startEventMonitor()
        }
    }

    private func focusPopover() {
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKeyAndOrderFront(nil)
    }

    private func closePopover() {
        popover.performClose(nil)
        stopEventMonitor()
    }

    private func startEventMonitor() {
        stopEventMonitor()
        // Close only when clicking another app; keep clicks inside the popover working.
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func stopEventMonitor() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
    }

    private func startSignIn() {
        guard !isLoggingIn else { return }
        isLoggingIn = true
        closePopover()
        Task {
            defer { isLoggingIn = false }
            do {
                try await loginController.signIn()
                await service.applySignedInSession()
                render()
            } catch is CancellationError {
                // User cancelled login.
            } catch {
                service.reportError(error.localizedDescription)
            }
        }
    }

    private func openDashboardInBrowser() {
        if let url = URL(string: "https://grok.com/dashboard/usage") {
            NSWorkspace.shared.open(url)
        }
    }

    func popoverDidShow(_ notification: Notification) {
        focusPopover()
    }

    func popoverDidClose(_ notification: Notification) {
        stopEventMonitor()
    }
}
