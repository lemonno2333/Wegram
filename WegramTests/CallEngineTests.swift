import XCTest
import UIKit
@preconcurrency import TgVoipFramework
@testable import Wegram

@MainActor
final class CallEngineTests: XCTestCase {
    private var requests: [[String: Any]] = []
    private func store() -> TelegramStore {
        requests = []
        let store = TelegramStore(requestSender: { [weak self] in self?.requests.append($0) },
            sessionDefaults: UserDefaults(suiteName: "CallTests.\(UUID())")!)
        store.stage = .ready
        return store
    }
    private func event(_ id: Int32 = 1, userID: Int64 = 44, state: String = "callStatePending",
                       outgoing: Bool = false, fields: [String: Any] = [:]) -> [String: Any] {
        var stateData = fields; stateData["@type"] = state
        return ["id": id, "user_id": userID, "is_outgoing": outgoing, "is_video": false, "state": stateData]
    }
    private func update(_ store: TelegramStore, _ call: [String: Any]) {
        store.handle(["@type": "updateCall", "call": call])
    }
    private func respond(_ request: [String: Any], _ raw: [String: Any], store: TelegramStore) {
        var response = raw; response["@extra"] = request["@extra"]; store.handle(response)
    }
    private func settle() async { for _ in 0..<10 { await Task.yield() } }

    func testBinaryPayloadRoundTripsEveryByte() {
        let bytes = Data((0...255).map(UInt8.init))
        XCTAssertEqual(CallManager.decodeBytes(CallManager.encodeBytes(bytes)), bytes)
        XCTAssertNil(CallManager.decodeBytes("invalid base64!"))
    }

    func testProtocolAdvertisesBundledLibraryVersions() {
        let protocolData = CallManager.callProtocol()
        XCTAssertFalse(protocolData.array("library_versions").isEmpty)
        XCTAssertGreaterThan(protocolData.int("max_layer"), 0)
        XCTAssertEqual(protocolData.int("min_layer"), 65)
        XCTAssertLessThanOrEqual(protocolData.int("min_layer"), protocolData.int("max_layer"))
    }

    func testIncomingUpdatePublishesThroughStoreAndBlocksAccountAddition() {
        let store = store()
        let changed = LockedFlag()
        // Views that read the active call through the store must be invalidated.
        withObservationTracking { _ = store.callManager.activeCall } onChange: { changed.set() }
        update(store, event())
        XCTAssertEqual(store.callManager.activeCall?.phase, .incoming)
        XCTAssertTrue(store.hasOngoingCall)
        XCTAssertTrue(changed.value)
    }

    func testSignalingForAnotherCallAndMalformedDataDoNotChangeActiveCall() {
        let store = store(); update(store, event())
        store.handle(["@type": "updateNewCallSignalingData", "call_id": 2, "data": "AA=="])
        store.handle(["@type": "updateNewCallSignalingData", "call_id": 1, "data": "not-base64!"])
        XCTAssertEqual(store.callManager.activeCall?.phase, .incoming)
        XCTAssertTrue(requests.isEmpty)
    }

    func testSecondIncomingCallIsDeclinedOnceWithoutReplacingFirst() {
        let store = store(); update(store, event()); update(store, event(2)); update(store, event(2))
        XCTAssertEqual(store.callManager.activeCall?.id, 1)
        let discards = requests.filter { $0.string("@type") == "discardCall" }
        XCTAssertEqual(discards.count, 1)
        XCTAssertEqual(discards.first?.int("call_id"), 2)
        XCTAssertEqual(discards.first?.bool("is_disconnected"), false)
    }

    func testHangUpDiscardsOnceAndLatePendingCannotResurrectSession() {
        let store = store(); update(store, event())
        store.callManager.hangUp(); store.callManager.hangUp()
        XCTAssertEqual(requests.filter { $0.string("@type") == "discardCall" }.count, 1)
        XCTAssertEqual(store.callManager.activeCall?.phase, .ended(reason: "已拒绝"))
        XCTAssertFalse(store.hasOngoingCall)
        store.callManager.dismissIfEnded(); update(store, event())
        XCTAssertNil(store.callManager.activeCall)
    }

    /// The SwiftUI page underneath a UIKit full-screen presentation may stop
    /// updating. The coordinator must close the call without another schedule
    /// from updateUIViewController after the manager clears its active session.
    private func presentedCall(settleFor duration: Duration = .milliseconds(700)) async throws -> (TelegramStore, UIWindow, UIViewController, CallPresentationHost.Coordinator) {
        let store = store()
        update(store, event())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let root = UIViewController()
        window.rootViewController = root
        window.makeKeyAndVisible()
        let coordinator = CallPresentationHost.Coordinator()
        coordinator.schedule(from: root, store: store)
        try await Task.sleep(for: duration)
        XCTAssertNotNil(root.presentedViewController)
        return (store, window, root, coordinator)
    }

    func testManualReturnDismissesThePresentedControllerWithoutSwiftUIUpdates() async throws {
        let (store, window, root, coordinator) = try await presentedCall()
        defer { coordinator.cancel(); root.dismiss(animated: false); window.isHidden = true }
        store.callManager.hangUp()
        store.callManager.dismissIfEnded()
        try await Task.sleep(for: .milliseconds(900))
        XCTAssertNil(store.callManager.activeCall)
        XCTAssertNil(root.presentedViewController, "Clearing the call must close its UIKit screen")
    }

    func testAutomaticHangUpDismissesThePresentedControllerWithoutSwiftUIUpdates() async throws {
        let (store, window, root, coordinator) = try await presentedCall()
        defer { coordinator.cancel(); root.dismiss(animated: false); window.isHidden = true }
        store.callManager.hangUp()
        try await Task.sleep(for: .milliseconds(2400))
        XCTAssertNil(store.callManager.activeCall)
        XCTAssertNil(root.presentedViewController, "The ended page must not be left over an empty call manager")
    }

    func testReturnDuringPresentationStillClosesTheController() async throws {
        let (store, window, root, coordinator) = try await presentedCall(settleFor: .milliseconds(20))
        defer { coordinator.cancel(); root.dismiss(animated: false); window.isHidden = true }
        store.callManager.hangUp()
        store.callManager.dismissIfEnded()
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertNil(root.presentedViewController, "A quick return must wait for and close the presenting controller")
    }

    func testNewCallDuringDismissalIsPresentedAfterTheOldControllerCloses() async throws {
        let (store, window, root, coordinator) = try await presentedCall()
        defer { coordinator.cancel(); root.dismiss(animated: false); window.isHidden = true }
        store.callManager.hangUp()
        store.callManager.dismissIfEnded()
        try await Task.sleep(for: .milliseconds(80))
        update(store, event(2))
        try await Task.sleep(for: .milliseconds(1100))
        XCTAssertEqual(store.callManager.activeCall?.id, 2)
        XCTAssertTrue(root.presentedViewController === coordinator.host)
        XCTAssertEqual(coordinator.host?.rootView.call.id, 2)
    }

    func testUnrelatedTerminalEventDoesNotEndActiveCall() {
        let store = store(); update(store, event())
        update(store, event(2, state: "callStateDiscarded"))
        XCTAssertEqual(store.callManager.activeCall?.phase, .incoming)
    }

    func testReadyWithInvalidKeyDiscardsRatherThanStartingMedia() {
        let store = store(); update(store, event())
        update(store, event(state: "callStateReady", fields: ["protocol": CallManager.callProtocol(),
            "encryption_key": Data([1, 2, 3]).base64EncodedString()]))
        XCTAssertTrue(store.callManager.activeCall?.phase.isEnded == true)
        XCTAssertEqual(requests.last?.string("@type"), "discardCall")
        XCTAssertEqual(requests.last?.bool("is_disconnected"), true)
    }

    func testUnsupportedVersionDoesNotAssertInFramework() {
        let store = store(); update(store, event())
        update(store, event(state: "callStateReady", fields: ["protocol": ["library_versions": ["unsupported"]],
            "encryption_key": Data(repeating: 0, count: 256).base64EncodedString()]))
        XCTAssertTrue(store.callManager.activeCall?.phase.isEnded == true)
    }

    func testLogoutResetsCallAndAllowsFreshIDsInNewSession() {
        let store = store(); update(store, event())
        let previous = store.callManager.activeCall
        store.handle(["@type": "updateAuthorizationState", "authorization_state": ["@type": "authorizationStateClosing"]])
        XCTAssertTrue(previous?.phase.isEnded == true)
        XCTAssertNil(store.callManager.activeCall)
        XCTAssertFalse(store.hasOngoingCall)
        update(store, event(2))
        XCTAssertNil(store.callManager.activeCall)
        store.stage = .ready; update(store, event())
        XCTAssertEqual(store.callManager.activeCall?.id, 1)
    }

    func testOutgoingDebouncesAndCreatesUIFromResponse() async throws {
        let store = store(); let manager = CallManager(permissions: { _ in true }); manager.attach(store: store)
        manager.startCall(to: 44, video: false); manager.startCall(to: 44, video: false)
        await settle()
        let create = try XCTUnwrap(requests.first { $0.string("@type") == "createCall" })
        XCTAssertEqual(requests.filter { $0.string("@type") == "createCall" }.count, 1)
        XCTAssertTrue(manager.isStarting)
        respond(create, ["@type": "callId", "id": 8], store: store)
        XCTAssertEqual(manager.activeCall?.id, 8)
        XCTAssertEqual(manager.activeCall?.phase, .dialing)
        manager.reset()
    }

    func testDeniedPermissionSendsNoCallRequest() async {
        let store = store(); let manager = CallManager(permissions: { _ in false }); manager.attach(store: store)
        manager.startCall(to: 44, video: true); await settle()
        XCTAssertFalse(manager.hasOngoingCall); XCTAssertTrue(requests.isEmpty)
    }

    func testLateCreateResponseAfterTerminalUpdateDoesNotReopenCall() async throws {
        let store = store(); let manager = CallManager(permissions: { _ in true }); manager.attach(store: store)
        manager.startCall(to: 44, video: false); await settle()
        let create = try XCTUnwrap(requests.first { $0.string("@type") == "createCall" })
        manager.handleCallEvent(event(8, state: "callStateDiscarded", outgoing: true))
        respond(create, ["@type": "callId", "id": 8], store: store)
        XCTAssertNil(manager.activeCall); XCTAssertFalse(manager.hasOngoingCall)
    }

    func testResetInvalidatesPendingPermissionAndResponse() async throws {
        let store = store(); let manager = CallManager(permissions: { _ in true }); manager.attach(store: store)
        manager.startCall(to: 44, video: false); manager.reset(); await settle()
        XCTAssertTrue(requests.isEmpty)
        manager.startCall(to: 44, video: false); await settle()
        let create = try XCTUnwrap(requests.first { $0.string("@type") == "createCall" })
        manager.reset(); respond(create, ["@type": "callId", "id": 8], store: store)
        XCTAssertNil(manager.activeCall)
    }

    func testAnswerDebouncesPermissionAndRecoversFromError() async throws {
        let store = store(); let manager = CallManager(permissions: { _ in true }); manager.attach(store: store)
        manager.handleCallEvent(event()); manager.answer(); manager.answer(); await settle()
        let accept = try XCTUnwrap(requests.first { $0.string("@type") == "acceptCall" })
        XCTAssertEqual(requests.filter { $0.string("@type") == "acceptCall" }.count, 1)
        XCTAssertEqual(manager.activeCall?.phase, .exchangingKeys)
        respond(accept, ["@type": "error", "code": 500, "message": "retry"], store: store)
        XCTAssertEqual(manager.activeCall?.phase, .incoming)
        manager.reset()
    }

    func testReflectorMappingIsIndependentOfServerOrderAndKeepsTCPFlag() {
        func server(_ id: Int64, tcp: Bool) -> [String: Any] {
            ["id": id, "ip_address": "127.0.0.1", "ipv6_address": "::1", "port": 443,
             "type": ["@type": "callServerTypeTelegramReflector", "is_tcp": tcp,
                      "peer_tag": Data(repeating: UInt8(id), count: 16).base64EncodedString()]]
        }
        let result = CallManager.connections(from: [server(20, tcp: true), server(10, tcp: false)])
        XCTAssertEqual(result.map(\.reflectorId), [2, 2, 1, 1])
        XCTAssertTrue(result[0].hasTcp); XCTAssertFalse(result[2].hasTcp)
        XCTAssertEqual(result[0].password, String(repeating: "14", count: 16))
    }

    func testWebRTCServerUsesCurrentSchemaStunAndTurnFlags() {
        let result = CallManager.connections(from: [["id": 1, "ip_address": "127.0.0.1", "port": 3478,
            "type": ["@type": "callServerTypeWebrtc", "supports_stun": true, "supports_turn": true,
                     "username": "user", "password": "pass"]]])
        XCTAssertEqual(result.count, 1)
        XCTAssertTrue(result[0].hasStun); XCTAssertTrue(result[0].hasTurn)
        XCTAssertEqual(result[0].username, "user"); XCTAssertEqual(result[0].password, "pass")
    }

    func testBundledMediaContextStartsAndStopsOnItsQueue() async {
        // Loopback only, no account, no microphone activation, no camera capture.
        let completed = expectation(description: "Media context initialized and stopped")
        let queue = CallDispatchQueue()
        queue.dispatch {
            autoreleasepool {
                let version = OngoingCallThreadLocalContextWebrtc.versions(withIncludeReference: false).last!
                let connection = OngoingCallConnectionDescriptionWebrtc(reflectorId: 1,
                    hasStun: false, hasTurn: true, hasTcp: false, ip: "127.0.0.1", port: 59999,
                    username: "reflector", password: String(repeating: "00", count: 16))
                let context = OngoingCallThreadLocalContextWebrtc(version: version,
                    customParameters: nil, queue: queue, proxy: nil, networkType: .wifi, dataSaving: .never,
                    derivedState: Data(), key: Data(repeating: 0, count: 256), isOutgoing: true,
                    connections: [connection], maxLayer: OngoingCallThreadLocalContextWebrtc.maxLayer(),
                    allowP2P: false, allowTCP: false, enableStunMarking: false, logPath: "", statsLogPath: "",
                    sendSignalingData: { _ in }, videoCapturer: nil, preferredVideoCodec: nil,
                    audioInputDeviceId: "", audioDevice: nil, directConnection: nil)
                context.setManualAudioSessionIsActive(false)
                context.setIsMuted(true)
                context.stop(nil)
            }
            completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 15)
    }

    func testUnreadyContextSendCompletesWithError() {
        let store = store(); store.stage = .loading
        var result: [String: Any]?
        store.sendWithContext(["@type": "createCall"]) { result = $0 }
        XCTAssertEqual(result?.string("@type"), "error"); XCTAssertTrue(requests.isEmpty)
    }
}

/// Observation's `onChange` is `@Sendable`, so it records into a locked flag.
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var value: Bool { lock.withLock { raised } }
    func set() { lock.withLock { raised = true } }
}
