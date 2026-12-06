// Telegram Mini App motion bridge. No motion samples are persisted or logged.
import CoreMotion
import CoreLocation
import CoreFoundation
import UIKit

/// One manager for the app; only the current native browser document may own it.
@MainActor
final class MiniAppMotion: NSObject {
    static let shared = MiniAppMotion()

    enum Sensor: String {
        case accelerometer, gyroscope, deviceOrientation = "device_orientation"
    }

    @MainActor private final class Stream {
        var interval: TimeInterval
        var wantsAbsolute: Bool
        var absolute = false
        var started = false
        var timer: Timer?
        var generation = UUID()
        var lastTimestamp: TimeInterval = 0
        var lastSampleAt: TimeInterval = 0
        var delivering = false

        init(interval: TimeInterval, wantsAbsolute: Bool) {
            self.interval = interval
            self.wantsAbsolute = wantsAbsolute
        }
    }

    private let manager = CMMotionManager()
    private lazy var location = CLLocationManager() // Read authorization only; never request location.
    private weak var model: BrowserModel?
    private var documentID: UUID?
    private var streams: [Sensor: Stream] = [:]
    private var foreground = UIApplication.shared.applicationState == .active

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(suspend),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    /// Malformed rates fall back to the SDK default; numeric rates clamp to 20–1000 ms.
    private static func interval(_ payload: [String: Any]?) -> TimeInterval {
        guard let value = payload?["refresh_rate"] as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return 1 }
        return min(1000, max(20, value.doubleValue.rounded())) / 1000
    }

    func handle(_ sensor: Sensor, start: Bool, payload: [String: Any]?, model: BrowserModel) {
        guard model.bridgeDocumentToken != nil else { return }
        let ownsDocument = self.model === model && documentID == model.documentID
        if !start {
            if ownsDocument, let stream = streams[sensor] {
                if !stream.started { model.sendEvent(sensor.rawValue + "_failed", ["error": "CANCELLED"]) }
                stopHardware(sensor, stream: stream)
                streams.removeValue(forKey: sensor)
            }
            // Also acknowledge idempotent stops, so SDK callbacks do not remain pending.
            model.sendEvent(sensor.rawValue + "_stopped")
            return
        }

        guard available(sensor) else {
            model.sendEvent(sensor.rawValue + "_failed", ["error": "UNSUPPORTED"])
            return
        }
        guard ownsDocument || (foreground && model.motionAvailable) else {
            model.sendEvent(sensor.rawValue + "_failed", ["error": "NOT_AVAILABLE"])
            return
        }
        if !ownsDocument {
            release(notify: true)
            self.model = model
            documentID = model.documentID
        }
        let interval = Self.interval(payload)
        let absolute: Bool
        if let value = payload?["need_absolute"] as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() {
            absolute = value.boolValue
        } else {
            absolute = false
        }
        if let stream = streams[sensor] {
            // Every SDK start() queues a callback, including duplicate requests.
            if stream.started { model.sendEvent(sensor.rawValue + "_started") }
            if stream.interval != interval || stream.wantsAbsolute != absolute {
                stopHardware(sensor, stream: stream)
                stream.interval = interval
                stream.wantsAbsolute = absolute
            }
        } else {
            streams[sensor] = Stream(interval: interval, wantsAbsolute: absolute)
        }
        synchronize(documentID: model.documentID)
    }

    func synchronize(documentID: UUID) {
        guard self.documentID == documentID else { return }
        guard let model, model.documentID == documentID else { release(notify: false); return }
        let active = foreground && model.motionAvailable
        for (sensor, stream) in streams {
            if active && stream.timer == nil { startHardware(sensor, stream: stream) }
            else if !active && stream.timer != nil { stopHardware(sensor, stream: stream) }
        }
    }

    func invalidate(documentID: UUID) {
        guard self.documentID == documentID else { return }
        release(notify: false)
    }

    @objc private func suspend() {
        foreground = false
        if let documentID { synchronize(documentID: documentID) }
    }

    @objc private func resume() {
        foreground = true
        if let documentID { synchronize(documentID: documentID) }
    }

    private func release(notify: Bool) {
        for (sensor, stream) in streams {
            stopHardware(sensor, stream: stream)
            if notify, model?.documentID == documentID {
                if !stream.started { model?.sendEvent(sensor.rawValue + "_failed", ["error": "INTERRUPTED"]) }
                model?.sendEvent(sensor.rawValue + "_stopped")
            }
        }
        streams.removeAll()
        model = nil
        documentID = nil
    }

    private func available(_ sensor: Sensor) -> Bool {
        switch sensor {
        case .accelerometer: return manager.isAccelerometerAvailable
        case .gyroscope: return manager.isGyroAvailable
        case .deviceOrientation: return manager.isDeviceMotionAvailable
        }
    }

    private func startHardware(_ sensor: Sensor, stream: Stream) {
        stream.generation = UUID()
        stream.lastTimestamp = ProcessInfo.processInfo.systemUptime
        stream.lastSampleAt = stream.lastTimestamp
        switch sensor {
        case .accelerometer:
            manager.accelerometerUpdateInterval = stream.interval
            manager.startAccelerometerUpdates()
        case .gyroscope:
            manager.gyroUpdateInterval = stream.interval
            manager.startGyroUpdates()
        case .deviceOrientation:
            manager.deviceMotionUpdateInterval = stream.interval
            let frames = CMMotionManager.availableAttitudeReferenceFrames()
            let status = location.authorizationStatus
            let frame: CMAttitudeReferenceFrame
            if stream.wantsAbsolute && (status == .authorizedAlways || status == .authorizedWhenInUse)
                && frames.contains(.xTrueNorthZVertical) {
                frame = .xTrueNorthZVertical
                stream.absolute = true
            } else if stream.wantsAbsolute && frames.contains(.xMagneticNorthZVertical) {
                frame = .xMagneticNorthZVertical
                stream.absolute = true
            } else {
                frame = frames.contains(.xArbitraryCorrectedZVertical) ? .xArbitraryCorrectedZVertical : .xArbitraryZVertical
                stream.absolute = false
            }
            manager.startDeviceMotionUpdates(using: frame)
        }
        // Pull the newest hardware sample instead of accumulating callbacks while JS is busy.
        let generation = stream.generation
        let timer = Timer(timeInterval: stream.interval, repeats: true) { [weak self, weak stream] _ in
            Task { @MainActor in
                guard let self, let stream, stream.generation == generation else { return }
                self.tick(sensor, stream: stream)
            }
        }
        stream.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopHardware(_ sensor: Sensor, stream: Stream) {
        stream.timer?.invalidate()
        stream.timer = nil
        stream.generation = UUID()
        switch sensor {
        case .accelerometer: manager.stopAccelerometerUpdates()
        case .gyroscope: manager.stopGyroUpdates()
        case .deviceOrientation: manager.stopDeviceMotionUpdates()
        }
    }

    private func tick(_ sensor: Sensor, stream: Stream) {
        guard streams[sensor] === stream, let documentID, let model, model.documentID == documentID else {
            release(notify: false)
            return
        }
        guard foreground && model.motionAvailable else { synchronize(documentID: documentID); return }
        let now = ProcessInfo.processInfo.systemUptime
        if let sample = sample(sensor, stream: stream), sample.timestamp > stream.lastTimestamp {
            stream.lastTimestamp = sample.timestamp
            stream.lastSampleAt = now
            if !stream.started {
                stream.started = true
                model.sendEvent(sensor.rawValue + "_started")
            }
            guard !stream.delivering else { return }
            stream.delivering = true
            model.sendEvent(sensor.rawValue + "_changed", sample.data) { [weak stream] in
                stream?.delivering = false
            }
        } else if now - stream.lastSampleAt >= 7 {
            // Pull mode cannot distinguish denial, interruption and hardware failure.
            // Do not falsely report an available sensor as UNSUPPORTED or invent a sample.
            stopHardware(sensor, stream: stream)
            streams.removeValue(forKey: sensor)
            model.sendEvent(sensor.rawValue + "_failed", ["error": stream.started ? "SENSOR_FAILED" : "START_FAILED"])
            if stream.started { model.sendEvent(sensor.rawValue + "_stopped") }
        }
    }

    private func sample(_ sensor: Sensor, stream: Stream) -> (timestamp: TimeInterval, data: [String: Any])? {
        let timestamp: TimeInterval
        let values: [Double]
        let data: [String: Any]
        switch sensor {
        case .accelerometer:
            guard let sample = manager.accelerometerData else { return nil }
            timestamp = sample.timestamp
            let a = sample.acceleration
            values = [a.x * 9.81, a.y * 9.81, a.z * 9.81]
            data = ["x": values[0], "y": values[1], "z": values[2]]
        case .gyroscope:
            guard let sample = manager.gyroData else { return nil }
            timestamp = sample.timestamp
            let r = sample.rotationRate
            values = [r.x, r.y, r.z]
            data = ["x": r.x, "y": r.y, "z": r.z]
        case .deviceOrientation:
            guard let sample = manager.deviceMotion else { return nil }
            timestamp = sample.timestamp
            // An invalid heading (-1) is not a compass value. Wait for a valid sample
            // (or the no-data deadline), rather than label north-frame yaw as relative.
            if stream.absolute {
                guard sample.heading.isFinite, sample.heading >= 0, sample.heading < 360 else { return nil }
            }
            var alpha = stream.absolute ? sample.heading * .pi / 180 : sample.attitude.yaw
            if alpha > .pi { alpha -= 2 * .pi }
            if alpha < -.pi { alpha += 2 * .pi }
            values = [alpha, sample.attitude.pitch, sample.attitude.roll]
            data = ["absolute": stream.absolute, "alpha": values[0], "beta": values[1], "gamma": values[2]]
        }
        guard timestamp.isFinite, values.allSatisfy({ $0.isFinite }) else { return nil }
        return (timestamp, data)
    }
}
