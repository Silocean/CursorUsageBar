import AppKit
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem
    private let popover = NSPopover()
    private var panelView: UsagePanelView!
    private let service = UsageService.shared
    private let loginController = LoginWindowController()
    private var isLoggingIn = false
    private var eventMonitor: Any?
    private let titleModel = MenuBarTitleModel()
    private var titleHost: NSHostingView<MenuBarTitleView>?
    private var didAttemptStatusItemRecovery = false

    override init() {
        // Create the status item first — before any heavy view hierarchy —
        // so Control Center sees a real host even if panel setup fails later.
        statusItem = NSStatusBar.system.statusItem(withLength: 88)
        super.init()
        statusItem.autosaveName = "CursorUsageBar.StatusItem.v5"
        statusItem.isVisible = true
        configureStatusItem()
        appendBootLog("status item configured button=\(statusItem.button != nil)")

        panelView = UsagePanelView(frame: .zero)
        appendBootLog("panel view created")
        configurePopover()
        bindPanelActions()
        service.onChange = { [weak self] in
            self?.render()
        }
        service.bootstrap()
        render()
        appendBootLog("StatusItemController ready")

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.ensureStatusItemVisible()
        }
    }

    private func ensureStatusItemVisible() {
        guard !didAttemptStatusItemRecovery else { return }
        let frame = statusItem.button?.window?.frame ?? .zero
        let hasWindow = statusItem.button?.window != nil
        appendBootLog("visibility check frame=\(NSStringFromRect(frame)) hasWindow=\(hasWindow)")
        guard frame.width < 1 || !hasWindow else { return }

        didAttemptStatusItemRecovery = true
        appendBootLog("recreating status item")
        NSStatusBar.system.removeStatusItem(statusItem)

        let replacement = NSStatusBar.system.statusItem(withLength: 88)
        replacement.autosaveName = "CursorUsageBar.StatusItem.v5.recovered"
        replacement.isVisible = true
        statusItem = replacement
        titleHost = nil
        configureStatusItem()
        updateMenuBarTitle(animated: false)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else {
            appendBootLog("statusItem.button is nil")
            return
        }
        // SwiftUI host owns the visible label (numericText transitions).
        button.title = ""
        button.image = nil
        button.imagePosition = .noImage
        button.appearsDisabled = false
        button.isEnabled = true
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Cursor Usage"

        titleHost?.removeFromSuperview()
        let host = NSHostingView(rootView: MenuBarTitleView(model: titleModel))
        host.sizingOptions = [.intrinsicContentSize]
        host.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 4),
            host.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -4),
            host.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        titleHost = host

        statusItem.isVisible = true
        resizeStatusItemToTitle()
    }

    private func configurePopover() {
        panelView.translatesAutoresizingMaskIntoConstraints = true
        let size = NSSize(width: 336, height: 520)
        panelView.frame = NSRect(origin: .zero, size: size)
        let controller = NSViewController()
        controller.view = panelView
        popover.contentViewController = controller
        popover.contentSize = size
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
            self?.closePopover()
            self?.openDashboardInBrowser()
        }
        panelView.onQuit = {
            NSApp.terminate(nil)
        }
    }

    private func render() {
        if let snapshot = service.snapshot, service.isSignedIn {
            let dayLine: String
            if let day = snapshot.tokenBoard?.day {
                dayLine = "今日 \(UsageFormat.tokensAndCost(tokens: day.totalTokens, cost: day.contractedCost))"
            } else {
                dayLine = "今日 Token —"
            }
            var tip = """
            \(snapshot.account.email) · \(snapshot.statusBadgeText)
            周用量 \(UsageFormat.percentValue(snapshot.weeklyPercent)) · 剩余 \(UsageFormat.dollars(cents: snapshot.weeklyRemainingCents))
            \(UsageFormat.resetCountdown(snapshot.weeklyResetsAt))
            剩余额度 \(UsageFormat.dollars(cents: snapshot.creditAvailableCents))
            \(dayLine)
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
        let frame = panelView.frame
        let drifted = frame.origin != .zero || panelView.bounds.origin != .zero
        let sizeChanged = abs(frame.width - size.width) > 0.5
            || abs(frame.height - size.height) > 0.5
            || abs(popover.contentSize.width - size.width) > 0.5
            || abs(popover.contentSize.height - size.height) > 0.5
        guard drifted || sizeChanged else { return }
        // A non-zero origin sticks after a later refresh and shifts every label left.
        panelView.setBoundsOrigin(.zero)
        panelView.frame = NSRect(origin: .zero, size: size)
        popover.contentSize = size
    }

    private func updateMenuBarTitle(animated: Bool) {
        let apply = { [self] in
            if service.isSignedIn, let snapshot = service.snapshot {
                titleModel.signedIn = true
                titleModel.weeklyPercent = snapshot.weeklyPercent
                titleModel.creditCents = snapshot.creditAvailableCents
            } else {
                titleModel.signedIn = false
            }
        }

        if animated {
            withAnimation(.snappy(duration: 0.28), apply)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, apply)
        }
        resizeStatusItemToTitle()
    }

    private func resizeStatusItemToTitle() {
        guard let host = titleHost else {
            statusItem.length = 88
            return
        }
        host.invalidateIntrinsicContentSize()
        host.layoutSubtreeIfNeeded()
        let width = ceil(host.fittingSize.width) + 10
        statusItem.length = max(72, width)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            closePopover()
        } else {
            showPopover(relativeTo: button)
        }
    }

    private func showPopover(relativeTo button: NSStatusBarButton) {
        render()
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        focusPopover()
        startEventMonitor()
    }

    private func focusPopover() {
        guard let window = popover.contentViewController?.view.window else { return }
        window.makeKeyAndOrderFront(nil)
    }

    private func closePopover() {
        guard popover.isShown else {
            stopEventMonitor()
            return
        }
        popover.performClose(nil)
        stopEventMonitor()
    }

    private func startEventMonitor() {
        stopEventMonitor()
        // Close when clicking outside. Clicks on the status item itself must be
        // ignored here — otherwise mouseDown closes and mouseUp immediately reopens.
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isMouseInsideStatusItem() { return }
                self.closePopover()
            }
        }
    }

    private func isMouseInsideStatusItem() -> Bool {
        guard let button = statusItem.button,
              let window = button.window else { return false }
        let rectInWindow = button.convert(button.bounds, to: nil)
        let rectInScreen = window.convertToScreen(rectInWindow)
        return rectInScreen.contains(NSEvent.mouseLocation)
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
