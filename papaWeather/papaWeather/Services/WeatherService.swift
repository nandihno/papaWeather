//
//  WeatherService.swift
//  papaWeather
//

import Foundation
import CoreLocation
import MapKit
import OSLog

// MARK: - Errors

enum WeatherError: LocalizedError {
    case noStations
    case noObservation
    case noForecastLocation
    case network(Error)
    case decoding(Error)

    var errorDescription: String? {
        switch self {
        case .noStations:         return "No weather stations available."
        case .noObservation:      return "No current weather observation is available."
        case .noForecastLocation: return "No BOM forecast location found for current coordinates."
        case .network(let e):     return "Network error: \(e.localizedDescription)"
        case .decoding(let e):    return "Data error: \(e.localizedDescription)"
        }
    }
}

// MARK: - Weather Service

final class WeatherService {
    static let shared = WeatherService()
    private static let logger = Logger(subsystem: "org.nando.papaWeather", category: "WeatherRefresh")
    private static let bomApiBaseURL = "https://api.bom.gov.au/apikey/v1"
    private static let warningsBaseURL = "\(bomApiBaseURL)/warnings"

    private let locationManager = LocationManager()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()
    private let widgetSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config)
    }()

    private struct DrivingWeatherCacheEntry {
        let coordinateKey: String
        let summary: DrivingWeatherSummary
    }

    private var drivingWeatherCache: DrivingWeatherCacheEntry?
    private static let drivingWeatherCacheLifetime: TimeInterval = 10 * 60

    private init() {}

    private func rethrowIfCancelled(_ error: Error) throws {
        if error is CancellationError { throw CancellationError() }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == URLError.cancelled.rawValue {
            throw CancellationError()
        }
    }

    struct WeatherBundle {
        let weather: WeatherInfo
        let forecast: DailyForecastInfo?
        let hourlyForecast: HourlyForecastInfo?
        let astronomy: AstronomicalInfo?
        let locality: String?
        /// `nil` when the warnings fetch failed — distinct from "no warnings".
        let warnings: [WeatherWarningInfo]?
    }

    struct WidgetWeatherResult {
        let weather: WeatherInfo?
        let hourlyForecast: HourlyForecastInfo?
        let locality: String?
    }

    /// Fetches the full weather bundle for a location.
    ///
    /// - Parameters:
    ///   - coordinate: The location to fetch for. Pass `nil` (the default) to use the
    ///     device's current GPS location — the app's original behaviour.
    ///   - presetLocalityName: A known display name for the location. When provided,
    ///     reverse-geocoding is skipped and this name is used as the locality.
    ///   - includeAstronomy: Include astronomy in the result for callers that need a complete bundle.
    ///   - onStation: Called as soon as the station readings are available.
    func fetchWeatherBundle(
        coordinate: CLLocation? = nil,
        presetLocalityName: String? = nil,
        includeAstronomy: Bool = true,
        onStation: (@MainActor (WeatherInfo) -> Void)? = nil
    ) async throws -> WeatherBundle {
        let location: CLLocation
        if let coordinate {
            location = coordinate
        } else {
            location = try await resolveWeatherLocation()
        }
        try Task.checkCancellation()

        async let weatherTask = timed("Station observations") { try await fetchWeather(for: location) }
        async let localityAndForecastsTask: (String?, DailyForecastInfo?, HourlyForecastInfo?) = {
            let resolvedLocality = await timed("Locality") {
                await resolveLocality(preset: presetLocalityName, location: location)
            }
            let (daily, hourly) = await fetchForecasts(for: location, localityName: resolvedLocality)
            return (resolvedLocality, daily, hourly)
        }()
        async let astronomyTask = includeAstronomy ? try? await fetchAstronomy(for: location) : nil
        async let warningsTask = timed("Warnings") { try await fetchWarnings(for: location) }
        let weather = try await weatherTask
        try Task.checkCancellation()
        onStation?(weather)

        let (locality, forecast, hourly) = await localityAndForecastsTask
        let astronomy = await astronomyTask
        let warnings = try? await warningsTask
        try Task.checkCancellation()
        return WeatherBundle(
            weather: weather,
            forecast: forecast,
            hourlyForecast: hourly,
            astronomy: astronomy,
            locality: locality,
            warnings: warnings
        )
    }

    func resolveWeatherLocation() async throws -> CLLocation {
        try await timed("Device location") { try await locationManager.currentLocation() }
    }

    /// Lightweight fetch tailored for WidgetKit's tight execution and network budget.
    /// Fetches only station observations and hourly forecast in parallel, skipping
    /// astronomy, warnings, daily forecast, and MapKit reverse geocoding.
    func fetchWidgetWeather(coordinate: CLLocation) async throws -> WidgetWeatherResult {
        async let weatherTask: WeatherInfo? = try? await timed("Widget station observations") {
            try await fetchWeather(for: coordinate, using: widgetSession)
        }
        async let hourlyTask: (BOMResolvedPlace?, HourlyForecastInfo?) = fetchWidgetHourly(for: coordinate)

        let weather = await weatherTask
        let (bomPlace, hourly) = await hourlyTask

        guard hourly?.current != nil || weather?.latest != nil else {
            throw WeatherError.noObservation
        }

        let locality = bomPlace?.name ?? weather?.stationName
        return WidgetWeatherResult(weather: weather, hourlyForecast: hourly, locality: locality)
    }

    private func fetchWidgetHourly(for location: CLLocation) async -> (BOMResolvedPlace?, HourlyForecastInfo?) {
        let bomPlace = try? await timed("Widget BOM location lookup") {
            try await resolveForecastPlace(for: location, preferredName: nil, using: widgetSession)
        }
        guard let bomPlace, !Task.isCancelled else { return (nil, nil) }
        let hourly = try? await timed("Widget hourly forecast") {
            try await fetchHourlyForecast(place: bomPlace, using: widgetSession)
        }
        return (bomPlace, hourly)
    }

    private func fetchForecasts(for location: CLLocation, localityName: String?) async -> (DailyForecastInfo?, HourlyForecastInfo?) {
        let bomPlace: BOMResolvedPlace?
        do {
            bomPlace = try await timed("BOM location lookup") {
                try await resolveForecastPlace(for: location, preferredName: localityName)
            }
        } catch is CancellationError {
            return (nil, nil)
        } catch {
            Self.logger.error("BOM place lookup failed: \(error.localizedDescription, privacy: .public)")
            return (nil, nil)
        }
        guard !Task.isCancelled else { return (nil, nil) }
        async let daily: DailyForecastInfo? = {
            do {
                return try await timed("Daily forecast") { try await fetchDailyForecast(place: bomPlace) }
            } catch is CancellationError {
                return nil
            } catch {
                Self.logger.error("Daily forecast failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }()
        async let hourly: HourlyForecastInfo? = {
            do {
                return try await timed("Hourly forecast") { try await fetchHourlyForecast(place: bomPlace) }
            } catch is CancellationError {
                return nil
            } catch {
                Self.logger.error("Hourly forecast failed: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }()
        return await (daily, hourly)
    }

    private func timed<Value>(_ stage: String, operation: () async throws -> Value) async rethrows -> Value {
        let start = ContinuousClock.now
        defer {
            let elapsed = start.duration(to: .now)
            Self.logger.debug("\(stage, privacy: .public) finished in \(elapsed.description, privacy: .public)")
        }
        return try await operation()
    }

    func fetchWeather() async throws -> WeatherInfo {
        let deviceLocation = try await locationManager.currentLocation()
        return try await fetchWeather(for: deviceLocation)
    }

    /// Fetches only the datasets needed by CarPlay and other glanceable driving surfaces.
    /// The result is cached because BOM observations and forecasts do not require rapid polling.
    func fetchDrivingWeather(forceRefresh: Bool = false) async throws -> DrivingWeatherSummary {
        let location = try await locationManager.currentLocation()
        let coordinateKey = String(
            format: "%.2f,%.2f",
            location.coordinate.latitude,
            location.coordinate.longitude
        )

        if !forceRefresh,
           let cached = drivingWeatherCache,
           cached.coordinateKey == coordinateKey,
           Date.now.timeIntervalSince(cached.summary.fetchedAt) < Self.drivingWeatherCacheLifetime {
            return cached.summary
        }

        async let weatherTask = fetchWeather(for: location)
        async let warningsTask = fetchWarnings(for: location)
        async let drivingForecastTask: (String?, BOMResolvedPlace?, HourlyForecastInfo?) = {
            let resolvedLocality = await resolveLocality(preset: nil, location: location)
            guard let place = try? await resolveForecastPlace(for: location, preferredName: resolvedLocality) else {
                return (resolvedLocality, nil, nil)
            }
            let hourly = try? await fetchHourlyForecast(place: place)
            return (resolvedLocality, place, hourly)
        }()

        let weather = try await weatherTask
        guard let current = weather.latest else { throw WeatherError.noObservation }
        let (locality, bomPlace, hourly) = await drivingForecastTask
        let warnings = (try? await warningsTask) ?? []

        let summary = DrivingWeatherSummary(
            locality: locality ?? bomPlace?.name ?? weather.stationName,
            stationName: weather.stationName,
            current: current,
            currentHour: hourly?.current,
            upcomingHours: Array((hourly?.hours ?? []).prefix(6)),
            warnings: warnings,
            fetchedAt: .now
        )
        drivingWeatherCache = DrivingWeatherCacheEntry(
            coordinateKey: coordinateKey,
            summary: summary
        )
        return summary
    }

    // MARK: - Warnings

    /// Fetches current BOM warnings covering the given coordinate.
    /// The BOM API expects `area_code` as `longitude,latitude` and rejects
    /// coordinates with more than 2 decimal places, so GPS fixes are rounded.
    func fetchWarnings(for location: CLLocation) async throws -> [WeatherWarningInfo] {
        var components = URLComponents(string: "\(Self.warningsBaseURL)/list")
        components?.queryItems = [
            URLQueryItem(name: "area_type", value: "coordinate"),
            URLQueryItem(
                name: "area_code",
                value: String(
                    format: "%.2f,%.2f",
                    location.coordinate.longitude,
                    location.coordinate.latitude
                )
            )
        ]
        guard let url = components?.url else { throw WeatherError.noForecastLocation }

        let rawData: Data
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                print("✕ Warnings list failed: HTTP \(http.statusCode)")
                throw WeatherError.noForecastLocation
            }
            rawData = data
        } catch let error as WeatherError {
            throw error
        } catch {
            try rethrowIfCancelled(error)
            throw WeatherError.network(error)
        }

        let response: BOMWarningListResponse
        do {
            response = try JSONDecoder().decode(BOMWarningListResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let warnings = response.warnings.map { item in
            WeatherWarningInfo(
                id: item.id,
                title: item.title?.bomPlainText ?? "Weather Warning",
                subtitle: item.subTitle?.bomPlainText ?? "",
                phenomena: item.phenomenaSummary?.bomPlainText,
                issuedAt: item.issueDatetimeUtc.flatMap { iso.date(from: $0) },
                expiresAt: item.expiresDatetimeUtc.flatMap { iso.date(from: $0) },
                issueType: item.issueType,
                typeCode: item.type ?? "",
                severityCodes: item.severityCode ?? [],
                stateCode: item.areaStateCode
            )
        }
        try Task.checkCancellation()
        WeatherWarningIndexStore.save(warnings, for: location.coordinate)
        return warnings
    }

    /// Fetches the full text of a single warning by its BOM product id.
    func fetchWarningDetail(id: String) async throws -> WeatherWarningDetail {
        guard let url = URL(string: "\(Self.warningsBaseURL)/warning/\(id)") else {
            throw WeatherError.noForecastLocation
        }

        let rawData: Data
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                print("✕ Warning detail failed: HTTP \(http.statusCode) for \(id)")
                throw WeatherError.noForecastLocation
            }
            rawData = data
        } catch let error as WeatherError {
            throw error
        } catch {
            try rethrowIfCancelled(error)
            throw WeatherError.network(error)
        }

        let response: BOMWarningDetailResponse
        do {
            response = try JSONDecoder().decode(BOMWarningDetailResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let warning = response.warning

        let adviceLines = (warning.advice?.bomPlainText ?? "")
            .components(separatedBy: "\n")
            .map { line -> String in
                line.hasPrefix("* ") ? String(line.dropFirst(2)) : line
            }
            .filter { !$0.isEmpty }

        // The hazard block carries the summary; a companion block carries
        // the headline and weather situation.
        let infoBlocks = warning.info ?? []
        let headline = infoBlocks.compactMap(\.headline).first?.bomPlainText
        let situation = infoBlocks.compactMap(\.situation).first?.bomPlainText
        let summary = infoBlocks.compactMap(\.summary).first?.bomPlainText

        return WeatherWarningDetail(
            id: warning.id,
            title: warning.title?.bomPlainText ?? "Weather Warning",
            subtitle: warning.subTitle?.bomPlainText ?? "",
            issueType: warning.issueType,
            issuedAt: response.meta?.issueDatetimeUtc.flatMap { iso.date(from: $0) },
            expiresAt: warning.expiresDatetimeUtc.flatMap { iso.date(from: $0) },
            nextIssue: warning.nextIssue?.bomPlainText,
            adviceLines: adviceLines,
            areaSummary: warning.areaSummary?.bomPlainText,
            phenomena: warning.phenomenaSummary?.bomPlainText,
            headline: headline,
            situation: situation,
            summary: summary
        )
    }

    // MARK: - Private pipeline

    private func fetchWeather(for deviceLocation: CLLocation, using session: URLSession? = nil) async throws -> WeatherInfo {
        let activeSession = session ?? self.session
        let allStations = WeatherStationStore.shared.all
        guard let station = WeatherStation.nearest(to: deviceLocation, from: allStations) else {
            throw WeatherError.noStations
        }

        guard let url = URL(string: station.url) else { throw WeatherError.noStations }
        let rawData: Data
        do {
            let (data, _) = try await activeSession.data(from: url)
            rawData = data
        } catch {
            try rethrowIfCancelled(error)
            throw WeatherError.network(error)
        }

        let response: BOMResponse
        do {
            response = try JSONDecoder().decode(BOMResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }

        return mapToWeatherInfo(response: response, fallbackTitle: station.title)
    }

    private func fetchDailyForecast(place: BOMResolvedPlace?) async throws -> DailyForecastInfo {
        guard let place else { throw WeatherError.noForecastLocation }

        var components = URLComponents(string: "\(Self.bomApiBaseURL)/forecasts/daily/\(place.gridX)/\(place.gridY)")
        components?.queryItems = [URLQueryItem(name: "timezone", value: place.timezone)]
        guard let forecastURL = components?.url else {
            throw WeatherError.noForecastLocation
        }

        let rawData = try await fetchData(from: forecastURL, using: session, label: "Daily forecast")

        let response: BOMDailyForecastResponse
        do {
            response = try JSONDecoder().decode(BOMDailyForecastResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }

        let timeZone = TimeZone(identifier: response.meta?.localTimezone ?? place.timezone) ?? .current

        let validDays = response.fcst.daily.filter { day in
            let surfAir = day.atm?.surfAir
            return surfAir?.tempMaxCel != nil || surfAir?.tempMinCel != nil
        }

        let days = validDays.prefix(7).map { point in
            let surfAir = point.atm?.surfAir
            let precip = surfAir?.precip
            let dayString = Self.isoDay(from: point.dateUtc, timeZone: timeZone)

            return DailyForecastDay(
                id: dayString,
                date: dayString,
                chanceOfNoRainCategory: nil,
                rainChancePercent: precip?.anyProbabilityPercent.map { Int($0.rounded()) },
                rainAmountMinMm: precip?.exceeding50PercentChanceTotalMm.map { Int($0.rounded()) },
                rainAmountMaxMm: precip?.exceeding25PercentChanceTotalMm.map { Int($0.rounded()) },
                tempMax: surfAir?.tempMaxCel.map { Int($0.rounded()) },
                tempMin: surfAir?.tempMinCel.map { Int($0.rounded()) },
                extendedText: nil,
                shortText: Self.shortText(forIconCode: surfAir?.weather?.iconCode),
                fireDanger: nil,
                uvCategory: Self.uvCategory(forIndex: surfAir?.radiation?.uvClearSkyMaxCode),
                now: nil,
                sunriseDate: point.astro?.sunriseUtc.flatMap { Self.parseISO8601($0) },
                sunsetDate:  point.astro?.sunsetUtc.flatMap  { Self.parseISO8601($0) },
                uvMaxIndex: surfAir?.radiation?.uvClearSkyMaxCode.map { Int($0.rounded()) },
                uvPeriodStart: surfAir?.radiation?.uvPeriodStart.flatMap { Self.parseISO8601($0) },
                uvPeriodEnd: surfAir?.radiation?.uvPeriodEnd.flatMap { Self.parseISO8601($0) },
                rainRestOfDayPercent: precip?.anyRestOfDayProbabilityPercent.map { Int($0.rounded()) },
                rain10mmChancePercent: precip?.prob10mmPercent.map { Int($0.rounded()) },
                rain25mmChancePercent: precip?.prob25mmPercent.map { Int($0.rounded()) }
            )
        }

        return DailyForecastInfo(
            locationName: place.name,
            geohash: "\(place.gridX),\(place.gridY)",
            days: Array(days)
        )
    }

    private func fetchHourlyForecast(place: BOMResolvedPlace?, using session: URLSession? = nil) async throws -> HourlyForecastInfo {
        let activeSession = session ?? self.session
        guard let place else { throw WeatherError.noForecastLocation }

        var oneHourlyComponents = URLComponents(string: "\(Self.bomApiBaseURL)/forecasts/1hourly/\(place.gridX)/\(place.gridY)")
        oneHourlyComponents?.queryItems = [URLQueryItem(name: "timezone", value: place.timezone)]

        var threeHourlyComponents = URLComponents(string: "\(Self.bomApiBaseURL)/forecasts/3hourly/\(place.gridX)/\(place.gridY)")
        threeHourlyComponents?.queryItems = [URLQueryItem(name: "timezone", value: place.timezone)]

        guard let oneHourlyURL = oneHourlyComponents?.url else {
            throw WeatherError.noForecastLocation
        }

        async let oneHourlyDataTask = fetchData(from: oneHourlyURL, using: activeSession, label: "1-hourly forecast")
        async let threeHourlyDataTask: Data? = {
            guard let url = threeHourlyComponents?.url else { return nil }
            return try? await fetchData(from: url, using: activeSession, label: "3-hourly forecast")
        }()

        let oneHourlyData = try await oneHourlyDataTask
        let threeHourlyData = await threeHourlyDataTask

        let oneHourlyResponse: BOM1HourlyForecastResponse
        do {
            oneHourlyResponse = try JSONDecoder().decode(BOM1HourlyForecastResponse.self, from: oneHourlyData)
        } catch {
            throw WeatherError.decoding(error)
        }

        let threeHourlyBlocks: [(start: Date, end: Date, rainChance: Int?, iconCode: Int?, cloudCover: Int?)] = {
            guard let threeHourlyData,
                  let decoded = try? JSONDecoder().decode(BOM3HourlyForecastResponse.self, from: threeHourlyData) else {
                return []
            }
            return decoded.fcst
                .flatMap { $0.threeHourly ?? [] }
                .compactMap { block in
                    guard let start = Self.parseISO8601(block.startTimeUtc),
                          let end = Self.parseISO8601(block.endTimeUtc) else {
                        return nil
                    }
                    let surfAir = block.atm?.surfAir
                    let rainChance = surfAir?.precip?.precipAnyProbabilityPercent.map { Int($0.rounded()) }
                    let cloudCover = surfAir?.cloudAmtAvgPercent.map { Int($0.rounded()) }
                    return (start, end, rainChance, surfAir?.weather?.iconCode, cloudCover)
                }
        }()

        let timeZone = TimeZone(identifier: oneHourlyResponse.meta?.localTimezone ?? place.timezone) ?? .current
        let now = Date()

        let timeFmt = DateFormatter()
        timeFmt.timeZone = timeZone
        timeFmt.dateFormat = "h a"

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        func makeHour(_ point: BOM1HourlyPoint, date: Date) -> HourlyForecastHour? {
            guard let surfAir = point.atm?.surfAir,
                  let tempCel = surfAir.tempCel else {
                return nil
            }
            let block = threeHourlyBlocks.first { $0.start <= date && date < $0.end }
            let isNight: Bool
            if let uv = surfAir.radiation?.uvClearSkyCode {
                isNight = uv <= 0.0
            } else {
                let localHour = calendar.component(.hour, from: date)
                isNight = localHour < 6 || localHour >= 19
            }

            return HourlyForecastHour(
                rawDate: date,
                time: timeFmt.string(from: date),
                temp: Int(tempCel.rounded()),
                feelsLike: Int((surfAir.tempApparentCel ?? tempCel).rounded()),
                rainChance: block?.rainChance ?? 0,
                windSpeedKmh: Int(((surfAir.wind?.speed10mAvgMps ?? 0) * 3.6).rounded()),
                windDirection: Self.compassDirection(fromDegrees: surfAir.wind?.dirn10mDegT),
                gustSpeedKmh: Int(((surfAir.wind?.gustSpeed10mMaxMps ?? 0) * 3.6).rounded()),
                relativeHumidity: Int((surfAir.humRelativePercent ?? 0).rounded()),
                iconDescriptor: Self.iconDescriptor(forIconCode: block?.iconCode),
                isNight: isNight,
                uvIndex: surfAir.radiation?.uvClearSkyCode,
                dewPoint: surfAir.tempDewPtCel,
                cloudCoverPercent: block?.cloudCover
            )
        }

        let mapped: [HourlyForecastHour] = oneHourlyResponse.fcst
            .flatMap { $0.hourly ?? [] }
            .compactMap { point in
                guard let date = Self.parseISO8601(point.timeUtc) else { return nil }
                return makeHour(point, date: date)
            }
            .sorted { $0.rawDate < $1.rawDate }

        // Most recent entry whose time is at or before now; fall back to earliest if all are ahead.
        let current: HourlyForecastHour? = mapped
            .filter { $0.rawDate <= now }
            .max(by: { $0.rawDate < $1.rawDate })
            ?? mapped.first

        // All future hours (no cap)
        let hours: [HourlyForecastHour] = mapped
            .filter { $0.rawDate > now }

        return HourlyForecastInfo(current: current, hours: hours)
    }

    func fetchAstronomy(for deviceLocation: CLLocation) async throws -> AstronomicalInfo {
        try await timed("Astronomy") { try await fetchAstronomyDays(for: deviceLocation) }
    }

    private func fetchAstronomyDays(for deviceLocation: CLLocation) async throws -> AstronomicalInfo {
        let lon = String(format: "%.3f", deviceLocation.coordinate.longitude)
        let lat = String(format: "%.3f", deviceLocation.coordinate.latitude)
        guard let url = URL(string: "\(Self.bomApiBaseURL)/forecasts/astro/\(lon)/\(lat)") else {
            throw WeatherError.noForecastLocation
        }

        let rawData = try await fetchData(from: url, using: session, label: "Astronomy")

        let response: BOMAstroForecastResponse
        do {
            response = try JSONDecoder().decode(BOMAstroForecastResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }

        let timeZone = TimeZone(identifier: response.meta?.localTimezone ?? "") ?? .current

        let days: [AstronomicalDay] = response.fcst.daily.compactMap { point in
            guard let date = Self.parseISO8601(point.dateUtc) else { return nil }
            let sunrise = point.astro?.sunriseUtc.flatMap { Self.parseISO8601($0) }
            let sunset = point.astro?.sunsetUtc.flatMap { Self.parseISO8601($0) }
            guard sunrise != nil || sunset != nil else { return nil }
            return AstronomicalDay(
                id: Self.isoDay(from: point.dateUtc, timeZone: timeZone),
                date: date,
                sunriseDate: sunrise,
                sunsetDate: sunset
            )
        }

        guard !days.isEmpty else { throw WeatherError.noForecastLocation }

        return AstronomicalInfo(
            latitude: lat,
            longitude: lon,
            timeZoneDescription: response.meta?.localTimezone ?? Self.timeZoneDescription(for: Date()),
            days: days
        )
    }

    // MARK: - Mapping

    private func mapToWeatherInfo(response: BOMResponse, fallbackTitle: String) -> WeatherInfo {
        let stationName = response.observations.header.first?.name ?? fallbackTitle

        let observations: [WeatherObservation] = response.observations.data
            .prefix(48)
            .map { point in
                let raw = (point.cloud ?? "").trimmingCharacters(in: .whitespaces)
                let cloud = (raw.isEmpty || raw == "-") ? "Clear" : raw

                let windDir = (point.windDir?.trimmingCharacters(in: .whitespaces) ?? "")
                    .replacingOccurrences(of: "-", with: "—")

                return WeatherObservation(
                    localDateTime: Self.timeOnly(from: point.localDateTime),
                    apparentTemp:  point.apparentT ?? point.airTemp ?? 0,
                    airTemp:       point.airTemp ?? 0,
                    pressureMSL:   point.pressMsl ?? 1013.25,
                    relHumidity:   point.relHum ?? 0,
                    cloud:         cloud,
                    windDir:       windDir.isEmpty ? "—" : windDir,
                    windSpeedKmh:  point.windSpdKmh ?? 0
                )
            }

        return WeatherInfo(stationName: stationName, observations: observations)
    }

    private static func timeOnly(from raw: String) -> String {
        let parts = raw.split(separator: "/", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : raw
    }

    /// Returns `preset` when a name is already known (saved locations), otherwise
    /// reverse-geocodes the coordinate (device location path).
    private func resolveLocality(preset: String?, location: CLLocation) async -> String? {
        if let preset { return preset }
        return await fetchLocality(for: location)
    }

    private func fetchLocality(for location: CLLocation) async -> String? {
        if #available(iOS 26.0, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            let mapItem = (try? await request.mapItems)?.first
            return mapItem?.addressRepresentations?.cityName
                ?? mapItem?.address?.shortAddress
                ?? mapItem?.name
        } else {
            let geocoder = CLGeocoder()
            let placemarks = try? await geocoder.reverseGeocodeLocation(location)
            let placemark = placemarks?.first
            return placemark?.locality ?? placemark?.subLocality ?? placemark?.name
        }
    }

    private func resolveForecastPlace(
        for location: CLLocation,
        preferredName: String?,
        using session: URLSession? = nil
    ) async throws -> BOMResolvedPlace {
        let activeSession = session ?? self.session
        var queries: [String] = []

        func appendVariants(of raw: String?) {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty else { return }
            if !queries.contains(trimmed) { queries.append(trimmed) }
            if let commaIndex = trimmed.firstIndex(of: ",") {
                let prefix = String(trimmed[..<commaIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty, !queries.contains(prefix) { queries.append(prefix) }
            }
            if let parenIndex = trimmed.firstIndex(of: "(") {
                let prefix = String(trimmed[..<parenIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !prefix.isEmpty, !queries.contains(prefix) { queries.append(prefix) }
            }
            for suffix in [" AWS", " RAAF", " Airport", " Aero", " AP"] where trimmed.hasSuffix(suffix) {
                let stripped = String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty, !queries.contains(stripped) { queries.append(stripped) }
            }
        }

        appendVariants(of: preferredName)
        if queries.isEmpty {
            let geocoded = await fetchLocality(for: location)
            appendVariants(of: geocoded)
        }
        if let nearestStation = WeatherStation.nearest(to: location, from: WeatherStationStore.shared.all) {
            appendVariants(of: nearestStation.title)
        }

        var bestFallback: (place: BOMResolvedPlace, distance: CLLocationDistance)?
        let maxDirectDistance: CLLocationDistance = 150_000

        for query in queries {
            try Task.checkCancellation()
            let response: BOMPlaceAutocompleteResponse
            do {
                response = try await fetchPlaceAutocomplete(name: query, using: activeSession)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Self.logger.debug("Autocomplete query '\(query, privacy: .public)' failed: \(error.localizedDescription, privacy: .public)")
                continue
            }

            let closest = response.candidates.compactMap { candidate -> (BOMResolvedPlace, CLLocationDistance)? in
                guard let coord = candidate.coordinate,
                      let grid = candidate.gridcells?.forecast else {
                    return nil
                }
                let candidateLocation = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
                let distance = candidateLocation.distance(from: location)
                let place = BOMResolvedPlace(
                    id: candidate.id ?? "\(grid.x),\(grid.y)",
                    name: candidate.name,
                    gridX: grid.x,
                    gridY: grid.y,
                    timezone: candidate.timezone ?? TimeZone.current.identifier
                )
                return (place, distance)
            }
            .min { $0.1 < $1.1 }

            if let closest {
                if closest.1 <= maxDirectDistance {
                    return closest.0
                }
                if bestFallback == nil || closest.1 < bestFallback!.distance {
                    bestFallback = closest
                }
            }
        }

        if let bestFallback {
            return bestFallback.place
        }
        throw WeatherError.noForecastLocation
    }

    private func fetchPlaceAutocomplete(
        name: String,
        using session: URLSession? = nil
    ) async throws -> BOMPlaceAutocompleteResponse {
        let activeSession = session ?? self.session
        var components = URLComponents(string: "\(Self.bomApiBaseURL)/locations/places/autocomplete")
        components?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "limit", value: "10"),
            URLQueryItem(name: "website-sort", value: "true"),
            URLQueryItem(name: "include-states", value: "true"),
            URLQueryItem(name: "include-districts", value: "true")
        ]

        guard let url = components?.url else {
            throw WeatherError.noForecastLocation
        }

        let rawData = try await fetchData(from: url, using: activeSession, label: "Place autocomplete")

        do {
            return try JSONDecoder().decode(BOMPlaceAutocompleteResponse.self, from: rawData)
        } catch {
            throw WeatherError.decoding(error)
        }
    }

    private func fetchData(from url: URL, using session: URLSession, label: String) async throws -> Data {
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                Self.logger.error("\(label, privacy: .public) failed: HTTP \(http.statusCode)")
                throw WeatherError.noForecastLocation
            }
            return data
        } catch let error as WeatherError {
            throw error
        } catch {
            try rethrowIfCancelled(error)
            throw WeatherError.network(error)
        }
    }

    private static func parseISO8601(_ value: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let date = iso.date(from: value) {
            return date
        }
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso.date(from: value)
    }

    private static func isoDay(from value: String, timeZone: TimeZone = .current) -> String {
        if let date = parseISO8601(value) {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.calendar = Calendar(identifier: .gregorian)
            fmt.timeZone = timeZone
            fmt.dateFormat = "yyyy-MM-dd"
            return fmt.string(from: date)
        }
        return String(value.prefix(10))
    }

    private static func compassDirection(fromDegrees degrees: Double?) -> String {
        guard let degrees else { return "—" }
        let directions = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                          "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let normalized = degrees.truncatingRemainder(dividingBy: 360)
        let positive = normalized < 0 ? normalized + 360 : normalized
        let index = Int((positive / 22.5).rounded()) % directions.count
        return directions[index]
    }

    private static func uvCategory(forIndex uv: Double?) -> String? {
        guard let uv else { return nil }
        switch uv {
        case ..<3:   return "Low"
        case ..<6:   return "Moderate"
        case ..<8:   return "High"
        case ..<11:  return "Very High"
        default:     return "Extreme"
        }
    }

    private static func shortText(forIconCode code: Int?) -> String? {
        guard let code else { return nil }
        switch code {
        case 1:  return "Sunny"
        case 2:  return "Clear"
        case 3:  return "Partly cloudy"
        case 4:  return "Cloudy"
        case 6:  return "Hazy"
        case 8:  return "Light rain"
        case 9:  return "Windy"
        case 10: return "Fog"
        case 11: return "Showers"
        case 12: return "Rain"
        case 13: return "Dusty"
        case 14: return "Frost"
        case 15: return "Snow"
        case 16: return "Thunderstorm"
        case 17: return "Light shower"
        case 18: return "Heavy shower"
        case 19: return "Tropical cyclone"
        default: return nil
        }
    }

    private static func iconDescriptor(forIconCode code: Int?) -> String {
        guard let code else { return "mostly_sunny" }
        switch code {
        case 1:  return "sunny"
        case 2:  return "clear"
        case 3:  return "mostly_sunny"
        case 4:  return "cloudy"
        case 6:  return "hazy"
        case 8:  return "light_rain"
        case 9:  return "windy"
        case 10: return "fog"
        case 11: return "shower"
        case 12: return "rain"
        case 13: return "dust"
        case 14: return "frost"
        case 15: return "snow"
        case 16: return "storm"
        case 17: return "light_shower"
        case 18: return "heavy_shower"
        case 19: return "storm"
        default: return "mostly_sunny"
        }
    }

    private static func timeZoneDescription(for date: Date) -> String {
        let hours = Double(TimeZone.current.secondsFromGMT(for: date)) / 3600.0
        return String(format: "%+.2f hours", hours)
    }
}
