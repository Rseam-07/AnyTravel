import XCTest
@testable import AnyTravel

@MainActor
final class LivePricingSmokeTests: XCTestCase {
    private func requireLiveRun() throws {
        #if ANYTRAVEL_LIVE_TESTS
        return
        #else
        guard ProcessInfo.processInfo.environment["ANYTRAVEL_RUN_LIVE_TESTS"] == "1" else {
            throw XCTSkip("Live pricing smoke tests are opt-in")
        }
        #endif
    }

    func testEmbeddedRollingGoReturnsCurrentlyPricedHotels() async throws {
        try requireLiveRun()
        XCTAssertFalse(EmbeddedServiceConfiguration.rollingGoAPIKey.isEmpty)
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 5, to: .now))
        let end = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 7, to: .now))
        let result = try await RollingGoDirectClient().searchAccommodationCatalog(
            destination: "苏州",
            logistics: TripLogistics(origin: "上海", startDate: start, endDate: end, travelers: 2),
            size: 10
        )
        XCTAssertGreaterThan(result.value.count, 0)
        XCTAssertTrue(result.value.contains { $0.quotes.contains { $0.kind == .live && $0.amountCNY != nil } })
    }

    func testPublicRailwaySearchReturnsCurrentTimetableAndFare() async throws {
        try requireLiveRun()
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 5, to: .now))
        let result = try await Railway12306DirectClient(resultLimit: 4).enrichTransportOptions(
            [],
            origin: "上海",
            destination: "苏州",
            logistics: TripLogistics(origin: "上海", startDate: start, travelers: 2),
            accessPoints: [
                AccessPoint(
                    name: "苏州站",
                    coordinate: Coordinate(latitude: 31.329, longitude: 120.607),
                    kind: .rail
                )
            ],
            accommodation: nil
        )
        let trains = result.value.filter { $0.mode == .train && $0.journeyDirection == .outbound }
        XCTAssertGreaterThan(trains.count, 0)
        XCTAssertTrue(trains.contains { $0.quotes.contains { $0.kind == .live && $0.amountCNY != nil } })
    }

    func testRouteAnyDayReturnsDirectFaresForTwo() async throws {
        try requireLiveRun()
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 7, to: .now))
        let result = try await LiveFlightSearch().search(
            .routeAnyDay, origin: "宁波", destination: "天津",
            logistics: TripLogistics(origin: "宁波", startDate: start, travelers: 2)
        )
        let quotes = result.value.flatMap(\.quotes)
        print("RouteAnyDay NGB–TSN", quotes.count, quotes.first?.priceText ?? "—", result.issues.map(\.message))
        XCTAssertTrue(quotes.contains { $0.isCurrentPrice && $0.bookingURL != nil && $0.provider == .routeAnyDay })
    }

    func testTourMindCanPriceOutboundOrReturn() async throws {
        try requireLiveRun()
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 10, to: .now))
        let end = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 13, to: .now))
        let result = try await LiveFlightSearch().search(
            .tourMind, origin: "上海", destination: "广州",
            logistics: TripLogistics(origin: "上海", startDate: start, endDate: end, travelers: 1)
        )
        let quotes = result.value.flatMap(\.quotes)
        print("TourMind SHA–CAN", quotes.count, quotes.first?.priceText ?? "—", result.issues.map(\.message))
        XCTAssertTrue(quotes.contains { $0.isCurrentPrice && $0.unit == .total && $0.provider == .tourMind })
    }

    func testOnlineCityAndStreetRoutes() async throws {
        try requireLiveRun()
        let service = MapSearchService()
        let configured = ProcessInfo.processInfo.environment["ANYTRAVEL_LIVE_CITIES"]
        let cities = (configured ?? "潮州,名古屋,釜山").split(separator: ",").map(String.init)
        for city in cities {
            do {
                let start = Date.now
                let destination = try await service.resolveDestination(city)
                print("LIVE center", city, destination.title, destination.coordinate, destination.timeZone.identifier)
                var draft = TripDraft()
                draft.destination = city
                draft.interests = [.culture, .nature]
                draft.dayCount = 2
                let places = try await service.discoverPlaces(around: destination, draft: draft)
                print("LIVE places", city, Int(-start.timeIntervalSinceNow), places.map { "\($0.name) · \($0.source)" })
                XCTAssertGreaterThanOrEqual(places.count, 3, city)
                XCTAssertTrue(places.allSatisfy {
                    $0.retrievedAt != nil || $0.source.contains("目的地资料")
                }, city)
                let days = RoutePlanner().orderPlaces(places, from: destination.coordinate, draft: draft, timeZone: destination.timeZone)
                let day = try XCTUnwrap(days.first(where: { $0.stops.count > 1 }))
                let route = try await RoutePlanner().buildRoutes(for: day, mode: .walking)
                print("LIVE road", city, route.legs.map { "\($0.route.source.rawValue) \(Int($0.route.distance))m \(Int($0.route.expectedTravelTime / 60))min" })
                XCTAssertEqual(route.legs.count, day.stops.count - 1, city)
                XCTAssertTrue(route.legs.allSatisfy { ($0.route.polyline?.pointCount ?? 0) > 2 && $0.route.distance > 0 }, city)
            } catch {
                XCTFail("\(city) \(error.localizedDescription)")
            }
        }
    }

    func testPublicFlightSearchReturnsCurrentFare() async throws {
        try requireLiveRun()
        let start = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 5, to: .now))
        let result = try await FliggyFlightDirectClient(resultLimit: 4).enrichTransportOptions(
            [],
            origin: "宁波",
            destination: "天津",
            logistics: TripLogistics(origin: "宁波", startDate: start, travelers: 1),
            accessPoints: [],
            accommodation: nil
        )
        let flights = result.value.filter { $0.mode == .flight && $0.journeyDirection == .outbound }
        let issues = result.issues.map { issue in
            let reason = (issue.detail ?? "").components(separatedBy: "：").prefix(2).joined(separator: "：")
            return "\(issue.provider) \(issue.status) \(reason)"
        }
        XCTAssertTrue(
            flights.contains { $0.quotes.contains { $0.kind == .live && $0.amountCNY != nil } },
            "宁波至天津未返回带价格的去程航班。\(issues.joined(separator: "，"))"
        )
    }
}
