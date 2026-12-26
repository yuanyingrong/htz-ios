import UIKit
import WebKit

/// 十年持志的工作簿由 H5 生成。只在系统确认导出副本后通知页面成功。
@MainActor
final class HTZWebExcelExport: NSObject, WKScriptMessageHandlerWithReply, WKUIDelegate,
    UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private static let name = "htzSaveExcel"
    private static let legacyPrompt = "HTZ.saveExcel:"
    private let entryURL: URL
    private weak var webView: WKWebView?
    private var completion: (([String: String]) -> Void)?
    private var picker: UIDocumentPickerViewController?
    private var file: HTZExcelFile?
    private var preparing: Task<Void, Never>?

    init(entryURL: URL) {
        self.entryURL = entryURL
    }

    func install(in view: WKWebView) {
        webView = view
        let controller = view.configuration.userContentController
        controller.addScriptMessageHandler(self, contentWorld: .page, name: Self.name)
        // 兼容已缓存的 H5。旧版与 Android 共用同步接口，必须等系统选择器结束才能返回。
        view.uiDelegate = self
        controller.addUserScript(WKUserScript(source: """
        (function () {
          var bridge = window.HTZApp = window.HTZApp || {};
          if (!bridge.saveExcel) bridge.saveExcel = function (bytes, name) {
            return window.prompt('\(Self.legacyPrompt)' + name, bytes) || '';
          };
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    func uninstall() {
        webView?.configuration.userContentController.removeScriptMessageHandler(
            forName: Self.name, contentWorld: .page
        )
        webView?.uiDelegate = nil
        webView = nil
        picker?.dismiss(animated: false)
        finish(["status": "cancelled"])
    }

    func userContentController(
        _ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor (Any?, String?) -> Void
    ) {
        guard message.name == Self.name, let body = message.body as? [String: String],
              let name = body["fileName"], let bytes = body["base64"] else {
            replyHandler(["status": "failed", "message": "导出参数不完整"], nil)
            return
        }
        save(bytes, name, from: message.webView, frame: message.frameInfo) { replyHandler($0, nil) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?, initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        guard prompt.hasPrefix(Self.legacyPrompt), let bytes = defaultText else {
            completionHandler(nil)
            return
        }
        save(bytes, String(prompt.dropFirst(Self.legacyPrompt.count)), from: webView, frame: frame) {
            completionHandler($0["status"] == "saved" ? "「文件」中你选择的文件夹" : nil)
        }
    }

    func allows(_ url: URL?, scheme: String, host: String, port: Int, mainFrame: Bool) -> Bool {
        guard mainFrame, let url, ["http", "https"].contains(scheme),
              entryURL.scheme == scheme, entryURL.host == host,
              url.scheme == scheme, url.host == host else { return false }
        let defaultPort = scheme == "https" ? 443 : 80
        let expected = entryURL.port ?? defaultPort
        return (port == 0 ? defaultPort : port) == expected && (url.port ?? defaultPort) == expected
            && (url.path == entryURL.path || url.deletingLastPathComponent().path == entryURL.path
                && url.lastPathComponent == "index.html")
    }

    private func save(
        _ base64: String, _ name: String, from view: WKWebView?, frame: WKFrameInfo,
        completion: @escaping ([String: String]) -> Void
    ) {
        let origin = frame.securityOrigin
        guard let view, view === webView,
              allows(view.url, scheme: origin.protocol, host: origin.host, port: origin.port,
                     mainFrame: frame.isMainFrame) else {
            completion(["status": "failed", "message": "请从每日打卡或我的团队重新进入"])
            return
        }
        export(base64: base64, name: name, present: { [weak self, weak view] picker in
            guard let self, let view, self.webView === view,
                  self.allows(view.url, scheme: origin.protocol, host: origin.host,
                              port: origin.port, mainFrame: true),
                  let window = view.window, let host = HTZWebMediaPicker.topViewController(from: view),
                  host.viewIfLoaded?.window === window, host.presentedViewController == nil,
                  !host.isBeingDismissed, !(host is UIAlertController) else { return false }
            // 系统文件选择器异步展示，此时 presentingViewController 可能仍为 nil。
            // 不要提前结束导出，否则系统复制文件前临时目录就已被清理。
            host.present(picker, animated: true) { [weak self, weak picker] in
                picker?.presentationController?.delegate = self
            }
            return true
        }, completion: completion)
    }

    func export(
        base64: String, name: String,
        present: @escaping (UIDocumentPickerViewController) -> Bool,
        completion: @escaping ([String: String]) -> Void
    ) {
        guard self.completion == nil else {
            completion(["status": "failed", "message": "请先完成上一次保存"])
            return
        }
        self.completion = completion
        preparing = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result { try HTZExcelFile(base64: base64, name: name) }
            }.value
            guard let self, !Task.isCancelled else {
                if case let .success(file) = result { file.remove() }
                return
            }
            switch result {
            case let .failure(error):
                self.finish(["status": "failed", "message": error.localizedDescription])
            case let .success(file):
                self.file = file
                let picker = UIDocumentPickerViewController(forExporting: [file.url], asCopy: true)
                picker.delegate = self
                self.picker = picker
                guard present(picker) else {
                    self.finish(["status": "failed", "message": "无法打开「文件」，请返回打卡页面重试"])
                    return
                }
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker else { return }
        guard let destination = urls.first else {
            finish(["status": "failed", "message": "没有保存文件，请重试"])
            return
        }
        finish(["status": "saved", "fileName": destination.lastPathComponent])
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        if controller === picker { finish(["status": "cancelled"]) }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        if presentationController.presentedViewController === picker { finish(["status": "cancelled"]) }
    }

    private func finish(_ result: [String: String]) {
        preparing?.cancel()
        preparing = nil
        picker = nil
        file?.remove()
        file = nil
        let reply = completion
        completion = nil
        reply?(result)
    }
}

struct HTZExcelFile {
    let url: URL
    private static let maxBytes = 32 * 1024 * 1024

    init(base64: String, name: String) throws {
        guard base64.utf8.count <= (Self.maxBytes + 2) / 3 * 4 else { throw ExportError.tooLarge }
        // 只接受 SheetJS 输出的 xlsx（ZIP 容器），不解压网页传来的内容。
        guard let data = Data(base64Encoded: base64), data.count <= Self.maxBytes,
              data.starts(with: [0x50, 0x4b, 3, 4]),
              data.range(of: Data("[Content_Types].xml".utf8)) != nil,
              data.range(of: Data("xl/workbook.xml".utf8)) != nil else { throw ExportError.invalid }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        url = folder.appendingPathComponent(Self.fileName(name))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            remove()
            throw ExportError.write
        }
    }

    static func fileName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        var stem = name.components(separatedBy: forbidden).joined(separator: "_").trimmingCharacters(in: trim)
        if stem.lowercased().hasSuffix(".xlsx") { stem.removeLast(5) }
        var safe = ""
        for character in stem {
            guard safe.utf8.count + character.utf8.count <= 180 else { break }
            safe.append(character)
        }
        return (safe.isEmpty ? "打卡统计" : safe) + ".xlsx"
    }

    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private enum ExportError: LocalizedError {
        case tooLarge, invalid, write
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "文件超过 32 MB，请缩短导出日期范围"
            case .invalid: return "生成的 Excel 文件无效，请重新导出"
            case .write: return "无法写入文件，请检查手机剩余空间后重试"
            }
        }
    }
}
