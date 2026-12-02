import AppKit
import WebKit

@MainActor
final class LoginWindowController: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var webView: WKWebView?
    private var statusLabel: NSTextField?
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

        let statusLabel = NSTextField(labelWithString: "请登录账号。登录后会自动跳转到 Grok，并写入本机会话。")
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        self.statusLabel = statusLabel

        let doneButton = NSButton(title: "完成登录", target: self, action: #selector(completeLoginClicked))
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.keyEquivalent = "\r"

        let cancelButton = NSButton(title: "取消", target: self, action: #selector(cancelClicked))
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView(views: [statusLabel, doneButton, cancelButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 560))
        container.addSubview(webView)
        container.addSubview(footer)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),

            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
            footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 28)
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
        let path = webView.url?.path.lowercased() ?? ""

        // Still on accounts page after auth cookies appear — force jump to grok dashboard.
        if host.contains("accounts.x.ai") {
            let cookies = await readCookies(from: webView)
            let looksSignedIn = cookies.contains {
                let name = $0.name.lowercased()
                return name.contains("session")
                    || name.contains("token")
                    || name == "sa-user-id"
                    || name == "sa-user-id-v2"
                    || name == "sa-user-id-v4"
            }
            if looksSignedIn && !didNavigateToGrok {
                didNavigateToGrok = true
                statusLabel?.stringValue = "登录完成，正在进入 Grok 以获取会话…"
                webView.load(URLRequest(url: URL(string: "https://grok.com/dashboard/usage")!))
            }
            return
        }

        if host.contains("grok.com"), path.contains("/dashboard") || path == "/" {
            statusLabel?.stringValue = "已进入 Grok，正在验证会话…"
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
            statusLabel?.stringValue = "还在等待 Grok 会话 cookie…"
            return false
        }

        do {
            try await GrokUsageClient.shared.installCookies(relevant)
            _ = try await GrokUsageClient.shared.fetchSnapshot()
            statusLabel?.stringValue = "登录成功，正在关闭…"
            if autoClose {
                complete(with: .success(()))
            }
            return true
        } catch {
            statusLabel?.stringValue = "已打开 Grok，但会话仍无效，请再等几秒或点「完成登录」。"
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

        if let window {
            window.delegate = nil
            window.close()
        }
        window = nil
        webView = nil
        statusLabel = nil
        NSApp.setActivationPolicy(.accessory)
        cont?.resume(with: result)
    }

    @objc private func completeLoginClicked() {
        statusLabel?.stringValue = "正在验证登录状态…"
        Task {
            if let webView {
                await ensureGrokDashboardIfNeeded(webView)
                // Give navigation a moment if we just jumped.
                try? await Task.sleep(for: .milliseconds(800))
            }
            let ok = await captureSessionIfReady(autoClose: true)
            if !ok {
                statusLabel?.stringValue = "还没拿到 Grok 会话。请确认页面已进入 grok.com/dashboard。"
            }
        }
    }

    @objc private func cancelClicked() {
        complete(with: .failure(CancellationError()))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { await tick() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isFinishing { return true }
        guard continuation != nil else { return true }

        statusLabel?.stringValue = "正在保存登录状态…"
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
