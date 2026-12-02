import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate?
    private var statusItemController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        appendBootLog("didFinishLaunching begin")

        // Defer one turn so AppKit finishes launch bookkeeping before we touch
        // NSStatusBar. Creating the item too early can throw a swallowed
        // HIServices exception and leave the app running with no menu icon.
        DispatchQueue.main.async { [weak self] in
            appendBootLog("creating StatusItemController")
            self?.statusItemController = StatusItemController()
            appendBootLog("StatusItemController created")
            DispatchQueue.main.async {
                let ok = NSApp.setActivationPolicy(.accessory)
                appendBootLog("activationPolicy accessory ok=\(ok)")
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        false
    }
}

func appendBootLog(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    let urls = [
        URL(fileURLWithPath: "/tmp/CursorUsageBar-boot.log"),
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/CursorUsageBar.log")
    ]
    guard let data = line.data(using: .utf8) else { return }
    for url in urls {
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
    NSLog("%@", "CursorUsageBar: \(message)")
}

autoreleasepool {
    appendBootLog("main enter")
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    // Stay .regular at startup. Info.plist no longer sets LSUIElement.
    appendBootLog("calling app.run")
    app.run()
}
