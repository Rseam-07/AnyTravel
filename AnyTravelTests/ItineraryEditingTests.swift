import XCTest
@testable import AnyTravel

final class ItineraryEditingTests: XCTestCase {
    @MainActor
    func testRouteRevealIsBoundedAndRespectsReducedMotion() {
        XCTAssertEqual(PlannerViewModel.routeRevealSteps(legCount: 0, reduceMotion: false), [])
        XCTAssertEqual(PlannerViewModel.routeRevealSteps(legCount: 3, reduceMotion: false), [1, 2, 3])
        XCTAssertEqual(PlannerViewModel.routeRevealSteps(legCount: 12, reduceMotion: true), [12])
        for count in 1...25 {
            let steps = PlannerViewModel.routeRevealSteps(legCount: count, reduceMotion: false)
            XCTAssertLessThanOrEqual(steps.count, 6)
            XCTAssertEqual(steps, Set(steps).sorted())
            XCTAssertEqual(steps.last, count)
        }
    }

    @MainActor
    func testRemovalProtectsAmbiguousLockedAndLastStops() async throws {
        let model = try makeModel()
        model.phase = .ready
        model.draft.destination = "北京"
        let palace = place("故宫博物院", latitude: 39.91)
        let park = place("北海公园", latitude: 39.92)
        let days = [
            ItineraryDay(index: 0, stops: [palace, park]),
            ItineraryDay(index: 1, stops: [place("故宫博物院", latitude: 39.91)]),
            ItineraryDay(index: 2, stops: [place("天坛", latitude: 39.87)])
        ]
        model.itineraryDays = days
        model.toggleVisitLock(park, in: 0)
        for request in ["不想去故宫", "去掉故宫博物院", "删除北海公园", "不要去天坛"] {
            model.adjustmentText = request
            await model.applyAdjustment()
            XCTAssertEqual(model.draft.destination, "北京")
            XCTAssertEqual(model.itineraryDays, days)
            XCTAssertFalse(model.canUndoReconfiguration)
        }
        model.toggleVisitLock(park, in: 0)
        model.adjustmentText = "不想去北海公园"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays[0].stops, [palace])
        model.undoReconfiguration()
        XCTAssertEqual(model.itineraryDays, days)
    }

    @MainActor
    func testChangingVisitDateInvalidatesAdmissionEvenBeforeAnotherResponse() throws {
        let model = try makeModel()
        model.phase = .ready
        model.setDatesEnabled(true)
        var stop = place("故宫博物院", latitude: 39.91)
        stop.ticketQuote = ProviderQuote(provider: .attractionOfficial, amountCNY: 60,
                                         unit: .perPerson, kind: .indicative, note: "原参观日")
        model.itineraryDays = [ItineraryDay(index: 0, stops: [stop])]
        let previous = model.draft
        model.adjustStartDate(by: 1)
        model.applyConditionChanges(from: previous)
        XCTAssertNil(model.currentStops.first?.ticketQuote)
        model.undoReconfiguration()
        XCTAssertEqual(model.currentStops.first?.ticketQuote?.amountCNY, 60)
    }

    @MainActor
    func testCanAddReorderAndRemoveStopsWithoutRegeneratingThePlan() throws {
        let model = try makeModel()
        let first = place("拙政园", latitude: 31.3265)
        let second = place("苏州博物馆", latitude: 31.3247)
        let added = place("平江路", latitude: 31.3150)
        model.itineraryDays = [ItineraryDay(index: 0, stops: [first, second])]
        model.selectedDayIndex = 0

        XCTAssertTrue(model.addPlace(added, to: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.map(\.name), ["拙政园", "苏州博物馆", "平江路"])
        XCTAssertEqual(model.selectedPlaceID, added.id)

        model.movePlace(added, by: -1, in: 0, refreshRoute: false)
        XCTAssertEqual(model.currentStops.map(\.name), ["拙政园", "平江路", "苏州博物馆"])

        XCTAssertTrue(model.removePlace(first, from: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.map(\.name), ["平江路", "苏州博物馆"])
        guard case .stale = model.quoteRefreshState else {
            return XCTFail("编辑景点后应该标记住宿与交通结果需要重算")
        }
    }

    @MainActor
    func testDoesNotDuplicateAPlaceOrLeaveADayEmpty() throws {
        let model = try makeModel()
        let first = place("拙政园", latitude: 31.3265)
        let duplicate = place("拙政园", latitude: 31.3266)
        model.itineraryDays = [ItineraryDay(index: 0, stops: [first])]

        XCTAssertFalse(model.addPlace(duplicate, to: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.count, 1)
        XCTAssertFalse(model.removePlace(first, from: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.count, 1)
        XCTAssertTrue(model.noticeMessage?.contains("至少留下一处") == true)
    }

    @MainActor
    func testCanMoveAndCopyAStopAcrossDays() throws {
        let model = try makeModel()
        let garden = place("拙政园", latitude: 31.3265)
        let museum = place("苏州博物馆", latitude: 31.3247)
        let canal = place("山塘街", latitude: 31.3200)
        model.itineraryDays = [
            ItineraryDay(index: 0, stops: [garden, museum]),
            ItineraryDay(index: 1, stops: [canal])
        ]

        XCTAssertTrue(model.movePlace(museum, from: 0, to: 1, refreshRoute: false))
        XCTAssertEqual(model.itineraryDays[0].stops.map(\.name), ["拙政园"])
        XCTAssertEqual(model.itineraryDays[1].stops.map(\.name), ["山塘街", "苏州博物馆"])

        let copiedGarden = try XCTUnwrap(
            model.duplicatePlace(garden, from: 0, to: 1, refreshRoute: false)
        )
        XCTAssertEqual(copiedGarden.name, garden.name)
        XCTAssertNotEqual(copiedGarden.id, garden.id)
        XCTAssertEqual(model.itineraryDays[1].stops.map(\.name), ["山塘街", "苏州博物馆", "拙政园"])

        XCTAssertFalse(model.movePlace(garden, from: 0, to: 1, refreshRoute: false))
        XCTAssertEqual(model.itineraryDays[0].stops.map(\.name), ["拙政园"])
        XCTAssertTrue(model.noticeMessage?.contains("至少留下一处") == true)
    }

    @MainActor
    func testCanUndoAndRedoItineraryChanges() throws {
        let model = try makeModel()
        let first = place("拙政园", latitude: 31.3265)
        let second = place("苏州博物馆", latitude: 31.3247)
        let added = place("平江路", latitude: 31.3150)
        model.itineraryDays = [ItineraryDay(index: 0, stops: [first, second])]
        model.beginItineraryEditing()

        XCTAssertTrue(model.removePlace(first, from: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.map(\.name), ["苏州博物馆"])
        XCTAssertTrue(model.canUndoItineraryChange)
        XCTAssertFalse(model.canRedoItineraryChange)

        model.undoItineraryChange(refreshRoute: false)
        XCTAssertEqual(model.currentStops.map(\.name), ["拙政园", "苏州博物馆"])
        XCTAssertFalse(model.canUndoItineraryChange)
        XCTAssertTrue(model.canRedoItineraryChange)

        model.redoItineraryChange(refreshRoute: false)
        XCTAssertEqual(model.currentStops.map(\.name), ["苏州博物馆"])
        XCTAssertTrue(model.canUndoItineraryChange)
        XCTAssertFalse(model.canRedoItineraryChange)

        XCTAssertTrue(model.addPlace(added, to: 0, refreshRoute: false))
        XCTAssertEqual(model.currentStops.map(\.name), ["苏州博物馆", "平江路"])
        XCTAssertFalse(model.canRedoItineraryChange)
    }

    @MainActor
    func testLockedVisitCannotBeMovedOrRemoved() throws {
        let model = try makeModel()
        let first = place("拙政园", latitude: 31.3265)
        let second = place("苏州博物馆", latitude: 31.3247)
        model.itineraryDays = [ItineraryDay(index: 0, stops: [first, second])]
        model.selectedDayIndex = 0

        model.toggleVisitLock(first, in: 0)
        model.movePlace(first, by: 1, in: 0, refreshRoute: false)
        XCTAssertFalse(model.removePlace(first, from: 0, refreshRoute: false))

        XCTAssertEqual(model.currentStops.map(\.name), ["拙政园", "苏州博物馆"])
        XCTAssertTrue(model.isVisitLocked(first))
        XCTAssertTrue(model.noticeMessage?.contains("锁定") == true)
    }

    @MainActor
    func testConditionChangeKeepsItineraryAndCanBeUndoneAsOneStep() throws {
        let model = try makeModel()
        let first = place("拙政园", latitude: 31.3265)
        let second = place("苏州博物馆", latitude: 31.3247)
        model.phase = .ready
        model.itineraryDays = [ItineraryDay(index: 0, stops: [first, second])]
        model.selectedDayIndex = 0
        model.toggleVisitLock(first, in: 0)
        let originalDraft = model.draft

        model.draft.logistics.travelers = 3
        model.draft.budgetPerPerson = 6_000
        model.applyConditionChanges(from: originalDraft)

        XCTAssertEqual(model.currentStops.map(\.id), [first.id, second.id])
        XCTAssertEqual(model.draft.logistics.travelers, 3)
        XCTAssertTrue(model.canUndoReconfiguration)
        XCTAssertTrue(model.lastConditionChangeSummary?.contains("总价") == true)

        model.undoReconfiguration()

        XCTAssertEqual(model.draft, originalDraft)
        XCTAssertEqual(model.currentStops.map(\.id), [first.id, second.id])
        XCTAssertTrue(model.isVisitLocked(first))
        XCTAssertFalse(model.canUndoReconfiguration)
    }

    @MainActor
    func testGlobalMapActionsAlwaysProduceAnObservableResponse() throws {
        let model = try makeModel()

        let initialTrigger = model.mapActionFeedbackTrigger
        model.focusUserLocation()
        XCTAssertEqual(model.mapActionFeedbackTrigger, initialTrigger + 1)
        XCTAssertTrue(model.noticeMessage?.contains("回到你的位置") == true)

        let initialAppearance = model.mapAppearance
        model.cycleMapAppearance()
        XCTAssertNotEqual(model.mapAppearance, initialAppearance)
        XCTAssertEqual(model.mapActionFeedbackTrigger, initialTrigger + 2)

        model.orientMapNorth()
        XCTAssertEqual(model.mapActionFeedbackTrigger, initialTrigger + 3)
        XCTAssertEqual(model.noticeMessage, "地图已回到北向。")
    }

    @MainActor
    func testDayMoveIsOneUndoableEditAndDoesNotChangeTripLengthOrBudget() async throws {
        let model = try makeModel()
        model.phase = .ready
        model.draft.dayCount = 3
        model.draft.budgetPerPerson = 3000
        let palace = place("故宫博物院", latitude: 31.30)
        let garden = place("颐和园", latitude: 31.31)
        let days = [
            ItineraryDay(index: 0, stops: [palace]),
            ItineraryDay(index: 1, stops: [garden, place("北海公园", latitude: 31.32)]),
            ItineraryDay(index: 2, stops: [place("天坛", latitude: 31.33)])
        ]
        model.itineraryDays = days
        model.toggleVisitLock(palace, in: 0)
        let locks = model.planLocks
        let before = model.accommodationMaxNightlyPrice
        model.adjustmentText = "把第二天下午的颐和园挪到第三天上午，故宫时间不动，酒店每晚不超过500元。"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays[2].stops.first?.id, garden.id)
        XCTAssertEqual(model.itineraryDays[1].stops.count, 1)
        XCTAssertEqual(model.planLocks, locks)
        XCTAssertEqual(model.draft.dayCount, 3)
        XCTAssertEqual(model.draft.budgetPerPerson, 3000)
        XCTAssertEqual(model.accommodationMaxNightlyPrice, 500)
        XCTAssertTrue(model.canUndoReconfiguration)
        model.undoReconfiguration()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertEqual(model.accommodationMaxNightlyPrice, before)

        for text in ["把第二天的颐和园挪到第三天上午，天坛时间不动，酒店每晚最多500元",
                     "把第二天的颐和园挪到第三天上午，顺便延长两天"] {
            model.adjustmentText = text
            await model.applyAdjustment()
            XCTAssertEqual(model.itineraryDays, days)
            XCTAssertEqual(model.accommodationMaxNightlyPrice, before)
            XCTAssertFalse(model.canUndoReconfiguration)
        }
    }

    @MainActor
    func testAfternoonClockPinAndPlaceReplacementWithClarification() async throws {
        let model = try makeModel()
        model.phase = .ready
        model.draft.destination = "苏州"
        model.draft.dayCount = 3
        let zhuozheng = place("拙政园", latitude: 31.3265)
        let museum = place("苏州博物馆", latitude: 31.3247)
        let huqiu = place("虎丘", latitude: 31.3378)
        let liuyuan = place("留园", latitude: 31.3170)
        let days = [
            ItineraryDay(index: 0, stops: [zhuozheng]),
            ItineraryDay(index: 1, stops: [museum, huqiu]),
            ItineraryDay(index: 2, stops: [liuyuan])
        ]
        model.itineraryDays = days
        model.toggleVisitLock(zhuozheng, in: 0)

        // 1. Move to target afternoon
        model.adjustmentText = "把第二天的虎丘挪到第三天下午，酒店每晚不超过600元"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays[2].stops.map(\.name), ["留园", "虎丘"])
        XCTAssertEqual(model.accommodationMaxNightlyPrice, 600)
        model.undoReconfiguration()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertNil(model.accommodationMaxNightlyPrice)

        // 2. Move to specific clock time (locks the target slot, undoable in one step)
        model.adjustmentText = "把第二天的虎丘挪到第三天下午2点半"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays[2].stops.map(\.name), ["留园", "虎丘"])
        let pinnedLock = model.planLocks.visits.first { $0.placeID == huqiu.id }
        XCTAssertTrue(pinnedLock?.timeText?.hasPrefix("14:30–") == true)
        model.undoReconfiguration()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertNil(model.planLocks.visits.first { $0.placeID == huqiu.id })

        // 3. Ambiguous replacement candidate clarifies without mutating
        model.adjustmentText = "把第二天的虎丘换成苏州"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertTrue(model.noticeMessage?.contains("多个候选") == true)

        // 4. Locked stop cannot be replaced
        model.adjustmentText = "把第一天的拙政园换成寒山寺"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertTrue(model.noticeMessage?.contains("已锁定") == true)

        // 5a. Under walking mode + relaxed 10:00 start, distant Hanshan Temple (~5.5 km from Suzhou Museum)
        //     exceeds its 17:00 closing time — conflict check protects the plan and explains why!
        model.adjustmentText = "把第二天的虎丘换成寒山寺，拙政园时间不动"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays, days)
        XCTAssertTrue(model.noticeMessage?.contains("寒山寺") == true)
        XCTAssertTrue(model.noticeMessage?.contains("17:00") == true)

        // 5b. With transit mode, Hanshan Temple fits cleanly within 07:30–17:00 and undoes in one step
        model.draft.travelMode = .transit
        model.adjustmentText = "把第二天的虎丘换成寒山寺，拙政园时间不动"
        await model.applyAdjustment()
        XCTAssertEqual(model.itineraryDays[1].stops.map(\.name), ["苏州博物馆", "寒山寺"])
        XCTAssertTrue(model.canUndoReconfiguration)
        model.undoReconfiguration()
        XCTAssertEqual(model.itineraryDays, days)
    }

    @MainActor
    private func makeModel() throws -> PlannerViewModel {
        let suiteName = "AnyTravel.ItineraryEditingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-ItineraryEditingTests-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        return PlannerViewModel(
            searchService: MapSearchService(placeLookup: { text, city, interest in
                // Exercise ambiguity, locks and timing without relying on a live map provider.
                var places = DomesticGuideKnowledgeStore.shared.places(for: city.title).filter { $0.name.contains(text) }
                // Keep the ambiguity case independent of the bundled knowledge snapshot.
                if text == "苏州", !places.contains(where: { $0.name == "苏州园林" }) {
                    places.append(TravelPlace(
                        name: "苏州园林", address: "苏州市姑苏区",
                        coordinate: places.first?.coordinate ?? Coordinate(latitude: 31.3, longitude: 120.6),
                        interest: interest
                    ))
                }
                return places
            }),
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
    }

    @MainActor
    private func place(_ name: String, latitude: Double) -> TravelPlace {
        TravelPlace(
            name: name,
            address: "苏州市姑苏区",
            coordinate: Coordinate(latitude: latitude, longitude: 120.6250),
            interest: .culture
        )
    }
}
