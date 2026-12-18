import XCTest
import MapKit
@testable import AnyTravel

@MainActor
final class RollingGoDirectClientTests: XCTestCase {
    override func tearDown() {
        RollingGoURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testSearchMapsSSEHotelAndConvertsStayTotalToNightlyPrice() async throws {
        RollingGoURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://mcp.rollinggo.cn/mcp")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer rolling-test-key")
            let requestBody = try RollingGoURLProtocol.bodyData(from: request)
            let requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
            let parameters = try XCTUnwrap(requestJSON["params"] as? [String: Any])
            XCTAssertEqual(parameters["name"] as? String, "searchHotels")

            let hotelPayload: [String: Any] = [
                "hotelInformationList": [[
                    "hotelId": 81001,
                    "bookingUrl": "https://example.com/hotel/81001",
                    "name": "苏州河畔旅居",
                    "brand": "测试品牌",
                    "address": "苏州市姑苏区",
                    "latitude": 31.32,
                    "longitude": 120.62,
                    "starRating": 4.5,
                    "price": [
                        "message": "2晚总价",
                        "hasPrice": true,
                        "currency": "CNY",
                        "lowestPrice": 224
                    ],
                    "description": "<p>临河而居</p>",
                    "hotelAmenities": ["Wi-Fi", "早餐"],
                    "tags": ["近景点"]
                ]]
            ]
            let hotelData = try JSONSerialization.data(withJSONObject: hotelPayload)
            let hotelText = try XCTUnwrap(String(data: hotelData, encoding: .utf8))
            let outer: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 1,
                "result": ["content": [["type": "text", "text": hotelText]]]
            ]
            let outerData = try JSONSerialization.data(withJSONObject: outer)
            let outerText = try XCTUnwrap(String(data: outerData, encoding: .utf8))
            let body = Data("event: message\ndata: \(outerText)\n\n".utf8)
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["content-type": "text/event-stream"]
                )!,
                body
            )
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RollingGoURLProtocol.self]
        let client = RollingGoDirectClient(
            session: URLSession(configuration: configuration),
            apiKey: { "rolling-test-key" }
        )
        let calendar = Calendar(identifier: .gregorian)
        let checkIn = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10)))
        let checkOut = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 12)))

        let result = try await client.searchAccommodationCatalog(
            destination: "苏州",
            logistics: TripLogistics(
                origin: "上海",
                startDate: checkIn,
                endDate: checkOut,
                travelers: 2
            ),
            size: 10
        )

        XCTAssertEqual(result.value.count, 1)
        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertEqual(result.value.first?.name, "苏州河畔旅居")
        XCTAssertEqual(result.value.first?.amountCNY, 112)
        XCTAssertEqual(result.value.first?.quotes.first?.kind, .live)
        XCTAssertEqual(result.value.first?.quotes.first?.totalAmountCNY, 224)
        XCTAssertEqual(result.value.first?.quotes.first?.bookingURL?.absoluteString, "https://example.com/hotel/81001")
    }

    func testHotelDetailRequestsRoomPlansForTheSelectedDates() async throws {
        let detail: [String: Any] = [
            "success": true,
            "hotelId": 81001,
            "name": "苏州河畔旅居",
            "bookingUrl": "https://rollinggo.cn/pages/hotel/detail/index?hotelId=81001",
            "checkIn": "2026-09-10",
            "checkOut": "2026-09-12",
            "roomRatePlans": [
                [
                    "roomTypeId": 4984714, "roomName": "Deluxe Room", "roomNameCn": "豪华房",
                    "ratePlanId": "7012072001634754626", "ratePlanName": "Deluxe King Room",
                    "bedTypeDescription": "1 King Bed", "currency": "CNY", "totalPrice": 1234.5,
                    "inventoryCount": 2, "isOnRequest": false,
                    "cancellationPolicies": [["description": "入住前2天可免费取消"]]
                ],
                [
                    "roomName": "Twin Room", "ratePlanId": "plan-twin", "currency": "CNY",
                    "totalPrice": 900, "inventoryCount": 1
                ],
                ["roomName": "美元房型", "ratePlanId": "plan-usd", "currency": "USD", "totalPrice": 300],
                ["roomName": "无价房型", "ratePlanId": "plan-free", "currency": "CNY", "totalPrice": 0],
                ["roomName": "售罄房型", "ratePlanId": "plan-sold", "currency": "CNY", "totalPrice": 500, "inventoryCount": 0]
            ]
        ]
        RollingGoURLProtocol.requestHandler = { request in
            let body = try RollingGoURLProtocol.bodyData(from: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let params = try XCTUnwrap(json["params"] as? [String: Any])
            XCTAssertEqual(params["name"] as? String, "getHotelDetail")
            let arguments = try XCTUnwrap(params["arguments"] as? [String: Any])
            XCTAssertEqual(arguments["hotelId"] as? Int, 81001)
            XCTAssertNil(arguments["name"])
            let dates = try XCTUnwrap(arguments["dateParam"] as? [String: Any])
            XCTAssertEqual(dates["checkInDate"] as? String, "2026-09-10")
            XCTAssertEqual(dates["checkOutDate"] as? String, "2026-09-12")
            let occupancy = try XCTUnwrap(arguments["occupancyParam"] as? [String: Any])
            XCTAssertEqual(occupancy["roomCount"] as? Int, 2)
            XCTAssertEqual(occupancy["adultCount"] as? Int, 1)
            let locale = try XCTUnwrap(arguments["localeParam"] as? [String: Any])
            XCTAssertEqual(locale["currency"] as? String, "CNY")
            return try Self.mcpResult(detail, request: request)
        }

        let calendar = Calendar(identifier: .gregorian)
        let checkIn = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10)))
        let checkOut = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 12)))
        let client = RollingGoDirectClient(session: Self.stubSession(), apiKey: { "rolling-test-key" })
        let detailResult = try await client.hotelDetail(
            hotelID: "81001", name: "苏州河畔旅居",
            logistics: TripLogistics(
                origin: "上海", startDate: checkIn, endDate: checkOut,
                travelers: 2, adults: 2, rooms: 2
            )
        )

        XCTAssertEqual(detailResult.name, "苏州河畔旅居")
        XCTAssertEqual(detailResult.hotelID, "81001")
        XCTAssertEqual(detailResult.roomRatePlans.map(\.roomName), ["Twin Room", "豪华房"])
        let first = try XCTUnwrap(detailResult.roomRatePlans.first)
        XCTAssertEqual(first.totalPriceText, "¥900")
        XCTAssertEqual(first.inventoryCount, 1)
        let second = try XCTUnwrap(detailResult.roomRatePlans.last)
        XCTAssertEqual(second.totalPriceText, "¥1234.5")
        XCTAssertEqual(second.bedType, "1 King Bed")
        XCTAssertEqual(second.ratePlanName, "Deluxe King Room")
        XCTAssertEqual(second.cancellationPolicy, "入住前2天可免费取消")
        XCTAssertEqual(second.bookingURL?.host, "rollinggo.cn")
        XCTAssertFalse(detailResult.roomRatePlans.contains { $0.currency != "CNY" })
    }

    func testHotelDetailSurfacesRefusalAndRejectsOtherDates() async throws {
        let calendar = Calendar(identifier: .gregorian)
        let checkIn = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10)))
        let checkOut = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 12)))
        let client = RollingGoDirectClient(session: Self.stubSession(), apiKey: { "rolling-test-key" })
        let logistics = TripLogistics(origin: "上海", startDate: checkIn, endDate: checkOut, travelers: 1)

        RollingGoURLProtocol.requestHandler = { request in
            try Self.mcpResult(["success": false, "errorMessage": "Failed to fetch pricing"], request: request)
        }
        do {
            _ = try await client.hotelDetail(hotelID: "81001", name: "苏州河畔旅居", logistics: logistics)
            XCTFail("A refusal must not produce a hotel detail")
        } catch let error as RollingGoDirectError {
            XCTAssertEqual(error, .rejected("Failed to fetch pricing"))
        }

        RollingGoURLProtocol.requestHandler = { request in
            try Self.mcpResult([
                "success": true, "hotelId": 81001, "name": "苏州河畔旅居",
                "checkIn": "2026-09-10", "checkOut": "2026-09-13",
                "roomRatePlans": [[
                    "roomName": "Twin Room", "ratePlanId": "p", "currency": "CNY", "totalPrice": 900
                ]]
            ], request: request)
        }
        do {
            _ = try await client.hotelDetail(hotelID: "81001", name: "苏州河畔旅居", logistics: logistics)
            XCTFail("A different check-out date must not be accepted")
        } catch let error as RollingGoDirectError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    func testCatalogMergeKeepsRollingGoHotelIdentifier() async throws {
        let entry = AccommodationCatalogEntry(
            providerHotelID: "rollinggo-81001", providerHotelIDs: ["rollinggo": "81001"],
            providers: [.rollingGo], sources: ["rollinggo"], name: "苏州河畔旅居", brand: nil,
            address: "苏州市姑苏区", coordinate: Coordinate(latitude: 31.32, longitude: 120.62),
            starRating: nil, guestRating: nil, description: nil, imageURL: nil,
            amenities: [], tags: [], quotes: []
        )
        let destination = DestinationResolution(
            title: "苏州", coordinate: Coordinate(latitude: 31.30, longitude: 120.62),
            region: MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 31.30, longitude: 120.62),
                                       span: MKCoordinateSpan(latitudeDelta: 0.34, longitudeDelta: 0.34))
        )
        let merged = await LogisticsSearchService().mergingCatalog(
            [entry], into: AccommodationDiscoveryResult(options: [], accessPoints: []),
            around: destination, itineraryDays: [], draft: TripDraft(destination: "苏州")
        )
        XCTAssertEqual(merged.options.first?.providerHotelIDs?["rollinggo"], "81001")
    }

    @MainActor
    func testSelectedHotelRoomCheckLoadsAndClearsWhenSelectionChanges() async throws {
        let detail: [String: Any] = [
            "success": true, "hotelId": 81001, "name": "苏州河畔旅居",
            "checkIn": "2026-09-10", "checkOut": "2026-09-12",
            "roomRatePlans": [[
                "roomName": "Twin Room", "ratePlanId": "plan-twin", "currency": "CNY",
                "totalPrice": 900, "inventoryCount": 1
            ]]
        ]
        RollingGoURLProtocol.requestHandler = { request in
            try Self.mcpResult(detail, request: request)
        }
        let suiteName = "AnyTravel.RollingGoHotelDetail.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-RollingGoHotelDetail-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            rollingGoDirectClient: RollingGoDirectClient(session: Self.stubSession(), apiKey: { "rolling-test-key" }),
            preferencesStore: PlannerPreferencesStore(defaults: defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        let calendar = Calendar(identifier: .gregorian)
        model.draft.destination = "苏州"
        model.draft.logistics.startDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 10)))
        model.draft.logistics.endDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 9, day: 12)))
        let hotel = AccommodationOption(
            name: "苏州河畔旅居", address: "苏州市姑苏区",
            coordinate: Coordinate(latitude: 31.32, longitude: 120.62),
            attractionDistanceMeters: 500, providerHotelIDs: ["rollinggo": "81001"]
        )
        model.accommodations = [hotel]
        model.selectedAccommodationID = hotel.id
        XCTAssertTrue(model.canCheckSelectedHotelRooms)

        model.checkSelectedHotelRooms()
        for _ in 0..<200 where model.selectedHotelDetail == nil && model.isCheckingHotelDetail {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.selectedHotelDetail?.roomRatePlans.first?.roomName, "Twin Room")
        XCTAssertEqual(model.selectedHotelDetail?.roomRatePlans.first?.totalPriceText, "¥900")
        XCTAssertFalse(model.isCheckingHotelDetail)
        XCTAssertTrue(model.hotelDetailStatusMessage?.contains("1 个房型") == true)

        let other = AccommodationOption(
            name: "另一家旅居", address: "苏州市姑苏区",
            coordinate: Coordinate(latitude: 31.33, longitude: 120.63),
            attractionDistanceMeters: 600,
            providerHotelIDs: ["rollinggo": "81002"]
        )
        model.accommodations.append(other)
        model.selectAccommodation(other)
        XCTAssertNil(model.selectedHotelDetail)
        XCTAssertNil(model.hotelDetailStatusMessage)
        XCTAssertTrue(model.canCheckSelectedHotelRooms)
    }

    private static func stubSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RollingGoURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private static func mcpResult(_ payload: [String: Any], request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let payloadText = try XCTUnwrap(String(data: payloadData, encoding: .utf8))
        let outer: [String: Any] = [
            "jsonrpc": "2.0", "id": 1,
            "result": ["content": [["type": "text", "text": payloadText]]]
        ]
        let outerData = try JSONSerialization.data(withJSONObject: outer)
        let outerText = try XCTUnwrap(String(data: outerData, encoding: .utf8))
        let body = Data("event: message\ndata: \(outerText)\n\n".utf8)
        return (
            HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil,
                headerFields: ["content-type": "text/event-stream"]
            )!,
            body
        )
    }
}

private final class RollingGoURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    nonisolated static func bodyData(from request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else {
            throw XCTSkip("URLSession request did not expose its encoded body")
        }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeContentData) }
            if count == 0 { break }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }
}
