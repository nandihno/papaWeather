import SwiftUI
import WidgetKit

struct WeatherIcon: View {
    let descriptor: String
    var isNight = false
    var rainChance: Int?
    let size: CGFloat

    var body: some View {
        let asset = Self.artwork(for: descriptor, isNight: isNight, rainChance: rainChance)
        Image("sky-\(asset)")
            .renderingMode(.original)
            .resizable()
            .widgetAccentedRenderingMode(.fullColor)
            .frame(width: size, height: size)
            .accessibilityLabel(Text(descriptor.replacingOccurrences(of: "_", with: " ")))
    }

    // Hourly BOM codes, station descriptions and daily forecast phrases share one palette.
    static func artwork(for descriptor: String, isNight: Bool, rainChance: Int?) -> String {
        let text = descriptor.lowercased().replacingOccurrences(of: "_", with: " ")
        let clear = isNight ? "moon" : "sun"
        let partly = isNight ? "partly-night" : "partly-day"
        let showers = isNight ? "showers-night" : "showers-day"

        if text.contains("storm") || text.contains("thunder") { return "storm" }
        if text.contains("snow") || text.contains("sleet") { return "snow" }
        if text.contains("frost") { return "frost" }
        if text.contains("rain") || text.contains("shower") {
            if text.contains("heavy") { return "downpour" }
            if text.contains("light shower") || text.contains("possible") { return showers }
            if text.contains("light rain") { return "drizzle" }
            return "rain"
        }
        if text.contains("drizzle") { return "drizzle" }
        if text.contains("dust") { return "dust" }
        if text.contains("fog") || text.contains("mist") { return "fog" }
        if text.contains("haz") || text.contains("smoke") { return isNight ? "fog" : "haze" }
        if text.contains("windy") { return "wind" }
        if text.contains("partly") || text.contains("mostly sunny") || text.contains("mostly clear") {
            return partly
        }
        if text.contains("cloud") || text.contains("overcast") { return "cloud" }
        if text.contains("sunny") || text.contains("clear") || text.contains("fine") { return clear }
        if let rainChance {
            if rainChance >= 70 { return "rain" }
            if rainChance >= 40 { return showers }
            return clear
        }
        return "cloud"
    }
}
