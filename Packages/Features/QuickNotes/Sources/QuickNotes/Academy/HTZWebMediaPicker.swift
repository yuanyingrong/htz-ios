import PhotosUI
import UIKit
import WebKit

/// Lets H5 pages ask the App to open the system album or camera directly, skipping
/// WKWebView's English "Photo Library / Take Photo / Browse" action sheet.
enum HTZWebMediaPicker {
    static let messageName = "htzPickMedia"

    /// Tiny flag so the page can detect the bridge before the first tap.
    static var bridgeScript: WKUserScript {
        WKUserScript(
            source: "window.htzHasNativeMedia=true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
    }

    final class Session: NSObject, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private weak var webView: WKWebView?
        private let requestId: String
        private let maxCount: Int
        private var finished = false

        init(webView: WKWebView, requestId: String, maxCount: Int) {
            self.webView = webView
            self.requestId = requestId
            self.maxCount = max(1, min(maxCount, 9))
        }

        func present(source: String, from host: UIViewController) {
            if source == "camera" {
                guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
                    finish(items: [], error: "这台设备不能拍照")
                    return
                }
                let picker = UIImagePickerController()
                picker.sourceType = .camera
                picker.cameraCaptureMode = .photo
                picker.allowsEditing = false
                picker.delegate = self
                host.present(picker, animated: true)
                return
            }

            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .images
            config.selectionLimit = maxCount
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = self
            host.present(picker, animated: true)
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else {
                finish(items: [], error: nil)
                return
            }
            Task { await load(results: results) }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
            finish(items: [], error: nil)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            picker.dismiss(animated: true)
            let image = (info[.originalImage] as? UIImage)
            Task {
                let items = image.flatMap { encode($0, name: "photo.jpg") }.map { [$0] } ?? []
                finish(items: items, error: items.isEmpty ? "没拿到照片" : nil)
            }
        }

        private func load(results: [PHPickerResult]) async {
            var items: [[String: String]] = []
            for (index, result) in results.enumerated() {
                guard items.count < maxCount else { break }
                let provider = result.itemProvider
                guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
                let image: UIImage? = await withCheckedContinuation { continuation in
                    provider.loadObject(ofClass: UIImage.self) { object, _ in
                        continuation.resume(returning: object as? UIImage)
                    }
                }
                guard let image, let item = encode(image, name: "photo-\(index + 1).jpg") else { continue }
                items.append(item)
            }
            finish(items: items, error: nil)
        }

        private func encode(_ image: UIImage, name: String) -> [String: String]? {
            let scaled = scaled(image, maxEdge: 2000)
            guard let data = scaled.jpegData(compressionQuality: 0.82), !data.isEmpty else { return nil }
            return [
                "name": name,
                "mime": "image/jpeg",
                "dataBase64": data.base64EncodedString(),
            ]
        }

        private func scaled(_ image: UIImage, maxEdge: CGFloat) -> UIImage {
            let size = image.size
            let longest = max(size.width, size.height)
            guard longest > maxEdge, longest > 0 else { return image }
            let scale = maxEdge / longest
            let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
            let renderer = UIGraphicsImageRenderer(size: target)
            return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        }

        private func finish(items: [[String: String]], error: String?) {
            guard !finished else { return }
            finished = true
            guard let webView else { return }
            var payload: [String: Any] = [
                "requestId": requestId,
                "items": items,
            ]
            if let error { payload["error"] = error }
            guard
                let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
                let json = String(data: data, encoding: .utf8)
            else { return }
            let js = "window.__htzPickMediaResult && window.__htzPickMediaResult(\(json));"
            DispatchQueue.main.async {
                webView.evaluateJavaScript(js, completionHandler: nil)
            }
        }
    }

    static func topViewController(from view: UIView? = nil) -> UIViewController? {
        if let responderVC = view?.window?.rootViewController {
            return topMost(from: responderVC)
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? scenes.first?.windows.first
        guard let root = window?.rootViewController else { return nil }
        return topMost(from: root)
    }

    private static func topMost(from root: UIViewController) -> UIViewController {
        if let presented = root.presentedViewController {
            return topMost(from: presented)
        }
        if let nav = root as? UINavigationController, let visible = nav.visibleViewController {
            return topMost(from: visible)
        }
        if let tab = root as? UITabBarController, let selected = tab.selectedViewController {
            return topMost(from: selected)
        }
        return root
    }
}
