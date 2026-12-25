import XCTest
@testable import AnyTravel

@MainActor
final class ComparisonTests: XCTestCase {
    func testAirportReturnPaymentDoesNotMultiplyAndNeverAppearsAsLive() throws {
        let model = PlannerViewModel()
        model.draft.logistics.travelers = 2
        var air = TransportOption(mode: .flight, title: "机票", originName: "重庆", destinationName: "深圳",
                                  direction: .returnTrip, durationMinutes: 129)
        air.airReference = AirReference(direction: .returnTrip, origin: "重庆", destination: "深圳",
            date: "2027-01-04", from: "CKG", to: "SZX", lowCNY: 450, highCNY: 970, durationMinutes: 129, links: [])
        model.returnTransportOptions = [air]
        model.selectedReturnTransportID = air.id
        let estimate = model.transportComparison(air)
        XCTAssertEqual(estimate.totalLowCNY, 900 + estimate.transfer.costCNY)
        XCTAssertEqual(estimate.totalHighCNY, 1940 + estimate.transfer.costCNY)
        XCTAssertEqual(estimate.doorMinutes, 229 + estimate.transfer.minutes)
        XCTAssertEqual(model.expenseLines.first { $0.id == "return-transport" }?.source, .reference)
        model.confirmBooking(kind: .transport, itemID: air.id, note: "", actualAmountCNY: 1280, channel: "飞猪", roomOrFlight: "CZ1234")
        let line = try XCTUnwrap(model.expenseLines.first { $0.id == "return-transport" })
        XCTAssertEqual(line.amountCNY, 1280)
        XCTAssertEqual(line.source, .confirmed)
        XCTAssertEqual(model.bookingConfirmations.first?.roomOrFlight, "CZ1234")
        XCTAssertEqual(model.transportComparison(air).totalLowCNY, 1280 + estimate.transfer.costCNY)
        XCTAssertFalse(model.expenseLines.contains { $0.amountCNY < 0 })
    }

    func testHotelSortAccountsForBothEndsOfEachDayAndManualBudget() throws {
        let model = PlannerViewModel()
        model.draft.dayCount = 3
        let center = Coordinate(latitude: 30.5, longitude: 114.3)
        model.itineraryDays = (0..<3).map { index in
            ItineraryDay(index: index, stops: [TravelPlace(name: "公园", address: "", coordinate: center, interest: .nature)])
        }
        func stay(_ name: String, _ lat: Double, _ rate: Int) -> AccommodationOption {
            AccommodationOption(name: name, address: "", coordinate: Coordinate(latitude: lat, longitude: 114.3),
                attractionDistanceMeters: 0, quotes: [ProviderQuote(provider: .rollingGo, amountCNY: rate, unit: .perNight,
                kind: .live, capturedAt: .now, note: "")])
        }
        let far = stay("远", 30.61, 190), close = stay("近", 30.5, 200)
        model.accommodations = [far,close]
        model.accommodationSort = .lowestPrice
        XCTAssertEqual(model.filteredAccommodations.first?.id, far.id)
        model.accommodationSort = .totalCost
        XCTAssertEqual(model.filteredAccommodations.first?.id, close.id)
        model.confirmBooking(kind: .accommodation, itemID: close.id, note: "", actualAmountCNY: 288, channel: "会员", roomOrFlight: "双床")
        XCTAssertEqual(model.stayComparison(close).totalCostScore, 288)
        XCTAssertEqual(model.expenseLines.first { $0.id == "accommodation" }?.amountCNY, 288)
        model.draft.logistics.ticketBudgetCNY = 0
        XCTAssertEqual(model.expenseLines.first { $0.id == "tickets" }?.amountCNY, 0)
        XCTAssertEqual(model.expenseLines.first { $0.id == "tickets" }?.source, .estimate)
    }

    func testOnlyExpectedDomainsCanOpen() {
        for address in ["https://ctrip.com.invalid", "https://a@ctrip.com", "http://m.ctrip.com", "javascript:alert(1)"] {
            XCTAssertNil(CheckLink(provider: "x", title: "x", url: URL(string: address)!).safeURL)
        }
        XCTAssertNotNil(CheckLink(provider: "x", title: "x", url: URL(string: "https://m.ctrip.com/")!).safeURL)
    }
}
