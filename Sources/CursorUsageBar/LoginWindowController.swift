import AppKit
import WebKit

enum LoginCookie {
    /// `sa-user-id*` is Segment's anonymous id. The signed-out accounts page sets it
    /// immediately, so it must not count as a session or the window leaves the login form.
    static func looksSignedIn(names: [String]) -> Bool {
        names.contains { name in
            let name = name.lowercased()
            return name.contains("session") || name.contains("token")
        }
    }

    static func selfCheck() {
        precondition(!looksSignedIn(names: ["sa-user-id", "sa-user-id-v2", "sa-user-id-v4", "__cf_bm"]))
        precondition(looksSignedIn(names: ["__Secure-authjs.session-token"]))
    }
}

@MainActor
final class LoginWindowController: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var webView: WKWebView?
    private var pollTimer: Timer?
    private var continuation: CheckedContinuation<Void, Error>?
    private var isFinishing = false
    private var isCapturing = false
    private var didNavigateToGrok = false

    func signIn() async throws {
        if continuation != nil {
            complete(with: .failure(CancellationError()))
        }
        isFinishing = false
        didNavigateToGrok = false
        LoginCookie.selfCheck()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            present()
        }
    }

    private func present() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        self.webView = webView

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        container.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "登录账号（仅授权）"
        window.contentView = container
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window

        // End on grok.com/dashboard so WKWebView receives grok.com session cookies.
        let loginURL = URL(
            string: "https://accounts.x.ai/sign-in?redirect=grok-com&return_to=%2Fdashboard%2Fusage"
        )!
        webView.load(URLRequest(url: loginURL))
        startPolling()
    }

    private func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.tick()
            }
        }
        if let pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }
    }

    private func tick() async {
        guard let webView, continuation != nil, !isFinishing else { return }
        await ensureGrokDashboardIfNeeded(webView)
        _ = await captureSessionIfReady()
    }

    private func ensureGrokDashboardIfNeeded(_ webView: WKWebView) async {
        let host = webView.url?.host?.lowercased() ?? ""

        // Still on accounts page after auth cookies appear — force jump to grok dashboard.
        if host.contains("accounts.x.ai") {
            let cookies = await readCookies(from: webView)
            let looksSignedIn = LoginCookie.looksSignedIn(names: cookies.map(\.name))
            if looksSignedIn && !didNavigateToGrok {
                didNavigateToGrok = true
                webView.load(URLRequest(url: URL(string: "https://grok.com/dashboard/usage")!))
            }
            return
        }
    }

    @discardableResult
    private func captureSessionIfReady(autoClose: Bool = true) async -> Bool {
        guard let webView, continuation != nil, !isFinishing, !isCapturing else {
            return false
        }

        let host = webView.url?.host?.lowercased() ?? ""
        guard host.contains("grok.com") else { return false }

        isCapturing = true
        defer { isCapturing = false }

        let cookies = await readCookies(from: webView)
        let relevant = GrokUsageClient.relevantCookies(cookies)
        guard GrokUsageClient.hasGrokSessionCookies(relevant) else {
            return false
        }

        DashboardWebSession.shared.use(webView)
        do {
            try await GrokUsageClient.shared.installCookies(relevant)
            _ = try await GrokUsageClient.shared.fetchSnapshot()
            if autoClose {
                complete(with: .success(()))
            }
            return true
        } catch {
            return false
        }
    }

    private func readCookies(from webView: WKWebView) async -> [PersistedCookie] {
        let cookies = await withCheckedContinuation { (cont: CheckedContinuation<[HTTPCookie], Never>) in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies {
                cont.resume(returning: $0)
            }
        }
        return cookies.map {
            PersistedCookie(
                name: $0.name,
                value: $0.value,
                domain: $0.domain,
                path: $0.path,
                isSecure: $0.isSecure,
                expiresDate: $0.expiresDate
            )
        }
    }

    private func complete(with result: Result<Void, Error>) {
        guard !isFinishing else { return }
        isFinishing = true
        pollTimer?.invalidate()
        pollTimer = nil

        let cont = continuation
        continuation = nil

        if case .success = result, let webView {
            DashboardWebSession.shared.retain(webView)
        }

        if let window {
            window.delegate = nil
            window.close()
        }
        window = nil
        webView = nil
        NSApp.setActivationPolicy(.accessory)
        cont?.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await tick() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isFinishing { return true }
        guard continuation != nil else { return true }

        Task {
            if let webView {
                await ensureGrokDashboardIfNeeded(webView)
                try? await Task.sleep(for: .milliseconds(800))
            }
            let ok = await captureSessionIfReady(autoClose: false)
            complete(with: ok ? .success(()) : .failure(CancellationError()))
        }
        return false
    }
}
