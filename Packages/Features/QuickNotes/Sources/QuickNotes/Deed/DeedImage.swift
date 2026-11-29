import Foundation
import UIKit

/// 记善本时选的图片：转成 JPEG，缩到最长边 2000，并保证不超过服务端的 5MB 上限。
enum DeedImage {
    static let maxEdge: CGFloat = 2000
    static let maxBytes = 5 * 1024 * 1024

    /// 等比缩放，最长边不超过上限，不放大。
    static func scaledSize(_ size: CGSize, maxEdge: CGFloat = DeedImage.maxEdge) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let longest = max(size.width, size.height)
        guard longest > maxEdge else { return size }
        let scale = maxEdge / longest
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// 任意图片数据（HEIC、PNG、JPEG…）→ 可以上传的 JPEG。解不出来或压不到上限以内返回 nil。
    static func jpeg(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let size = scaledSize(image.size)
        guard size.width > 0 else { return nil }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1 // size 就是像素
        format.opaque = true
        // 画一遍也顺便把拍照的方向摆正
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.85, 0.7, 0.5] as [CGFloat] {
            if let out = resized.jpegData(compressionQuality: quality), out.count <= maxBytes { return out }
        }
        return nil
    }
}
