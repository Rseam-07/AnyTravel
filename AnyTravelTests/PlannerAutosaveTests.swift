import XCTest
import MapKit
@testable import AnyTravel

@MainActor
final class PlannerAutosaveTests: XCTestCase {
    private func temporaryURL(_ name: String) -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent(name)
    }

    private func makeStore() -> PlannerAutosaveStore {
        PlannerAutosaveStore(fileURL: temporaryURL("autosave.json"))
    }

    private func makeModel(defaults: UserDefaults, trips: URL, autosave: PlannerAutosaveStore) -> PlannerViewModel {
        PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: trips),
            autosaveStore: autosave
        )
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "AnyTravel.PlannerAutosaveTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        return defaults
    }

    func testAutosaveStoreRoundTripsAndIgnoresEmptyDrafts() throws {
        let store = makeStore()
        XCTAssertNil(store.load())
        let trip = SavedTrip(
            title: "苏州 · 1天", draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.3, longitude: 120.6),
            days: [ItineraryDay(index: 0, stops: [
                TravelPlace(name: "拙政园", address: "苏州市姑苏区",
                            coordinate: Coordinate(latitude: 31.32, longitude: 120.62), interest: .gardens)
            ])]
        )
        try store.save(trip)
        XCTAssertEqual(store.load()?.days.first?.stops.first?.name, "拙政园")
        store.clear()
        XCTAssertNil(store.load())

        let empty = SavedTrip(
            title: "", draft: TripDraft(destination: ""),
            destinationCenter: Coordinate(latitude: 0, longitude: 0), days: []
        )
        try store.save(empty)
        XCTAssertNil(store.load(), "An empty draft should not be offered for resume")
    }

    func testAutosaveCanBeResumedAndSavingClearsTheDraft() async throws {
        let defaults = try makeDefaults()
        let autosave = makeStore()
        let trips = temporaryURL("trips.json")
        let model = makeModel(defaults: defaults, trips: trips, autosave: autosave)
        let place = TravelPlace(
            name: "拙政园", address: "苏州市姑苏区东北街178号",
            coordinate: Coordinate(latitude: 31.3265, longitude: 120.6251), interest: .gardens
        )
        model.phase = .ready
        model.destination = DestinationResolution(
            title: "苏州", coordinate: Coordinate(latitude: 31.3, longitude: 120.6),
            region: MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 31.3, longitude: 120.6),
                                       span: MKCoordinateSpan(latitudeDelta: 0.34, longitudeDelta: 0.34)),
            timeZone: TimeZone(identifier: "Asia/Shanghai") ?? .current
        )
        model.draft.destination = "苏州"
        model.itineraryDays = [ItineraryDay(index: 0, stops: [place])]
        model.autosaveNow()
        XCTAssertEqual(autosave.load()?.days.first?.stops.first?.name, "拙政园")

        let resumed = makeModel(defaults: defaults, trips: trips, autosave: autosave)
        await resumed.bootstrapIfNeeded()
        XCTAssertNotNil(resumed.pendingAutosave)
        resumed.resumePendingAutosave()
        XCTAssertNil(resumed.pendingAutosave)
        XCTAssertEqual(resumed.phase, .ready)
        XCTAssertEqual(resumed.itineraryDays.first?.stops.first?.name, "拙政园")
        XCTAssertEqual(resumed.destination?.title, "苏州")
        XCTAssertNil(autosave.load())

        resumed.autosaveNow()
        XCTAssertNotNil(autosave.load())
        resumed.saveCurrentTrip()
        XCTAssertNil(autosave.load(), "Saving to the library must clear the recovery draft")
        XCTAssertEqual(resumed.tripStore.trips.count, 1)
    }

    func testPendingAutosaveCanBeDiscarded() async throws {
        let defaults = try makeDefaults()
        let autosave = makeStore()
        let trips = temporaryURL("trips.json")
        let model = makeModel(defaults: defaults, trips: trips, autosave: autosave)
        model.phase = .ready
        model.destination = DestinationResolution(
            title: "杭州", coordinate: Coordinate(latitude: 30.27, longitude: 120.15),
            region: MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 30.27, longitude: 120.15),
                                       span: MKCoordinateSpan(latitudeDelta: 0.34, longitudeDelta: 0.34)),
            timeZone: TimeZone(identifier: "Asia/Shanghai") ?? .current
        )
        model.draft.destination = "杭州"
        model.itineraryDays = [ItineraryDay(index: 0, stops: [
            TravelPlace(name: "西湖", address: "杭州市西湖区",
                        coordinate: Coordinate(latitude: 30.24, longitude: 120.15), interest: .nature)
        ])]
        model.autosaveNow()
        XCTAssertNotNil(autosave.load())

        let next = makeModel(defaults: defaults, trips: trips, autosave: autosave)
        await next.bootstrapIfNeeded()
        XCTAssertNotNil(next.pendingAutosave)
        next.discardPendingAutosave()
        XCTAssertNil(next.pendingAutosave)
        XCTAssertNil(autosave.load())
    }
}
