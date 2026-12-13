//
//  ForecastCard.swift
//  papaWeather
//

import SwiftUI
import Charts

struct ForecastCard: View {
    let forecast: DailyForecastInfo?
    let debugSummary: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedDayId: String?

    private var days: [DailyForecastDay] { forecast.map { Array($0.days.prefix(7)) } ?? [] }
    private var weekMin: Int { days.compactMap(\.tempMin).min() ?? 0 }
    private var weekMax: Int { days.compactMap(\.tempMax).max() ?? 40 }

    var body: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("7-Day Forecast", systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Label("Tap for details", systemImage: "hand.tap")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                if let forecast {
                    Text(forecast.locationName)
                        .font(.body.weight(.medium))

                    Divider()

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 2) {
                            ForEach(days) { day in
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(duration: 0.25)) {
                                        selectedDayId = selectedDayId == day.id ? nil : day.id
                                    }
                                } label: {
                                    ForecastDayColumn(
                                        day: day,
                                        weekMin: weekMin,
                                        weekMax: weekMax,
                                        isSelected: selectedDayId == day.id
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selectedDayId == day.id ? .isSelected : [])
                            }
                        }
                        .padding(.horizontal, 2)
                    }

                    if days.contains(where: { $0.rainChancePercent != nil }) {
                        Divider()
                        rainChanceChart
                        if !heavyRainDays.isEmpty {
                            heavyRainCallout
                        }
                    }

                    if let id = selectedDayId, let day = days.first(where: { $0.id == id }) {
                        Divider()
                        ForecastSelectedDayDetail(day: day)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                } else {
                    Text(debugSummary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                DisclosureGroup("Debug summary") {
                    Text(debugSummary)
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(.top, 6)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var rainChanceChart: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Rain chance (%)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)

            Chart {
                ForEach(days) { day in
                    BarMark(
                        x: .value("Day", shortDayLabel(day.date)),
                        y: .value("Chance", day.rainChancePercent ?? 0)
                    )
                    .foregroundStyle(rainBarColor(for: day.rainChancePercent ?? 0))
                    .cornerRadius(4)
                }
                RuleMark(y: .value("50%", 50))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(.blue.opacity(0.4))
                    .annotation(position: .leading) {
                        Text("50").font(.caption).foregroundStyle(.blue.opacity(0.4))
                    }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0, 50, 100]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let v = value.as(Int.self) { Text("\(v)%").font(.caption) }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { _ in AxisValueLabel().font(.caption) }
            }
            .frame(height: 80)
        }
    }

    private var heavyRainDays: [(day: DailyForecastDay, p10: Int, p25: Int)] {
        days.compactMap { day in
            let p10 = day.rain10mmChancePercent ?? 0
            let p25 = day.rain25mmChancePercent ?? 0
            guard p10 >= 10 || p25 >= 10 else { return nil }
            return (day, p10, p25)
        }
    }

    private var heavyRainCallout: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Heavy rain risk", systemImage: "cloud.heavyrain.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)

            ForEach(heavyRainDays, id: \.day.id) { item in
                HStack(spacing: 6) {
                    Text(shortDayLabel(item.day.date))
                        .font(.caption.weight(.semibold))
                        .frame(width: 34, alignment: .leading)
                    if item.p10 > 0 {
                        Text("10mm+: \(item.p10)%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if item.p25 > 0 {
                        Text("· 25mm+: \(item.p25)%")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.blue.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func rainBarColor(for chance: Int) -> LinearGradient {
        let opacity = 0.3 + 0.7 * Double(chance) / 100
        return LinearGradient(colors: [.blue.opacity(opacity), .blue.opacity(opacity * 0.6)],
                              startPoint: .top, endPoint: .bottom)
    }

    private func shortDayLabel(_ isoDate: String) -> String {
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.dateFormat = "yyyy-MM-dd"
        let outFmt = DateFormatter()
        outFmt.dateFormat = "EEE"
        if let d = inFmt.date(from: isoDate) { return outFmt.string(from: d) }
        return String(isoDate.prefix(3))
    }
}

// MARK: - Forecast Day Column

private struct ForecastDayColumn: View {
    let day: DailyForecastDay
    let weekMin: Int
    let weekMax: Int
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 5) {
            Text(shortDayName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)

            WeatherIcon(
                descriptor: day.shortText ?? "",
                rainChance: day.rainChancePercent,
                size: 24
            )

            Group {
                if let rain = day.rainChancePercent, rain > 10 {
                    Text("\(rain)%").foregroundStyle(.blue)
                } else {
                    Text(" ")
                }
            }
            .font(.caption)

            TempRangeBar(tempMin: day.tempMin, tempMax: day.tempMax,
                         weekMin: weekMin, weekMax: weekMax)
                .frame(width: 6, height: 44)

            VStack(spacing: 1) {
                Text(day.tempMax.map { "\($0)°" } ?? "--")
                    .font(.caption.weight(.semibold))
                Text(day.tempMin.map { "\($0)°" } ?? "--")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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

    private var shortDayName: String {
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.dateFormat = "yyyy-MM-dd"
        let outFmt = DateFormatter()
        outFmt.dateFormat = "EEE"
        if let d = inFmt.date(from: day.date) { return outFmt.string(from: d) }
        return day.date
    }
}

// MARK: - Vertical temperature range bar

private struct TempRangeBar: View {
    let tempMin: Int?
    let tempMax: Int?
    let weekMin: Int
    let weekMax: Int

    var body: some View {
        GeometryReader { geo in
            let range  = max(Double(weekMax - weekMin), 1)
            let lo     = Double((tempMin ?? weekMin) - weekMin) / range
            let hi     = Double((tempMax ?? weekMax) - weekMin) / range
            let h      = geo.size.height
            let topGap = h * (1.0 - hi)
            let barH   = max(h * (hi - lo), 4.0)

            ZStack(alignment: .top) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [.orange, .blue],
                                        startPoint: .top, endPoint: .bottom))
                    .frame(height: barH)
                    .offset(y: topGap)
            }
        }
    }
}

// MARK: - Expanded day detail

private struct ForecastSelectedDayDetail: View {
    let day: DailyForecastDay

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(formattedDay(day.date)).font(.subheadline.weight(.semibold))
                Spacer()
                Text(temperatureText).font(.subheadline.weight(.semibold))
            }

            if let text = day.shortText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                Text(text).font(.caption).foregroundStyle(.primary)
            }

            HStack(spacing: 10) {
                StatPill(label: "Rain", value: rainText, symbol: "cloud.rain.fill")
                if let uv = day.uvCategory?.trimmingCharacters(in: .whitespacesAndNewlines), !uv.isEmpty {
                    let uvValue = day.uvMaxIndex.map { "\($0) (\(uv))" } ?? uv
                    StatPill(label: "UV", value: uvValue, symbol: "sun.max.fill")
                }
                if let fire = day.fireDanger?.trimmingCharacters(in: .whitespacesAndNewlines), !fire.isEmpty {
                    StatPill(label: "Fire", value: fire, symbol: "flame.fill")
                }
            }

            if let heavyRainText {
                StatPill(label: "Heavy rain", value: heavyRainText, symbol: "cloud.heavyrain.fill")
            }

            if let start = day.uvPeriodStart, let end = day.uvPeriodEnd {
                StatPill(
                    label: "Sun protection",
                    value: "\(Self.shortTimeText(start)) – \(Self.shortTimeText(end))",
                    symbol: "sun.max.trianglebadge.exclamationmark"
                )
            }

            if let detail = day.extendedText?.trimmingCharacters(in: .whitespacesAndNewlines), !detail.isEmpty {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var temperatureText: String {
        switch (day.tempMin, day.tempMax) {
        case let (min?, max?): return "\(min)-\(max)°C"
        case let (nil, max?): return "max \(max)°C"
        case let (min?, nil): return "min \(min)°C"
        case (nil, nil): return "n/a"
        }
    }

    private var rainText: String {
        let chance = day.rainChancePercent.map { "\($0)%" } ?? "n/a"
        let base: String
        if let min = day.rainAmountMinMm {
            if let max = day.rainAmountMaxMm, max > 0 {
                base = "\(chance) (\(min)-\(max)mm)"
            } else if min > 0 {
                base = "\(chance) (\(min)mm)"
            } else {
                base = chance
            }
        } else {
            base = chance
        }
        if let rest = day.rainRestOfDayPercent, rest != day.rainChancePercent {
            return "\(base) · Rest of day \(rest)%"
        }
        return base
    }

    private var heavyRainText: String? {
        let p10 = day.rain10mmChancePercent ?? 0
        let p25 = day.rain25mmChancePercent ?? 0
        guard p10 > 0 || p25 > 0 else { return nil }
        var parts: [String] = []
        if p10 > 0 { parts.append("10mm+ \(p10)%") }
        if p25 > 0 { parts.append("25mm+ \(p25)%") }
        return parts.joined(separator: " · ")
    }

    private static func shortTimeText(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mma"
        f.amSymbol = "am"
        f.pmSymbol = "pm"
        return f.string(from: date)
    }

    private func formattedDay(_ isoDate: String) -> String {
        let inFmt = DateFormatter()
        inFmt.calendar = Calendar(identifier: .gregorian)
        inFmt.locale = Locale(identifier: "en_US_POSIX")
        inFmt.dateFormat = "yyyy-MM-dd"
        let outFmt = DateFormatter()
        outFmt.calendar = Calendar.current
        outFmt.locale = Locale.current
        outFmt.dateFormat = "EEEE d MMM"
        if let d = inFmt.date(from: isoDate) { return outFmt.string(from: d) }
        return isoDate
    }

}

private struct StatPill: View {
    let label: String
    let value: String
    let symbol: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text("\(label): \(value)")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
