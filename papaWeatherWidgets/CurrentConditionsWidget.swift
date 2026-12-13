//
//  CurrentConditionsWidget.swift
//  papaWeatherWidgets
//

import CoreLocation
import OSLog
import SwiftUI
import WidgetKit

enum WidgetTimelineLoader {
    private static let logger = Logger(subsystem: "org.nando.papaWeather", category: "WidgetRefresh")
    private static let freshCacheLifetime: TimeInterval = 120
    private static let refreshInterval: TimeInterval = 30 * 60
    private static let retryInterval: TimeInterval = 15 * 60

    static func loadTimeline() async -> Timeline<WidgetWeatherEntry> {
        // Reuse a recent snapshot (e.g., just written by the main app) instead of
        // duplicating GPS + network calls when reloadAllTimelines() triggers both widgets.
        if let cached = WidgetDataStore.load(),
           !cached.isPlaceholder,
           abs(cached.date.timeIntervalSinceNow) < freshCacheLifetime {
            logger.debug("Using fresh cached widget snapshot from \(cached.locality, privacy: .public)")
            return Timeline(entries: [cached], policy: .after(Date().addingTimeInterval(refreshInterval)))
        }

        let locationManager = await WidgetLocationManager()
        let location = await locationManager.currentLocation(timeoutSeconds: 3.0)

        let coordinate: CLLocation
        if let location {
            coordinate = location
            WidgetDataStore.saveCoordinate(location.coordinate)
        } else if let savedCoord = WidgetDataStore.loadCoordinate() {
            coordinate = CLLocation(latitude: savedCoord.latitude, longitude: savedCoord.longitude)
        } else {
            // Default Melbourne Olympic Park
            coordinate = CLLocation(latitude: -37.8136, longitude: 144.9631)
        }

        do {
            let result = try await WeatherService.shared.fetchWidgetWeather(coordinate: coordinate)
            if let fresh = WidgetDataStore.saveWidgetResult(result) {
                logger.debug("Widget refresh succeeded for \(fresh.locality, privacy: .public)")
                return Timeline(entries: [fresh], policy: .after(Date().addingTimeInterval(refreshInterval)))
            }
        } catch {
            logger.error("Widget fetch failed: \(error.localizedDescription, privacy: .public)")
        }

        let fallback = WidgetDataStore.load() ?? .placeholder()
        return Timeline(entries: [fallback], policy: .after(Date().addingTimeInterval(retryInterval)))
    }
}

struct CurrentConditionsProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetWeatherEntry {
        .placeholder()
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetWeatherEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder())
            return
        }
        if let cached = WidgetDataStore.load() {
            completion(cached)
            return
        }
        completion(.placeholder())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetWeatherEntry>) -> Void) {
        Task {
            let timeline = await WidgetTimelineLoader.loadTimeline()
            completion(timeline)
        }
    }
}

struct CurrentConditionsWidget: Widget {
    let kind: String = "CurrentConditionsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CurrentConditionsProvider()) { entry in
            CurrentConditionsWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetBackgroundView(
                        descriptor: entry.iconDescriptor,
                        isNight: entry.isNight,
                        temp: entry.temp
                    )
                }
        }
        .configurationDisplayName("Current Conditions")
        .description("Current temperature, weather condition, and local observations for your location.")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}
