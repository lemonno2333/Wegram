import SwiftUI
import AVFoundation
import UIKit
import XCTest
@testable import Wegram

@MainActor
final class VideoStickerPlaybackTests: XCTestCase {
    func testReactionRepeatsAfterHoldingItsNativeLastFrame() async throws {
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let artwork = ReactionArtworkView(store: store, reaction: .emoji("🔥"), size: 32)
        artwork.frame = CGRect(x: 20, y: 20, width: 32, height: 32)
        window.addSubview(artwork)
        artwork.layoutIfNeeded()
        func pixels(in view: UIView) -> Data? {
            if let image = (view as? UIImageView)?.image?.cgImage, let data = image.dataProvider?.data { return data as Data }
            return view.subviews.lazy.compactMap { pixels(in: $0) }.first
        }
        // Entry lasts 0.72 s, then select plays for 1.02 s and holds for 0.6 s.
        try await Task.sleep(for: .seconds(2))
        let held = try XCTUnwrap(pixels(in: artwork), "The pause must keep a native image, not Unicode text")
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertEqual(held, pixels(in: artwork), "Keep the last frame during the short pause")
        try await Task.sleep(for: .milliseconds(380))
        let restarted = try XCTUnwrap(pixels(in: artwork))
        XCTAssertNotEqual(held, restarted, "Playback must restart after the pause")
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertNotEqual(restarted, pixels(in: artwork), "The next loop must continue animating")
    }

    func testSixSmallReactionsPresentAboveThirtyFPS() async throws {
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let artworks = ["👍", "❤️", "🔥", "🥰", "🤔", "😁"].enumerated().map { index, emoji in
            let view = ReactionArtworkView(store: store, reaction: .emoji(emoji), size: 32)
            view.setPreviewing(true)
            view.frame = CGRect(x: 10 + index * 44, y: 20, width: 32, height: 32)
            window.addSubview(view); view.layoutIfNeeded()
            return view
        }
        func frame(in view: UIView) -> CGImage? {
            if let image = (view as? UIImageView)?.image?.cgImage { return image }
            return view.subviews.lazy.compactMap { frame(in: $0) }.first
        }
        // Warm the first loop, then sample the active part of the second loop.
        try await Task.sleep(for: .milliseconds(1800))
        var frames = Array(repeating: Set<ObjectIdentifier>(), count: artworks.count)
        let clock = ContinuousClock(), start = ContinuousClock.now
        for _ in 0..<80 {
            for (index, view) in artworks.enumerated() {
                if let image = frame(in: view) { frames[index].insert(ObjectIdentifier(image)) }
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        let elapsed = start.duration(to: clock.now).components
        let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let rates = frames.map { Double($0.count) / seconds }
        for rate in rates { XCTAssertGreaterThan(rate, 35, "Six simultaneous reactions must not be capped at 30 fps") }
        let attachment = XCTAttachment(string: "Observed distinct frames/s: \(rates)")
        attachment.name = "six-reaction-frame-rates"; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOriginalTelegramReactionFramesChangeDuringEntryAndPreview() async throws {
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func image(in view: UIView) -> CGImage? {
            if let imageView = view as? UIImageView, let image = imageView.image?.cgImage { return image }
            return view.subviews.lazy.compactMap { image(in: $0) }.first
        }
        for emoji in ["👍", "❤️", "🔥", "🥰", "🤔", "😁"] {
            let reaction = MessageReaction.emoji(emoji)
            XCTAssertNotNil(BundledReactionAnimation.path(for: reaction, kind: "appear"))
            XCTAssertNotNil(BundledReactionAnimation.path(for: reaction, kind: "select"))
            let artwork = ReactionArtworkView(store: store, reaction: reaction, size: 64)
            artwork.frame = CGRect(x: 20, y: 20, width: 64, height: 64)
            window.addSubview(artwork)
            artwork.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(120))
            let first = try XCTUnwrap(image(in: artwork)?.dataProvider?.data) as Data
            try await Task.sleep(for: .milliseconds(200))
            let second = try XCTUnwrap(image(in: artwork)?.dataProvider?.data) as Data
            XCTAssertNotEqual(first, second, "\(emoji) must render changing Telegram TGS frames, not a Unicode glyph")
            artwork.setPreviewing(true)
            try await Task.sleep(for: .milliseconds(120))
            let preview = try XCTUnwrap(image(in: artwork)?.dataProvider?.data) as Data
            try await Task.sleep(for: .milliseconds(200))
            let nextPreview = try XCTUnwrap(image(in: artwork)?.dataProvider?.data) as Data
            XCTAssertNotEqual(preview, nextPreview, "\(emoji) preview must animate")
            artwork.removeFromSuperview()
        }
    }

    func testReactionInUIKitOverlayPlaysPastTransparentFirstFrame() async throws {
        // A real TGS stream with a transparent first frame, as in Telegram's appear animations.
        let data = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAAC/22S226DMAyGXwX52kLJYG2Vu2nSHmC3FRcppGtUTkrQWoTy7rMTtol1EuDkt/35IBb4BAXP+T4vAeHsQBUCwY6gyAxjut5A7UqESzJ9RxnvRteTHfpsbPV80vU1c+bDGe9JI1DTNJGgvTeTB3WsECjQOD4vP27bk5UI0wzqm/zS205Ppslq6+rWEMy7GHSl3AUG/ugkRNYUScwVVMSQlYJPMfDOcl4UdJ9jRKCiv47dfnXIKgSMrCKxmBE42q31RKwnSBk3yrF4QnoiWW89AkXS/VYnNq4vlwU9pBEuejRpP7wPMC08FPsfWB6wPLAeF/ia9hbnYc6ZOfWfFlDk1HQuUXLesPFSX2lwuRLfbNtCqB7+C592f+p4MVX4AuOiOLVMAgAA"))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reaction-\(UUID()).tgs")
        try data.write(to: url)
        let poster = url.deletingPathExtension().appendingPathExtension("png")
        let posterImage = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        try XCTUnwrap(posterImage.pngData()).write(to: poster)
        defer { try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: poster) }
        var requests: [[String: Any]] = []
        let store = TelegramStore(requestSender: { requests.append($0) },
                                  sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let reaction = MessageReaction.emoji("👍")
        store.loadReactionAssets([reaction])
        let request = try XCTUnwrap(requests.last { $0.string("@type") == "getEmojiReaction" })
        func sticker(_ id: Int) -> [String: Any] {
            ["id": id, "emoji": "👍", "format": ["@type": id == 901 ? "stickerFormatWebp" : "stickerFormatTgs"],
             "sticker": ["id": id, "local": ["path": id == 901 ? poster.path : url.path, "is_downloading_completed": true]]]
        }
        store.handle(["@type": "emojiReaction", "@extra": request["@extra"]!,
                      "static_icon": sticker(901), "appear_animation": sticker(902), "center_animation": sticker(903)])
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
        window.rootViewController = UIViewController()
        window.isHidden = false
        let artwork = ReactionArtworkView(store: store, reaction: reaction, size: 64)
        artwork.frame = CGRect(x: 20, y: 20, width: 64, height: 64)
        window.addSubview(artwork) // The context overlay is attached directly to the window.
        defer { window.isHidden = true; window.rootViewController = nil }
        artwork.layoutIfNeeded()
        func imageView(in view: UIView) -> UIImageView? {
            if let image = view as? UIImageView, image.image != nil { return image }
            return view.subviews.lazy.compactMap { imageView(in: $0) }.first
        }
        try await Task.sleep(for: .milliseconds(450))
        let image = try XCTUnwrap(imageView(in: artwork)?.image?.cgImage)
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertTrue(bytes.contains { $0 > 0 }, "The reaction must advance beyond its transparent first frame")
        artwork.setPreviewing(true)
        try await Task.sleep(for: .milliseconds(450))
        let preview = try XCTUnwrap(imageView(in: artwork)?.image?.cgImage)
        XCTAssertTrue((try XCTUnwrap(preview.dataProvider?.data) as Data).contains { $0 > 0 })

        // Paused playback uses the same static-icon branch as reduced motion.
        artwork.playing = false
        try await Task.sleep(for: .milliseconds(250))
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        let rendered = UIGraphicsImageRenderer(size: artwork.bounds.size, format: format).image { _ in
            artwork.drawHierarchy(in: artwork.bounds, afterScreenUpdates: true)
        }
        let posterFrame = try XCTUnwrap(rendered.cgImage)
        let posterBytes = try XCTUnwrap(posterFrame.dataProvider?.data) as Data
        let center = posterFrame.height / 2 * posterFrame.bytesPerRow + posterFrame.width / 2 * 4
        XCTAssertGreaterThan(posterBytes[center + 1], 200, "Paused reactions must display the green static icon")
        XCTAssertLessThan(posterBytes[center], 50)
        XCTAssertLessThan(posterBytes[center + 2], 50)
    }

    func testLoopsPausesAndCaches() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VideoStickerPlaybackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = try VideoStickerTestMedia.write(to: directory).path
        let pixelSize = min(384, max(1, Int(64 * UIScreen.main.scale)))
        let cacheURL = VideoStickerFrameCache.url(for: path, maxDimension: pixelSize)
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        func content(phase: ScenePhase, visible: Bool = true) -> AnyView {
            AnyView(Group {
                if visible {
                    StickerMedia(path: path, format: .webm, fallback: "❤️", displaySize: 64)
                        .frame(width: 64, height: 64)
                }
            }
            .environment(\.scenePhase, phase))
        }

        let host = UIHostingController(rootView: content(phase: .active))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 96, height: 96))
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.layoutIfNeeded()

        func imageView(in view: UIView) -> UIImageView? {
            if let imageView = view as? UIImageView, imageView.image != nil { return imageView }
            for subview in view.subviews {
                if let found = imageView(in: subview) { return found }
            }
            return nil
        }

        var found: UIImageView?
        for _ in 0 ..< 100 {
            found = imageView(in: host.view)
            if found != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let view = try XCTUnwrap(found)

        // The clip lasts 0.4 s; playback must keep producing frames past it.
        try await Task.sleep(for: .milliseconds(700))
        let looped = view.image?.cgImage
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(looped === view.image?.cgImage, "playback must continue beyond the clip")

        host.rootView = content(phase: .background)
        try await Task.sleep(for: .milliseconds(250))
        let paused = view.image?.cgImage
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(paused === view.image?.cgImage, "background playback must pause")

        host.rootView = content(phase: .active)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(paused === view.image?.cgImage, "foreground playback must resume")

        host.rootView = content(phase: .active, visible: false)
        try await Task.sleep(for: .milliseconds(250))
        let removed = view.image?.cgImage
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(removed === view.image?.cgImage, "removed views must stop decoding")

        var cached = FileManager.default.fileExists(atPath: cacheURL.path)
        var attempts = 0
        while !cached, attempts < 150 {
            try await Task.sleep(for: .milliseconds(20))
            cached = FileManager.default.fileExists(atPath: cacheURL.path)
            attempts += 1
        }
        XCTAssertTrue(cached, "a full loop must populate the disk frame cache")
    }
}


@MainActor
final class SilentVideoPlaybackTests: XCTestCase {
    private func fixture(_ name: String = "story-video") throws -> URL {
        try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "mp4")
            ?? Bundle.main.url(forResource: name, withExtension: "mp4"))
    }

    private func waitForPlayer(_ layer: AVPlayerLayer) async throws -> AVPlayer {
        let deadline = ContinuousClock.now + .seconds(10)
        while ContinuousClock.now < deadline {
            if let player = layer.player, player.currentItem?.status == .readyToPlay { return player }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Video preview did not become ready")
        throw CocoaError(.fileReadCorruptFile)
    }

    func testSilentItemStripsAudioAndPreservesVideoGeometryAndTiming() async throws {
        for name in ["story-video", "story-rotated"] {
            let url = try fixture(name)
            let source = AVURLAsset(url: url)
            if name == "story-video" {
                let audio = try await source.loadTracks(withMediaType: .audio)
                XCTAssertFalse(audio.isEmpty, "Use an MP4 with audio to catch mute-only regressions")
            }
            let item = try await SilentVideoPlayback.item(url: url)
            let audio = try await item.asset.loadTracks(withMediaType: .audio)
            let video = try await item.asset.loadTracks(withMediaType: .video)
            let original = try await source.loadTracks(withMediaType: .video)
            XCTAssertTrue(audio.isEmpty)
            XCTAssertEqual(video.count, original.count)
            let track = try XCTUnwrap(video.first), sourceTrack = try XCTUnwrap(original.first)
            let transform = try await track.load(.preferredTransform)
            let sourceTransform = try await sourceTrack.load(.preferredTransform)
            XCTAssertEqual(transform, sourceTransform)
            let duration = try await item.asset.load(.duration)
            let sourceDuration = try await source.load(.duration)
            XCTAssertEqual(duration.seconds, sourceDuration.seconds, accuracy: 0.1)
        }
    }

    func testSilentPlayerDoesNotReconfigureSharedAudioSession() async throws {
        let session = AVAudioSession.sharedInstance()
        let category = session.category, mode = session.mode, options = session.categoryOptions
        let player = await SilentVideoPlayback.player()
        XCTAssertTrue(player.isMuted)
        XCTAssertFalse(player.preventsDisplaySleepDuringVideoPlayback)
        if #available(iOS 27.0, *) { XCTAssertTrue(player.disconnectedFromSystemAudio) }
        XCTAssertEqual(session.category, category)
        XCTAssertEqual(session.mode, mode)
        XCTAssertEqual(session.categoryOptions, options)
    }

    func testRoundVideoPreviewRestoresAudioOnlyWhenUnmutedAndCanReloadAfterStop() async throws {
        let path = try fixture().path
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let view = LoopingPlayerView(frame: window.bounds)
        window.addSubview(view); window.isHidden = false
        defer { view.stop(); window.isHidden = true }
        view.configure(path: path, mimeType: "video/mp4", muted: true)
        let silent = try await waitForPlayer(view.playerLayer)
        let silentItem = try XCTUnwrap(silent.currentItem)
        let silentAudio = try await silentItem.asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(silentAudio.isEmpty)
        if #available(iOS 27.0, *) { XCTAssertTrue(silent.disconnectedFromSystemAudio) }

        view.configure(path: path, mimeType: "video/mp4", muted: false)
        let audible = try await waitForPlayer(view.playerLayer)
        let audibleItem = try XCTUnwrap(audible.currentItem)
        let audibleAudio = try await audibleItem.asset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audible.isMuted)
        XCTAssertFalse(audibleAudio.isEmpty, "Tapping a round video must retain its sound")
        if #available(iOS 27.0, *) { XCTAssertFalse(audible.disconnectedFromSystemAudio) }

        view.stop()
        XCTAssertNil(view.playerLayer.player)
        view.configure(path: path, mimeType: "video/mp4", muted: true)
        let reloaded = try await waitForPlayer(view.playerLayer)
        XCTAssertTrue(reloaded.isMuted)
    }

    func testStoppingOrReplacingPendingPreviewCannotInstallStalePlayer() async throws {
        let path = try fixture().path
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let view = LoopingPlayerView(frame: window.bounds)
        window.addSubview(view); window.isHidden = false
        defer { view.stop(); window.isHidden = true }
        view.configure(path: path, mimeType: "video/mp4", muted: true)
        view.stop()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(view.playerLayer.player)

        view.configure(path: path, mimeType: "video/mp4", muted: false)
        view.configure(path: path, mimeType: "video/mp4", muted: true)
        let player = try await waitForPlayer(view.playerLayer)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(player === view.playerLayer.player)
        let audio = try await XCTUnwrap(player.currentItem).asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
    }

    func testGIFGalleryUsesSilentPlayerAcrossDeactivation() async throws {
        let store = TelegramStore(requestSender: { _ in }, sessionDefaults: UserDefaults(suiteName: UUID().uuidString)!)
        let message = MessageItem(id: 1, chatID: 1, senderID: nil, text: "", date: Date(), outgoing: false,
                                  kind: .animation, filePath: try fixture().path, mimeType: "video/mp4",
                                  duration: 4, width: 320, height: 180)
        let view = GalleryPageView(store: store, message: message)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.layoutIfNeeded()
        view.activate()
        defer { view.deactivate() }
        func playerLayer(in layer: CALayer) -> AVPlayerLayer? {
            if let player = layer as? AVPlayerLayer { return player }
            return layer.sublayers?.lazy.compactMap { playerLayer(in: $0) }.first
        }
        let deadline = ContinuousClock.now + .seconds(10)
        while playerLayer(in: view.layer) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let layer = try XCTUnwrap(playerLayer(in: view.layer))
        let player = try await waitForPlayer(layer)
        XCTAssertTrue(player.isMuted)
        if #available(iOS 27.0, *) { XCTAssertTrue(player.disconnectedFromSystemAudio) }
        let audio = try await XCTUnwrap(player.currentItem).asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        view.deactivate()
        XCTAssertEqual(player.rate, 0)
        view.activate()
        XCTAssertTrue(player === layer.player)
    }
}

extension SilentVideoPlaybackTests {
    func testInlinePlayerLoadsOnlyInsideViewportAndReleasesWhenClipped() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let viewport = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 240)); viewport.clipsToBounds = true
        let view = LoopingPlayerView(frame: CGRect(x: 400, y: 10, width: 160, height: 160))
        window.addSubview(viewport); viewport.addSubview(view); window.isHidden = false
        defer { view.stop(); window.isHidden = true }
        view.configure(path: try fixture().path, mimeType: "video/mp4", muted: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(view.playerLayer.player)
        view.frame.origin.x = 10; view.updatePlayback()
        let first = try await waitForPlayer(view.playerLayer)
        view.frame.origin.y = 300; view.updatePlayback()
        XCTAssertNil(view.playerLayer.player)
        XCTAssertEqual(first.rate, 0)
        view.frame.origin.y = 10; view.updatePlayback()
        let second = try await waitForPlayer(view.playerLayer)
        XCTAssertFalse(first === second)
    }
}
