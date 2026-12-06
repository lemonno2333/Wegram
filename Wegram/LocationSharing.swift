import CoreLocation

/// One-shot current-location fetch for the bot reply-keyboard "share location" button
/// and the attachment menu, mirroring Telegram's LocationPicker requestLocation flow.
@MainActor
final class LocationSharing: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationSharing()

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?
    private var liveHandlers: [UUID: (Double, Double) -> Void] = [:]

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.pausesLocationUpdatesAutomatically = false
    }

    /// Starts the continuous fixes used by a live-location share. Permission is never
    /// requested here: a share is only started after the picker's one-shot request.
    func beginLiveUpdates(owner: UUID, handler: @escaping (Double, Double) -> Void) -> Bool {
        guard CLLocationManager.locationServicesEnabled() else { return false }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: break
        default: return false
        }
        liveHandlers[owner] = handler
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = 10
        manager.startUpdatingLocation()
        return true
    }

    func endLiveUpdates(owner: UUID) {
        guard liveHandlers.removeValue(forKey: owner) != nil, liveHandlers.isEmpty else { return }
        manager.stopUpdatingLocation()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }

    func requestCurrentLocation() async -> CLLocationCoordinate2D? {
        guard CLLocationManager.locationServicesEnabled() else { return nil }
        switch manager.authorizationStatus {
        case .denied, .restricted:
            return nil
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        return await withCheckedContinuation { continuation in
            self.continuation?.resume(returning: nil)
            self.continuation = continuation
            manager.requestLocation()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let last = locations.last
        Task { @MainActor in
            if let last {
                for handler in Array(self.liveHandlers.values) { handler(last.coordinate.latitude, last.coordinate.longitude) }
            }
            self.finish(last?.coordinate)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        continuation?.resume(returning: coordinate)
        continuation = nil
    }
}
