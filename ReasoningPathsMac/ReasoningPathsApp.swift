import AppKit
import UniformTypeIdentifiers
import WebKit

@main
enum ReasoningPathsLauncher {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var webServer: LocalWebServer?
    private var activeDownloads: [WKDownload] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 920),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Reasoning Paths"
        window.minSize = NSSize(width: 960, height: 640)
        window.contentView = webView
        window.center()
        window.makeKeyAndOrderFront(nil)

        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        buildMenu()
        startServerAndLoad()
    }

    func applicationWillTerminate(_ notification: Notification) {
        webServer?.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func resourcesDirectory() -> URL? {
        Bundle.main.resourceURL
    }

    private func startServerAndLoad() {
        guard let resources = resourcesDirectory() else {
            showLoadError("App resources folder is missing.")
            return
        }

        let server = LocalWebServer(rootDirectory: resources)
        webServer = server

        do {
            try server.start()
        } catch {
            showLoadError("Could not start local web server: \(error.localizedDescription)")
            return
        }

        waitForServerThenLoad(retries: 60)
    }

    private func waitForServerThenLoad(retries: Int) {
        guard let server = webServer, let url = server.baseURL?.appendingPathComponent("index.html") else {
            guard retries > 0 else {
                showLoadError("Local web server did not start in time.")
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.waitForServerThenLoad(retries: retries - 1)
            }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ready = server.isResponding()
            DispatchQueue.main.async {
                guard let self else { return }
                if ready {
                    self.webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
                    return
                }
                guard retries > 0 else {
                    self.showLoadError("Local web server is not responding.")
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.waitForServerThenLoad(retries: retries - 1)
                }
            }
        }
    }

    private func showLoadError(_ message: String) {
        let html = """
        <!doctype html>
        <html>
        <body style="font:16px -apple-system,sans-serif;padding:32px;background:#111;color:#eee">
          <h2>Reasoning Paths</h2>
          <p>\(message)</p>
          <p style="color:#aaa">Try quitting and reopening the app. If this keeps happening, move the app to Applications and open it from there.</p>
        </body>
        </html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }

    private func buildMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Reasoning Paths", action: #selector(showAbout(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Reasoning Paths", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Reload", action: #selector(reloadPage(_:)), keyEquivalent: "r")
        fileMenuItem.submenu = fileMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(withTitle: "Reload", action: #selector(reloadPage(_:)), keyEquivalent: "R")
        viewMenuItem.submenu = viewMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func reloadPage(_ sender: Any?) {
        if let url = webServer?.baseURL?.appendingPathComponent("index.html") {
            webView.load(URLRequest(url: url))
        } else {
            startServerAndLoad()
        }
    }

    @objc private func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(
            options: [
                .applicationName: "Reasoning Paths",
                .applicationVersion: "9",
                .credits: NSAttributedString(
                    string: "Deductive & Inductive Trajectories\nWebGL visualization studio",
                    attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)]
                )
            ]
        )
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard !shouldIgnoreWebError(error) else { return }
        showLoadError("Failed to load app page: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard !shouldIgnoreWebError(error) else { return }
        showLoadError("Failed to open app page: \(error.localizedDescription)")
    }

    private func shouldIgnoreWebError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled { return true }
        return false
    }

    // MARK: - Downloads (Export JSON/CSV/PNG via <a download> + blob URLs)

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
        activeDownloads.append(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
        activeDownloads.append(download)
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else {
                completionHandler(nil)
                return
            }
            // WKDownload refuses to overwrite; remove an existing file first.
            try? FileManager.default.removeItem(at: url)
            completionHandler(url)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        activeDownloads.removeAll { $0 === download }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        activeDownloads.removeAll { $0 === download }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Export failed"
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.json, .commaSeparatedText, .plainText, .data]
        panel.begin { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}