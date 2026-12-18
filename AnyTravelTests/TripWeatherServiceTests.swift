import XCTest
import MapKit
@testable import AnyTravel

@MainActor
final class TripWeatherServiceTests: XCTestCase {
    private let zone = TimeZone(identifier: "Asia/Shanghai")!

    private func dayString(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func fixture(dates: [String], codes: [Int], lows: [Double], highs: [Double], rains: [Int]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "daily": [
                "time": dates,
                "weather_code": codes,
                "temperature_2m_min": lows,
                "temperature_2m_max": highs,
                "precipitation_probability_max": rains
            ]
        ])
    }

    func testForecastRequestsTripDatesAndDecodesRain() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: .now)))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        let dates = [dayString(start, in: zone), dayString(end, in: zone)]
        let payload = try fixture(dates: dates, codes: [61, 3], lows: [16, 17], highs: [24.5, 26], rains: [70, 10])
        let requested = RequestedURLBox()
        let service = TripWeatherService(send: { request in
            requested.set(request.url)
            return payload
        })

        let result = try await service.forecast(
            from: Coordinate(latitude: 31.3, longitude: 120.6),
            start: start, end: end, timeZone: zone
        )

        let url = try XCTUnwrap(requested.value)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let values = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(values["start_date"], dates[0])
        XCTAssertEqual(values["end_date"], dates[1])
        XCTAssertEqual(values["timezone"], "auto")
        XCTAssertEqual(result.days.count, 2)
        XCTAssertTrue(try XCTUnwrap(result.days.first).isWet)
        XCTAssertFalse(try XCTUnwrap(result.days.last).isWet)
        XCTAssertEqual(result.days.first?.conditionTitle, "雨")
        XCTAssertEqual(result.days.first?.temperatureText, "16–25°C")
        XCTAssertTrue(result.note?.contains("Open-Meteo") == true)
    }

    func testForecastDoesNotInventDatesOutsideTheWindow() async throws {
        let calendar = Calendar.current
        let start = try XCTUnwrap(calendar.date(byAdding: .day, value: 30, to: .now))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 32, to: .now))
        let service = TripWeatherService(send: { _ in
            XCTFail("Out-of-window dates must not be requested")
            throw URLError(.badServerResponse)
        })

        let result = try await service.forecast(
            from: Coordinate(latitude: 35.68, longitude: 139.65),
            start: start, end: end, timeZone: zone
        )

        XCTAssertTrue(result.days.isEmpty)
        XCTAssertTrue(result.note?.contains("16 天") == true)
    }

    func testViewModelLoadsForecastForTheSelectedDay() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let start = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: .now)))
        let end = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
        let dates = [dayString(start, in: zone), dayString(end, in: zone)]
        let payload = try fixture(dates: dates, codes: [61, 3], lows: [16, 17], highs: [24, 26], rains: [80, 5])
        let service = TripWeatherService(send: { _ in payload })
        let suiteName = "AnyTravel.TripWeatherServiceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-WeatherTests-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            weatherService: service,
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        let coordinate = Coordinate(latitude: 31.3, longitude: 120.6)
        model.phase = .ready
        model.destination = DestinationResolution(
            title: "苏州", coordinate: coordinate,
            region: MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 31.3, longitude: 120.6),
                                       span: MKCoordinateSpan(latitudeDelta: 0.34, longitudeDelta: 0.34)),
            timeZone: zone
        )
        model.draft.destination = "苏州"
        model.draft.logistics.startDate = calendar.startOfDay(for: start)
        model.draft.logistics.endDate = calendar.startOfDay(for: end)
        model.itineraryDays = [ItineraryDay(index: 0, stops: []), ItineraryDay(index: 1, stops: [])]
        model.selectedDayIndex = 0

        await model.loadWeather()

        XCTAssertEqual(model.forecastDaysByDate.count, 2)
        XCTAssertEqual(model.selectedDayWeather?.conditionTitle, "雨")
        XCTAssertTrue(model.selectedDayWeather?.isWet == true)
        XCTAssertNotNil(model.weatherStatusMessage)
        model.selectedDayIndex = 1
        XCTAssertEqual(model.selectedDayWeather?.conditionTitle, "多云")
    }
}


private final class RequestedURLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var url: URL?

    func set(_ value: URL?) {
        lock.lock()
        url = value
        lock.unlock()
    }

    var value: URL? {
        lock.lock()
        defer { lock.unlock() }
        return url
    }
}
