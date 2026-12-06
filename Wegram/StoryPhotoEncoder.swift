import UIKit
import ImageIO

/// TDLib inputStoryContentPhoto requires 1080 × 1920 and at most 10 MB.
/// Letterbox the entire image rather than silently cropping the user's photo.
enum StoryPhotoEncoder {
    enum Failure: LocalizedError {
        case invalidImage
        var errorDescription: String? { "无法读取照片，请选择其他图片" }
    }
    static func encode(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1920
              ] as CFDictionary) else { throw Failure.invalidImage }
        let image = UIImage(cgImage: thumbnail)
        let size = CGSize(width: 1080, height: 1920)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let output = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.black.setFill(); context.fill(CGRect(origin: .zero, size: size))
            let scale = min(size.width / image.size.width, size.height / image.size.height)
            let fitted = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2,
                                  width: fitted.width, height: fitted.height))
        }
        guard let jpeg = output.jpegData(compressionQuality: 0.9), jpeg.count <= 10 * 1024 * 1024 else { throw Failure.invalidImage }
        return jpeg
    }
}
