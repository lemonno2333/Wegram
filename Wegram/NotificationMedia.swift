import Foundation
import UIKit
import ImageIO
import UserNotifications
import zlib

/// Raster previews only: an animated/video sticker uses its static thumbnail.
/// Never attach protected, spoiler, or hidden-preview media to the lock screen.
enum NotificationMedia {
    struct File: Equatable {
        let id: Int64
        let path: String?
    }

    struct Preview: Equatable {
        let files: [File]
        let miniThumbnail: Data?
    }

    static func preview(content: [String: Any], allowed: Bool) -> Preview? {
        guard allowed, content["has_spoiler"] as? Bool != true,
              content["is_secret"] as? Bool != true else { return nil }
        func object(_ value: Any?) -> [String: Any] { value as? [String: Any] ?? [:] }
        let type = content["@type"] as? String ?? ""
        var files: [[String: Any]] = []
        let media: [String: Any]
        switch type {
        case "messagePhoto", "pushMessageContentPhoto":
            media = object(content["photo"])
            let sizes = (media["sizes"] as? [[String: Any]] ?? []).sorted {
                (SystemNotifications.integer($0["width"]) ?? 0) < (SystemNotifications.integer($1["width"]) ?? 0)
            }
            if let size = sizes.first(where: { (SystemNotifications.integer($0["width"]) ?? 0) >= 320 }) ?? sizes.last {
                files = [object(size["photo"])]
            }
        case "messageSticker", "pushMessageContentSticker":
            media = object(content["sticker"])
            let thumbnail = object(media["thumbnail"])
            let format = object(thumbnail["format"])["@type"] as? String ?? ""
            if ["thumbnailFormatJpeg", "thumbnailFormatPng", "thumbnailFormatWebp", "thumbnailFormatGif"].contains(format) {
                files.append(object(thumbnail["file"]))
            }
            if object(media["format"])["@type"] as? String == "stickerFormatWebp" {
                files.append(object(media["sticker"]))
            }
        default: return nil
        }
        let candidates = files.compactMap { file -> File? in
            guard let id = SystemNotifications.integer(file["id"]), id > 0 else { return nil }
            let local = object(file["local"])
            let path = local["is_downloading_completed"] as? Bool == true ? local["path"] as? String : nil
            return File(id: id, path: path?.isEmpty == false ? path : nil)
        }
        let mini = (object(media["minithumbnail"])["data"] as? String).flatMap { Data(base64Encoded: $0) }
        guard !candidates.isEmpty || mini != nil else { return nil }
        return Preview(files: candidates, miniThumbnail: mini)
    }

    static func attachment(data: Data) -> UNNotificationAttachment? {
        guard !data.isEmpty, data.count <= 10 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024,
              ] as CFDictionary), let png = UIImage(cgImage: image).pngData() else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WegramNotificationMedia", isDirectory: true)
        // UNNotificationAttachment retains this URL until the request is submitted.
        // Don't delete it in a defer: Notification Center has not copied it yet.
        if let old = try? FileManager.default.contentsOfDirectory(at: root,
                includingPropertiesForKeys: [.contentModificationDateKey]) {
            for url in old {
                if let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                   date < Date().addingTimeInterval(-86_400) { try? FileManager.default.removeItem(at: url) }
            }
        }
        let directory = root.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("preview.png")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
            return try UNNotificationAttachment(identifier: "media", url: url)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return nil
        }
    }

    /// Telegram's APNs attachb64 is a TL Photo/Document, not a URL. Use inline
    /// cached/stripped thumbnails without loading TDLib or sharing its live database.
    static func pushThumbnail(_ info: [AnyHashable: Any]) -> Data? {
        let key = SystemNotifications.pushField("loc_key", in: info) as? String ?? ""
        guard key.hasSuffix("MESSAGE_PHOTO") || key.hasSuffix("MESSAGE_STICKER") || key.hasSuffix("MESSAGE_TEXT"),
              SystemNotifications.pushField("has_spoiler", in: info) as? Bool != true,
              SystemNotifications.pushField("is_secret", in: info) as? Bool != true,
              SystemNotifications.pushField("encryption_id", in: info) == nil,
              let encoded = SystemNotifications.pushField("attachb64", in: info) as? String,
              encoded.count <= 2 * 1024 * 1024, let data = base64URL(encoded) else { return nil }
        return embeddedThumbnail(data)
    }

    static func base64URL(_ string: String) -> Data? {
        var value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        return Data(base64Encoded: value)
    }

    static func embeddedThumbnail(_ data: Data) -> Data? {
        do {
            var reader = TLReader(data: data)
            var constructor = try reader.int()
            if constructor == 0x3072cfa1 { // gzip_packed
                let compressed = try reader.bytes()
                guard let unpacked = gunzip(compressed) else { return nil }
                reader = TLReader(data: unpacked)
                constructor = try reader.int()
            }
            let flags = try reader.int()
            guard constructor == 0xfb197a65 || constructor == 0x8fd4c4d8 else { return nil }
            try reader.skip(16) // id, access_hash
            _ = try reader.bytes() // file_reference
            try reader.skip(4) // date
            if constructor == 0x8fd4c4d8 { // document
                _ = try reader.bytes() // mime_type
                try reader.skip(8) // size
                guard flags & 1 != 0 else { return nil }
            }
            guard try reader.int() == 0x1cb5c415 else { return nil }
            let count = try reader.int()
            guard count <= 32 else { return nil }
            var stripped: Data?
            for _ in 0..<count {
                let sizeType = try reader.int()
                _ = try reader.bytes() // size's type string
                switch sizeType {
                case 0x021e1ad6: // photoCachedSize
                    try reader.skip(8)
                    return try reader.bytes()
                case 0xe0b0bc2e: // photoStrippedSize
                    stripped = strippedJPEG(try reader.bytes())
                case 0x75c78e60: try reader.skip(12) // width, height, size
                case 0xfa3efb95:
                    try reader.skip(8)
                    guard try reader.int() == 0x1cb5c415 else { return nil }
                    let sizes = try reader.int()
                    guard sizes <= 64 else { return nil }
                    try reader.skip(Int(sizes) * 4)
                case 0x0e17e23c: break // photoSizeEmpty
                case 0xd8214d41: _ = try reader.bytes() // vector path, not a raster
                default: return stripped
                }
            }
            return stripped
        } catch { return nil }
    }

    private struct TLReader {
        let data: Data
        var offset = 0
        mutating func skip(_ count: Int) throws {
            guard count >= 0, count <= data.count - offset else { throw CocoaError(.coderReadCorrupt) }
            offset += count
        }
        mutating func int() throws -> UInt32 {
            let start = offset
            try skip(4)
            return (0..<4).reduce(UInt32(0)) { $0 | UInt32(data[start + $1]) << ($1 * 8) }
        }
        mutating func bytes() throws -> Data {
            let start = offset
            try skip(1)
            var length = Int(data[start])
            var header = 1
            if length == 254 {
                try skip(3)
                length = Int(data[start + 1]) | Int(data[start + 2]) << 8 | Int(data[start + 3]) << 16
                header = 4
            } else if length == 255 { throw CocoaError(.coderReadCorrupt) }
            let body = offset
            try skip(length)
            let result = data.subdata(in: body..<offset)
            try skip((4 - (header + length) % 4) % 4)
            return result
        }
    }

    private static func gunzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        guard inflateInit2_(&stream, 15 + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return nil }
        defer { inflateEnd(&stream) }
        // Bound decompression before allocating or parsing untrusted APNs bytes.
        var output = [UInt8](repeating: 0, count: 2 * 1024 * 1024)
        let status = data.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { target -> Int32 in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = target.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = uInt(target.count)
                return inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END else { return nil }
        return Data(output.prefix(Int(stream.total_out)))
    }

    private static func strippedJPEG(_ data: Data) -> Data? {
        guard data.count > 3, data[0] == 1, data[1] > 0, data[2] > 0,
              var header = Data(base64Encoded: strippedJPEGHeader) else { return nil }
        header[164] = data[1]
        header[166] = data[2]
        header.append(data.dropFirst(3))
        header.append(contentsOf: [0xff, 0xd9])
        return header
    }

    // JPEG template used by TDLib PhotoSize.cpp for Telegram's stripped thumbnails.
    private static let strippedJPEGHeader = "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDACgcHiMeGSgjISMtKygwPGRBPDc3PHtYXUlkkYCZlo+AjIqgtObDoKrarYqMyP/L2u71////m8H////6/+b9//j/2wBDASstLTw1PHZBQXb4pYyl+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj4+Pj/wAARCAAAAAADASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwA="
}
