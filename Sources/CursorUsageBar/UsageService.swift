import Foundation

@MainActor
final class UsageService {
    static let shared = UsageService()

    private(set) var snapshot: UsageSnapshot?
    private(set) var isSignedIn = false
    private(set) var isRefreshing = false
    private(set) var lastError: String?

    var onChange: (() -> Void)?

    private let client = GrokUsageClient.shared
    private var refreshTimer: Timer?

    private init() {}

    func bootstrap() {
        Task {
            isSignedIn = await client.hasSession
            notify()
            if isSignedIn {
                await refresh()
                startAutoRefresh()
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        notify()
        defer {
            isRefreshing = false
            notify()
        }

        do {
            let value = try await client.fetchSnapshot()
            snapshot = value
            isSignedIn = true
            lastError = nil
        } catch let error as UsageClientError where error == .notSignedIn {
            isSignedIn = false
            snapshot = nil
            lastError = "登录会话无效，请重新登录"
            await client.clearSession()
            stopAutoRefresh()
        } catch {
            // Keep existing session on transient failures.
            lastError = error.localizedDescription
        }
    }

    func applySignedInSession() async {
        isSignedIn = true
        lastError = nil
        await refresh()
        startAutoRefresh()
    }

    func signOut() {
        Task {
            stopAutoRefresh()
            await client.clearSession()
            isSignedIn = false
            snapshot = nil
            lastError = nil
            notify()
        }
    }

    func reportError(_ message: String) {
        lastError = message
        notify()
    }

    private func startAutoRefresh() {
        stopAutoRefresh()
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopAutoRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func notify() {
        onChange?()
    }
}
