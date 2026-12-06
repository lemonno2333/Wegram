import XCTest
import UIKit
import UserNotifications
@testable import Wegram

final class NotificationMediaTests: XCTestCase {
    private func imageData() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60), format: format).image {
            UIColor.green.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        }
        return try XCTUnwrap(image.pngData())
    }

    private func int(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) })
    }

    private func bytes(_ data: Data) -> Data {
        var result = Data()
        if data.count < 254 { result.append(UInt8(data.count)) }
        else {
            result.append(254)
            result.append(contentsOf: (0..<3).map { UInt8(truncatingIfNeeded: data.count >> ($0 * 8)) })
        }
        result.append(data)
        while result.count % 4 != 0 { result.append(0) }
        return result
    }

    private func photo(thumbnail: Data) -> Data {
        var result = int(0xfb197a65) + int(0) + Data(repeating: 0, count: 16)
        result += bytes(Data()) + int(0) + int(0x1cb5c415) + int(1)
        result += int(0x021e1ad6) + bytes(Data("s".utf8)) + int(80) + int(60) + bytes(thumbnail)
        result += int(2) // dc_id
        return result
    }

    func testAPNsPhotoAttachmentDecodesTelegramCachedThumbnail() throws {
        let png = try imageData()
        let raw = photo(thumbnail: png)
        let payload: [AnyHashable: Any] = ["aps": ["alert": ["loc-key": "CHAT_MESSAGE_PHOTO"]],
                                         "custom": ["attachb64": raw.base64EncodedString()]]
        XCTAssertEqual(NotificationMedia.pushThumbnail(payload), png)
        let attachment = try XCTUnwrap(NotificationMedia.attachment(data: png))
        let image = try XCTUnwrap(UIImage(contentsOfFile: attachment.url.path))
        XCTAssertEqual(image.size, CGSize(width: 80, height: 60))
        XCTAssertEqual(attachment.identifier, "media")
    }

    func testCaptionedPhotoAndStickerDocumentSupportInlineThumbnail() throws {
        let png = try imageData()
        XCTAssertEqual(NotificationMedia.pushThumbnail(["loc_key": "MESSAGE_TEXT",
            "attachb64": photo(thumbnail: png).base64EncodedString()]), png)
        var document = int(0x8fd4c4d8) + int(1) + Data(repeating: 0, count: 16)
        document += bytes(Data()) + int(0) + bytes(Data("application/x-tgsticker".utf8)) + Data(repeating: 0, count: 8)
        document += int(0x1cb5c415) + int(1) + int(0x021e1ad6) + bytes(Data("s".utf8))
        document += int(80) + int(60) + bytes(png)
        XCTAssertEqual(NotificationMedia.pushThumbnail(["loc_key": "MESSAGE_STICKER",
            "attachb64": document.base64EncodedString()]), png)
    }

    func testGzipPackedTelegramAttachmentDecodesWithBoundedInflation() throws {
        let payload = try XCTUnwrap(Data(base64Encoded: "oc9yMGkfiwgAAAAAAAL/S62S/M2AB4ge2SrDCKSvSckxMRYzMIDYIOzWGeDnzsslxQVk83p6uARBxRk52ICkvOiRTrCEi2NIxZzkH+cPfJBnYGVg/N8501YWZKynq5/LOqeEJgYAGIwUl4AAAAAAAA=="))
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="))
        XCTAssertEqual(NotificationMedia.embeddedThumbnail(payload), png)
        XCTAssertNotNil(NotificationMedia.attachment(data: png))
    }

    func testUntrustedAttachmentFailsClosedAndKeepsTextFallback() throws {
        XCTAssertNil(NotificationMedia.attachment(data: Data("not an image".utf8)))
        XCTAssertNil(NotificationMedia.embeddedThumbnail(int(0x3072cfa1) + bytes(Data("broken gzip".utf8))))
        for length in [0, 1, 3, 4, 12, 31] {
            XCTAssertNil(NotificationMedia.embeddedThumbnail(Data(repeating: 255, count: length)))
        }
        let png = try imageData()
        let attachment = photo(thumbnail: png).base64EncodedString()
        XCTAssertNil(NotificationMedia.pushThumbnail(["loc_key": "LOCKED_MESSAGE", "attachb64": attachment]))
        XCTAssertNil(NotificationMedia.pushThumbnail(["loc_key": "MESSAGE_PHOTO", "attachb64": attachment, "is_secret": true]))
        XCTAssertNil(NotificationMedia.pushThumbnail(["loc_key": "MESSAGE_PHOTO", "attachb64": attachment, "encryption_id": "5"]))
        XCTAssertNil(NotificationMedia.pushThumbnail(["loc_key": "MESSAGE_PHOTO", "attachb64": attachment, "has_spoiler": true]))
    }

    func testMediaSelectionHonorsPrivacyAndAvoidsAnimatedStickerFiles() {
        let photo: [String: Any] = ["@type": "messagePhoto", "photo": ["sizes": [
            ["width": 100, "photo": ["id": 1]], ["width": 640, "photo": ["id": 2]],
            ["width": 4096, "photo": ["id": 3]]]]]
        XCTAssertEqual(NotificationMedia.preview(content: photo, allowed: true)?.files.map(\.id), [2])
        XCTAssertNil(NotificationMedia.preview(content: photo, allowed: false))
        var protected = photo
        protected["has_spoiler"] = true
        XCTAssertNil(NotificationMedia.preview(content: protected, allowed: true))
        let sticker: [String: Any] = ["@type": "pushMessageContentSticker", "sticker": [
            "format": ["@type": "stickerFormatWebm"], "sticker": ["id": 123],
            "thumbnail": ["format": ["@type": "thumbnailFormatPng"], "file": ["id": 456]]]]
        XCTAssertEqual(NotificationMedia.preview(content: sticker, allowed: true)?.files.map(\.id), [456])
    }

    func testReadMarkersAreMonotonicAndIsolatedPerUserAndChat() {
        let suite = "NotificationReadMarkers.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        SystemNotifications.recordRead(userID: 100, chatID: 44, through: 200, defaults: defaults)
        SystemNotifications.recordRead(userID: 100, chatID: 44, through: 100, defaults: defaults)
        XCTAssertTrue(SystemNotifications.wasRead(userID: 100, chatID: 44, messageID: 200, defaults: defaults))
        XCTAssertFalse(SystemNotifications.wasRead(userID: 100, chatID: 44, messageID: 201, defaults: defaults))
        XCTAssertFalse(SystemNotifications.wasRead(userID: 101, chatID: 44, messageID: 200, defaults: defaults))
        XCTAssertFalse(SystemNotifications.wasRead(userID: 100, chatID: 45, messageID: 200, defaults: defaults))
        XCTAssertFalse(SystemNotifications.wasRead(userID: 100, chatID: 44, messageID: 0, defaults: defaults))
    }
}
