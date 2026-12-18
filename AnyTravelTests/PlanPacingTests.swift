import XCTest
@testable import AnyTravel

@MainActor
final class PlanPacingTests: XCTestCase {
    private let service = PlanPacingService()

    func testBusyThreeDayPlanSuggestsFourDays() {
        let days = makeDays(counts: [5, 1, 1])

        let result = service.assess(days: days, pace: .full)

        XCTAssertEqual(result.level, .rushed)
        XCTAssertEqual(result.overloadedDayIndices, [0])
        XCTAssertEqual(result.suggestedDayCount, 4)
        XCTAssertTrue(result.canRelax)
    }

    func testRelaxingPreservesEveryStopAndOriginalOrder() {
        let days = makeDays(counts: [5, 1, 1])
        let originalIDs = days.flatMap(\.stops).map(\.id)

        let result = service.makeRelaxedItinerary(from: days, pace: .full)

        XCTAssertEqual(result.days.map { $0.stops.count }, [2, 2, 2, 1])
        XCTAssertEqual(result.days.flatMap(\.stops).map(\.id), originalIDs)
        XCTAssertFalse(result.stillBusy)
    }

    func testLongCityTravelAddsOneDayWhenThereAreEnoughStops() {
        let days = makeDays(counts: [2, 2, 1])

        let result = service.assess(
            days: days,
            travelMinutesByDay: [1: 95],
            pace: .relaxed
        )

        XCTAssertEqual(result.longTravelDayIndices, [1])
        XCTAssertEqual(result.suggestedDayCount, 4)
    }

    func testSevenDayLimitReportsThatThePlanIsStillBusy() {
        let days = makeDays(counts: [15])

        let result = service.makeRelaxedItinerary(from: days, pace: .full)

        XCTAssertEqual(result.days.count, 7)
        XCTAssertTrue(result.stillBusy)
        XCTAssertEqual(result.days.flatMap(\.stops).count, 15)
    }

    func testRelaxingRespectsALockedTripLengthAndKeepsEveryStop() {
        let days = makeDays(counts: [5, 1, 1])

        let result = service.makeRelaxedItinerary(from: days, pace: .full, maximumDayCount: 3)

        XCTAssertEqual(result.days.count, 3)
        XCTAssertEqual(result.days.map { $0.stops.count }, [3, 2, 2])
        XCTAssertEqual(result.days.flatMap(\.stops).count, 7)
        XCTAssertTrue(result.stillBusy)
        XCTAssertTrue(result.wasDayLimited)
    }

    func testRelaxPlanKeepsLockedReturnTransportAndDayCount() throws {
        let suiteName = "AnyTravel.PlanPacingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-PlanPacingTests-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        model.phase = .ready
        model.draft.destination = "苏州"
        model.draft.dayCount = 3
        model.draft.pace = .full
        model.draft.logistics.startDate = Calendar.current.startOfDay(for: .now)
        model.draft.logistics.endDate = Calendar.current.date(byAdding: .day, value: 2, to: model.draft.logistics.startDate!)
        model.itineraryDays = makeDays(counts: [5, 1, 1])
        let returnID = UUID()
        let returnOption = TransportOption(
            id: returnID, mode: .train, title: "G7008 · 苏州→上海",
            originName: "苏州站", destinationName: "上海站", direction: .returnTrip
        )
        model.returnTransportOptions = [returnOption]
        model.selectedReturnTransportID = returnID
        model.planLocks.returnTransportID = returnID

        model.relaxCurrentPlan()

        XCTAssertEqual(model.draft.dayCount, 3)
        XCTAssertEqual(model.itineraryDays.count, 3)
        XCTAssertEqual(model.itineraryDays.flatMap(\.stops).count, 7)
        XCTAssertEqual(model.selectedReturnTransportID, returnID)
        XCTAssertEqual(model.returnTransportOptions.map(\.id), [returnID])
        XCTAssertEqual(model.planLocks.returnTransportID, returnID)
        XCTAssertEqual(model.draft.logistics.endDate, model.draft.logistics.startDate.map {
            Calendar.current.date(byAdding: .day, value: 2, to: $0)
        } ?? nil)
        XCTAssertTrue(model.paceStatusMessage?.contains("不延长旅行天数") == true)
    }

    private func makeDays(counts: [Int]) -> [ItineraryDay] {
        var ordinal = 0
        return counts.enumerated().map { dayIndex, count in
            let stops = (0..<count).map { _ in
                defer { ordinal += 1 }
                return TravelPlace(
                    name: "地点\(ordinal)",
                    address: "测试地址",
                    coordinate: Coordinate(latitude: 31 + Double(ordinal) / 1_000, longitude: 120.6),
                    interest: .culture
                )
            }
            return ItineraryDay(index: dayIndex, stops: stops)
        }
    }
}
