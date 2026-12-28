//
//  FantasyLoginWindow.swift
//  boringNotch
//
//  kxisland: ESPN's own sign-in page in a window. The user signs in; the app
//  only looks at the cookies once a second and closes the window as soon as
//  the session is there. Nothing on the page is read, filled in or scripted,
//  and what the page stores is gone with the window.
//

import AppKit
import SwiftUI
import WebKit

@MainActor
final class FantasyLoginWindow: NSObject, ObservableObject {
    enum Phase { case loading, shown, failed }

    @Published private(set) var phase = Phase.loading

    fileprivate let web: WKWebView
    private let window: NSWindow
    private var popups: [NSWindow] = []
    /// Keeps each window's subtitle on the host it shows.
    private var hosts: [NSKeyValueObservation] = []
    private var checker: Task<Void, Never>?
    private var sessionSince: Date?
    /// Signed in to ESPN, but without the fantasy cookie.
    private var signedInSince: Date?
    private var hasOpenedFantasy = false
    /// Called once; nil when the user closed the window.
    private var onEnd: ((FantasyCredentials?) -> Void)?

    init(onEnd: @escaping (FantasyCredentials?) -> Void) {
        self.onEnd = onEnd
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        web = WKWebView(frame: .zero, configuration: configuration)
        window = FantasyLoginPanel(width: 520, height: 720)
        super.init()
        adopt(web, in: window)
        let page = NSHostingView(rootView: FantasyLoginPage(login: self))
        page.sizingOptions = [] // the window decides its size, not the page
        window.contentView = page
        window.setContentSize(NSSize(width: 520, height: 720))
        window.contentMinSize = NSSize(width: 380, height: 420)
        window.center()
        load()
        // Once a second: the cookie store's observer alone missed the session.
        checker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                await self.check()
            }
        }
    }

    /// Opens the window or brings it back to the front. The app has to be a
    /// regular one meanwhile, or it cannot be typed into (as for Settings).
    func show() {
        NSApp.setActivationPolicy(.regular)
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak window] in window?.makeKeyAndOrderFront(nil) }
    }

    func close() { window.close() }

    func load() {
        phase = .loading
        hasOpenedFantasy = false
        signedInSince = nil
        web.load(URLRequest(url: URL(string: "https://www.espn.com/login/")!))
    }

    private func adopt(_ web: WKWebView, in window: NSWindow) {
        web.navigationDelegate = self
        web.uiDelegate = self
        window.delegate = self
        window.title = String(localized: "Sign in to ESPN")
        hosts.append(web.observe(\.url, options: .initial) { [weak window] web, _ in
            MainActor.assumeIsolated { window?.subtitle = web.url?.host ?? "" }
        })
    }

    // MARK: - The session

    private func check() async {
        let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies().filter { FantasySessionCookies.isESPN($0.domain) }
        guard onEnd != nil else { return }
        let swid = cookies.lazy.filter { $0.name == "SWID" }.compactMap { FantasySessionCookies.swid($0.value) }.first
        guard let espnS2 = cookies.first(where: { $0.name == "espn_s2" && !$0.value.isEmpty })?.value else {
            sessionSince = nil
            // Signed in without the fantasy cookie: the fantasy home page sets
            // it. At once from ESPN's home page; from anywhere else (a page of
            // another country, say) when the cookie does not come by itself.
            guard !hasOpenedFantasy, cookies.contains(where: { $0.name == "ESPN-ONESITE.WEB-PROD.token" }) else { return }
            let isHome = web.url.map { FantasySessionCookies.isESPN($0.host ?? "") && $0.path == "/" } ?? false
            if swid != nil, signedInSince == nil { signedInSince = Date() }
            if isHome || signedInSince.map({ Date().timeIntervalSince($0) >= 8 }) ?? false {
                hasOpenedFantasy = true
                web.load(URLRequest(url: URL(string: "https://fantasy.espn.com/basketball/")!))
            }
            return
        }
        // The page is still setting cookies when this one appears: let it settle.
        let since = sessionSince ?? Date()
        sessionSince = since
        guard Date().timeIntervalSince(since) >= 4, let swid else { return }
        end(FantasyCredentials(espnS2: espnS2, swid: swid))
        window.close()
    }

    /// Lets go of everything; the page's cookies go with the web view.
    private func end(_ credentials: FantasyCredentials?) {
        guard let onEnd else { return }
        self.onEnd = nil
        checker?.cancel()
        hosts = []
        window.delegate = nil
        for popup in popups {
            popup.delegate = nil
            (popup.contentView as? WKWebView)?.stopLoading()
            popup.close()
            popup.contentView = nil
        }
        popups = []
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        window.orderOut(nil)
        window.contentView = nil
        // Settings, when open, still needs the app to be a regular one.
        let others = NSApp.windows.contains {
            $0 !== window && ($0.isVisible || $0.isMiniaturized) && $0.styleMask.contains(.titled) && $0.level == .normal
        }
        if !others { NSApp.setActivationPolicy(.accessory) }
        onEnd(credentials)
    }
}

/// What counts as signed in to ESPN.
enum FantasySessionCookies {
    /// espn.com or a real subdomain, not merely a name that ends alike.
    static func isESPN(_ domain: String) -> Bool {
        let domain = domain.lowercased()
        return domain == "espn.com" || domain.hasSuffix(".espn.com")
    }

    /// "{…}", or nil for the one a signed-out visitor has, which has no braces.
    static func swid(_ value: String) -> String? {
        let value = value.removingPercentEncoding ?? value
        return value.hasPrefix("{") && value.hasSuffix("}") && value.count > 2 ? value : nil
    }
}

extension FantasyLoginWindow: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        if closing === window { return end(nil) }
        popups.removeAll { $0 === closing }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        // Closing Settings meanwhile made the app an accessory again.
        NSApp.setActivationPolicy(.regular)
    }
}

// MARK: - Pages

extension FantasyLoginWindow: WKNavigationDelegate {
    /// Web pages only: no other apps, no files, nothing unencrypted.
    private static func isAllowed(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased() else { return true } // window.open() without an address
        return scheme == "https" || scheme == "about" // about:blank, about:srcdoc
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        Self.isAllowed(action.request.url) && !action.shouldPerformDownload ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === web { phase = .shown }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === web { phase = .failed }
    }

    private func failed(_ webView: WKWebView, _ error: Error) {
        let error = error as NSError
        // Replaced by another page, or stopped by the rules above.
        let isHarmless = (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled) || (error.domain == "WebKitErrorDomain" && error.code == 102)
        guard webView === web, !isHarmless else { return }
        ClaudeIslandModel.logger.info("fantasy: sign-in page failed \(error.code, privacy: .public)")
        phase = .failed
    }
}

extension FantasyLoginWindow: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard onEnd != nil, Self.isAllowed(action.request.url) else { return nil }
        let popup = WKWebView(frame: .zero, configuration: configuration)
        let window = FantasyLoginPanel(width: 480, height: 640)
        adopt(popup, in: window)
        window.contentView = popup
        window.center()
        window.makeKeyAndOrderFront(nil)
        popups.append(window)
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) { webView.window?.close() }

    // Modal, so that the page always gets its answer, whatever happens to the
    // window. Not the async forms: those would hold up the main queue meanwhile.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable () -> Void) {
        alert(message, frame).runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let alert = alert(message, frame)
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    private func alert(_ message: String, _ frame: WKFrameInfo) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = frame.securityOrigin.host
        alert.informativeText = message
        return alert
    }
}

// MARK: - Window

/// Handles the editing keys itself: a menu bar app may have no Edit menu, and
/// a password has to be pasted.
private final class FantasyLoginPanel: NSWindow {
    convenience init(width: CGFloat, height: CGFloat) {
        self.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard isKeyWindow, keys == .command else { return super.performKeyEquivalent(with: event) }
        switch event.characters?.lowercased() {
        case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
        case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
        case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
        case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
        case "w":
            performClose(nil)
            return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}

private struct FantasyLoginPage: View {
    @ObservedObject var login: FantasyLoginWindow

    var body: some View {
        ZStack {
            FantasyWebView(web: login.web)
            if login.phase != .shown {
                Color(nsColor: .windowBackgroundColor)
                if login.phase == .loading {
                    ProgressView()
                } else {
                    VStack(spacing: 12) {
                        Text("ESPN's page could not be loaded.")
                        Button("Try again") { login.load() }
                    }
                }
            }
        }
    }
}

private struct FantasyWebView: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
