import DesignSystem
import UIKit
import WebKit

/// 内部包才挂上的 H5 桥：选图、善本变更通知、导出表格。
@MainActor
final class AcademyWebSession: NSObject, HTZWebSession, WKScriptMessageHandler {
    nonisolated(unsafe) static var onShanbenChanged: (@MainActor (String, [String]) -> Void)?
    private static let shanbenMessage = "htzShanbenChanged"

    private weak var webView: WKWebView?
    private let entry: URL?
    private let shanbenToken: String?
    private var mediaSession: HTZWebMediaPicker.Session?
    private var excelExport: HTZWebExcelExport?

    init(webView: WKWebView, entry: URL?, localStorage: [String: String], allowsExcelExport: Bool) {
        self.webView = webView
        self.entry = entry
        let token = localStorage["htz_token"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.shanbenToken = token.isEmpty ? nil : token
        super.init()
        let controller = webView.configuration.userContentController
        controller.add(self, contentWorld: .page, name: HTZWebMediaPicker.messageName)
        controller.addUserScript(HTZWebMediaPicker.bridgeScript)
        if shanbenToken != nil {
            controller.add(self, contentWorld: .page, name: Self.shanbenMessage)
        }
        if allowsExcelExport, let entry {
            let export = HTZWebExcelExport(entryURL: entry)
            excelExport = export
            export.install(in: webView)
        }
    }

    func uninstall() {
        guard let webView else { return }
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: HTZWebMediaPicker.messageName, contentWorld: .page)
        controller.removeScriptMessageHandler(forName: Self.shanbenMessage, contentWorld: .page)
        excelExport?.uninstall()
        excelExport = nil
        mediaSession = nil
        self.webView = nil
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        if message.name == Self.shanbenMessage {
            guard message.frameInfo.isMainFrame, let entry,
                  let source = message.frameInfo.request.url, source.host != nil,
                  source.scheme == entry.scheme, source.host == entry.host, source.port == entry.port,
                  let token = shanbenToken, let dates = message.body as? [String],
                  (1...2).contains(dates.count) else { return }
            Self.onShanbenChanged?(token, dates)
            return
        }
        guard message.name == HTZWebMediaPicker.messageName else { return }
        guard let webView = webView ?? message.webView else { return }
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
}
