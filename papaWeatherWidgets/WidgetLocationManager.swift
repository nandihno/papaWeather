//
//  WidgetLocationManager.swift
//  papaWeatherWidgets
//

import CoreLocation
import Foundation

@MainActor
final class WidgetLocationManager: NSObject {
    private let locationManager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    private var timeoutTask: Task<Void, Never>?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func currentLocation(timeoutSeconds: Double = 3.0) async -> CLLocation? {
        guard CLLocationManager.locationServicesEnabled() else {
            return locationManager.location
        }

        let status = locationManager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else {
            return locationManager.location
        }

        guard locationManager.isAuthorizedForWidgetUpdates else {
            return locationManager.location
        }

        // Use cached location if available and recent (< 10 min)
        if let cached = locationManager.location,
           abs(cached.timestamp.timeIntervalSinceNow) < 600,
           cached.horizontalAccuracy >= 0 {
            return cached
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                self.continuation = cont
                self.locationManager.requestLocation()
                self.timeoutTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(timeoutSeconds))
                    guard let self else { return }
                    self.locationManager.stopUpdatingLocation()
                    self.finish(with: self.locationManager.location)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.locationManager.stopUpdatingLocation()
                self?.finish(with: self?.locationManager.location)
            }
        }
    }

    private func finish(with location: CLLocation?) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(returning: location)
    }
}

extension WidgetLocationManager: @preconcurrency CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let valid = locations.filter { $0.horizontalAccuracy >= 0 }
        let best = valid.min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy }) ?? locations.last
        Task { @MainActor in
            self.finish(with: best)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: manager.location)
        }
    }
}
