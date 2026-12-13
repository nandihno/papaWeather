# papaWeather development

Use the container for Swift syntax checks. Build from standard input to avoid sending the workspace or local API keys as build context.

```sh
docker build -t papaweather-swift-checks - < Dockerfile
docker run --rm --network none -v "$PWD:/workspace:ro" papaweather-swift-checks
```

The iOS app and App Intents extension require Apple's SDKs. Build and run the `papaWeather` scheme in Xcode 27.1 or later for SwiftUI's arrangement and reserved-region APIs. The project targets iOS 27.0. To build without a specific simulator or signing credentials, run:

```sh
xcodebuild -project papaWeather/papaWeather.xcodeproj \
  -scheme papaWeather -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

When Docker is unavailable, use Xcode's Swift frontend for the syntax check.

```sh
find papaWeather/papaWeather papaWeatherIntents papaWeatherWidgets -name '*.swift' -print0 \
  | xargs -0 xcrun swiftc -frontend -parse
```

## Weather refresh

The iPhone app loads weather on first activation and refreshes on foreground return when
the last successful refresh is at least five minutes old. The toolbar and pull-to-refresh
can refresh sooner. A location change cancels the previous refresh and loads the new
selection immediately.

Station observations appear as soon as they arrive. The BOM location lookup runs
alongside the station query and supplies the hourly and daily forecasts. The Astro tab
loads sunrise and sunset data independently. Widgets and App Intents can still request
the complete weather bundle.

Filter debug logs for subsystem `org.nando.papaWeather` and category `WeatherRefresh`
to see elapsed times for device location, BOM lookup, observations, each forecast,
warnings, locality and astronomy. Return to the foreground after five minutes to
check automatic refresh. Switch locations while a refresh is running to check that
the new selection's readings replace the previous ones.

## Weather condition artwork

The app and Home Screen widgets share `papaWeather/papaWeather/UI/WeatherIcon.swift`
and `papaWeather/papaWeather/WeatherArt.xcassets`. Add new original-colour SVGs
to that catalogue and map BOM codes, station text and daily descriptions in
`WeatherIcon.artwork`. Check small hourly icons and large current conditions on
light, dark and tinted Home Screens. Lock Screen accessories and CarPlay still
use the model's SF Symbol names.
