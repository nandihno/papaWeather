//
//  HourlyTabView.swift
//  papaWeather
//

import SwiftUI
import Charts

struct HourlyTabView: View {
    let hourly: HourlyForecastInfo?
    var todayForecast: DailyForecastDay? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var currentStatWidth = 146.0

    var body: some View {
        if let hourly {
            let chartHours = Array((([hourly.current].compactMap { $0 }) + hourly.hours).prefix(36))
            VStack(spacing: 16) {
                if let current = hourly.current {
                    currentConditionsCard(current)
                }
                if !hourly.hours.isEmpty {
                    hourlyScrollCard(hourly.hours)
                }
                if chartHours.contains(where: { $0.uvIndex != nil }) {
                    uvChartCard(chartHours)
                }
                if chartHours.contains(where: { $0.dewPoint != nil }) {
                    comfortChartCard(chartHours)
                }
                if chartHours.contains(where: { $0.cloudCoverPercent != nil }) {
                    cloudCoverChartCard(chartHours)
                }
                if !hourly.hours.isEmpty {
                    windScrollCard(hourly.hours)
                }
                if !hourly.hours.isEmpty {
                    feelsLikeScrollCard(hourly.hours)
                }
            }
        } else {
            emptyState
        }
    }

    // MARK: - Current conditions card

    private func currentConditionsCard(_ hour: HourlyForecastHour) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 14) {
                Label("Current Conditions", systemImage: "clock.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text("\(hour.temp)")
                                .font(.system(size: 52, weight: .thin))
                            Text("°C")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                        Text("Feels like \(hour.feelsLike)°")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    WeatherIcon(descriptor: hour.iconDescriptor, isNight: hour.isNight, size: 60)
                }

                Divider()

                LazyVGrid(columns: [GridItem(.adaptive(minimum: currentStatWidth), spacing: 10)], spacing: 10) {
                    statCell(icon: "drop.fill",      color: .blue,   label: "Rain Chance",  value: "\(hour.rainChance)%")
                    statCell(icon: "humidity.fill",  color: .teal,   label: "Humidity",     value: "\(hour.relativeHumidity)%")
                    statCell(icon: "wind",           color: .gray,   label: "Wind",         value: "\(hour.windDirection) \(hour.windSpeedKmh) km/h")
                    statCell(icon: "tornado",        color: .secondary, label: "Gusts",     value: "\(hour.gustSpeedKmh) km/h")
                }

                if let banner = sunProtectionSummary(currentHour: hour) {
                    sunProtectionBanner(windowText: banner.window, uvBadge: banner.badge, color: banner.color)
                }
            }
        }
    }

    private func sunProtectionBanner(windowText: String, uvBadge: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.trianglebadge.exclamationmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sun Protection")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(windowText)
                    .font(.subheadline.weight(.semibold))
            }
            Spacer()
            Text(uvBadge)
                .font(.caption.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.16))
                .foregroundStyle(color)
                .clipShape(Capsule())
        }
        .padding(10)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func sunProtectionSummary(currentHour: HourlyForecastHour) -> (window: String, badge: String, color: Color)? {
        let peakIndex = todayForecast?.uvMaxIndex
        let peakCategory = todayForecast?.uvCategory
        let currentUV = currentHour.uvIndex
        guard todayForecast?.uvPeriodStart != nil || currentUV != nil else { return nil }

        let window: String
        if let start = todayForecast?.uvPeriodStart, let end = todayForecast?.uvPeriodEnd {
            window = "\(Self.shortTimeText(start)) – \(Self.shortTimeText(end))"
        } else if let uv = currentUV, uv >= 3 {
            window = "UV \(Int(uv.rounded())) right now — protect skin"
        } else {
            window = "Low UV right now"
        }

        let displayIndex = peakIndex ?? currentUV.map { Int($0.rounded()) } ?? 0
        let displayCategory = peakCategory ?? currentHour.uvCategory ?? "Low"
        let badge = "UV \(displayIndex) · \(displayCategory)"
        let color = uvColor(for: Double(displayIndex))
        return (window, badge, color)
    }

    private func statCell(icon: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Hourly scroll card (tap to expand)

    @State private var selectedHourId: UUID?

    private func hourlyScrollCard(_ hours: [HourlyForecastHour]) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Hourly Overview", systemImage: "clock.arrow.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Label("Tap for details", systemImage: "hand.tap")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Divider()

                let allMin = hours.map(\.temp).min() ?? 0
                let allMax = hours.map(\.temp).max() ?? 40
                let groups = groupByDay(hours)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(groups, id: \.label) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 6)

                                HStack(alignment: .top, spacing: 2) {
                                    ForEach(group.hours) { hour in
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) {
                                                selectedHourId = selectedHourId == hour.id ? nil : hour.id
                                            }
                                        } label: {
                                            HourColumn(
                                                hour: hour,
                                                allMin: allMin,
                                                allMax: allMax,
                                                isSelected: selectedHourId == hour.id
                                            )
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityAddTraits(selectedHourId == hour.id ? .isSelected : [])
                                    }
                                }
                            }

                            if group.label != groups.last?.label {
                                Divider()
                                    .frame(height: 90)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 20)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }

                if let id = selectedHourId, let hour = hours.first(where: { $0.id == id }) {
                    Divider()
                    HourSelectedDetail(hour: hour)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    // MARK: - UV & Sun Protection chart card

    private func uvChartCard(_ hours: [HourlyForecastHour]) -> some View {
        let points = hours.compactMap { h -> (date: Date, uv: Double)? in
            guard let uv = h.uvIndex else { return nil }
            return (h.rawDate, uv)
        }
        let maxUV = max(points.map(\.uv).max() ?? 3, 4)
        let peakUV = points.map(\.uv).max() ?? 0
        let currentUV = points.first?.uv ?? 0

        return CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("UV & Sun Protection", systemImage: "sun.max.trianglebadge.exclamationmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Now \(String(format: "%.0f", currentUV)) · Peak \(String(format: "%.0f", peakUV))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(uvColor(for: peakUV))
                }

                if let start = todayForecast?.uvPeriodStart, let end = todayForecast?.uvPeriodEnd {
                    Text("Sun protection window: \(Self.shortTimeText(start)) – \(Self.shortTimeText(end))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Chart {
                    ForEach(points, id: \.date) { point in
                        AreaMark(
                            x: .value("Time", point.date),
                            y: .value("UV", point.uv)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [uvColor(for: peakUV).opacity(0.32), uvColor(for: peakUV).opacity(0.03)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.date),
                            y: .value("UV", point.uv)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(uvColor(for: peakUV))
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }

                    RuleMark(y: .value("Protect", 3))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.orange.opacity(0.6))
                        .annotation(position: .top, alignment: .leading) {
                            Text("UV 3+ Protect")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                }
                .chartYScale(domain: 0...max(ceil(maxUV + 1), 6))
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 3, 6, 11]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)").font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 120)
            }
        }
    }

    // MARK: - Mugginess & Comfort chart card

    private func comfortChartCard(_ hours: [HourlyForecastHour]) -> some View {
        let points = hours.compactMap { h -> (date: Date, dewPoint: Double, comfort: String)? in
            guard let dp = h.dewPoint, let comfort = h.comfortLevel else { return nil }
            return (h.rawDate, dp, comfort)
        }
        let minDP = floor((points.map(\.dewPoint).min() ?? 5) - 2)
        let maxDP = ceil((points.map(\.dewPoint).max() ?? 20) + 2)
        let currentPoint = points.first
        let accent = comfortColor(forDewPoint: currentPoint?.dewPoint ?? 14)

        return CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Mugginess & Comfort", systemImage: "drop.degreesign")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let currentPoint {
                        Text("\(currentPoint.comfort) · \(Int(currentPoint.dewPoint.rounded()))°C dew pt")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                    }
                }

                Divider()

                Chart {
                    ForEach(points, id: \.date) { point in
                        AreaMark(
                            x: .value("Time", point.date),
                            yStart: .value("Min", minDP),
                            yEnd: .value("Dew Point", point.dewPoint)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [accent.opacity(0.28), accent.opacity(0.03)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.date),
                            y: .value("Dew Point", point.dewPoint)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(accent)
                        .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }

                    if minDP < 14 && maxDP > 14 {
                        RuleMark(y: .value("Comfy", 14))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(.teal.opacity(0.45))
                            .annotation(position: .top, alignment: .leading) {
                                Text("14° Comfy").font(.caption2).foregroundStyle(.teal)
                            }
                    }
                    if minDP < 17 && maxDP > 17 {
                        RuleMark(y: .value("Humid", 17))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(.orange.opacity(0.5))
                            .annotation(position: .top, alignment: .leading) {
                                Text("17° Humid").font(.caption2).foregroundStyle(.orange)
                            }
                    }
                    if minDP < 20 && maxDP > 20 {
                        RuleMark(y: .value("Muggy", 20))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .foregroundStyle(.red.opacity(0.55))
                            .annotation(position: .top, alignment: .leading) {
                                Text("20° Muggy").font(.caption2).foregroundStyle(.red)
                            }
                    }
                }
                .chartYScale(domain: minDP...maxDP)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v.rounded()))°").font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 120)

                Text("Dew point: <14° Crisp · 14–16° Comfy · 17–19° Humid · 20°+ Muggy")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Cloud Cover chart card

    private func cloudCoverChartCard(_ hours: [HourlyForecastHour]) -> some View {
        let points = hours.compactMap { h -> (date: Date, cloud: Int)? in
            guard let cloud = h.cloudCoverPercent else { return nil }
            return (h.rawDate, cloud)
        }
        let currentCloud = points.first?.cloud

        return CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Cloud Cover", systemImage: "cloud.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let currentCloud {
                        Text("\(currentCloud)% now")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                Chart {
                    ForEach(points, id: \.date) { point in
                        AreaMark(
                            x: .value("Time", point.date),
                            y: .value("Cloud", point.cloud)
                        )
                        .interpolationMethod(.stepCenter)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color.indigo.opacity(0.28), Color.indigo.opacity(0.04)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        LineMark(
                            x: .value("Time", point.date),
                            y: .value("Cloud", point.cloud)
                        )
                        .interpolationMethod(.stepCenter)
                        .foregroundStyle(.indigo)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
                            .font(.caption2)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 50, 100]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)%").font(.caption2)
                            }
                        }
                    }
                }
                .frame(height: 110)
            }
        }
    }

    private func uvColor(for uv: Double) -> Color {
        switch uv {
        case ..<3:   return .green
        case ..<6:   return .yellow
        case ..<8:   return .orange
        case ..<11:  return .red
        default:     return .purple
        }
    }

    private func comfortColor(forDewPoint dp: Double) -> Color {
        switch dp {
        case ..<14:   return .teal
        case 14..<17: return .green
        case 17..<20: return .orange
        default:      return .red
        }
    }

    private static func shortTimeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mma"
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f.string(from: date)
    }

    // MARK: - Wind speed scroll card

    private func windScrollCard(_ hours: [HourlyForecastHour]) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Label("Hourly Wind", systemImage: "wind")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Divider()

                let maxWind = max(hours.map(\.gustSpeedKmh).max() ?? 1, 1)
                let groups = groupByDay(hours)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(groups, id: \.label) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 6)

                                HStack(alignment: .top, spacing: 2) {
                                    ForEach(group.hours) { hour in
                                        WindColumn(hour: hour, maxWind: maxWind)
                                    }
                                }
                            }

                            if group.label != groups.last?.label {
                                Divider()
                                    .frame(height: 90)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 20)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    // MARK: - Feels Like scroll card

    private func feelsLikeScrollCard(_ hours: [HourlyForecastHour]) -> some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                Label("Feels Like", systemImage: "thermometer.medium")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                Divider()

                let allMin = min(hours.map(\.feelsLike).min() ?? 0, hours.map(\.temp).min() ?? 0)
                let allMax = max(hours.map(\.feelsLike).max() ?? 40, hours.map(\.temp).max() ?? 40)
                let groups = groupByDay(hours)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(groups, id: \.label) { group in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(group.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 6)

                                HStack(alignment: .top, spacing: 2) {
                                    ForEach(group.hours) { hour in
                                        FeelsLikeColumn(hour: hour, allMin: allMin, allMax: allMax)
                                    }
                                }
                            }

                            if group.label != groups.last?.label {
                                Divider()
                                    .frame(height: 90)
                                    .padding(.horizontal, 4)
                                    .padding(.top, 20)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.badge.xmark")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No hourly forecast available")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    // MARK: - Day grouping

    private struct DayGroup {
        let label: String
        let hours: [HourlyForecastHour]
    }

    private func groupByDay(_ hours: [HourlyForecastHour]) -> [DayGroup] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var result: [DayGroup] = []
        var seen: [Date: [HourlyForecastHour]] = [:]
        var order: [Date] = []

        for hour in hours {
            let day = cal.startOfDay(for: hour.rawDate)
            if seen[day] == nil {
                seen[day] = []
                order.append(day)
            }
            seen[day]!.append(hour)
        }

        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "EEEE, d MMM"

        for day in order {
            let label: String
            if cal.isDate(day, inSameDayAs: today) {
                label = "Today"
            } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: today),
                      cal.isDate(day, inSameDayAs: tomorrow) {
                label = "Tomorrow"
            } else {
                label = dayFmt.string(from: day)
            }
            result.append(DayGroup(label: label, hours: seen[day]!))
        }
        return result
    }
}

// MARK: - Hour column

private struct HourColumn: View {
    let hour: HourlyForecastHour
    let allMin: Int
    let allMax: Int
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 5) {
            Text(hour.time)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)

            WeatherIcon(descriptor: hour.iconDescriptor, isNight: hour.isNight, size: 24)

            Group {
                if hour.rainChance > 10 {
                    Text("\(hour.rainChance)%").foregroundStyle(.blue)
                } else {
                    Text(" ")
                }
            }
            .font(.caption)

            HourTempDot(temp: hour.temp, allMin: allMin, allMax: allMax)
                .frame(width: 8, height: 44)

            Text("\(hour.temp)°")
                .font(.caption.weight(.semibold))

            Image(systemName: isSelected ? "chevron.up" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minWidth: 46)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        )
    }
}

// MARK: - Temperature position dot

private struct HourTempDot: View {
    let temp: Int
    let allMin: Int
    let allMax: Int

    var body: some View {
        GeometryReader { geo in
            let range = max(Double(allMax - allMin), 1)
            let normalized = Double(temp - allMin) / range  // 0 = coldest, 1 = warmest
            let h = geo.size.height
            let dotSize: CGFloat = 8
            let dotY = max(0, min(h * (1.0 - normalized) - dotSize / 2, h - dotSize))

            ZStack(alignment: .top) {
                // Gradient track: orange at top (hot), blue at bottom (cold)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.orange, .yellow, .cyan, .blue],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .opacity(0.25)

                // Dot indicating this hour's temperature
                Circle()
                    .fill(
                        LinearGradient(
                            colors: normalized > 0.5 ? [.orange, .yellow] : [.cyan, .blue],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: dotSize, height: dotSize)
                    .offset(y: dotY)
            }
        }
    }
}

// MARK: - Expanded hour detail

private struct HourSelectedDetail: View {
    let hour: HourlyForecastHour

    private let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "h:mm a, EEEE d MMM"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(dateFmt.string(from: hour.rawDate))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(hour.temp)°C")
                    .font(.subheadline.weight(.semibold))
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                detailPill(symbol: "thermometer.medium",  color: .orange, label: "Feels like",  value: "\(hour.feelsLike)°C")
                detailPill(symbol: "drop.fill",           color: .blue,   label: "Rain chance", value: "\(hour.rainChance)%")
                detailPill(symbol: "wind",                color: .teal,   label: "Wind",        value: "\(hour.windDirection) \(hour.windSpeedKmh) km/h")
                detailPill(symbol: "tornado",             color: .gray,   label: "Gusts",       value: "\(hour.gustSpeedKmh) km/h")
                detailPill(symbol: "humidity.fill",       color: .cyan,   label: "Humidity",    value: "\(hour.relativeHumidity)%")
                if let uv = hour.uvIndex, let uvCat = hour.uvCategory {
                    detailPill(symbol: "sun.max.fill", color: .yellow, label: "UV Index", value: "\(Int(uv.rounded())) · \(uvCat)")
                }
                if let dp = hour.dewPoint, let comfort = hour.comfortLevel {
                    detailPill(symbol: "drop.degreesign", color: .mint, label: "Dew point", value: "\(Int(dp.rounded()))°C · \(comfort)")
                }
                if let cloud = hour.cloudCoverPercent {
                    detailPill(symbol: "cloud.fill", color: .indigo, label: "Cloud cover", value: "\(cloud)%")
                }
            }
        }
    }

    private func detailPill(symbol: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(color)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Wind column

private struct WindColumn: View {
    let hour: HourlyForecastHour
    let maxWind: Int

    var body: some View {
        VStack(spacing: 5) {
            Text(hour.time)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Image(systemName: "arrow.up")
                .font(.system(size: 11, weight: .bold))
                .rotationEffect(.degrees(directionDegrees(hour.windDirection)))
                .foregroundStyle(.teal)
                .frame(height: 16)

            WindBar(windSpeed: hour.windSpeedKmh, gustSpeed: hour.gustSpeedKmh, maxWind: maxWind)
                .frame(width: 8, height: 44)

            Text("\(hour.windSpeedKmh)")
                .font(.caption.weight(.semibold))

            Text("km/h")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 46)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
    }

    // Arrow points toward the direction the wind comes FROM (meteorological convention)
    private func directionDegrees(_ dir: String) -> Double {
        switch dir.uppercased() {
        case "N":   return 0
        case "NNE": return 22.5
        case "NE":  return 45
        case "ENE": return 67.5
        case "E":   return 90
        case "ESE": return 112.5
        case "SE":  return 135
        case "SSE": return 157.5
        case "S":   return 180
        case "SSW": return 202.5
        case "SW":  return 225
        case "WSW": return 247.5
        case "W":   return 270
        case "WNW": return 292.5
        case "NW":  return 315
        case "NNW": return 337.5
        default:    return 0
        }
    }
}

// MARK: - Wind bar

private struct WindBar: View {
    let windSpeed: Int
    let gustSpeed: Int
    let maxWind: Int

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let windH = max(4, h * Double(windSpeed) / Double(max(maxWind, 1)))
            let gustH = max(4, h * Double(gustSpeed) / Double(max(maxWind, 1)))

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(windColor(for: gustSpeed).opacity(0.20))
                    .frame(height: gustH)

                Capsule()
                    .fill(LinearGradient(
                        colors: windGradient(for: windSpeed),
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(height: windH)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func windColor(for speed: Int) -> Color {
        switch speed {
        case 0..<20:  return .teal
        case 20..<40: return .yellow
        case 40..<60: return .orange
        default:      return .red
        }
    }

    private func windGradient(for speed: Int) -> [Color] {
        switch speed {
        case 0..<20:  return [.cyan, .teal]
        case 20..<40: return [.yellow, .orange]
        case 40..<60: return [.orange, .red]
        default:      return [.red, .pink]
        }
    }
}

// MARK: - Feels like column

private struct FeelsLikeColumn: View {
    let hour: HourlyForecastHour
    let allMin: Int
    let allMax: Int

    var body: some View {
        VStack(spacing: 5) {
            Text(hour.time)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Text("\(hour.temp)°")
                .font(.caption)
                .foregroundStyle(.tertiary)

            FeelsLikeDot(feelsLike: hour.feelsLike, temp: hour.temp, allMin: allMin, allMax: allMax)
                .frame(width: 8, height: 44)

            Text("\(hour.feelsLike)°")
                .font(.caption.weight(.semibold))

            Text("feels")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
        }
        .frame(minWidth: 46)
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
    }
}

// MARK: - Feels like dot

private struct FeelsLikeDot: View {
    let feelsLike: Int
    let temp: Int
    let allMin: Int
    let allMax: Int

    var body: some View {
        GeometryReader { geo in
            let range = max(Double(allMax - allMin), 1)
            let normalizedFL = Double(feelsLike - allMin) / range
            let normalizedT  = Double(temp - allMin) / range
            let h = geo.size.height
            let dotSize: CGFloat = 8
            let smallDot: CGFloat = 5

            let flY  = max(0, min(h * (1.0 - normalizedFL) - dotSize / 2, h - dotSize))
            let tmpY = max(0, min(h * (1.0 - normalizedT)  - smallDot / 2, h - smallDot))

            ZStack(alignment: .top) {
                Capsule()
                    .fill(LinearGradient(
                        colors: [.purple, .indigo, .blue],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .opacity(0.20)

                // Actual temp dot (small, neutral)
                Circle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: smallDot, height: smallDot)
                    .offset(x: 1.5, y: tmpY)

                // Feels-like dot (prominent, purple/indigo)
                Circle()
                    .fill(LinearGradient(
                        colors: normalizedFL > 0.5 ? [.orange, .pink] : [.purple, .indigo],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
                    .frame(width: dotSize, height: dotSize)
                    .offset(y: flY)
            }
        }
    }
}
