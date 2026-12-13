//
//  LocationManager.swift
//  papaWeather
//

import CoreLocation
import Foundation

enum LocationError: LocalizedError {
    case denied
    case unavailable

    var errorDescription: String? {
        switch self {
        case .denied:    return "Location access was denied."
        case .unavailable: return "Current device location is unavailable."
        }
    }
}

@MainActor
final class LocationManager: NSObject {
    private let clManager = CLLocationManager()
    private var continuations: [UUID: CheckedContinuation<CLLocation, Error>] = [:]

    override init() {
        super.init()
        clManager.delegate = self
        clManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func currentLocation() async throws -> CLLocation {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let location = try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<CLLocation, Error>) in
                let shouldRequest = continuations.isEmpty
                continuations[id] = continuation
                guard shouldRequest else { return }

                switch clManager.authorizationStatus {
                case .notDetermined:
                    clManager.requestWhenInUseAuthorization()
                case .authorizedWhenInUse, .authorizedAlways:
                    requestLocation()
                case .denied, .restricted:
                    deliver(.failure(LocationError.denied))
                @unknown default:
                    deliver(.failure(LocationError.unavailable))
                }
            }
            try Task.checkCancellation()
            return location
        } onCancel: {
            Task { @MainActor in
                self.continuations.removeValue(forKey: id)?.resume(throwing: CancellationError())
            }
        }
    }

    private func requestLocation() {
        if let cached = bestAvailableLocation() {
            deliver(.success(cached))
        } else {
            clManager.requestLocation()
        }
    }

    private func bestAvailableLocation() -> CLLocation? {
        guard let location = clManager.location else { return nil }
        let age = abs(location.timestamp.timeIntervalSinceNow)
        let isRecentEnough = age < 300
        let hasUsableAccuracy = location.horizontalAccuracy >= 0
        return (isRecentEnough && hasUsableAccuracy) ? location : nil
    }

    private func deliver(_ result: Result<CLLocation, Error>) {
        let pending = continuations.values
        continuations.removeAll()
        for continuation in pending {
            continuation.resume(with: result)
        }
    }
}

extension LocationManager: @preconcurrency CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let validLocations = locations.filter { $0.horizontalAccuracy >= 0 }
        if let loc = validLocations.min(by: { $0.horizontalAccuracy < $1.horizontalAccuracy }) {
            deliver(.success(loc))
        } else {
            deliver(.failure(LocationError.unavailable))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        deliver(.failure(error))
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !continuations.isEmpty else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            requestLocation()
        case .denied, .restricted:
            deliver(.failure(LocationError.denied))
        default:
            break
        }
    }
}
