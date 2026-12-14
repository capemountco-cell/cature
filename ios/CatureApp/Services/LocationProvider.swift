import CoreLocation

/// Optional location for geotagging and "share until sunrise". Asked for only when a feature needs it.
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationProvider()
    private let manager = CLLocationManager()
    @Published private(set) var location: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private var waiters: [(CLLocation?) -> Void] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        authorization = manager.authorizationStatus
    }

    var isAuthorized: Bool { authorization == .authorizedWhenInUse || authorization == .authorizedAlways }

    /// Requests permission if needed and starts a one-shot update.
    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: flush(nil)
        }
    }

    /// One location fix (or nil if the user declines), for sunrise calculation.
    func current() async -> CLLocation? {
        if let l = location, l.timestamp.timeIntervalSinceNow > -900 { return l }
        return await withCheckedContinuation { c in
            DispatchQueue.main.async {
                self.waiters.append { c.resume(returning: $0) }
                self.refresh()
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { self.flush(self.location) }
            }
        }
    }

    private func flush(_ l: CLLocation?) {
        let w = waiters; waiters = []
        for f in w { f(l) }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if isAuthorized { manager.requestLocation() } else if authorization != .notDetermined { flush(nil) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        location = locations.last
        flush(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { flush(location) }
}
