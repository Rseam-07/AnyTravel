import XCTest
@testable import AnyTravel

@MainActor
final class TourismPlanningTests: XCTestCase {
    func testLocalRouteRefinementShortensDetoursAndProtectsTimeWindows() {
        let stops = [0.0, 0.03, 0.01, 0.02].enumerated().map { index, offset in
            place("景点\(index)", latitude: 31.3, longitude: 120.6 + offset, interest: .nature)
        }
        let planner = RoutePlanner()
        XCTAssertEqual(planner.refineOrder(stops, on: nil).map(\.id),
                       [stops[0], stops[2], stops[3], stops[1]].map(\.id))
        var fixed = stops
        fixed[1] = TravelPlace(id: stops[1].id, name: "预约馆", address: "", coordinate: stops[1].coordinate,
                               interest: .culture, openingHoursToday: "08:00-10:00")
        XCTAssertEqual(planner.refineOrder(fixed, on: nil)[1].id, stops[1].id)
        fixed[1] = TravelPlace(id: stops[1].id, name: "午餐", address: "", coordinate: stops[1].coordinate, interest: .food)
        XCTAssertEqual(planner.refineOrder(fixed, on: nil)[1].id, stops[1].id)
    }

    func testRoutePlannerKeepsNearbyPlacesOnTheSameDay() {
        let westA = place("西片一", latitude: 31.300, longitude: 120.600, interest: .culture)
        let westB = place("西片二", latitude: 31.305, longitude: 120.606, interest: .gardens)
        let eastA = place("东片一", latitude: 31.300, longitude: 121.000, interest: .culture)
        let eastB = place("东片二", latitude: 31.306, longitude: 121.006, interest: .nature)
        let draft = TripDraft(destination: "测试城", dayCount: 2, pace: .relaxed)

        let days = RoutePlanner().orderPlaces(
            [westA, eastA, westB, eastB],
            from: Coordinate(latitude: 31.30, longitude: 120.80),
            draft: draft
        )

        XCTAssertEqual(days.count, 2)
        let dayPrefixes = days.map { Set($0.stops.map { String($0.name.prefix(1)) }) }
        XCTAssertTrue(dayPrefixes.contains(Set(["西"])))
        XCTAssertTrue(dayPrefixes.contains(Set(["东"])))
    }

    func testRoutePlannerPlacesMealAfterAVisitAndNightActivityLast() {
        let places = [
            place("夜游", latitude: 31.302, longitude: 120.602, interest: .night),
            place("午餐", latitude: 31.301, longitude: 120.601, interest: .food),
            place("博物馆", latitude: 31.300, longitude: 120.600, interest: .culture)
        ]
        let draft = TripDraft(destination: "测试城", dayCount: 1, pace: .balanced)

        let stops = RoutePlanner().orderPlaces(
            places,
            from: Coordinate(latitude: 31.3, longitude: 120.6),
            draft: draft
        )[0].stops

        XCTAssertEqual(stops.map(\.interest), [.culture, .food, .night])
    }

    func testRoutePlannerRemovesTheSameVenueReturnedByMultipleSources() {
        let sparseMuseum = TravelPlace(
            name: "天津博物馆",
            address: "天津市河西区",
            coordinate: Coordinate(latitude: 39.08475, longitude: 117.22492),
            interest: .culture,
            source: "Apple Maps"
        )
        let detailedMuseum = TravelPlace(
            name: "天津博物馆（文化中心馆区）",
            address: "天津市河西区平江道62号",
            coordinate: Coordinate(latitude: 39.08480, longitude: 117.22498),
            interest: .culture,
            source: "高德地图",
            openingHoursToday: "09:00-16:30"
        )
        let nearbyLibrary = place(
            "天津图书馆",
            latitude: 39.08310,
            longitude: 117.22250,
            interest: .culture
        )

        let days = RoutePlanner().orderPlaces(
            [sparseMuseum, nearbyLibrary, detailedMuseum],
            from: Coordinate(latitude: 39.0842, longitude: 117.2240),
            draft: TripDraft(destination: "天津市", dayCount: 1)
        )
        let stops = days.flatMap(\.stops)

        XCTAssertEqual(stops.count, 2)
        XCTAssertEqual(stops.filter { $0.name.contains("天津博物馆") }.count, 1)
        XCTAssertEqual(stops.first(where: { $0.name.contains("天津博物馆") })?.source, "高德地图")
    }

    func testRoutePlannerKeepsSameNamedBranchesThatAreFarApart() {
        let downtown = place("城市书房", latitude: 39.084, longitude: 117.225, interest: .culture)
        let riverside = place("城市书房", latitude: 39.084, longitude: 117.245, interest: .culture)

        let stops = RoutePlanner().orderPlaces(
            [downtown, riverside],
            from: Coordinate(latitude: 39.084, longitude: 117.235),
            draft: TripDraft(destination: "天津市", dayCount: 1)
        ).flatMap(\.stops)

        XCTAssertEqual(stops.count, 2)
    }

    func testPrimarySelectedAttractionGetsLongerVisitThanSupplement() {
        let primary = TravelPlace(
            name: "主游览点",
            address: "测试地址",
            coordinate: Coordinate(latitude: 31.30, longitude: 120.60),
            interest: .culture,
            planningPriority: .primary
        )
        let supplemental = TravelPlace(
            name: "顺路补充点",
            address: "测试地址",
            coordinate: Coordinate(latitude: 31.31, longitude: 120.61),
            interest: .culture,
            planningPriority: .supplemental
        )
        let policy = TourismPlanningPolicy()

        XCTAssertGreaterThan(
            policy.visitMinutes(for: primary, pace: .relaxed),
            policy.visitMinutes(for: supplemental, pace: .relaxed)
        )
    }

    func testPlannerPanelMetricsHaveThreeOrderedDetentsAndSnapToTheClosestOne() {
        let metrics = PlannerPanelLayout.metrics(containerHeight: 844, safeAreaTop: 59)

        XCTAssertLessThan(metrics.compact, metrics.medium)
        XCTAssertLessThan(metrics.medium, metrics.expanded)
        XCTAssertEqual(metrics.closestDetent(to: metrics.compact + 4), .compact)
        XCTAssertEqual(metrics.closestDetent(to: metrics.medium - 3), .medium)
        XCTAssertEqual(metrics.closestDetent(to: metrics.expanded - 5), .expanded)
        XCTAssertGreaterThan(metrics.expanded, 700)
    }

    func testFoodStopCarriesLunchWithoutDuplicateGenericMeal() {
        let day = ItineraryDay(index: 0, stops: [
            place("博物馆", latitude: 31.300, longitude: 120.600, interest: .culture),
            place("本地午餐", latitude: 31.302, longitude: 120.602, interest: .food)
        ])

        let schedule = ScheduleBuilder().build(
            for: day,
            pace: .relaxed,
            accommodation: nil,
            travelMode: .walking
        )

        XCTAssertFalse(schedule.contains { $0.title == "午餐与休息" })
        XCTAssertTrue(schedule.first(where: { $0.title == "本地午餐" })?.detail.contains("兼作正餐") == true)
        XCTAssertTrue(schedule.contains { $0.title == "前往本地午餐" })
    }

    func testScheduleKeepsEverySelectedStopEvenWhenTheDayIsOverCapacity() {
        let day = ItineraryDay(index: 0, stops: [
            place("博物馆", latitude: 31.300, longitude: 120.600, interest: .culture),
            place("园林甲", latitude: 31.302, longitude: 120.602, interest: .gardens),
            place("园林乙", latitude: 31.304, longitude: 120.604, interest: .gardens),
            place("夜游", latitude: 31.306, longitude: 120.606, interest: .night)
        ])

        let schedule = ScheduleBuilder().build(for: day, pace: .relaxed, accommodation: nil)
        let scheduledPlaceIDs = Set(schedule.compactMap(\.placeID))

        XCTAssertEqual(scheduledPlaceIDs, Set(day.stops.map(\.id)))
    }

    func testNightActivityStartsAfterTheNightWindowAndIncludesRest() throws {
        let day = ItineraryDay(index: 0, stops: [
            place("园林", latitude: 31.300, longitude: 120.600, interest: .gardens),
            place("夜游", latitude: 31.301, longitude: 120.601, interest: .night)
        ])

        let schedule = ScheduleBuilder().build(for: day, pace: .relaxed, accommodation: nil)
        let night = try XCTUnwrap(schedule.first { $0.title == "夜游" })

        XCTAssertTrue(night.timeText.hasPrefix("18:30"))
        XCTAssertTrue(schedule.contains { $0.title == "午后留白与晚餐" })
        XCTAssertTrue(schedule.contains { $0.title == "午餐与休息" })
    }

    func testLockedVisitKeepsItsFeasibleTimeRange() throws {
        let stop = place("园林", latitude: 31.300, longitude: 120.600, interest: .gardens)
        let day = ItineraryDay(index: 0, stops: [stop])
        let lock = LockedVisit(
            placeID: stop.id,
            placeName: stop.name,
            dayIndex: 0,
            orderIndex: 0,
            timeText: "10:30–12:30"
        )

        let schedule = ScheduleBuilder().build(
            for: day,
            pace: .relaxed,
            accommodation: nil,
            lockedVisits: [lock]
        )
        let visit = try XCTUnwrap(schedule.first { $0.placeID == stop.id })

        XCTAssertEqual(visit.timeText, "10:30–12:30")
        XCTAssertTrue(visit.detail.contains("已锁定此时段"))
    }

    func testFamilyHeavyDayIsReportedAsOverCapacity() {
        let day = ItineraryDay(index: 0, stops: [
            place("亲子馆一", latitude: 31.300, longitude: 120.600, interest: .family),
            place("亲子馆二", latitude: 31.310, longitude: 120.610, interest: .family)
        ])

        let assessment = TourismDayAssessmentService().assess(
            day: day,
            pace: .relaxed,
            mode: .transit,
            actualTravelMinutes: 35
        )

        XCTAssertTrue(assessment.isOverCapacity)
        XCTAssertTrue(assessment.detail.contains("减一站或增加一天"))
    }

    func testOpeningHoursDelayAVisitInsteadOfPretendingTheVenueIsOpen() throws {
        let day = ItineraryDay(index: 0, stops: [
            TravelPlace(
                name: "午后展馆",
                address: "测试地址",
                coordinate: Coordinate(latitude: 31.300, longitude: 120.600),
                interest: .culture,
                openingHoursToday: "13:00-17:00"
            )
        ])

        let schedule = ScheduleBuilder().build(for: day, pace: .relaxed, accommodation: nil)
        let visit = try XCTUnwrap(schedule.first { $0.title == "午后展馆" })

        XCTAssertTrue(schedule.contains { $0.title == "等候开门与附近慢逛" })
        XCTAssertEqual(visit.timeText, "13:00–15:15")
        XCTAssertTrue(visit.detail.contains("今日营业13:00–17:00"))
    }

    func testWeeklyOpeningHoursUseThePlannedWeekday() throws {
        let tuesday = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 8)))
        let venue = TravelPlace(
            name: "每周一休息的展馆",
            address: "测试地址",
            coordinate: Coordinate(latitude: 31.300, longitude: 120.600),
            interest: .culture,
            openingHoursWeek: "Mo off; Tu-Su 09:00-17:00"
        )

        let state = TourismPlanningPolicy().openingState(for: venue, on: tuesday)

        XCTAssertEqual(state, .open(.init(startMinute: 9 * 60, endMinute: 17 * 60)))
    }

    func testRoutePlannerMovesRegularMondayClosureToAnotherDay() throws {
        let monday = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 9, day: 7)))
        let museum = place("苏州博物馆", latitude: 31.325, longitude: 120.621, interest: .culture)
        let garden = place("金鸡湖", latitude: 31.316, longitude: 120.680, interest: .nature)
        let draft = TripDraft(
            destination: "苏州",
            dayCount: 2,
            logistics: TripLogistics(startDate: monday)
        )

        let days = RoutePlanner().orderPlaces(
            [museum, garden],
            from: museum.coordinate,
            draft: draft
        )

        XCTAssertFalse(days[0].stops.contains { $0.name == "苏州博物馆" })
        XCTAssertTrue(days[1].stops.contains { $0.name == "苏州博物馆" })
    }

    func testArrivalConstraintMovesTheFirstVisitAndExplainsTheBuffer() throws {
        let day = ItineraryDay(index: 0, stops: [
            place("园林", latitude: 31.300, longitude: 120.600, interest: .gardens)
        ])
        let constraints = TourismDayConstraints(
            earliestStartMinute: 14 * 60,
            startNote: "抵达后先接驳和安顿"
        )

        let schedule = ScheduleBuilder().build(
            for: day,
            pace: .relaxed,
            accommodation: nil,
            constraints: constraints
        )
        let visit = try XCTUnwrap(schedule.first { $0.title == "园林" })

        XCTAssertEqual(schedule.first?.title, "抵达、接驳与安顿")
        XCTAssertEqual(visit.timeText, "15:30–17:30")
        XCTAssertTrue(schedule.first?.detail.contains("先接驳和安顿") == true)
    }

    func testReturnConstraintFlagsAPlanThatEndsAfterTheLeaveByTime() {
        let day = ItineraryDay(index: 0, stops: [
            place("园林", latitude: 31.300, longitude: 120.600, interest: .gardens),
            place("博物馆", latitude: 31.301, longitude: 120.601, interest: .culture)
        ])
        let constraints = TourismDayConstraints(
            latestEndMinute: 15 * 60,
            endNote: "为返程高铁留出进站时间"
        )

        let schedule = ScheduleBuilder().build(
            for: day,
            pace: .relaxed,
            accommodation: nil,
            constraints: constraints
        )

        XCTAssertTrue(schedule.contains { $0.title == "返程前需要调整" })
        XCTAssertTrue(schedule.contains { $0.timeText == "需在15:00前" })
        XCTAssertFalse(schedule.contains { $0.title == "离开游览区，前往返程枢纽" })
    }

    func testDomesticClosureMissedTrainAndFamilySlowWalkDiagnostics() throws {
        let shanghaiTZ = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = shanghaiTZ
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 9)))
        let tuesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 8, hour: 9)))

        // 1. Monday closure sample across Suzhou, Hangzhou, Shanghai, Beijing:
        //    pinned Monday visit surfaces exact station conflict and actionable adjustment.
        let teaMuseum = place("中国茶叶博物馆", latitude: 30.244, longitude: 120.123, interest: .culture)
        let westLake = place("西湖", latitude: 30.250, longitude: 120.145, interest: .nature)
        let hangzhouDay = ItineraryDay(index: 0, stops: [teaMuseum, westLake])
        let mondaySchedule = ScheduleBuilder().build(
            for: hangzhouDay,
            pace: .relaxed,
            accommodation: nil,
            plannedDate: monday,
            timeZone: shanghaiTZ
        )
        let closedItem = try XCTUnwrap(mondaySchedule.first { $0.placeID == teaMuseum.id })
        XCTAssertTrue(closedItem.hasTimeConflict)
        XCTAssertEqual(closedItem.conflictKind, .venueClosed)
        XCTAssertTrue(closedItem.suggestedAdjustment?.contains("中国茶叶博物馆") == true)
        XCTAssertTrue(closedItem.suggestedAdjustment?.contains("非闭馆日") == true)

        let closedAssessment = TourismDayAssessmentService().assess(
            day: hangzhouDay,
            pace: .relaxed,
            mode: .transit,
            plannedDate: monday,
            schedule: mondaySchedule,
            timeZone: shanghaiTZ
        )
        XCTAssertTrue(closedAssessment.hasConflicts)
        XCTAssertEqual(closedAssessment.conflicts.first?.stationTitle, "中国茶叶博物馆")
        XCTAssertTrue(closedAssessment.title.contains("中国茶叶博物馆"))
        XCTAssertTrue(closedAssessment.badges.contains("1处需预约"))

        // 2. Family slow-walk + actual route leg time sample (Beijing: Forbidden City -> Badaling Great Wall):
        //    young child + stroller + real 85-minute transit leg pushes Great Wall past 16:00 closing.
        let palace = place("故宫博物院", latitude: 39.916, longitude: 116.397, interest: .gardens)
        let greatWall = place("八达岭长城", latitude: 40.359, longitude: 116.020, interest: .gardens)
        let beijingDay = ItineraryDay(index: 0, stops: [palace, greatWall])
        let familyLogistics = TripLogistics(
            travelers: 3,
            adults: 2,
            childrenAges: [4],
            mobilityNeed: .stroller
        )
        let legMap = [ScheduleBuilder.LegKey(sourceID: palace.id, destinationID: greatWall.id): 85]
        let familySchedule = ScheduleBuilder().build(
            for: beijingDay,
            pace: .relaxed,
            accommodation: nil,
            travelMode: .transit,
            plannedDate: tuesday,
            legTravelMinutes: legMap,
            logistics: familyLogistics,
            timeZone: shanghaiTZ
        )
        let transferItem = try XCTUnwrap(familySchedule.first { $0.title == "前往八达岭长城" })
        XCTAssertTrue(transferItem.detail.contains("地图实测路网耗时"))
        XCTAssertTrue(transferItem.detail.contains("慢行缓冲"))
        let wallItem = try XCTUnwrap(familySchedule.first { $0.placeID == greatWall.id })
        XCTAssertTrue(wallItem.hasTimeConflict)
        XCTAssertEqual(wallItem.conflictKind, .beyondClosingHours)
        XCTAssertTrue(wallItem.suggestedAdjustment?.contains("八达岭长城") == true)
        XCTAssertTrue(wallItem.suggestedAdjustment?.contains("16:00") == true)

        // 3. Missed last-train / cross-station return cutoff sample (Shanghai <-> Suzhou):
        //    arriving at 苏州站 on Day 1 and departing from 苏州园区站 at 16:30 on Day 2 flags cross-station
        //    buffer and names the offending final stop when schedule overruns cutoff.
        let suiteName = "AnyTravel.TourismPlanningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-TourismFeasibility-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        model.phase = .ready
        model.draft.destination = "苏州"
        model.draft.logistics.origin = "上海"
        model.draft.logistics.startDate = tuesday
        let zhuozheng = place("拙政园", latitude: 31.326, longitude: 120.625, interest: .gardens)
        let liuyuan = place("留园", latitude: 31.317, longitude: 120.590, interest: .gardens)
        let hanshan = place("寒山寺", latitude: 31.312, longitude: 120.569, interest: .gardens)
        model.itineraryDays = [
            ItineraryDay(index: 0, stops: [zhuozheng]),
            ItineraryDay(index: 1, stops: [liuyuan, hanshan])
        ]
        let outboundArrival = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 8, hour: 10, minute: 15)))
        let returnDeparture = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 9, hour: 16, minute: 30)))
        let suzhouStation = AccessPoint(name: "苏州站", coordinate: Coordinate(latitude: 31.330, longitude: 120.610), kind: .rail)
        let sipStation = AccessPoint(name: "苏州园区站", coordinate: Coordinate(latitude: 31.340, longitude: 120.710), kind: .rail)
        let outboundTrain = TransportOption(
            mode: .train,
            title: "G7008 · 上海站→苏州站",
            originName: "上海站",
            destinationName: "苏州站",
            direction: .outbound,
            arrivalTime: outboundArrival,
            arrivalAccessPoint: suzhouStation
        )
        let returnTrain = TransportOption(
            mode: .train,
            title: "G7021 · 苏州园区站→上海虹桥",
            originName: "苏州园区站",
            destinationName: "上海虹桥",
            direction: .returnTrip,
            departureTime: returnDeparture,
            arrivalAccessPoint: sipStation
        )
        model.transportOptions = [outboundTrain]
        model.selectedTransportID = outboundTrain.id
        model.returnTransportOptions = [returnTrain]
        model.selectedReturnTransportID = returnTrain.id
        model.selectedDayIndex = 1

        let day2Schedule = model.currentSchedule
        let departureBoundary = try XCTUnwrap(day2Schedule.first { $0.conflictKind == .missedDepartureCutoff })
        XCTAssertTrue(departureBoundary.hasTimeConflict)
        XCTAssertTrue(departureBoundary.detail.contains("苏州站"))
        XCTAssertTrue(departureBoundary.detail.contains("苏州园区站"))
        XCTAssertTrue(departureBoundary.suggestedAdjustment?.contains("寒山寺") == true)

        let day2Assessment = try XCTUnwrap(model.currentDayTourismAssessment)
        XCTAssertTrue(day2Assessment.hasConflicts)
        XCTAssertEqual(day2Assessment.conflicts.first?.stationTitle, "寒山寺")
        XCTAssertTrue(day2Assessment.detail.contains("寒山寺"))
    }

    func testAsiaVenueSchedulesUseLocalWeekdaysAndFlagClosures() throws {
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        let seoul = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        // 2026-09-08 is a Tuesday; 2026-09-07 is a Monday.
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 7, hour: 9)))
        let tuesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 8, hour: 9)))
        let policy = TourismPlanningPolicy()

        let palace = TravelPlace(
            name: "景福宫", address: "", coordinate: Coordinate(latitude: 37.5796, longitude: 126.9770),
            interest: .gardens
        )
        if case let .normallyClosed(note) = policy.openingState(for: palace, on: tuesday, timeZone: seoul) {
            XCTAssertTrue(note.contains("闭馆"))
        } else {
            XCTFail("Gyeongbokgung is regularly closed on Tuesdays")
        }
        if case let .open(window) = policy.openingState(for: palace, on: monday, timeZone: seoul) {
            XCTAssertEqual(window.startMinute, 9 * 60)
            XCTAssertEqual(window.endMinute, 18 * 60)
        } else {
            XCTFail("Gyeongbokgung should open on Monday")
        }

        let temple = TravelPlace(
            name: "清水寺", address: "", coordinate: Coordinate(latitude: 34.9949, longitude: 135.7850),
            interest: .gardens
        )
        if case let .open(window) = policy.openingState(for: temple, on: monday, timeZone: tokyo) {
            XCTAssertEqual(window.endMinute, 18 * 60)
        } else {
            XCTFail("Kiyomizu-dera should have regular opening hours")
        }
        XCTAssertTrue(policy.requiresAdvanceReservation(
            TravelPlace(name: "东京晴空塔", address: "", coordinate: Coordinate(latitude: 35.71, longitude: 139.81),
                        interest: .gardens)
        ))

        // A different weekday in another timezone must not leak the Monday closure.
        let garden = TravelPlace(
            name: "清水寺", address: "", coordinate: Coordinate(latitude: 34.9949, longitude: 135.7850),
            interest: .gardens
        )
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        if case let .normallyClosed = policy.openingState(for: garden, on: monday, timeZone: shanghai) {
            XCTFail("Kiyomizu-dera is not in the regular Monday-closure list")
        }
    }

    func testReadinessChecklistReflectsFactsAndSkipState() throws {
        let suiteName = "AnyTravel.TourismPlanningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-Readiness-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        func items() -> [String: TripReadinessItem] {
            Dictionary(uniqueKeysWithValues: model.readinessItems.map { ($0.id, $0) })
        }
        model.phase = .ready
        model.draft.destination = "苏州"
        model.draft.logistics.startDate = nil
        model.draft.logistics.endDate = nil
        var hill = place("虎丘", latitude: 31.338, longitude: 120.577, interest: .gardens)
        model.itineraryDays = [ItineraryDay(index: 0, stops: [hill])]

        XCTAssertEqual(items()["dates"]?.state, .actionable)
        XCTAssertEqual(items()["outbound"]?.state, .actionable)
        XCTAssertEqual(items()["stay"]?.state, .actionable)
        XCTAssertEqual(items()["tickets"]?.state, .actionable)

        model.draft.logistics.startDate = Date(timeIntervalSince1970: 1_800_000_000)
        model.draft.logistics.endDate = Date(timeIntervalSince1970: 1_800_172_800)
        XCTAssertEqual(items()["dates"]?.state, .ready)

        model.draft.logistics.skipAccommodation = true
        XCTAssertEqual(items()["stay"]?.state, .skipped)
        model.draft.logistics.skipAccommodation = false
        let hotel = AccommodationOption(
            name: "苏州河畔旅居", address: "苏州市姑苏区",
            coordinate: Coordinate(latitude: 31.32, longitude: 120.62),
            attractionDistanceMeters: 500
        )
        model.accommodations = [hotel]
        model.selectedAccommodationID = hotel.id
        XCTAssertEqual(items()["stay"]?.state, .actionable)
        model.bookingConfirmations = [
            BookingConfirmation(kind: .accommodation, itemID: hotel.id, title: hotel.name)
        ]
        XCTAssertEqual(items()["stay"]?.state, .ready)
        model.bookingConfirmations = []
        model.toggleChecklistSkip("stay")
        XCTAssertEqual(items()["stay"]?.state, .skipped)
        model.toggleChecklistSkip("stay")
        XCTAssertEqual(items()["stay"]?.state, .actionable)

        let train = TransportOption(
            mode: .train, title: "G7008 · 上海→苏州",
            originName: "上海站", destinationName: "苏州站", direction: .outbound
        )
        model.transportOptions = [train]
        model.selectedTransportID = train.id
        XCTAssertEqual(items()["outbound"]?.state, .actionable)
        model.bookingConfirmations = [
            BookingConfirmation(kind: .transport, itemID: train.id, title: train.title)
        ]
        XCTAssertEqual(items()["outbound"]?.state, .ready)
        XCTAssertEqual(items()["return"]?.state, .actionable)

        model.toggleChecklistSkip("tickets")
        XCTAssertEqual(items()["tickets"]?.state, .skipped)
        model.toggleChecklistSkip("tickets")
        hill.ticketQuote = ProviderQuote(
            provider: .qunar, amountCNY: 80, unit: .perPerson, kind: .live, note: "测试票价"
        )
        model.itineraryDays = [ItineraryDay(index: 0, stops: [hill])]
        XCTAssertEqual(items()["tickets"]?.state, .ready)
        XCTAssertNotNil(items()["budget"])
        XCTAssertEqual(model.readinessPendingCount, items().values.filter { $0.state == .actionable }.count)
    }

    func testBudgetSavingSuggestionsRespectLocksAndApplyWithUndo() throws {
        let suiteName = "AnyTravel.TourismPlanningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-BudgetSaving-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        model.phase = .ready
        model.draft.destination = "苏州"
        model.draft.logistics.travelers = 1
        model.draft.logistics.startDate = Calendar.current.startOfDay(for: .now)
        model.draft.logistics.endDate = Calendar.current.date(byAdding: .day, value: 2, to: model.draft.logistics.startDate!)
        let coordinate = Coordinate(latitude: 31.32, longitude: 120.62)
        func hotel(_ name: String, _ price: Int) -> AccommodationOption {
            AccommodationOption(
                name: name, address: "苏州市姑苏区", coordinate: coordinate,
                attractionDistanceMeters: 500,
                quotes: [ProviderQuote(
                    provider: .rollingGo, amountCNY: price, unit: .perNight,
                    kind: .live, note: "测试每晚价"
                )]
            )
        }
        let expensive = hotel("贵住处", 400)
        let cheap = hotel("便宜住处", 250)
        model.accommodations = [expensive, cheap]
        model.selectedAccommodationID = expensive.id

        func train(_ title: String, _ price: Int) -> TransportOption {
            TransportOption(
                mode: .train, title: title, originName: "上海站", destinationName: "苏州站",
                direction: .outbound,
                quotes: [ProviderQuote(
                    provider: .railway12306, amountCNY: price, unit: .perPerson,
                    kind: .live, note: "测试票价"
                )]
            )
        }
        let expensiveTrain = train("G1 · 上海→苏州", 200)
        let cheapTrain = train("G2 · 上海→苏州", 120)
        model.transportOptions = [expensiveTrain, cheapTrain]
        model.selectedTransportID = expensiveTrain.id

        let suggestions = model.budgetSavingSuggestions
        let stay = try XCTUnwrap(suggestions.first { $0.kind == .accommodation })
        XCTAssertEqual(stay.savingCNY, 300)
        let outbound = try XCTUnwrap(suggestions.first { $0.kind == .outboundTransport })
        XCTAssertEqual(outbound.savingCNY, 80)
        XCTAssertNil(suggestions.first { $0.kind == .returnTransport })

        model.applyBudgetSavingSuggestion(stay)
        XCTAssertEqual(model.selectedAccommodationID, cheap.id)
        XCTAssertTrue(model.canUndoReconfiguration)
        model.undoReconfiguration()
        XCTAssertEqual(model.selectedAccommodationID, expensive.id)

        model.planLocks.accommodationID = expensive.id
        XCTAssertNil(model.budgetSavingSuggestions.first { $0.kind == .accommodation })
        model.planLocks.accommodationID = nil
        model.bookingConfirmations = [
            BookingConfirmation(kind: .accommodation, itemID: expensive.id, title: expensive.name)
        ]
        XCTAssertNil(model.budgetSavingSuggestions.first { $0.kind == .accommodation })
        model.bookingConfirmations = []
        model.planLocks.outboundTransportID = expensiveTrain.id
        XCTAssertNil(model.budgetSavingSuggestions.first { $0.kind == .outboundTransport })
        model.planLocks.outboundTransportID = nil
        model.applyBudgetSavingSuggestion(outbound)
        XCTAssertEqual(model.selectedTransportID, cheapTrain.id)
    }

    func testPlaceNoteIsStoredInScheduleAndUndoable() throws {
        let suiteName = "AnyTravel.TourismPlanningTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-PlaceNote-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        let place = place("拙政园", latitude: 31.3265, longitude: 120.6251, interest: .gardens)
        model.phase = .ready
        model.draft.destination = "苏州"
        model.itineraryDays = [ItineraryDay(index: 0, stops: [place])]

        model.updatePlaceNote("  预约了上午场  ", for: place, in: 0)
        XCTAssertEqual(model.itineraryDays[0].stops[0].note, "预约了上午场")
        let schedule = ScheduleBuilder().build(for: model.itineraryDays[0], pace: .relaxed, accommodation: nil)
        XCTAssertTrue(schedule.contains { $0.detail.contains("备注：预约了上午场") })
        XCTAssertTrue(model.canUndoItineraryChange)
        model.undoItineraryChange(refreshRoute: false)
        XCTAssertNil(model.itineraryDays[0].stops[0].note)

        model.updatePlaceNote("带身份证", for: place, in: 0)
        model.updatePlaceNote("   ", for: place, in: 0)
        XCTAssertNil(model.itineraryDays[0].stops[0].note)
    }

    private func place(
        _ name: String,
        latitude: Double,
        longitude: Double,
        interest: TripInterest
    ) -> TravelPlace {
        TravelPlace(
            name: name,
            address: "测试地址",
            coordinate: Coordinate(latitude: latitude, longitude: longitude),
            interest: interest
        )
    }
}
