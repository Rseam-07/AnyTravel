import Foundation

/// Daily forecast used only as a planning hint. Rain never silently rewrites the
/// itinerary; it is shown beside the day so the traveller can decide.
struct TripWeatherDay: Hashable, Identifiable, Sendable {
    let date: String
    let weatherCode: Int
    let precipitationProbability: Int?
    let minimumTemperature: Double
    let maximumTemperature: Double

    var id: String { date }
    var isWet: Bool { (precipitationProbability ?? 0) >= 60 || weatherCode >= 51 }
    var conditionTitle: String {
        switch weatherCode {
        case 0: "晴"
        case 1...3: "多云"
        case 45, 48: "雾"
        case 51...57: "毛毛雨"
        case 61...67: "雨"
        case 71...77: "雪"
        case 80...82: "阵雨"
        case 85, 86: "阵雪"
        case 95...99: "雷雨"
        default: "天气变化"
        }
    }
    var temperatureText: String {
        "\(Int(minimumTemperature.rounded()))–\(Int(maximumTemperature.rounded()))°C"
    }
}

struct TripWeatherResult: Sendable {
    let days: [TripWeatherDay]
    let note: String?
}

struct TripWeatherService: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> Data
    var send: Send = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    /// Open-Meteo's forecast window is limited. Dates outside it are not invented.
    func forecast(from coordinate: Coordinate, start: Date, end: Date, timeZone: TimeZone = .current) async throws -> TripWeatherResult {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let today = calendar.startOfDay(for: .now)
        let horizon = calendar.date(byAdding: .day, value: 15, to: today) ?? today
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        guard startDay <= endDay else { return TripWeatherResult(days: [], note: "返程日期早于出发日期，暂不获取天气。") }
        guard endDay >= today, startDay <= horizon else {
            return TripWeatherResult(days: [], note: "行程日期不在未来 16 天预报范围内，出发前再查看天气。")
        }
        let first = max(startDay, today)
        let last = min(endDay, horizon)
        func day(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        let startText = day(first)
        let endText = day(last)
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", coordinate.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", coordinate.longitude)),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "start_date", value: startText),
            URLQueryItem(name: "end_date", value: endText)
        ]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("AnyTravel-iOS/0.8.3 (+https://github.com/Rseam-07/AnyTravel)", forHTTPHeaderField: "User-Agent")
        let data = try await send(request)
        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let daily = decoded.daily
        let dates = daily.time
        let codes = daily.weatherCode
        let lows = daily.minimum
        let highs = daily.maximum
        let rains = daily.precipitationProbability
        guard dates.count == codes.count, dates.count == lows.count, dates.count == highs.count else {
            throw URLError(.cannotParseResponse)
        }
        let days = dates.indices.map { index in
            TripWeatherDay(
                date: dates[index], weatherCode: codes[index],
                precipitationProbability: rains?.indices.contains(index) == true ? rains?[index] : nil,
                minimumTemperature: lows[index], maximumTemperature: highs[index]
            )
        }.filter { $0.date >= startText && $0.date <= endText }
        guard !days.isEmpty else { throw URLError(.cannotParseResponse) }
        let truncated = startDay < today || endDay > horizon
        return TripWeatherResult(
            days: days,
            note: truncated ? "天气只覆盖未来 16 天内；超出部分未预填。天气为预报，出发前请复核。" : "天气来自 Open-Meteo 预报，出发前请复核。"
        )
    }

    private struct Response: Decodable {
        struct Daily: Decodable {
            var time: [String]
            var weatherCode: [Int]
            var minimum: [Double]
            var maximum: [Double]
            var precipitationProbability: [Int]?

            private enum CodingKeys: String, CodingKey {
                case time
                case weatherCode = "weather_code"
                case minimum = "temperature_2m_min"
                case maximum = "temperature_2m_max"
                case precipitationProbability = "precipitation_probability_max"
            }
        }
        var daily: Daily
    }
}
