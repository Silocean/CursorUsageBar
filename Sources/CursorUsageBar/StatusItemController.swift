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
        let controller = NSViewController()
        controller.view = panelView
        panelView.frame = NSRect(x: 0, y: 0, width: 320, height: 360)
        popover.contentViewController = controller
        popover.contentSize = NSSize(width: 320, height: 360)
        popover.behavior = .transient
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
        guard let button = statusItem.button else { return }
        button.title = UsageFormat.menuBarTitle(
            snapshot: service.snapshot,
            signedIn: service.isSignedIn
        )
        if let snapshot = service.snapshot, service.isSignedIn {
            button.toolTip = """
            \(snapshot.account.email)
            周用量 \(UsageFormat.percentValue(snapshot.weeklyPercent))
            剩余额度 \(UsageFormat.dollars(cents: snapshot.creditAvailableCents))
            """
        } else {
            button.toolTip = "Cursor Usage — 点击查看"
        }
        panelView.apply(service: service)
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
        window.makeKey()
        window.makeFirstResponder(panelView)
    }

    private func closePopover() {
        popover.performClose(nil)
        stopEventMonitor()
    }

    private func startEventMonitor() {
        stopEventMonitor()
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
