import SwiftUI
import WebKit

public enum HTZWebContent: Equatable {
    case url(URL)
    case html(String, baseURL: URL?)
}

/// Lets the surrounding page chrome ask the WebView to step back one H5 route before dismissing.
@MainActor
public final class HTZWebBackBridge {
    weak var webView: WKWebView?

    public init() {}

    /// Returns `true` when the H5 page (or WebView history) handled the back action.
    public func handleBack() async -> Bool {
        guard let webView else { return false }
        // 十年持志等 SPA 会挂 window.__htzHandleBack；优先走它，不依赖 hash 是否进了 WK 历史栈。
        let script = """
        return await (async function () {
          try {
            if (typeof window.__htzHandleBack === 'function') {
              return !!(await window.__htzHandleBack());
            }
          } catch (e) {}
          return false;
        })();
        """
        if let handled = try? await webView.callAsyncJavaScript(
            script,
            arguments: [:],
            in: nil,
            in: .page
        ) as? Bool, handled {
            return true
        }
        if webView.canGoBack {
            webView.goBack()
            return true
        }
        return false
    }
}

/// In-app browser page used for agreements, purchase, check-in and help pages.
public struct HTZWebPage: View {
    private let title: String
    private let content: HTZWebContent
    private let localStorage: [String: String]
    private let resetsSiteData: Bool
    private let includesPageChrome: Bool
    private let backBridge: HTZWebBackBridge?
    /// 静态协议页等不认 `htz_font_scale` 的页面，用 WebView `pageZoom` 跟应用内字号。
    /// 善本 / 十年持志等已自行读 localStorage 的不要开，否则会放大两次。
    private let scalesWithAppFont: Bool
    private let allowsExcelExport: Bool
    @Environment(\.htzFontScale) private var fontScale
    @State private var progress: Double = 0

    /// `localStorage` is written before any page script runs; `resetsSiteData` wipes the site's
    /// cookies and storage first (used when the logged-in account changed).
    /// `includesPageChrome` is false when the caller already applies `htzPage` around a view that
    /// swaps its contents (the check-in page), so the subpage marker is not registered twice.
    public init(
        title: String,
        url: URL,
        localStorage: [String: String] = [:],
        resetsSiteData: Bool = false,
        includesPageChrome: Bool = true,
        backBridge: HTZWebBackBridge? = nil,
        scalesWithAppFont: Bool = false,
        allowsExcelExport: Bool = false
    ) {
        self.title = title
        self.content = .url(url)
        self.localStorage = localStorage
        self.resetsSiteData = resetsSiteData
        self.includesPageChrome = includesPageChrome
        self.backBridge = backBridge
        self.scalesWithAppFont = scalesWithAppFont
        self.allowsExcelExport = allowsExcelExport
    }

    public init(title: String, content: HTZWebContent, scalesWithAppFont: Bool = false) {
        self.title = title
        self.content = content
        self.localStorage = [:]
        self.resetsSiteData = false
        self.includesPageChrome = true
        self.backBridge = nil
        self.scalesWithAppFont = scalesWithAppFont
        self.allowsExcelExport = false
    }

    public var body: some View {
        HTZWebView(
            content: content,
            localStorage: localStorage,
            resetsSiteData: resetsSiteData,
            progress: $progress,
            backBridge: backBridge,
            pageZoom: scalesWithAppFont ? fontScale.multiplier : 1,
            allowsExcelExport: allowsExcelExport
        )
            .overlay(alignment: .top) {
                if progress < 1 {
                    ProgressView(value: progress)
                        .tint(HTZColor.ctaStart)
                        .scaleEffect(x: 1, y: 0.6, anchor: .top)
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .modifier(HTZOptionalPageChrome(title: title, enabled: includesPageChrome))
    }
}

private struct HTZOptionalPageChrome: ViewModifier {
    let title: String
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.htzPage(title)
        } else {
            content
        }
    }
}

public struct HTZWebView: UIViewRepresentable {
    public static var onShanbenChanged: (@MainActor (String, [String]) -> Void)?
    private static let shanbenMessage = "htzShanbenChanged"
    private let content: HTZWebContent
    private let localStorage: [String: String]
    private let resetsSiteData: Bool
    private let backBridge: HTZWebBackBridge?
    private let pageZoom: CGFloat
    private let allowsExcelExport: Bool
    @Binding private var progress: Double

    public init(
        content: HTZWebContent,
        localStorage: [String: String] = [:],
        resetsSiteData: Bool = false,
        progress: Binding<Double> = .constant(1),
        backBridge: HTZWebBackBridge? = nil,
        pageZoom: CGFloat = 1,
        allowsExcelExport: Bool = false
    ) {
        self.content = content
        self.localStorage = localStorage
        self.resetsSiteData = resetsSiteData
        self._progress = progress
        self.backBridge = backBridge
        self.pageZoom = pageZoom
        self.allowsExcelExport = allowsExcelExport
    }

    public func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: HTZWebMediaPicker.messageName)
        configuration.userContentController.addUserScript(HTZWebMediaPicker.bridgeScript)
        if let token = localStorage["htz_token"], !token.isEmpty {
            context.coordinator.shanbenToken = token
            configuration.userContentController.add(context.coordinator, name: Self.shanbenMessage)
        }
        context.coordinator.localStorage = localStorage
        if let script = Self.storageScript(localStorage) {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true)
            )
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        if allowsExcelExport, case let .url(entry) = content {
            let export = HTZWebExcelExport(entryURL: entry)
            context.coordinator.excelExport = export
            export.install(in: webView)
        }
        // 关掉长按链接的系统预览（Open Link / Copy Link），App 内 H5 导航不需要这个。
        webView.allowsLinkPreview = false
        // SPA 里前进后退靠 hash / history；打开后顶栏返回才能先退 H5 再关页。
        webView.allowsBackForwardNavigationGestures = true
        webView.pageZoom = pageZoom
        context.coordinator.webView = webView
        context.coordinator.backBridge = backBridge
        backBridge?.webView = webView
        context.coordinator.observation = webView.observe(\.estimatedProgress, options: [.new]) { view, _ in
            let value = view.estimatedProgress
            DispatchQueue.main.async { context.coordinator.progress.wrappedValue = value }
        }
        if resetsSiteData, case let .url(url) = content, let host = url.host {
            let store = WKWebsiteDataStore.default()
            store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
                let matching = records.filter { host.hasSuffix($0.displayName) || $0.displayName.hasSuffix(host) }
                store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: matching) {
                    context.coordinator.load(content, in: webView)
                }
            }
        } else {
            context.coordinator.load(content, in: webView)
        }
        return webView
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.webView = uiView
        context.coordinator.backBridge = backBridge
        context.coordinator.localStorage = localStorage
        backBridge?.webView = uiView
        if uiView.pageZoom != pageZoom {
            uiView.pageZoom = pageZoom
        }
        if let loaded = context.coordinator.loaded, loaded != content {
            context.coordinator.load(content, in: uiView)
        }
    }

    public static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.excelExport?.uninstall()
        coordinator.excelExport = nil
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: Self.shanbenMessage)
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: HTZWebMediaPicker.messageName)
        coordinator.backBridge?.webView = nil
        coordinator.webView = nil
        coordinator.mediaSession = nil
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(progress: $progress, backBridge: backBridge)
    }

    /// Mirrors the Android app: every value is stored as `JSON.stringify(value)`.
    static func storageScript(_ values: [String: String]) -> String? {
        guard !values.isEmpty else { return nil }
        let statements = values.keys.sorted().compactMap { key -> String? in
            guard let keyLiteral = jsLiteral(key), let valueLiteral = jsLiteral(values[key] ?? "") else { return nil }
            return "localStorage.setItem(\(keyLiteral), JSON.stringify(\(valueLiteral)));"
        }
        return "try {\(statements.joined())} catch (e) {}"
    }

    private static func jsLiteral(_ value: String) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8) else { return nil }
        return String(array.dropFirst().dropLast())
    }

    public final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let progress: Binding<Double>
        var backBridge: HTZWebBackBridge?
        var observation: NSKeyValueObservation?
        var loaded: HTZWebContent?
        var shanbenToken: String?
        var localStorage: [String: String] = [:]
        weak var webView: WKWebView?
        var mediaSession: HTZWebMediaPicker.Session?
        var excelExport: HTZWebExcelExport?

        init(progress: Binding<Double>, backBridge: HTZWebBackBridge?) {
            self.progress = progress
            self.backBridge = backBridge
        }

        func load(_ content: HTZWebContent, in webView: WKWebView) {
            loaded = content
            switch content {
            case let .url(url):
                // 先读站点上的 version.json（很小、不走缓存）。版本没变 → 正常用本地缓存；
                // 版本变了 → index 带 ?v=… 并忽略本地文档缓存，从而拉到新的 hash 资源。
                Task { @MainActor in
                    let resolved = await HTZWebVersion.resolve(url)
                    guard self.loaded == .url(url), self.webView === webView else { return }
                    webView.load(URLRequest(
                        url: resolved.url,
                        cachePolicy: resolved.cachePolicy,
                        timeoutInterval: 30
                    ))
                }
            case let .html(html, baseURL):
                webView.loadHTMLString(html, baseURL: baseURL)
            }
        }

        /// 文档加载后再写一遍：清站点数据 / SPA 跳转后，避免 documentStart 注入被盖掉或没跟上。
        func reapplyLocalStorage(in webView: WKWebView) {
            guard let script = HTZWebView.storageScript(localStorage) else { return }
            webView.evaluateJavaScript(script, completionHandler: nil)
        }

        public func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            if message.name == HTZWebView.shanbenMessage {
                guard message.frameInfo.isMainFrame, case let .url(entry)? = loaded,
                      let source = message.frameInfo.request.url, source.host != nil,
                      source.scheme == entry.scheme, source.host == entry.host, source.port == entry.port,
                      let token = shanbenToken, let dates = message.body as? [String],
                      (1...2).contains(dates.count) else { return }
                HTZWebView.onShanbenChanged?(token, dates)
                return
            }
            guard message.name == HTZWebMediaPicker.messageName else { return }
            guard let webView = webView ?? (message.webView) else { return }
            let body = message.body as? [String: Any] ?? [:]
            let source = (body["source"] as? String) ?? "album"
            let requestId = (body["requestId"] as? String) ?? UUID().uuidString
            let maxCount = (body["maxCount"] as? Int)
                ?? (body["maxCount"] as? NSNumber)?.intValue
                ?? 1
            guard let host = HTZWebMediaPicker.topViewController(from: webView) else {
                let payload: [String: Any] = [
                    "requestId": requestId,
                    "items": [],
                    "error": "打不开相册",
                ]
                if let data = try? JSONSerialization.data(withJSONObject: payload),
                   let json = String(data: data, encoding: .utf8) {
                    webView.evaluateJavaScript(
                        "window.__htzPickMediaResult && window.__htzPickMediaResult(\(json));",
                        completionHandler: nil
                    )
                }
                return
            }
            let session = HTZWebMediaPicker.Session(webView: webView, requestId: requestId, maxCount: maxCount)
            mediaSession = session
            session.present(source: source, from: host)
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            reapplyLocalStorage(in: webView)
        }

        public func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else { return decisionHandler(.allow) }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme == "weixin" || scheme == "wechat" || url.host?.contains("open.weixin.qq.com") == true {
                return decisionHandler(.cancel)
            }
            if scheme == "http" || scheme == "https" || scheme == "about" || scheme == "data" {
                return decisionHandler(.allow)
            }
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
        }
    }
}

public enum SimpleMarkdown {
    /// Enough Markdown for the help document: headings, bold, images, links, paragraphs; inline HTML passes through.
    public static func html(_ markdown: String) -> String {
        var blocks: [String] = []
        var paragraph: [String] = []

        func flush() {
            guard !paragraph.isEmpty else { return }
            let text = paragraph.joined(separator: "<br>")
            blocks.append(text.hasPrefix("<") ? text : "<p>\(text)</p>")
            paragraph = []
        }

        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flush()
            } else if let level = headingLevel(line) {
                flush()
                let text = String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                blocks.append("<h\(level)>\(inline(text))</h\(level)>")
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush()
                blocks.append("<li>\(inline(String(line.dropFirst(2))))</li>")
            } else {
                paragraph.append(inline(line))
            }
        }
        flush()

        return """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>
        body{font:-apple-system-body;color:#333;padding:16px;line-height:1.6;word-wrap:break-word}
        h1,h2,h3{color:#4D4D4D;margin:20px 0 8px} img{max-width:100%;height:auto;border-radius:6px}
        li{margin-left:18px}
        </style></head><body>\(blocks.joined(separator: "\n"))</body></html>
        """
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func inline(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: #"!\[([^\]]*)\]\(([^)]+)\)"#, with: "<img alt=\"$1\" src=\"$2\">", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "<a href=\"$2\">$1</a>", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\*\*([^*]+)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        return result
    }
}
