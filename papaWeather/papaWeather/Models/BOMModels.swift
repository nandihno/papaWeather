//
//  BOMModels.swift
//  papaWeather
//
//  Decodable structs that mirror the Bureau of Meteorology JSON structure.
//

import Foundation

// MARK: - Top-level

struct BOMResponse: Decodable {
    let observations: BOMObservations
}

struct BOMObservations: Decodable {
    let header: [BOMHeader]
    let data: [BOMDataPoint]
}

// MARK: - Header

struct BOMHeader: Decodable {
    let name: String?
    let state: String?
}

// MARK: - Data point  (one observation per 30-min interval)

struct BOMDataPoint: Decodable {
    let sortOrder: Int
    let localDateTime: String
    let apparentT: Double?
    let airTemp: Double?
    let pressMsl: Double?
    let relHum: Int?
    let cloud: String?
    let windDir: String?
    let windSpdKmh: Int?

    enum CodingKeys: String, CodingKey {
        case sortOrder    = "sort_order"
        case localDateTime = "local_date_time"
        case apparentT    = "apparent_t"
        case airTemp      = "air_temp"
        case pressMsl     = "press_msl"
        case relHum       = "rel_hum"
        case cloud
        case windDir      = "wind_dir"
        case windSpdKmh   = "wind_spd_kmh"
    }
}

// MARK: - Place autocomplete

struct BOMPlaceAutocompleteResponse: Decodable {
    let candidates: [BOMPlaceCandidate]
}

struct BOMPlaceCandidate: Decodable {
    let id: String?
    let name: String
    let state: String?
    let timezone: String?
    let coordinate: BOMCoordinate?
    let gridcells: BOMGridcells?
}

struct BOMCoordinate: Decodable {
    let latitude: Double
    let longitude: Double
}

struct BOMGridcells: Decodable {
    let forecast: BOMForecastGridcell?
}

struct BOMForecastGridcell: Decodable {
    let x: Int
    let y: Int
}

struct BOMResolvedPlace {
    let id: String
    let name: String
    let gridX: Int
    let gridY: Int
    let timezone: String
}

// MARK: - Forecast shared metadata

struct BOMForecastMeta: Decodable {
    let localTimezone: String?

    enum CodingKeys: String, CodingKey {
        case localTimezone = "local_timezone"
    }
}

struct BOMForecastWeather: Decodable {
    let iconCode: Int?

    enum CodingKeys: String, CodingKey {
        case iconCode = "icon_code"
    }
}

// MARK: - Daily forecast

struct BOMDailyForecastResponse: Decodable {
    let meta: BOMForecastMeta?
    let fcst: BOMDailyForecastContainer
}

struct BOMDailyForecastContainer: Decodable {
    let daily: [BOMDailyForecastDay]
}

struct BOMDailyForecastDay: Decodable {
    let dateUtc: String
    let atm: BOMDailyAtm?
    let astro: BOMDailyAstro?

    enum CodingKeys: String, CodingKey {
        case dateUtc = "date_utc"
        case atm
        case astro
    }
}

struct BOMDailyAtm: Decodable {
    let surfAir: BOMDailySurfAir?

    enum CodingKeys: String, CodingKey {
        case surfAir = "surf_air"
    }
}

struct BOMDailySurfAir: Decodable {
    let tempMaxCel: Double?
    let tempMinCel: Double?
    let precip: BOMDailyPrecip?
    let weather: BOMForecastWeather?
    let radiation: BOMDailyRadiation?

    enum CodingKeys: String, CodingKey {
        case tempMaxCel = "temp_max_cel"
        case tempMinCel = "temp_min_cel"
        case precip
        case weather
        case radiation
    }
}

struct BOMDailyPrecip: Decodable {
    let anyProbabilityPercent: Double?
    let anyRestOfDayProbabilityPercent: Double?
    let prob10mmPercent: Double?
    let prob25mmPercent: Double?
    let exceeding10PercentChanceTotalMm: Double?
    let exceeding25PercentChanceTotalMm: Double?
    let exceeding50PercentChanceTotalMm: Double?

    enum CodingKeys: String, CodingKey {
        case anyProbabilityPercent           = "any_probability_percent"
        case anyRestOfDayProbabilityPercent  = "any_restofday_probability_percent"
        case prob10mmPercent                 = "10mm_probability_percent"
        case prob25mmPercent                 = "25mm_probability_percent"
        case exceeding10PercentChanceTotalMm = "exceeding_10percentchance_total_mm"
        case exceeding25PercentChanceTotalMm = "exceeding_25percentchance_total_mm"
        case exceeding50PercentChanceTotalMm = "exceeding_50percentchance_total_mm"
    }
}

struct BOMDailyRadiation: Decodable {
    let uvClearSkyMaxCode: Double?
    let uvPeriodStart: String?
    let uvPeriodEnd: String?

    enum CodingKeys: String, CodingKey {
        case uvClearSkyMaxCode = "uv_clear_sky_max_code"
        case uvPeriodStart     = "uv_period_start"
        case uvPeriodEnd       = "uv_period_end"
    }
}

struct BOMDailyAstro: Decodable {
    let sunriseUtc: String?
    let sunsetUtc: String?

    enum CodingKeys: String, CodingKey {
        case sunriseUtc = "sunrise_utc"
        case sunsetUtc  = "sunset_utc"
    }
}

// MARK: - 1-Hourly forecast

struct BOM1HourlyForecastResponse: Decodable {
    let meta: BOMForecastMeta?
    let fcst: [BOM1HourlyDayBlock]
}

struct BOM1HourlyDayBlock: Decodable {
    let dateUtc: String?
    let hourly: [BOM1HourlyPoint]?

    enum CodingKeys: String, CodingKey {
        case dateUtc = "date_utc"
        case hourly  = "1hourly"
    }
}

struct BOM1HourlyPoint: Decodable {
    let timeUtc: String
    let atm: BOM1HourlyAtm?

    enum CodingKeys: String, CodingKey {
        case timeUtc = "time_utc"
        case atm
    }
}

struct BOM1HourlyAtm: Decodable {
    let surfAir: BOM1HourlySurfAir?

    enum CodingKeys: String, CodingKey {
        case surfAir = "surf_air"
    }
}

struct BOM1HourlySurfAir: Decodable {
    let tempCel: Double?
    let tempApparentCel: Double?
    let tempDewPtCel: Double?
    let humRelativePercent: Double?
    let wind: BOM1HourlyWind?
    let radiation: BOM1HourlyRadiation?

    enum CodingKeys: String, CodingKey {
        case tempCel            = "temp_cel"
        case tempApparentCel    = "temp_apparent_cel"
        case tempDewPtCel       = "temp_dew_pt_cel"
        case humRelativePercent = "hum_relative_percent"
        case wind
        case radiation
    }
}

struct BOM1HourlyWind: Decodable {
    let dirn10mDegT: Double?
    let speed10mAvgMps: Double?
    let gustSpeed10mMaxMps: Double?

    enum CodingKeys: String, CodingKey {
        case dirn10mDegT        = "dirn_10m_deg_t"
        case speed10mAvgMps     = "speed_10m_avg_mps"
        case gustSpeed10mMaxMps = "gust_speed_10m_max_mps"
    }
}

struct BOM1HourlyRadiation: Decodable {
    let uvClearSkyCode: Double?

    enum CodingKeys: String, CodingKey {
        case uvClearSkyCode = "uv_clear_sky_code"
    }
}

// MARK: - 3-Hourly forecast

struct BOM3HourlyForecastResponse: Decodable {
    let meta: BOMForecastMeta?
    let fcst: [BOM3HourlyDayBlock]
}

struct BOM3HourlyDayBlock: Decodable {
    let dateUtc: String?
    let threeHourly: [BOM3HourlyPoint]?

    enum CodingKeys: String, CodingKey {
        case dateUtc     = "date_utc"
        case threeHourly = "3hourly"
    }
}

struct BOM3HourlyPoint: Decodable {
    let startTimeUtc: String
    let endTimeUtc: String
    let atm: BOM3HourlyAtm?

    enum CodingKeys: String, CodingKey {
        case startTimeUtc = "start_time_utc"
        case endTimeUtc   = "end_time_utc"
        case atm
    }
}

struct BOM3HourlyAtm: Decodable {
    let surfAir: BOM3HourlySurfAir?

    enum CodingKeys: String, CodingKey {
        case surfAir = "surf_air"
    }
}

struct BOM3HourlySurfAir: Decodable {
    let precip: BOM3HourlyPrecip?
    let weather: BOMForecastWeather?
    let cloudAmtAvgPercent: Double?

    enum CodingKeys: String, CodingKey {
        case precip
        case weather
        case cloudAmtAvgPercent = "cloud_amt_avg_percent"
    }
}

struct BOM3HourlyPrecip: Decodable {
    let precipAnyProbabilityPercent: Double?

    enum CodingKeys: String, CodingKey {
        case precipAnyProbabilityPercent = "precip_any_probability_percent"
    }
}

// MARK: - Warnings list

struct BOMWarningListResponse: Decodable {
    let warnings: [BOMWarningListItem]
}

struct BOMWarningListItem: Decodable {
    let id: String
    let issueDatetimeUtc: String?
    let expiresDatetimeUtc: String?
    let title: String?
    let subTitle: String?
    let phenomenaSummary: String?
    let severityCode: [String]?
    let issueType: String?
    let type: String?
    let areaStateCode: String?

    enum CodingKeys: String, CodingKey {
        case id
        case issueDatetimeUtc   = "issue_datetime_utc"
        case expiresDatetimeUtc = "expires_datetime_utc"
        case title
        case subTitle           = "sub_title"
        case phenomenaSummary   = "phenomena_summary"
        case severityCode       = "severity_code"
        case issueType          = "issue_type"
        case type
        case areaStateCode      = "area_state_code"
    }
}

// MARK: - Warning detail

struct BOMWarningDetailResponse: Decodable {
    let meta: BOMWarningMeta?
    let warning: BOMWarningDetail
}

struct BOMWarningMeta: Decodable {
    let issueDatetimeUtc: String?

    enum CodingKeys: String, CodingKey {
        case issueDatetimeUtc = "issue_datetime_utc"
    }
}

struct BOMWarningDetail: Decodable {
    let id: String
    let issueType: String?
    let onsetDatetimeUtc: String?
    let expiresDatetimeUtc: String?
    let nextIssue: String?
    let title: String?
    let subTitle: String?
    let advice: String?
    let areaSummary: String?
    let phenomenaSummary: String?
    let issuedAt: String?
    let info: [BOMWarningInfoBlock]?

    enum CodingKeys: String, CodingKey {
        case id
        case issueType           = "issue_type"
        case onsetDatetimeUtc    = "onset_datetime_utc"
        case expiresDatetimeUtc  = "expires_datetime_utc"
        case nextIssue           = "next_issue"
        case title
        case subTitle            = "sub_title"
        case advice
        case areaSummary         = "area_summary"
        case phenomenaSummary    = "phenomena_summary"
        case issuedAt            = "issued_at"
        case info
    }
}

struct BOMWarningInfoBlock: Decodable {
    let headline: String?
    let summary: String?
    let situation: String?

    enum CodingKeys: String, CodingKey {
        case headline, summary, situation
    }
}

// MARK: - Astro forecast

struct BOMAstroForecastResponse: Decodable {
    let meta: BOMForecastMeta?
    let fcst: BOMAstroForecastContainer
}

struct BOMAstroForecastContainer: Decodable {
    let daily: [BOMAstroForecastDay]
}

struct BOMAstroForecastDay: Decodable {
    let dateUtc: String
    let astro: BOMDailyAstro?

    enum CodingKeys: String, CodingKey {
        case dateUtc = "date_utc"
        case astro
    }
}
