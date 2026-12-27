import SwiftUI
import UIKit

/// fullScreenCover 会把上一页移出窗口。打开播放页的过渡期间先截下上一页，右滑时露出它。
@MainActor
final class FullPlayerBackdrop: ObservableObject {
    fileprivate var image: UIImage?
    private var imageView: UIImageView?
    weak var controller: UIViewController?

    var presentedController: UIViewController? {
        var current = controller
        while let value = current {
            if let parent = value.parent {
                current = parent
            } else {
                return value
            }
        }
        return nil
    }

    func capture() {
        guard let presented = presentedController,
              let presenting = presented.presentingViewController,
              let view = presenting.viewIfLoaded,
              view.window != nil else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.window?.screen.scale ?? UIScreen.main.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: view.bounds, format: format)
        image = renderer.image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    func show() {
        guard imageView == nil, let image, let presented = presentedController,
              let container = presented.view.superview else { return }
        presented.view.backgroundColor = .clear
        var current: UIView? = container
        while let view = current, !(view is UIWindow) {
            view.backgroundColor = .clear
            current = view.superview
        }
        // 直接放进 UIKit 容器，按整屏坐标对齐，避免 SwiftUI 安全区造成偏移。
        let snapshot = UIImageView(image: image)
        snapshot.frame = presented.view.frame
        snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        snapshot.isUserInteractionEnabled = false
        snapshot.accessibilityElementsHidden = true
        container.insertSubview(snapshot, belowSubview: presented.view)
        imageView = snapshot
    }

    func hide() {
        imageView?.removeFromSuperview()
        imageView = nil
    }
}

struct FullPlayerBackdropProbe: UIViewControllerRepresentable {
    let backdrop: FullPlayerBackdrop

    func makeUIViewController(context: Context) -> Probe {
        let probe = Probe()
        probe.backdrop = backdrop
        backdrop.controller = probe
        return probe
    }

    func updateUIViewController(_ controller: Probe, context: Context) {}

    final class Probe: UIViewController {
        weak var backdrop: FullPlayerBackdrop?

        override func loadView() {
            view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if backdrop?.image == nil {
                backdrop?.capture()
            }
        }
    }
}
