import XCTest
import SwiftUI
import UIKit
@testable import Wegram

@MainActor
final class ChatBackgroundSyncTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private var defaults: UserDefaults!

    private func makeStore() -> TelegramStore {
        requests = []
        defaults = UserDefaults(suiteName: "WegramChatBackgroundTests.\(UUID().uuidString)")!
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
                                  sessionDefaults: defaults)
        store.stage = .ready
        return store
    }

    private func request(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }

    private func answer(_ request: [String: Any], with result: [String: Any], in store: TelegramStore) {
        var response = result
        response["@extra"] = request["@extra"]
        store.handle(response)
    }

    private func imageData() -> Data {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        return image.jpegData(compressionQuality: 0.9)!
    }

    private func background(_ type: [String: Any], fileID: Int64 = 0,
                           path: String = "", completed: Bool = false) -> [String: Any] {
        ["@type": "background", "id": 7,
         "document": ["@type": "document", "document": [
            "@type": "file", "id": fileID,
            "local": ["@type": "localFile", "path": path,
                      "is_downloading_completed": completed, "is_downloading_active": false],
            "remote": ["@type": "remoteFile", "id": "remote-\(fileID)"]
         ]], "type": type]
    }

    private func wallpaperUpdate(fileID: Int64, path: String = "", completed: Bool = false,
                                 active: Bool = false) -> [String: Any] {
        ["@type": "updateDefaultBackground", "for_dark_theme": false,
         "background": background(["@type": "backgroundTypeWallpaper"], fileID: fileID,
                                   path: path, completed: completed)]
    }

    private func renderedBackgroundRGB(_ store: TelegramStore, scheme: ColorScheme,
                                       chatID: Int64? = nil) throws -> [UInt8] {
        let renderer = ImageRenderer(content: ChatBackgroundView(store: store, chatID: chatID)
            .frame(width: 8, height: 8)
            .environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        try pixel.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1,
                bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return Array(pixel.prefix(3))
    }

    func testDefaultBackgroundAdaptsToAppearanceLocallyAndAfterSync() throws {
        let store = makeStore()
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .light), [237, 237, 237])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark), [17, 17, 17])

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                        "fill": ["@type": "backgroundFillSolid", "color": 0xEEEEEE]])])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .light), [237, 237, 237])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark), [17, 17, 17])

        store.setChatBackground(.weChatGray, for: 42)
        answer(try request("setChatBackground"), with: ["@type": "ok"], in: store)
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark, chatID: 42), [17, 17, 17])

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                        "fill": ["@type": "backgroundFillSolid", "color": 0x123456]])])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark), [18, 52, 86])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark, chatID: 42), [17, 17, 17])

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                        "fill": ["@type": "backgroundFillSolid", "color": 0xFAFAFA]])])
        XCTAssertEqual(try renderedBackgroundRGB(store, scheme: .dark), [250, 250, 250])

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                        "fill": ["@type": "backgroundFillGradient", "top_color": 0xEEEEEE,
                                 "bottom_color": 0xAABBCC, "rotation_angle": 90]])])
        let gradient = try renderedBackgroundRGB(store, scheme: .dark)
        XCTAssertEqual(gradient, try renderedBackgroundRGB(store, scheme: .light))
        XCTAssertNotEqual(gradient, [17, 17, 17])
    }

    func testSolidPresetIsCommittedOnlyAfterTelegramAcceptsIt() throws {
        let store = makeStore()
        store.setChatBackground(.green)

        let request = try request("setDefaultBackground")
        XCTAssertTrue(request["background"] is NSNull)
        XCTAssertEqual(request.object("type").string("@type"), "backgroundTypeFill")
        XCTAssertEqual(request.object("type").object("fill").int64("color"), 0xDBEDDB)
        XCTAssertFalse(request.bool("for_dark_theme"))
        XCTAssertEqual(store.chatBackground, .weChatGray)
        XCTAssertTrue(store.chatBackgroundSyncing)

        answer(request, with: background(["@type": "backgroundTypeFill",
                                         "fill": ["@type": "backgroundFillSolid", "color": 0xDBEDDB]]),
               in: store)

        XCTAssertEqual(store.chatBackground, .green)
        XCTAssertEqual(store.chatBackgroundRemoteColors, [0xDBEDDB])
        XCTAssertFalse(store.chatBackgroundSyncing)
        XCTAssertEqual(defaults.string(forKey: "chat-background"), ChatBackgroundStyle.green.rawValue)
    }

    func testFailedPresetRequestLeavesCurrentBackgroundUntouched() throws {
        let store = makeStore()
        store.setChatBackground(.blue)
        let request = try request("setDefaultBackground")

        answer(request, with: ["@type": "error", "code": 500, "message": "offline"], in: store)

        XCTAssertEqual(store.chatBackground, .weChatGray)
        XCTAssertFalse(store.chatBackgroundSyncing)
        XCTAssertNotNil(store.chatBackgroundSyncError)
        XCTAssertNil(defaults.string(forKey: "chat-background"))
    }

    func testCustomImageUploadsAsLocalWallpaperAndCommitsOnSuccess() throws {
        let store = makeStore()
        store.setCustomChatBackground(data: imageData())
        let request = try request("setDefaultBackground")
        let input = request.object("background")
        XCTAssertEqual(input.string("@type"), "inputBackgroundLocal")
        XCTAssertEqual(request.object("type").string("@type"), "backgroundTypeWallpaper")
        let uploadPath = input.object("background").string("path")
        XCTAssertTrue(FileManager.default.fileExists(atPath: uploadPath))
        defer { try? FileManager.default.removeItem(atPath: uploadPath) }
        XCTAssertNotEqual(store.chatBackground, .custom)

        answer(request, with: background(["@type": "backgroundTypeWallpaper"], fileID: 99), in: store)

        XCTAssertEqual(store.chatBackground, .custom)
        XCTAssertEqual(store.chatBackgroundImagePath, uploadPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: uploadPath))
        XCTAssertFalse(store.chatBackgroundSyncing)
    }

    func testDarkThemeUpdateIsIgnoredAndGradientColorsAreParsed() {
        let store = makeStore()
        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": true,
                      "background": background(["@type": "backgroundTypeFill",
                                                 "fill": ["@type": "backgroundFillSolid", "color": 0x123456]])])
        XCTAssertEqual(store.chatBackground, .weChatGray)
        XCTAssertNil(store.chatBackgroundRemoteColors)

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                                                 "fill": ["@type": "backgroundFillGradient",
                                                          "top_color": 0x112233,
                                                          "bottom_color": 0xAABBCC,
                                                          "rotation_angle": 90]])])

        XCTAssertEqual(store.chatBackgroundRemoteColors, [0x112233, 0xAABBCC])
        XCTAssertEqual(store.chatBackgroundGradientAngle, 90)
        XCTAssertEqual(store.chatBackground, .weChatGray)
    }

    func testUnknownColorRemainsRenderableAndUnknownFillDoesNotEraseIt() {
        let store = makeStore()
        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                                                 "fill": ["@type": "backgroundFillSolid", "color": 0x123456]])])
        XCTAssertEqual(store.chatBackgroundRemoteColors, [0x123456])
        XCTAssertEqual(store.chatBackground, .weChatGray)

        store.handle(["@type": "updateDefaultBackground", "for_dark_theme": false,
                      "background": background(["@type": "backgroundTypeFill",
                                                 "fill": ["@type": "backgroundFillUnknown"]])])
        XCTAssertEqual(store.chatBackgroundRemoteColors, [0x123456])
    }

    func testWallpaperDownloadFailureKeepsOldImageAndCanRetry() throws {
        let store = makeStore()
        store.setCustomChatBackground(data: imageData())
        let uploadRequest = try request("setDefaultBackground")
        let uploadPath = uploadRequest.object("background").object("background").string("path")
        answer(uploadRequest, with: background(["@type": "backgroundTypeWallpaper"], fileID: 101), in: store)
        let oldPath = try XCTUnwrap(store.chatBackgroundImagePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldPath))
        defer {
            try? FileManager.default.removeItem(atPath: uploadPath)
            try? FileManager.default.removeItem(atPath: oldPath)
            if let path = store.chatBackgroundImagePath, path != oldPath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }

        store.handle(wallpaperUpdate(fileID: 202))
        XCTAssertTrue(store.chatBackgroundDownloading)
        XCTAssertEqual(store.chatBackgroundImagePath, oldPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldPath))

        store.handle(["@type": "updateFile", "file": ["@type": "file", "id": 202,
                    "local": ["@type": "localFile", "path": "", "is_downloading_active": false,
                              "is_downloading_completed": false]]])
        XCTAssertTrue(store.canRetryChatBackgroundDownload)
        XCTAssertFalse(store.chatBackgroundDownloading)
        XCTAssertEqual(store.chatBackgroundImagePath, oldPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldPath))

        store.retryChatBackgroundDownload()
        XCTAssertFalse(store.canRetryChatBackgroundDownload)
        XCTAssertTrue(store.chatBackgroundDownloading)
        XCTAssertEqual(try request("downloadFile").int64("file_id"), 202)

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("background-\(UUID().uuidString).jpg")
        try imageData().write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        store.handle(["@type": "updateFile", "file": ["@type": "file", "id": 202,
                    "local": ["@type": "localFile", "path": source.path,
                              "is_downloading_active": false, "is_downloading_completed": true]]])

        let newPath = try XCTUnwrap(store.chatBackgroundImagePath)
        XCTAssertNotEqual(newPath, oldPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: newPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldPath))
        XCTAssertFalse(store.chatBackgroundDownloading)
        XCTAssertFalse(store.chatBackgroundDownloadFailed)
    }
}

@MainActor
final class ChatAppearanceSyncTests: XCTestCase {
    private var requests: [[String: Any]] = []

    private func makeStore() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) })
        store.stage = .ready
        return store
    }

    private func request(_ type: String) throws -> [String: Any] {
        try XCTUnwrap(requests.last { $0.string("@type") == type })
    }

    private func answer(_ request: [String: Any], in store: TelegramStore) {
        var response: [String: Any] = ["@type": "ok"]
        response["@extra"] = request["@extra"]
        store.handle(response)
    }

    func testSetAndClearThemeUseThemeNameString() throws {
        let store = makeStore()
        store.setChatTheme("🎨", for: 42)

        let setRequest = try request("setChatTheme")
        XCTAssertEqual(setRequest.object("theme").string("@type"), "inputChatThemeEmoji")
        XCTAssertEqual(setRequest.object("theme").string("name"), "🎨")
        XCTAssertNil(setRequest["theme_name"])
        answer(setRequest, in: store)
        XCTAssertEqual(store.chatThemeNames[42], "🎨")

        store.setChatTheme(nil, for: 42)
        let clearRequest = try request("setChatTheme")
        XCTAssertTrue(clearRequest["theme"] is NSNull)
        answer(clearRequest, in: store)
        XCTAssertNil(store.chatThemeNames[42])
    }

    func testInitialChatAndThemeUpdatesReadThemeName() {
        let store = makeStore()
        store.handle(["@type": "chat", "id": 42, "title": "Test chat",
                      "type": ["@type": "chatTypeBasicGroup", "basic_group_id": 42],
                      "theme": ["@type": "chatThemeEmoji", "name": "🌸"]])
        XCTAssertEqual(store.chatThemeNames[42], "🌸")

        store.handle(["@type": "updateChatTheme", "chat_id": 42, "theme": ["@type": "chatThemeEmoji", "name": "🎨"]])
        XCTAssertEqual(store.chatThemeNames[42], "🎨")

        store.handle(["@type": "updateChatTheme", "chat_id": 42, "theme": NSNull()])
        XCTAssertNil(store.chatThemeNames[42])
    }

    func testAvailableThemesUseUpdateEmojiChatThemes() {
        let store = makeStore()
        store.handle(["@type": "updateEmojiChatThemes", "chat_themes": [
            ["@type": "emojiChatTheme", "name": "🌸"],
            ["@type": "emojiChatTheme", "name": "🎨"],
            ["@type": "emojiChatTheme", "name": ""]
        ]])

        XCTAssertEqual(store.availableChatThemeEmojis, ["🌸", "🎨"])
    }

    func testResetChatBackgroundUsesDeleteRequestAndWaitsForSuccess() throws {
        let store = makeStore()
        store.setChatBackground(.green, for: 42)
        let setRequest = try request("setChatBackground")
        answer(setRequest, in: store)
        XCTAssertNotNil(store.chatBackgroundOverrides[42])

        store.resetChatBackground(for: 42)
        let resetRequest = try request("deleteChatBackground")
        XCTAssertEqual(resetRequest.int64("chat_id"), 42)
        XCTAssertFalse(resetRequest.bool("restore_previous"))
        XCTAssertNotNil(store.chatBackgroundOverrides[42])

        answer(resetRequest, in: store)
        XCTAssertNil(store.chatBackgroundOverrides[42])
    }
}


extension ChatBackgroundSyncTests {
    func testDownloadedWallpaperReusesRetainedBytesAndSurvivesTDLibCacheRemoval() throws {
        let store = makeStore()
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let data = imageData(); try data.write(to: source)
        defer { try? FileManager.default.removeItem(at: source) }
        let id = Int64.random(in: 100000...999999)
        store.handle(wallpaperUpdate(fileID: id, path: source.path, completed: true))
        let path = try XCTUnwrap(store.chatBackgroundImagePath)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let update: [String: Any] = ["@type": "updateFile", "file": ["@type": "file", "id": id,
            "local": ["path": source.path, "is_downloading_completed": true]]]
        store.handle(update); store.handle(update)
        XCTAssertEqual(store.chatBackgroundImagePath, path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), data, "Downloaded bytes must not be recompressed")
        let firstAttributes = try FileManager.default.attributesOfItem(atPath: source.path)
        let storedAttributes = try FileManager.default.attributesOfItem(atPath: path)
        XCTAssertEqual(firstAttributes[.systemFileNumber] as? NSNumber, storedAttributes[.systemFileNumber] as? NSNumber)
        try FileManager.default.removeItem(at: source)
        XCTAssertNotNil(UIImage(contentsOfFile: path))
    }
}
