//
//  HourlyOverviewWidget.swift
//  papaWeatherWidgets
//

import CoreLocation
import SwiftUI
import WidgetKit

struct HourlyOverviewProvider: TimelineProvider {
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

struct HourlyOverviewWidget: Widget {
    let kind: String = "HourlyOverviewWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HourlyOverviewProvider()) { entry in
            HourlyOverviewWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetBackgroundView(
                        descriptor: entry.iconDescriptor,
                        isNight: entry.isNight,
                        temp: entry.temp
                    )
                }
        }
        .configurationDisplayName("Hourly Overview")
        .description("Hourly weather progression, temperatures, and rain chances for your current location.")
        .supportedFamilies([
            .systemMedium,
            .systemLarge,
            .systemSmall
        ])
    }
}
