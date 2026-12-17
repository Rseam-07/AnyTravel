import XCTest
@testable import AnyTravel

final class PlannerIntentParserTests: XCTestCase {
    private let parser = PlannerIntentParser()

    func testHotelLimitAndOrdinalAreNotTheTripBudgetOrDuration() {
        let intent = parser.parse("第2天住酒店，每晚不超过500元")
        XCTAssertNil(intent.dayCount)
        XCTAssertEqual(parser.parse("玩4天，第 2 天住酒店").dayCount, 4)
        XCTAssertNil(parser.parse("第 2 天住酒店").dayCount)
        XCTAssertNil(parser.parse("不想去故宫").destination)
        XCTAssertNil(parser.parse("去掉拙政园").destination)
        XCTAssertNil(intent.budgetPerPerson)
        XCTAssertEqual(parser.parse("人均3000元，酒店每晚不超过500元").budgetPerPerson, 3000)
        XCTAssertFalse(parser.parse("把第2天的故宫挪到第3天上午").isRecognized)
        XCTAssertFalse(parser.parse("把第2天的北海公园换成寒山寺").isRecognized)
    }

    func testParsesAfternoonClockAndPlaceReplacement() {
        XCTAssertEqual(
            parser.dayMove("把第二天的颐和园挪到第三天下午，酒店每晚最多500元"),
            .init(from: 1, to: 2, name: "颐和园", slot: .afternoon, protectedName: nil, nightlyCap: 500)
        )
        XCTAssertEqual(
            parser.dayMove("把第一天的留园调到第一天下午2点半"),
            .init(from: 0, to: 0, name: "留园", slot: .clock(14 * 60 + 30), protectedName: nil, nightlyCap: nil)
        )
        XCTAssertEqual(
            parser.dayMove("把第二天的虎丘改到第三天10:15"),
            .init(from: 1, to: 2, name: "虎丘", slot: .clock(10 * 60 + 15), protectedName: nil, nightlyCap: nil)
        )
        XCTAssertNil(parser.dayMove("把第一天的留园挪到第一天"))
        XCTAssertEqual(
            parser.placeReplacement("把第二天的虎丘换成寒山寺，故宫时间不动"),
            .init(dayIndex: 1, oldName: "虎丘", newName: "寒山寺", protectedName: "故宫", nightlyCap: nil)
        )
        XCTAssertNil(parser.placeReplacement("把行程改成4天"))
    }

    func testParsesPaceAndRemovesAnInterest() {
        let intent = parser.parse("不要博物馆，轻松一点")

        XCTAssertEqual(intent.pace, .relaxed)
        XCTAssertEqual(intent.removedInterests, [.culture])
        XCTAssertTrue(intent.addedInterests.isEmpty)
        XCTAssertNil(intent.excludedPlaceTerm)
    }

    func testParsesDaysBudgetAndTransport() {
        let intent = parser.parse("改成4天，预算每人5000元，公交优先")

        XCTAssertEqual(intent.dayCount, 4)
        XCTAssertEqual(intent.budgetPerPerson, 5_000)
        XCTAssertEqual(intent.travelMode, .transit)
    }

    func testClampsRequestedDaysToSupportedRange() {
        XCTAssertEqual(parser.parse("安排20天").dayCount, 7)
        XCTAssertEqual(parser.parse("安排0天").dayCount, 1)
    }

    func testExtractsAnUnknownPlaceForRemoval() {
        let intent = parser.parse("去掉拙政园")

        XCTAssertEqual(intent.excludedPlaceTerm, "拙政园")
        XCTAssertTrue(intent.removedInterests.isEmpty)
    }

    func testUnrecognizedTextDoesNotPretendToChangeThePlan() {
        XCTAssertFalse(parser.parse("天气怎么样").isRecognized)
    }

    func testCityIsDistinctFromNamedStopsAndHotelCap() throws {
        let intent = parser.parse("从广州出发，2027-03-03到2027-03-05，2人去潮州玩3天，高铁为主，想去广济桥和开元寺，酒店每晚不要超过600元，帮我规划。")
        XCTAssertEqual(intent.destination, "潮州")
        XCTAssertEqual(intent.origin, "广州")
        XCTAssertEqual(intent.requestedPlaces, ["广济桥", "开元寺"])
        XCTAssertEqual(intent.dayCount, 3)
        XCTAssertEqual(intent.travelers, 2)
        XCTAssertEqual(intent.accommodationMaxPrice, 600)
        XCTAssertNil(intent.budgetPerPerson)
        XCTAssertNil(intent.excludedPlaceTerm)
        XCTAssertEqual(intent.longDistanceMode, .train)
        XCTAssertEqual(Calendar.current.component(.year, from: try XCTUnwrap(intent.startDate)), 2027)
    }

    func testIndependentRequestShapesDoNotDependOnACityList() throws {
        let intent = parser.parse("深圳到福冈玩三天，下周六出发，三个人，2间房，人均4500，想去大濠公园和福冈市博物馆，不要夜游")
        XCTAssertEqual(intent.origin, "深圳")
        XCTAssertEqual(intent.destination, "福冈")
        XCTAssertEqual(intent.dayCount, 3)
        XCTAssertEqual(intent.travelers, 3)
        XCTAssertEqual(intent.rooms, 2)
        XCTAssertEqual(intent.budgetPerPerson, 4500)
        XCTAssertEqual(intent.requestedPlaces, ["大濠公园", "福冈市博物馆"])
        XCTAssertEqual(intent.removedInterests, [.night])
        XCTAssertTrue(intent.addedInterests.isSuperset(of: [.culture, .nature]))
        XCTAssertEqual(Calendar.current.component(.weekday, from: try XCTUnwrap(intent.startDate)), 7)
        XCTAssertEqual(parser.parse("北京两日游，想去颐和园和天坛公园").requestedPlaces, ["颐和园", "天坛公园"])
        XCTAssertEqual(parser.parse("河内三日游").destination, "河内")
        XCTAssertEqual(parser.addition("第二天加上太平山顶")?.name, "太平山顶")
        XCTAssertEqual(parser.addition("把铃木大拙馆加入金泽到第三天")?.day, 2)
        XCTAssertNil(parser.parse("日期改成2027-03-04到2027-03-06").destination)
        XCTAssertNil(parser.parse("不想去博物馆").destination)
        XCTAssertEqual(parser.parse("明天去南昌玩两天").destination, "南昌")
    }

    func testParsesAnOpenTravelRequest() throws {
        let intent = parser.parse("从上海出发，两个人去苏州玩4天，5月2日到5月5日，优先高铁，酒店每晚不超过600元并按价格最低排序，帮我规划")

        XCTAssertEqual(intent.origin, "上海")
        XCTAssertEqual(intent.destination, "苏州")
        XCTAssertEqual(intent.travelers, 2)
        XCTAssertEqual(intent.dayCount, 4)
        XCTAssertEqual(intent.longDistanceMode, .train)
        XCTAssertEqual(intent.accommodationMaxPrice, 600)
        XCTAssertEqual(intent.accommodationSort, .lowestPrice)
        XCTAssertTrue(intent.shouldGeneratePlan)
        XCTAssertNotNil(intent.startDate)
        XCTAssertNotNil(intent.endDate)
    }
}

@MainActor
final class PlannerDateAdjustmentTests: XCTestCase {
    func testDayAndDateControlsCanMoveBackwardAndStaySynchronized() throws {
        let model = PlannerViewModel()
        model.draft.dayCount = 4
        model.setDatesEnabled(true)
        let originalStart = try XCTUnwrap(model.draft.logistics.startDate)
        let originalEnd = try XCTUnwrap(model.draft.logistics.endDate)

        model.adjustStartDate(by: -1)
        XCTAssertLessThan(model.draft.logistics.startDate ?? originalStart, originalStart)
        XCTAssertLessThan(model.draft.logistics.endDate ?? originalEnd, originalEnd)

        model.adjustDayCount(by: -1)
        XCTAssertEqual(model.draft.dayCount, 3)
        let start = try XCTUnwrap(model.draft.logistics.startDate)
        let end = try XCTUnwrap(model.draft.logistics.endDate)
        XCTAssertEqual(Calendar.current.dateComponents([.day], from: start, to: end).day, 2)
    }

    func testAccommodationFiltersUseRealPricesAndDistance() {
        let model = PlannerViewModel()
        model.accommodations = [
            AccommodationOption(
                name: "近处酒店",
                address: "近处",
                coordinate: Coordinate(latitude: 31.3, longitude: 120.6),
                attractionDistanceMeters: 1_200,
                quotes: [ProviderQuote(provider: .rollingGo, amountCNY: 480, unit: .perNight, kind: .live, note: "实时价")]
            ),
            AccommodationOption(
                name: "远处酒店",
                address: "远处",
                coordinate: Coordinate(latitude: 31.4, longitude: 120.7),
                attractionDistanceMeters: 8_000,
                quotes: [ProviderQuote(provider: .rollingGo, amountCNY: 880, unit: .perNight, kind: .live, note: "实时价")]
            )
        ]

        model.accommodationMaxNightlyPrice = 600
        model.accommodationMaxAttractionDistanceMeters = 2_000
        XCTAssertEqual(model.filteredAccommodations.map(\.name), ["近处酒店"])
    }
}
