//
//  WeatherView.swift
//  papaWeather
//

import SwiftUI
import AppIntents
import FoundationModels
import CoreLocation
import WidgetKit

struct WeatherView: View {
    private enum WeatherTab: Hashable {
        case station, hourly, daily, warnings, astronomy, radar
    }

    @AppStorage("claudeApiKey") private var claudeApiKey: String = ""
    @AppStorage("aiProvider") private var aiProviderRaw: String = AIProvider.appleIntelligence.rawValue
    @AppStorage("typesafeEnabled") private var typesafeEnabled: Bool = false
    @AppStorage("typesafeApiKey") private var typesafeApiKey: String = ""
    @AppStorage("radarEnabled") private var radarEnabled: Bool = false
    @AppStorage(WeeklyActivityPlannerStorage.monday) private var mondayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.tuesday) private var tuesdayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.wednesday) private var wednesdayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.thursday) private var thursdayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.friday) private var fridayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.saturday) private var saturdayActivity: String = ""
    @AppStorage(WeeklyActivityPlannerStorage.sunday) private var sundayActivity: String = ""
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectionStore = LocationSelectionStore.shared
    @State private var selectedTab: WeatherTab = .station
    @State private var showPressureGuide = false
    @State private var weather = MockWeatherService.mockWeather()
    @State private var forecastInfo: DailyForecastInfo?
    @State private var hourlyForecast: HourlyForecastInfo?
    @State private var astronomyInfo: AstronomicalInfo?
    @State private var warnings: [WeatherWarningInfo]?
    @State private var forecastSummary = "No forecast loaded yet."
    @State private var refreshTask: Task<Void, Never>?
    @State private var astronomyTask: Task<Void, Never>?
    @State private var insightsTask: Task<Void, Never>?
    @State private var lastSuccessfulRefresh: Date?
    @State private var hasLoaded = false
    @State private var statusMessage = "Weather hasn’t loaded yet."
    @State private var usingFallbackData = false
    @State private var isAnalysing = false
    @State private var analysisResult: String? = nil
    @State private var showAnalysis = false
    @State private var lastBriefingJudgment: BriefingJudgment = .empty
    @State private var pressureInsight: String? = nil
    @State private var pressureInsightError: String? = nil
    @State private var isAnalysingPressure = false
    @State private var humidityInsight: String? = nil
    @State private var humidityInsightError: String? = nil
    @State private var isAnalysingHumidity = false
    @State private var showSettings = false
    @State private var locality: String? = nil

    private static let refreshAge: TimeInterval = 5 * 60
    private var isLoading: Bool { refreshTask != nil }

    private var appleIntelligenceAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }
    private var aiProvider: AIProvider {
        AIProvider(rawValue: aiProviderRaw) ?? .appleIntelligence
    }
    private var aiIsAvailable: Bool {
        aiProvider == .appleIntelligence || !claudeApiKey.isEmpty
    }
    private var poweredByLabel: String {
        aiProvider == .claude ? "Powered by Claude" : "Powered by Apple Intelligence"
    }
    private var palette: ThemePalette {
        AppTheme.weather.palette(for: colorScheme)
    }
    private var conditionBackground: LinearGradient? {
        WeatherBackground.gradient(for: hourlyForecast?.current, colorScheme: colorScheme)
    }
    private var weatherCanvas: some View {
        (conditionBackground ?? palette.screenBackground).ignoresSafeArea()
    }
    private var stationIsNight: Bool {
        if let isNight = hourlyForecast?.current?.isNight {
            return isNight
        }

        let now = Date.now
        if let today = astronomyInfo?.days.first(where: { Calendar.current.isDate($0.date, inSameDayAs: now) }),
           let sunrise = today.sunriseDate,
           let sunset = today.sunsetDate {
            return now < sunrise || now >= sunset
        }

        let hour = Calendar.current.component(.hour, from: now)
        return hour < 6 || hour >= 18
    }
    private var weeklyActivityPlan: WeeklyActivityPlan {
        WeeklyActivityPlan(
            monday: mondayActivity,
            tuesday: tuesdayActivity,
            wednesday: wednesdayActivity,
            thursday: thursdayActivity,
            friday: fridayActivity,
            saturday: saturdayActivity,
            sunday: sundayActivity
        )
    }

    private var currentLocationEntity: WeatherLocationEntity {
        switch selectionStore.selection {
        case .currentDevice:
            return .currentDevice
        case .saved(let location):
            return WeatherLocationEntity(savedLocation: location)
        }
    }

    private var locationTitle: String {
        locality ?? selectionStore.selection.savedLocation?.name ?? "Weather"
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Station", systemImage: "thermometer.medium", value: .station) {
                weatherDestination { stationTab }
            }
            Tab("Hourly", systemImage: "clock", value: .hourly) {
                weatherDestination { hourlyTab }
            }
            Tab("Daily", systemImage: "calendar", value: .daily) {
                weatherDestination { dailyTab }
            }
            Tab("Warnings", systemImage: "exclamationmark.triangle.fill", value: .warnings) {
                weatherDestination { warningsTab }
            }
            .badge(warnings?.count ?? 0)
            Tab("Astro", systemImage: "sun.horizon.fill", value: .astronomy) {
                weatherDestination { astroTab }
            }

            if radarEnabled {
                Tab("Radar", systemImage: "cloud.rain.fill", value: .radar) {
                    weatherDestination { RadarMapView() }
                }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            if let lastSuccessfulRefresh,
               Date.now.timeIntervalSince(lastSuccessfulRefresh) < Self.refreshAge {
                return
            }
            fetchWeather()
        }
        .sheet(isPresented: $showAnalysis) { analysisSheet }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .onChange(of: selectionStore.selection) { _, _ in
            resetForLocationChange()
            fetchWeather()
        }
        .onDisappear {
            cancelRefreshes()
            cancelInsights()
        }
        .onChange(of: radarEnabled) { _, enabled in
            if !enabled, selectedTab == .radar { selectedTab = .station }
        }
        .screenTheme(AppTheme.weather)
        .onOpenURL { url in
            if url.host == "station" || url.path.contains("station") {
                selectedTab = .station
            } else if url.host == "hourly" || url.path.contains("hourly") {
                selectedTab = .hourly
            }
        }
        .appEntityIdentifier(EntityIdentifier(for: currentLocationEntity))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: hourlyForecast?.current?.iconDescriptor)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: hourlyForecast?.current?.isNight)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: hourlyForecast?.current?.temp)
    }

    private func weatherDestination<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationTitle(locationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        locationSwitcher
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button(action: fetchWeather) {
                            if isLoading {
                                ProgressView().accessibilityLabel("Fetching weather")
                            } else {
                                Label("Refresh weather", systemImage: "arrow.clockwise")
                            }
                        }
                        .disabled(isLoading)

                        Button {
                            showSettings = true
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                    }
                }
        }
    }

    // MARK: - Location Switcher

    private var isDeviceSelected: Bool {
        if case .currentDevice = selectionStore.selection { return true }
        return false
    }

    private var locationSwitcher: some View {
        Menu {
            Picker("Location", selection: $selectionStore.selection) {
                Label("My Location", systemImage: "location.fill")
                    .tag(ActiveLocation.currentDevice)
                ForEach(selectionStore.saved) { location in
                    Label(location.name, systemImage: "mappin.circle.fill")
                        .tag(ActiveLocation.saved(location))
                }
            }
            .pickerStyle(.inline)

            Divider()

            Button {
                showSettings = true
            } label: {
                Label("Add or Edit Locations…", systemImage: "plus.circle")
            }
        } label: {
            Label("Locations", systemImage: isDeviceSelected ? "location.fill" : "mappin.circle.fill")
        }
        .accessibilityValue(locationTitle)
    }

    private var stationTab: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 640 && !dynamicTypeSize.isAccessibilitySize
            if #available(iOS 27.1, *),
                let fold = proxy.reservedRegions(kind: .division).first
            {
                let axis: Axis.Set = fold.frame.width > fold.frame.height ? .vertical : .horizontal
                ArrangementView {
                    weatherScroll { stationOverview }
                } secondary: {
                    weatherScroll { stationTrends }
                }
                .arrangementViewStyle(.split.axes(axis))
            } else if wide {
                HStack(spacing: 0) {
                    weatherScroll { stationOverview }
                    weatherScroll { stationTrends }
                }
            } else {
                weatherScroll {
                    stationOverview
                    stationTrends
                }
            }
        }
        .background { weatherCanvas }
    }

    private var stationOverview: some View {
        VStack(spacing: 16) {
            statusBanner
            WeatherCard(weather: weather, isNight: stationIsNight)
            weatherAnalyseCard
        }
    }

    private var stationTrends: some View {
        StationTrendsCard(weather: weather, showPressureGuide: $showPressureGuide)
    }

    private var hourlyTab: some View {
        refreshableWeatherTab {
            HourlyTabView(hourly: hourlyForecast, todayForecast: forecastInfo?.days.first)
        }
    }

    private var dailyTab: some View {
        refreshableWeatherTab {
            ForecastCard(forecast: forecastInfo, debugSummary: forecastSummary)
        }
    }

    private var astroTab: some View {
        refreshableWeatherTab {
            if astronomyInfo == nil && (astronomyTask != nil || (isLoading && !hasLoaded)) {
                ProgressView("Loading sunrise and sunset…")
                    .padding(.top, 60)
            } else {
                AstroTabView(astronomy: astronomyInfo)
            }
        }
    }

    private var warningsTab: some View {
        refreshableWeatherTab {
            WarningsTabView(warnings: warnings)
        }
    }

    private func refreshableWeatherTab<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        weatherScroll(content: content)
            .background { weatherCanvas }
    }

    private func weatherScroll<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                content()
            }
            .frame(maxWidth: 700)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.always, axes: .vertical)
        .refreshable { await startWeatherRefresh().value }
    }

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(isLoading && !hasLoaded ? "Refreshing weather…" : statusMessage)
            } icon: {
                Image(systemName: usingFallbackData ? "exclamationmark.triangle.fill" : "clock")
                    .foregroundStyle(usingFallbackData ? .orange : palette.textSecondary)
                    .accessibilityHidden(true)
            }
            if !hasLoaded && !weather.observations.isEmpty {
                Text("Showing sample station readings")
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: - AI Weather Analysis Card

    private var weatherAnalyseCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: "cloud.sun.bolt.fill")
                        .font(.title3)
                        .symbolRenderingMode(.multicolor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Weather Briefing")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        Text(poweredByLabel)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                if aiProvider == .claude && claudeApiKey.isEmpty {
                    Label("Add your Claude API key in Settings to enable.", systemImage: "key.fill")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }

                Button(action: analyseWeather) {
                    Label(lastSuccessfulRefresh != nil ? "Get Weather Briefing" : "Load forecast first", systemImage: "sparkles")
                        .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
                .disabled(!aiIsAvailable || lastSuccessfulRefresh == nil)
            }
        }
    }

    private var analysisSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ZStack {
                        palette.buttonBackground
                        VStack(spacing: 8) {
                            Image(systemName: "cloud.sun.bolt.fill")
                                .font(.system(size: 44))
                                .symbolRenderingMode(.multicolor)
                            Text("Weather Briefing")
                                .font(.transit(30, weight: .heavy))
                                .foregroundStyle(palette.buttonForeground)
                            Text(Date().formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(palette.buttonForeground.opacity(0.72))
                        }
                        .padding(.vertical, 28)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .padding(.horizontal)
                    .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 14) {
                        if isAnalysing {
                            VStack(spacing: 20) {
                                ProgressView().scaleEffect(1.5)
                                Text("Analysing your forecast…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                        } else if let result = analysisResult {
                            ForEach(weatherParsedSections(result)) { section in
                                WeatherAnalysisSectionCard(title: section.title, content: section.body)
                            }
                            if let today = lastBriefingJudgment.today {
                                JevJudgmentCard(title: "Today — Jev", symbol: "sun.max.fill", color: .orange, rows: todayRows(today))
                            }
                            if let commute = lastBriefingJudgment.commute {
                                JevJudgmentCard(title: "Commute — Jev", symbol: "tram.fill", color: .blue, rows: commuteRows(commute))
                            }
                            if !lastBriefingJudgment.weekFlags.isEmpty {
                                JevJudgmentCard(title: "Week Ahead — Jev", symbol: "calendar", color: .indigo, rows: weekFlagRows(lastBriefingJudgment.weekFlags))
                            }
                            if !lastBriefingJudgment.activities.isEmpty {
                                JevJudgmentCard(title: "Activities — Jev", symbol: "figure.walk", color: .purple, rows: activityRows(lastBriefingJudgment.activities))
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showAnalysis = false }
                }
            }
        }
    }

    private struct WeatherParsedSection: Identifiable {
        let id    = UUID()
        let title: String
        let body:  String
    }

    private func weatherParsedSections(_ text: String) -> [WeatherParsedSection] {
        var sections: [WeatherParsedSection] = []
        var currentTitle = ""
        var currentLines: [String] = []

        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                let body = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !currentTitle.isEmpty || !body.isEmpty {
                    sections.append(WeatherParsedSection(title: currentTitle, body: body))
                }
                currentTitle = String(line.dropFirst(3))
                currentLines = []
            } else {
                currentLines.append(line)
            }
        }
        let lastBody = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentTitle.isEmpty || !lastBody.isEmpty {
            sections.append(WeatherParsedSection(title: currentTitle, body: lastBody))
        }
        return sections.isEmpty ? [WeatherParsedSection(title: "", body: text)] : sections
    }

    @MainActor
    private func runPressureAnalysis(observations: [WeatherObservation]) async {
        guard !observations.isEmpty else { return }
        isAnalysingPressure = true
        defer { if !Task.isCancelled { isAnalysingPressure = false } }
        do {
            let insight = try await AppleIntelligenceService.analysePressure(observations: observations)
            guard !Task.isCancelled else { return }
            pressureInsight = insight
            pressureInsightError = nil
        } catch {
            guard !Task.isCancelled else { return }
            pressureInsightError = error.localizedDescription
            pressureInsight = nil
        }
    }

    @MainActor
    private func runHumidityAnalysis(observations: [WeatherObservation]) async {
        guard !observations.isEmpty else { return }
        isAnalysingHumidity = true
        defer { if !Task.isCancelled { isAnalysingHumidity = false } }
        do {
            let insight = try await AppleIntelligenceService.analyseHumidity(observations: observations)
            guard !Task.isCancelled else { return }
            humidityInsight = insight
            humidityInsightError = nil
        } catch {
            guard !Task.isCancelled else { return }
            humidityInsightError = error.localizedDescription
            humidityInsight = nil
        }
    }

    /// TypeSafe judgments are best-effort per section: a failure or missing key just
    /// leaves that section's judgment out, and the prompt falls back to raw data for it.
    private func briefingJudgment() async -> BriefingJudgment {
        guard typesafeEnabled, !typesafeApiKey.isEmpty, let forecastInfo else { return .empty }
        return await TypeSafeService.judgeBriefing(
            forecast: forecastInfo,
            hourly: hourlyForecast,
            plan: weeklyActivityPlan,
            apiKey: typesafeApiKey
        )
    }

    private func analyseWeather() {
        analysisResult = nil
        lastBriefingJudgment = .empty
        isAnalysing    = true
        showAnalysis   = true

        Task {
            do {
                let judgment = await briefingJudgment()
                lastBriefingJudgment = judgment
                let result: String
                switch aiProvider {
                case .claude:
                    result = try await ClaudeService.analyseWeather(
                        forecastSummary: forecastSummary,
                        weeklyActivityPlan: weeklyActivityPlan,
                        briefingJudgment: judgment,
                        apiKey: claudeApiKey
                    )
                case .appleIntelligence:
                    result = try await AppleIntelligenceService.analyseWeather(
                        forecastSummary: forecastSummary,
                        weeklyActivityPlan: weeklyActivityPlan,
                        briefingJudgment: judgment
                    )
                }
                analysisResult = result
            } catch {
                analysisResult = "Error: \(error.localizedDescription)"
            }
            isAnalysing = false
        }
    }

    // MARK: - Jev judgment rows

    private func todayRows(_ today: TodayVerdict) -> [JevJudgmentRow] {
        [
            JevJudgmentRow(label: "Clothing", value: today.clothing.title, valueColor: .orange, confidence: today.clothingConfidence, note: nil),
            JevJudgmentRow(label: "Umbrella", value: today.umbrellaProbability >= 0.5 ? "Bring one" : "Not needed", valueColor: .blue, confidence: today.umbrellaProbability, note: nil),
            JevJudgmentRow(label: "Sun protection", value: today.uvProtectionProbability >= 0.5 ? "Needed" : "Not needed", valueColor: .yellow, confidence: today.uvProtectionProbability, note: nil),
            JevJudgmentRow(label: "Best outdoor time", value: today.bestOutdoorWindow.title, valueColor: .green, confidence: today.bestOutdoorWindowConfidence, note: nil),
            JevJudgmentRow(label: "Tip topic", value: today.tipCategory.title, valueColor: .purple, confidence: today.tipCategoryConfidence, note: nil)
        ]
    }

    private func commuteRows(_ commute: CommuteVerdict) -> [JevJudgmentRow] {
        [
            JevJudgmentRow(label: "Morning", value: commute.morningSeverity.title, valueColor: severityColor(commute.morningSeverity), confidence: commute.morningConfidence, note: nil),
            JevJudgmentRow(label: "Evening", value: commute.eveningSeverity.title, valueColor: severityColor(commute.eveningSeverity), confidence: commute.eveningConfidence, note: nil)
        ]
    }

    private func severityColor(_ severity: CommuteSeverity) -> Color {
        switch severity {
        case .noImpact: .green
        case .minor:    .blue
        case .moderate: .orange
        case .severe:   .red
        }
    }

    private func weekFlagRows(_ flags: [WeekDayFlag]) -> [JevJudgmentRow] {
        flags.map { flag in
            JevJudgmentRow(
                label: flag.dayTitle,
                value: flag.isNotable ? "Flagged" : "Routine",
                valueColor: flag.isNotable ? .orange : .green,
                confidence: flag.notableProbability,
                note: flag.concerns.isEmpty ? nil : "Concerns: \(flag.concerns.joined(separator: ", "))"
            )
        }
    }

    private func activityRows(_ verdicts: [ActivityVerdict]) -> [JevJudgmentRow] {
        verdicts.map { verdict in
            var note: String?
            if !verdict.activeConcerns.isEmpty {
                note = "Concerns: \(verdict.activeConcerns.joined(separator: ", "))"
            }
            if verdict.isBorderline {
                note = (note.map { "\($0) · " } ?? "") + "Borderline call"
            }
            return JevJudgmentRow(
                label: "\(verdict.day.title) — \(verdict.activity)",
                value: verdict.rating.title,
                valueColor: ratingColor(verdict.rating),
                confidence: verdict.confidence,
                note: note
            )
        }
    }

    private func ratingColor(_ rating: ActivityRating) -> Color {
        switch rating {
        case .ideal:    .green
        case .suitable: .blue
        case .caution:  .orange
        case .avoid:    .red
        }
    }

    @MainActor
    private func fetchWeather() {
        _ = startWeatherRefresh()
    }

    @MainActor
    private func startWeatherRefresh() -> Task<Void, Never> {
        if let refreshTask { return refreshTask }
        let selection = selectionStore.selection
        let task = Task { await performFetch(for: selection) }
        refreshTask = task
        return task
    }

    private func cancelRefreshes() {
        refreshTask?.cancel()
        refreshTask = nil
        astronomyTask?.cancel()
        astronomyTask = nil
    }

    private func cancelInsights() {
        insightsTask?.cancel()
        insightsTask = nil
        isAnalysingPressure = false
        isAnalysingHumidity = false
        pressureInsight = nil
        pressureInsightError = nil
        humidityInsight = nil
        humidityInsightError = nil
    }

    private func resetForLocationChange() {
        cancelRefreshes()
        cancelInsights()
        weather = MockWeatherService.mockWeather()
        forecastInfo = nil
        hourlyForecast = nil
        astronomyInfo = nil
        warnings = nil
        locality = nil
        forecastSummary = "No forecast loaded yet."
        statusMessage = "Weather hasn’t loaded yet."
        analysisResult = nil
        hasLoaded = false
        lastSuccessfulRefresh = nil
        usingFallbackData = false
    }

    private func fetchAstronomy(for location: CLLocation, selection: ActiveLocation) {
        astronomyTask?.cancel()
        astronomyTask = Task {
            let astronomy = try? await WeatherService.shared.fetchAstronomy(for: location)
            guard !Task.isCancelled else { return }
            astronomyTask = nil
            guard selection == selectionStore.selection else { return }
            astronomyInfo = astronomy
        }
    }

    @MainActor
    private func performFetch(for selection: ActiveLocation) async {
        defer { if !Task.isCancelled { refreshTask = nil } }

        do {
            let service = WeatherService.shared
            let saved = selection.savedLocation
            let location: CLLocation
            if let saved {
                location = saved.coordinate
            } else {
                location = try await service.resolveWeatherLocation()
            }
            guard !Task.isCancelled, selection == selectionStore.selection else { return }
            fetchAstronomy(for: location, selection: selection)

            let bundle = try await service.fetchWeatherBundle(
                coordinate: location,
                presetLocalityName: saved?.name,
                includeAstronomy: false
            ) { readings in
                guard !Task.isCancelled, selection == selectionStore.selection else { return }
                weather = readings
                hasLoaded = true
                usingFallbackData = false
                let stamp = Date.now.formatted(date: .omitted, time: .shortened)
                statusMessage = "Last updated at \(stamp)"
                cancelInsights()
            }
            guard !Task.isCancelled, selection == selectionStore.selection else { return }

            hourlyForecast = bundle.hourlyForecast
            forecastInfo = bundle.forecast
            warnings = bundle.warnings
            if bundle.warnings != nil {
                WeatherWarningSpotlightIndexer.refreshInBackground()
            }
            if saved == nil {
                WidgetDataStore.saveCoordinate(location.coordinate)
            }
            WidgetDataStore.saveSnapshot(bundle: bundle, astronomyFallback: astronomyInfo)

            if let forecast = bundle.forecast {
                forecastSummary = forecast.debugSummary(limit: 7)
                print("🌤️ 7-day forecast (\(forecast.locationName), \(forecast.geohash))")
                print(forecastSummary)
            } else {
                forecastSummary = "Forecast unavailable for current location."
            }

            locality = bundle.locality
            analysisResult = nil
            lastSuccessfulRefresh = .now
            insightsTask = Task {
                let observations = bundle.weather.observations
                async let pressure: Void = runPressureAnalysis(observations: observations)
                async let humidity: Void = runHumidityAnalysis(observations: observations)
                _ = await (pressure, humidity)
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, selection == selectionStore.selection else { return }
            forecastSummary = "Forecast unavailable (\(error.localizedDescription))"
            statusMessage = "Refresh failed: \(error.localizedDescription)"
            usingFallbackData = true
            print("✕ Weather refresh failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Weather Analysis Section Card

struct WeatherAnalysisSectionCard: View {
    let title:   String
    let content: String

    private var style: (symbol: String, color: Color) {
        let t = title.lowercased()
        if t.contains("today")                          { return ("sun.max.fill",       .orange) }
        if t.contains("commute") || t.contains("train") { return ("tram.fill",           .blue)   }
        if t.contains("week") || t.contains("ahead")   { return ("calendar",            .indigo) }
        if t.contains("activit")                        { return ("figure.walk",         .green)  }
        if t.contains("tip")                            { return ("lightbulb.fill",      .yellow) }
        if t.contains("fire")                           { return ("flame.fill",          .red)    }
        if t.contains("rain") || t.contains("storm")   { return ("cloud.rain.fill",     .cyan)   }
        if t.contains("wind")                           { return ("wind",                .teal)   }
        return                                                   ("sparkles",            .purple)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 3)
                .fill(style.color)
                .frame(width: 4)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 8) {
                if !title.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: style.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(style.color)
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(style.color)
                    }
                }
                Text(content)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, 14)
            .padding(.vertical, 14)
            .padding(.trailing, 14)
        }
        .background(style.color.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Jev judgment confidence

/// One judged data point (a rating, a severity, a flag…) with the confidence Jev reported for it.
struct JevJudgmentRow: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    let valueColor: Color
    let confidence: Double
    let note: String?
}

struct JevJudgmentCard: View {
    let title: String
    let symbol: String
    let color: Color
    let rows: [JevJudgmentRow]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .frame(width: 4)
                .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(color)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(color)
                }

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Divider()
                        }
                        JevJudgmentRowView(row: row)
                    }
                }
            }
            .padding(.leading, 14)
            .padding(.vertical, 14)
            .padding(.trailing, 14)
        }
        .background(color.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct JevJudgmentRowView: View {
    let row: JevJudgmentRow

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.label)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Text(row.value)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(row.valueColor.opacity(0.18), in: Capsule())
                    .foregroundStyle(row.valueColor)
            }

            HStack(spacing: 6) {
                ProgressView(value: row.confidence)
                    .tint(row.valueColor)
                    .frame(maxWidth: 90)
                Text("\(Int((row.confidence * 100).rounded()))% confidence")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let note = row.note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
