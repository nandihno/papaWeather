//
//  WeatherModels.swift
//  papaWeather
//

import Foundation

// MARK: - Weather

struct WeatherObservation: Identifiable {
    let id = UUID()
    let localDateTime: String
    let apparentTemp: Double
    let airTemp: Double
    let pressureMSL: Double
    let relHumidity: Int
    let cloud: String
    let windDir: String
    let windSpeedKmh: Int

    func symbolName(isNight: Bool) -> String {
        let c = cloud.lowercased()
        if c == "sunny" || c == "clear" || c.hasPrefix("fine") {
            return isNight ? "moon.stars.fill" : "sun.max.fill"
        }
        if c.contains("shower") || c.contains("rain")          { return "cloud.rain.fill" }
        if c.contains("storm") || c.contains("thunder")        { return "cloud.bolt.rain.fill" }
        if c.contains("partly")                                 { return isNight ? "cloud.moon.fill" : "cloud.sun.fill" }
        if c.contains("fog") || c.contains("mist")             { return "cloud.fog.fill" }
        return "cloud.fill"
    }
}

struct WeatherInfo: Identifiable {
    let id = UUID()
    let stationName: String
    let observations: [WeatherObservation]

    var latest: WeatherObservation? { observations.first }
}

// MARK: - Driving Weather

/// A deliberately compact weather payload for glanceable in-car experiences.
/// It excludes radar, astronomy, daily forecasts, and generated AI commentary.
struct DrivingWeatherSummary {
    let locality: String
    let stationName: String
    let current: WeatherObservation
    /// BOM forecast for the current hour — the same source as the Hourly tab's
    /// "Current Conditions" card. Preferred over the station observation for display.
    let currentHour: HourlyForecastHour?
    let upcomingHours: [HourlyForecastHour]
    let warnings: [WeatherWarningInfo]
    let fetchedAt: Date

    var rainOutlook: String {
        guard let wettest = upcomingHours.max(by: { $0.rainChance < $1.rainChance }) else {
            return "Hourly rain forecast unavailable"
        }

        switch wettest.rainChance {
        case 70...:
            return "Rain likely around \(wettest.time) (\(wettest.rainChance)%)"
        case 40...:
            return "Possible rain around \(wettest.time) (\(wettest.rainChance)%)"
        default:
            return "Low rain chance for the next 6 hours"
        }
    }

    var windOutlook: String {
        guard let strongest = upcomingHours.max(by: { effectiveWindSpeed(for: $0) < effectiveWindSpeed(for: $1) }) else {
            return "\(current.windDir) \(current.windSpeedKmh) km/h"
        }
        if strongest.gustSpeedKmh > 0 {
            return "\(strongest.windDirection) wind, gusts up to \(strongest.gustSpeedKmh) km/h"
        }
        return "\(strongest.windDirection) wind up to \(strongest.windSpeedKmh) km/h"
    }

    var drivingOutlook: String {
        guard !upcomingHours.isEmpty else {
            return "Hourly driving outlook unavailable."
        }
        let peakWind = upcomingHours.map(effectiveWindSpeed).max() ?? current.windSpeedKmh
        let peakRain = upcomingHours.map(\.rainChance).max() ?? 0

        if peakWind >= 80 {
            return "Very strong gusts possible. Take extra care on exposed roads."
        }
        if peakWind >= 60 {
            return "Strong gusts possible during this drive."
        }
        if peakRain >= 70 {
            return "Wet driving conditions are likely in the next few hours."
        }
        if peakRain >= 40 {
            return "Some wet roads are possible in the next few hours."
        }
        return "No significant rain or wind indicated for the next few hours."
    }

    private func effectiveWindSpeed(for hour: HourlyForecastHour) -> Int {
        max(hour.windSpeedKmh, hour.gustSpeedKmh)
    }

    // MARK: Glanceable summaries (for CarPlay)

    /// Peak wind (or gust) over the next few hours, falling back to current wind.
    var peakWindKmh: Int {
        upcomingHours.map(effectiveWindSpeed).max() ?? current.windSpeedKmh
    }

    /// Highest rain chance over the next few hours.
    var peakRainChance: Int {
        upcomingHours.map(\.rainChance).max() ?? 0
    }

    /// A traffic-light style read on driving conditions, so the car UI can
    /// lead with a colour and one word instead of a sentence.
    enum DrivingCondition {
        case clear      // green
        case caution    // orange
        case hazard     // red
    }

    var drivingCondition: DrivingCondition {
        if peakWindKmh >= 60 || peakRainChance >= 70 { return .hazard }
        if peakWindKmh >= 40 || peakRainChance >= 40 { return .caution }
        return .clear
    }

    /// Two or three words summarising the drive, matched to `drivingCondition`.
    var drivingHeadline: String {
        switch drivingCondition {
        case .hazard:
            return peakWindKmh >= 60 ? "Strong gusts" : "Wet roads likely"
        case .caution:
            return peakWindKmh >= 40 ? "Breezy" : "Some rain"
        case .clear:
            return "Good driving"
        }
    }
}

// MARK: - Hourly Forecast

struct HourlyForecastHour: Identifiable {
    let id = UUID()
    let rawDate: Date
    let time: String
    let temp: Int
    let feelsLike: Int
    let rainChance: Int
    let windSpeedKmh: Int
    let windDirection: String
    let gustSpeedKmh: Int
    let relativeHumidity: Int
    let iconDescriptor: String
    let isNight: Bool
    var uvIndex: Double? = nil
    var dewPoint: Double? = nil
    var cloudCoverPercent: Int? = nil

    var uvCategory: String? {
        guard let uvIndex else { return nil }
        switch uvIndex {
        case ..<3:   return "Low"
        case ..<6:   return "Moderate"
        case ..<8:   return "High"
        case ..<11:  return "Very High"
        default:     return "Extreme"
        }
    }

    var comfortLevel: String? {
        guard let dewPoint else { return nil }
        switch dewPoint {
        case ..<10:   return "Dry"
        case 10..<14: return "Crisp"
        case 14..<17: return "Comfortable"
        case 17..<20: return "Humid"
        case 20..<23: return "Muggy"
        default:      return "Oppressive"
        }
    }

    var symbolName: String {
        let descriptor = iconDescriptor.lowercased()
        if descriptor.contains("storm") || descriptor.contains("thunder") { return "cloud.bolt.rain.fill" }
        if descriptor.contains("shower") || descriptor.contains("rain") { return "cloud.rain.fill" }
        if descriptor.contains("cloudy") && isNight { return "cloud.moon.fill" }
        if descriptor.contains("cloudy") { return "cloud.fill" }
        if descriptor.contains("partly") || descriptor.contains("mostly_sunny") {
            return isNight ? "cloud.moon.fill" : "cloud.sun.fill"
        }
        if descriptor.contains("hazy") || descriptor.contains("fog") { return "cloud.fog.fill" }
        return isNight ? "moon.stars.fill" : "sun.max.fill"
    }
}

struct HourlyForecastInfo {
    let current: HourlyForecastHour?
    let hours: [HourlyForecastHour]
}

// MARK: - Astronomy

struct AstronomicalDay: Identifiable {
    let id: String
    let date: Date
    let sunriseDate: Date?
    let sunsetDate: Date?

    var daylightMinutes: Int? {
        guard let sunriseDate, let sunsetDate else { return nil }
        let seconds = sunsetDate.timeIntervalSince(sunriseDate)
        return seconds > 0 ? Int(seconds / 60) : nil
    }
}

struct AstronomicalInfo {
    let latitude: String
    let longitude: String
    let timeZoneDescription: String
    let days: [AstronomicalDay]
}

// MARK: - Weather Warnings

/// A single warning as shown in the Warnings tab list.
struct WeatherWarningInfo: Identifiable, Equatable, Codable, Sendable {
    let id: String
    let title: String
    let subtitle: String
    let phenomena: String?
    let issuedAt: Date?
    let expiresAt: Date?
    let issueType: String?
    let typeCode: String
    let severityCodes: [String]
    let stateCode: String?

    /// Anything other than the standard severity is treated as severe.
    nonisolated var isSevere: Bool {
        severityCodes.contains { $0.uppercased() != "STD" }
    }

    var symbolName: String {
        let t = "\(title) \(phenomena ?? "") \(typeCode)".lowercased()
        if t.contains("thunder") || t.contains("storm")            { return "cloud.bolt.rain.fill" }
        if t.contains("cyclone")                                   { return "hurricane" }
        if t.contains("tsunami")                                   { return "water.waves.and.arrow.up" }
        if t.contains("fire")                                      { return "flame.fill" }
        if t.contains("flood")                                     { return "water.waves.and.arrow.up" }
        if t.contains("heat")                                      { return "thermometer.sun.fill" }
        if t.contains("frost")                                     { return "snowflake" }
        if t.contains("fog")                                       { return "cloud.fog.fill" }
        if t.contains("sheep") || t.contains("grazier")            { return "cloud.sleet.fill" }
        if t.contains("tide") || t.contains("coastal") || t.contains("marine") { return "water.waves" }
        if t.contains("wind") || t.contains("gale")                { return "wind" }
        if t.contains("rain")                                      { return "cloud.heavyrain.fill" }
        return "exclamationmark.triangle.fill"
    }
}

/// Full detail for one warning, fetched when the user taps a list entry.
struct WeatherWarningDetail {
    let id: String
    let title: String
    let subtitle: String
    let issueType: String?
    let issuedAt: Date?
    let expiresAt: Date?
    let nextIssue: String?
    let adviceLines: [String]
    let areaSummary: String?
    let phenomena: String?
    let headline: String?
    let situation: String?
    let summary: String?
}

extension String {
    /// BOM warning text arrives wrapped in HTML (`<p>`, `<br>`, entities).
    /// Returns plain text with paragraphs separated by newlines.
    var bomPlainText: String {
        var text = replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        return text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

// MARK: - Daily Forecast

struct DailyForecastNow {
    let isNight: Bool?
    let nowLabel: String?
    let laterLabel: String?
    let tempNow: Int?
    let tempLater: Int?
}

struct DailyForecastDay: Identifiable {
    let id: String
    let date: String
    let chanceOfNoRainCategory: String?
    let rainChancePercent: Int?
    let rainAmountMinMm: Int?
    let rainAmountMaxMm: Int?
    let tempMax: Int?
    let tempMin: Int?
    let extendedText: String?
    let shortText: String?
    let fireDanger: String?
    let uvCategory: String?
    let now: DailyForecastNow?
    let sunriseDate: Date?
    let sunsetDate: Date?
    var uvMaxIndex: Int? = nil
    var uvPeriodStart: Date? = nil
    var uvPeriodEnd: Date? = nil
    var rainRestOfDayPercent: Int? = nil
    var rain10mmChancePercent: Int? = nil
    var rain25mmChancePercent: Int? = nil
}

struct DailyForecastInfo {
    let locationName: String
    let geohash: String
    let days: [DailyForecastDay]

    func debugSummary(limit: Int = 7) -> String {
        days.prefix(limit).map { day in
            var parts: [String] = []
            parts.append("\(day.date): \(temperatureString(for: day))")
            parts.append((day.shortText?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap {
                $0.isEmpty ? nil : $0
            } ?? "No summary")
            parts.append("Rain: \(rainString(for: day))")
            if let noRain = day.chanceOfNoRainCategory?.trimmingCharacters(in: .whitespacesAndNewlines),
               !noRain.isEmpty {
                parts.append("No-rain: \(noRain)")
            }
            if let fire = day.fireDanger?.trimmingCharacters(in: .whitespacesAndNewlines), !fire.isEmpty {
                parts.append("Fire: \(fire)")
            }
            if let uv = day.uvCategory?.trimmingCharacters(in: .whitespacesAndNewlines), !uv.isEmpty {
                let indexPart = day.uvMaxIndex.map { " (\($0))" } ?? ""
                if let start = day.uvPeriodStart, let end = day.uvPeriodEnd {
                    let tf = DateFormatter()
                    tf.dateFormat = "h:mma"
                    tf.amSymbol = "am"
                    tf.pmSymbol = "pm"
                    parts.append("UV: \(uv)\(indexPart) (\(tf.string(from: start))-\(tf.string(from: end)))")
                } else {
                    parts.append("UV: \(uv)\(indexPart)")
                }
            }
            if let r10 = day.rain10mmChancePercent, r10 > 0 {
                if let r25 = day.rain25mmChancePercent, r25 > 0 {
                    parts.append("Heavy rain: 10mm+ \(r10)%, 25mm+ \(r25)%")
                } else {
                    parts.append("Heavy rain: 10mm+ \(r10)%")
                }
            }
            if let nowText = nowString(for: day.now), !nowText.isEmpty {
                parts.append(nowText)
            }

            var line = parts.joined(separator: " | ")
            if let extended = day.extendedText?.trimmingCharacters(in: .whitespacesAndNewlines), !extended.isEmpty {
                line += "\n  -> \(extended)"
            }
            return line
        }
        .joined(separator: "\n\n")
    }

    private func temperatureString(for day: DailyForecastDay) -> String {
        switch (day.tempMin, day.tempMax) {
        case let (min?, max?): return "\(min)-\(max)°C"
        case let (nil, max?): return "max \(max)°C"
        case let (min?, nil): return "min \(min)°C"
        case (nil, nil): return "n/a"
        }
    }

    private func rainString(for day: DailyForecastDay) -> String {
        let chance = day.rainChancePercent.map { "\($0)%" } ?? "n/a"
        guard let min = day.rainAmountMinMm else { return chance }
        guard let max = day.rainAmountMaxMm else {
            return min > 0 ? "\(chance) (\(min)mm)" : chance
        }
        if max > 0 { return "\(chance) (\(min)-\(max)mm)" }
        return chance
    }

    private func nowString(for now: DailyForecastNow?) -> String? {
        guard let now else { return nil }
        var pieces: [String] = []
        if let nowLabel = now.nowLabel, let tempNow = now.tempNow {
            pieces.append("\(nowLabel): \(tempNow)°C")
        }
        if let laterLabel = now.laterLabel, let tempLater = now.tempLater {
            pieces.append("\(laterLabel): \(tempLater)°C")
        }
        guard !pieces.isEmpty else { return nil }
        return pieces.joined(separator: ", ")
    }
}
