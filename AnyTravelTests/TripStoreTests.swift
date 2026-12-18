import XCTest
@testable import AnyTravel

final class TripStoreTests: XCTestCase {
    @MainActor
    func testStructuredPartyNormalizesForOlderDrafts() {
        var legacy = TripLogistics()
        legacy.travelers = 4
        XCTAssertEqual(legacy.effectiveAdults, 4)
        XCTAssertEqual(legacy.effectiveRooms, 2)

        var family = TripLogistics()
        family.travelers = 4
        family.adults = 2
        family.childrenAges = [5, 12]
        family.rooms = 2
        family.seniorTravelers = 1
        XCTAssertEqual(family.effectiveTotalTravelers, 4)
        XCTAssertEqual(family.effectiveAdults, 2)
        XCTAssertEqual(family.effectiveRooms, 2)
        XCTAssertEqual(family.effectiveSeniorTravelers, 1)
    }

    @MainActor
    func testPersistsAndReloadsATrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let draft = TripDraft(destination: "苏州")
        let stop = TravelPlace(
            name: "拙政园",
            address: "江苏省苏州市姑苏区东北街178号",
            coordinate: Coordinate(latitude: 31.3265, longitude: 120.6251),
            interest: .gardens
        )
        let trip = SavedTrip(
            title: "苏州 · 1天",
            createdAt: Date(timeIntervalSince1970: 2_000_000_000),
            draft: draft,
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: [ItineraryDay(index: 0, stops: [stop])]
        )

        let writer = TripStore(fileURL: fileURL)
        try writer.save(trip)

        let reader = TripStore(fileURL: fileURL)
        XCTAssertEqual(reader.trips, [trip])
        XCTAssertNil(reader.lastErrorMessage)
    }

    @MainActor
    func testPersistsSelectedDoorToDoorTransfers() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let outbound = LocalTransferOption(
            direction: .outbound,
            mode: .taxi,
            originName: "苏州站",
            destinationName: "测试酒店",
            durationMinutes: 19,
            distanceMeters: 6_980,
            estimatedCostCNY: 32,
            routeKind: .appleMaps,
            costNote: "地图路线，价格按里程估算"
        )
        let returnTrip = LocalTransferOption(
            direction: .returnTrip,
            mode: .publicTransit,
            originName: "测试酒店",
            destinationName: "苏州站",
            durationMinutes: 32,
            distanceMeters: 6_980,
            estimatedCostCNY: 4,
            routeKind: .distanceEstimate,
            costNote: "公交路线待复核"
        )
        let snapshot = LogisticsSnapshot(
            accommodations: [],
            selectedAccommodationID: nil,
            transportOptions: [],
            selectedTransportID: nil,
            outboundTransferOptions: [outbound],
            selectedOutboundTransferID: outbound.id,
            returnTransferOptions: [returnTrip],
            selectedReturnTransferID: returnTrip.id
        )
        let trip = SavedTrip(
            title: "苏州 · 门到门",
            draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: [],
            logisticsSnapshot: snapshot
        )

        try TripStore(fileURL: fileURL).save(trip)
        let restored = try XCTUnwrap(TripStore(fileURL: fileURL).trips.first?.logisticsSnapshot)
        let restoredOutbound = try XCTUnwrap(restored.outboundTransferOptions?.first)

        XCTAssertEqual(restored.selectedOutboundTransferID, outbound.id)
        XCTAssertEqual(restoredOutbound.id, outbound.id)
        XCTAssertEqual(restoredOutbound.mode, .taxi)
        XCTAssertEqual(restoredOutbound.routeKind, .appleMaps)
        XCTAssertEqual(restoredOutbound.estimatedCostCNY, 32)
        XCTAssertEqual(restored.selectedReturnTransferID, returnTrip.id)
        XCTAssertEqual(restored.returnTransferOptions?.first?.routeKind, .distanceEstimate)
    }

    @MainActor
    func testPersistsUserConfirmedExternalBooking() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let hotelID = UUID()
        let confirmation = BookingConfirmation(
            id: UUID(),
            kind: .accommodation,
            itemID: hotelID,
            title: "测试酒店",
            confirmedAt: Date(timeIntervalSince1970: 2_000_000_000),
            startDate: Date(timeIntervalSince1970: 2_000_086_400),
            endDate: Date(timeIntervalSince1970: 2_000_259_200),
            actualAmountCNY: 1_688,
            note: "订单尾号 1234"
        )
        let snapshot = LogisticsSnapshot(
            accommodations: [],
            selectedAccommodationID: hotelID,
            transportOptions: [],
            selectedTransportID: nil,
            bookingConfirmations: [confirmation]
        )
        let trip = SavedTrip(
            title: "苏州 · 已订住宿",
            draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: [],
            logisticsSnapshot: snapshot
        )

        try TripStore(fileURL: fileURL).save(trip)
        let restored = try XCTUnwrap(TripStore(fileURL: fileURL).trips.first?.logisticsSnapshot?.bookingConfirmations?.first)

        XCTAssertEqual(restored.itemID, hotelID)
        XCTAssertEqual(restored.note, "订单尾号 1234")
        XCTAssertEqual(restored.actualAmountCNY, 1_688)
        XCTAssertEqual(restored.kind, .accommodation)
    }

    @MainActor
    func testPersistsPlanLocksWithSavedTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let placeID = UUID()
        let hotelID = UUID()
        let transportID = UUID()
        let locks = PlanLockState(
            visits: [
                LockedVisit(
                    placeID: placeID,
                    placeName: "拙政园",
                    dayIndex: 0,
                    orderIndex: 1,
                    timeText: "10:00–12:00"
                )
            ],
            accommodationID: hotelID,
            outboundTransportID: transportID
        )
        let snapshot = LogisticsSnapshot(
            accommodations: [],
            selectedAccommodationID: hotelID,
            transportOptions: [],
            selectedTransportID: transportID,
            planLocks: locks
        )
        let trip = SavedTrip(
            title: "苏州 · 固定选择",
            draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: [],
            logisticsSnapshot: snapshot
        )

        try TripStore(fileURL: fileURL).save(trip)
        let restored = try XCTUnwrap(TripStore(fileURL: fileURL).trips.first?.logisticsSnapshot?.planLocks)

        XCTAssertEqual(restored, locks)
        XCTAssertEqual(restored.visits.first?.timeText, "10:00–12:00")
    }

    @MainActor
    func testOlderLogisticsSnapshotWithoutBookingFieldStillDecodes() throws {
        let legacy = Data(#"{"accommodations":[],"transportOptions":[]}"#.utf8)

        let restored = try JSONDecoder().decode(LogisticsSnapshot.self, from: legacy)

        XCTAssertNil(restored.bookingConfirmations)
        XCTAssertNil(restored.planLocks)
    }

    @MainActor
    func testDeletePersists() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let trip = SavedTrip(
            title: "杭州 · 1天",
            draft: TripDraft(destination: "杭州", dayCount: 1),
            destinationCenter: Coordinate(latitude: 30.2741, longitude: 120.1551),
            days: []
        )
        let store = TripStore(fileURL: fileURL)
        try store.save(trip)
        try store.delete(trip)

        XCTAssertTrue(TripStore(fileURL: fileURL).trips.isEmpty)
    }

    @MainActor
    func testSavingChangedTripKeepsPreviousVersionAndRestoresIt() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        func trip(title: String, stop name: String) -> SavedTrip {
            SavedTrip(
                title: title,
                createdAt: Date(timeIntervalSince1970: 2_000_000_000),
                draft: TripDraft(destination: "苏州"),
                destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
                days: [ItineraryDay(index: 0, stops: [
                    TravelPlace(name: name, address: "苏州市姑苏区",
                                coordinate: Coordinate(latitude: 31.32, longitude: 120.62),
                                interest: .gardens)
                ])]
            )
        }

        let first = trip(title: "苏州 · 旧版本", stop: "拙政园")
        let second = SavedTrip(
            id: first.id, title: "苏州 · 新版本", createdAt: first.createdAt,
            draft: first.draft, destinationCenter: first.destinationCenter,
            days: [ItineraryDay(index: 0, stops: [
                TravelPlace(name: "虎丘", address: "苏州市姑苏区",
                            coordinate: Coordinate(latitude: 31.34, longitude: 120.57),
                            interest: .gardens)
            ])]
        )
        let store = TripStore(fileURL: fileURL)
        try store.save(first)
        try store.save(first)
        XCTAssertNil(store.trips.first?.versions)

        try store.save(second)
        let versions = try XCTUnwrap(store.trips.first?.versions)
        XCTAssertEqual(versions.count, 1)
        XCTAssertEqual(versions.first?.title, "苏州 · 旧版本")
        XCTAssertEqual(versions.first?.days.first?.stops.first?.name, "拙政园")

        let restored = try XCTUnwrap(store.restore(try XCTUnwrap(versions.first), for: first.id))
        XCTAssertEqual(restored.title, "苏州 · 旧版本")
        XCTAssertEqual(restored.days.first?.stops.first?.name, "拙政园")
        XCTAssertEqual(restored.versions?.count, 2)
        XCTAssertEqual(restored.versions?.first?.title, "苏州 · 新版本")

        let reloaded = try XCTUnwrap(TripStore(fileURL: fileURL).trips.first)
        XCTAssertEqual(reloaded.title, "苏州 · 旧版本")
        XCTAssertEqual(reloaded.versions?.count, 2)
    }

    @MainActor
    func testVersionHistoryKeepsOnlyTheNewestFive() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let base = SavedTrip(
            title: "苏州 · 版本 0",
            createdAt: Date(timeIntervalSince1970: 2_000_000_000),
            draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: []
        )
        let store = TripStore(fileURL: fileURL)
        try store.save(base)
        for index in 1...8 {
            var next = base
            next.title = "苏州 · 版本 \(index)"
            try store.save(next)
        }
        let versions = try XCTUnwrap(store.trips.first?.versions)
        XCTAssertEqual(versions.count, TripStore.versionLimit)
        XCTAssertEqual(versions.first?.title, "苏州 · 版本 7")
        XCTAssertEqual(versions.last?.title, "苏州 · 版本 3")
        XCTAssertEqual(store.trips.first?.title, "苏州 · 版本 8")
    }

    @MainActor
    func testDeleteMovesTripToTrashAndRestoreBringsItBack() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let trip = SavedTrip(
            title: "苏州 · 1天", draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853), days: []
        )
        let store = TripStore(fileURL: fileURL)
        try store.save(trip)
        try store.delete(trip)
        XCTAssertTrue(store.trips.isEmpty)
        XCTAssertEqual(store.deletedTrips.map(\.id), [trip.id])
        XCTAssertNotNil(store.deletedTrips.first?.deletedAt)

        let reloaded = TripStore(fileURL: fileURL)
        XCTAssertTrue(reloaded.trips.isEmpty)
        XCTAssertEqual(reloaded.deletedTrips.map(\.id), [trip.id])

        try reloaded.restore(try XCTUnwrap(reloaded.deletedTrips.first))
        XCTAssertEqual(reloaded.trips.map(\.id), [trip.id])
        XCTAssertTrue(reloaded.deletedTrips.isEmpty)
        XCTAssertNil(reloaded.trips.first?.deletedAt)

        let afterRestore = TripStore(fileURL: fileURL)
        XCTAssertEqual(afterRestore.trips.map(\.id), [trip.id])
        try afterRestore.delete(trip)
        try afterRestore.permanentlyDelete(try XCTUnwrap(afterRestore.deletedTrips.first))
        XCTAssertTrue(afterRestore.deletedTrips.isEmpty)
        XCTAssertTrue(TripStore(fileURL: fileURL).deletedTrips.isEmpty)
    }

    @MainActor
    func testExpiredTrashEntriesAreHiddenOnLoad() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("trips.json")
        let old = SavedTrip(
            title: "旧删除", draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.3, longitude: 120.6), days: [],
            deletedAt: Calendar.current.date(byAdding: .day, value: -40, to: .now)
        )
        let recent = SavedTrip(
            title: "新删除", draft: TripDraft(destination: "杭州"),
            destinationCenter: Coordinate(latitude: 30.27, longitude: 120.15), days: [],
            deletedAt: Calendar.current.date(byAdding: .day, value: -2, to: .now)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([old, recent]).write(to: fileURL)

        let store = TripStore(fileURL: fileURL)
        XCTAssertTrue(store.trips.isEmpty)
        XCTAssertEqual(store.deletedTrips.map(\.title), ["新删除"])
    }

    @MainActor
    func testClearAllRemovesActiveAndTrashedTrips() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }
        let active = SavedTrip(
            title: "保留中的行程", draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.3, longitude: 120.6), days: []
        )
        let trashed = SavedTrip(
            title: "最近删除的行程", draft: TripDraft(destination: "杭州"),
            destinationCenter: Coordinate(latitude: 30.27, longitude: 120.15), days: []
        )
        let store = TripStore(fileURL: fileURL)
        try store.save(active)
        try store.save(trashed)
        try store.delete(trashed)
        XCTAssertEqual(store.trips.count, 1)
        XCTAssertEqual(store.deletedTrips.count, 1)

        try store.clearAll()
        XCTAssertTrue(store.trips.isEmpty)
        XCTAssertTrue(store.deletedTrips.isEmpty)
        let reloaded = TripStore(fileURL: fileURL)
        XCTAssertTrue(reloaded.trips.isEmpty)
        XCTAssertTrue(reloaded.deletedTrips.isEmpty)
    }

    @MainActor
    func testFailedWriteDoesNotLeaveAPhantomSavedTrip() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let blockingFile = directory.appendingPathComponent("not-a-directory")
        try Data("occupied".utf8).write(to: blockingFile)
        let impossibleURL = blockingFile.appendingPathComponent("trips.json")
        let store = TripStore(fileURL: impossibleURL)
        let trip = SavedTrip(
            title: "南京 · 1天",
            draft: TripDraft(destination: "南京", dayCount: 1),
            destinationCenter: Coordinate(latitude: 32.0603, longitude: 118.7969),
            days: []
        )

        XCTAssertThrowsError(try store.save(trip))
        XCTAssertTrue(store.trips.isEmpty)
        XCTAssertNotNil(store.lastErrorMessage)
    }

    @MainActor
    func testCorruptPrimaryFallsBackToBackupAndPreservesOriginalBeforeNextSave() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fileURL = directory.appendingPathComponent("trips.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = SavedTrip(
            title: "苏州 · 旧版本",
            draft: TripDraft(destination: "苏州"),
            destinationCenter: Coordinate(latitude: 31.2989, longitude: 120.5853),
            days: []
        )
        let latest = SavedTrip(
            title: "杭州 · 新版本",
            draft: TripDraft(destination: "杭州"),
            destinationCenter: Coordinate(latitude: 30.2741, longitude: 120.1551),
            days: []
        )
        let writer = TripStore(fileURL: fileURL)
        try writer.save(first)
        try writer.save(latest)
        try Data("{broken".utf8).write(to: fileURL, options: .atomic)

        let recovered = TripStore(fileURL: fileURL)
        XCTAssertEqual(recovered.trips.map(\.id), [first.id])
        XCTAssertEqual(recovered.trips.first?.title, first.title)
        XCTAssertTrue(recovered.lastErrorMessage?.contains("上次备份") == true)
        try recovered.save(latest)

        XCTAssertEqual(TripStore(fileURL: fileURL).trips.first?.title, latest.title)
        XCTAssertEqual(try String(contentsOf: fileURL.appendingPathExtension("unreadable"), encoding: .utf8), "{broken")
    }
}
