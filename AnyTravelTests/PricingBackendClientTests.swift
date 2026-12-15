import XCTest
@testable import AnyTravel

final class PricingBackendClientTests: XCTestCase {
    override func tearDown() {
        PricingURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testServiceURLRequiresHTTPSOutsideLocalDevelopment() {
        XCTAssertEqual(PricingBackendClient.normalizedURL("https://travel.example/api")?.absoluteString, "https://travel.example/api/")
        XCTAssertEqual(PricingBackendClient.normalizedURL("http://localhost:8787")?.absoluteString, "http://localhost:8787/")
        XCTAssertEqual(PricingBackendClient.normalizedURL("http://127.0.0.1:8787")?.absoluteString, "http://127.0.0.1:8787/")
        XCTAssertNil(PricingBackendClient.normalizedURL("http://travel.example"))
        XCTAssertNil(PricingBackendClient.normalizedURL("ftp://travel.example"))
    }

    func testServiceURLRejectsEmbeddedCredentialsAndRequestModifiers() {
        XCTAssertNil(PricingBackendClient.normalizedURL("https://user:secret@travel.example"))
        XCTAssertNil(PricingBackendClient.normalizedURL("https://travel.example?key=value"))
        XCTAssertNil(PricingBackendClient.normalizedURL("https://travel.example/#fragment"))
        XCTAssertNil(PricingBackendClient.normalizedURL("not a url"))
    }

    @MainActor
    func testLiveAccommodationResponseIsMergedAndKeepsDiagnosticsVisible() async throws {
        let hotelID = UUID()
        let capturedAt = "2026-08-31T12:00:00Z"
        PricingURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v1/quotes/accommodations")
            let body = Data("""
            {
              "quotes": [{
                "hotelID": "\(hotelID.uuidString)",
                "hotelName": "测试酒店",
                "provider": "rollinggo",
                "amountCNY": 488,
                "unit": "perNight",
                "kind": "live",
                "capturedAt": "\(capturedAt)",
                "bookingURL": "https://example.com/book",
                "note": "实时展示价"
              }],
              "diagnostics": [{"provider":"ctrip","status":"disabled"}],
              "capturedAt": "\(capturedAt)",
              "cached": false
            }
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()
        let hotel = AccommodationOption(
            id: hotelID,
            name: "测试酒店",
            address: "苏州",
            coordinate: Coordinate(latitude: 31.3, longitude: 120.6),
            attractionDistanceMeters: 500
        )

        let result = try await context.client.enrichAccommodationQuotes(
            [hotel],
            destination: "苏州",
            logistics: datedLogistics()
        )

        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertEqual(result.value.first?.quotes.first?.amountCNY, 488)
        XCTAssertEqual(result.value.first?.quotes.first?.provider, .rollingGo)
        XCTAssertEqual(result.issues.first?.status, "disabled")
        XCTAssertEqual(result.issues.first?.message, "携程暂未启用")
        XCTAssertFalse(result.isCached)
    }

    @MainActor
    func testRichAccommodationCatalogPreservesPriceLocationAndFiltersMetadata() async throws {
        let capturedAt = "2026-09-01T12:00:00Z"
        PricingURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v1/accommodations/search")
            var requestBody = request.httpBody ?? Data()
            if requestBody.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4_096)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    guard count > 0 else { break }
                    requestBody.append(buffer, count: count)
                }
            }
            let requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
            XCTAssertEqual(requestJSON["size"] as? Int, 20)
            XCTAssertEqual(requestJSON["anchors"] as? [String], ["拙政园", "金鸡湖"])
            let body = Data("""
            {
              "hotels": [{
                "providerHotelID": "rg-100",
                "name": "苏州松弛酒店",
                "brand": "亚朵",
                "address": "姑苏区示例路1号",
                "latitude": 31.31,
                "longitude": 120.62,
                "starRating": 4,
                "guestRating": 4.8,
                "description": "近园林",
                "imageURL": "https://example.com/hotel.jpg",
                "bookingURL": "https://example.com/book",
                "amenities": ["早餐", "停车场"],
                "tags": ["近地铁"],
                "amountCNY": 588,
                "unit": "perNight",
                "kind": "live",
                "capturedAt": "\(capturedAt)",
                "note": "实时展示价"
              }],
              "diagnostics": [{"provider":"rollinggo","status":"ok"}],
              "capturedAt": "\(capturedAt)",
              "cached": false
            }
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()

        let result = try await context.client.searchAccommodationCatalog(
            destination: "苏州",
            logistics: datedLogistics(),
            anchors: ["拙政园", "金鸡湖"]
        )

        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertEqual(result.value.first?.name, "苏州松弛酒店")
        XCTAssertEqual(result.value.first?.amountCNY, 588)
        XCTAssertEqual(result.value.first?.starRating, 4)
        XCTAssertEqual(result.value.first?.amenities, ["早餐", "停车场"])
        XCTAssertEqual(result.value.first?.bookingURL?.host, "example.com")
    }

    @MainActor
    func testOutboundAndReturnRailOptionsStayIndependent() async throws {
        let capturedAt = "2026-08-31T12:00:00Z"
        PricingURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v1/quotes/transport")
            var requestBody = request.httpBody ?? Data()
            if requestBody.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4_096)
                while true {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    guard count > 0 else { break }
                    requestBody.append(buffer, count: count)
                }
            }
            XCTAssertFalse(requestBody.isEmpty)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
            XCTAssertEqual(json["origin"] as? String, "上海")
            XCTAssertEqual(json["destination"] as? String, "苏州")
            XCTAssertNotNil(json["departureDate"] as? String)
            XCTAssertNotNil(json["returnDate"] as? String)

            let body = Data("""
            {
              "options": [
                {
                  "provider": "12306",
                  "mode": "train",
                  "direction": "outbound",
                  "serviceNumber": "G7001",
                  "originName": "上海",
                  "destinationName": "苏州",
                  "departureTime": "2026-08-31T01:00:00Z",
                  "arrivalTime": "2026-08-31T01:30:00Z",
                  "durationMinutes": 30,
                  "amountCNY": 40,
                  "fareName": "二等座",
                  "availability": "有票",
                  "bookingURL": "https://example.com/outbound",
                  "capturedAt": "\(capturedAt)",
                  "note": "去程实时"
                },
                {
                  "provider": "12306",
                  "mode": "train",
                  "direction": "return",
                  "serviceNumber": "G7028",
                  "originName": "苏州",
                  "destinationName": "上海",
                  "departureTime": "2026-09-01T09:00:00Z",
                  "arrivalTime": "2026-09-01T09:32:00Z",
                  "durationMinutes": 32,
                  "amountCNY": 50,
                  "fareName": "二等座",
                  "availability": "有票",
                  "bookingURL": "https://example.com/return",
                  "capturedAt": "\(capturedAt)",
                  "note": "返程实时"
                }
              ],
              "diagnostics": [{"provider":"12306","status":"ok"}],
              "capturedAt": "\(capturedAt)",
              "cached": false
            }
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()
        let station = AccessPoint(
            name: "苏州站",
            coordinate: Coordinate(latitude: 31.33, longitude: 120.61),
            kind: .rail
        )
        let estimate = TransportOption(
            mode: .train,
            title: "高铁抵达苏州",
            originName: "上海",
            destinationName: "苏州",
            arrivalAccessPoint: station,
            isRecommended: true
        )

        let result = try await context.client.enrichTransportOptions(
            [estimate],
            origin: "上海",
            destination: "苏州",
            logistics: datedLogistics(),
            accessPoints: [station],
            accommodation: nil
        )

        XCTAssertEqual(result.receivedCount, 2)
        XCTAssertEqual(result.value.filter { $0.journeyDirection == .outbound }.count, 1)
        XCTAssertEqual(result.value.filter { $0.journeyDirection == .returnTrip }.count, 1)
        XCTAssertEqual(result.value.first(where: { $0.journeyDirection == .outbound })?.title, "G7001 · 上海→苏州")
        XCTAssertEqual(result.value.first(where: { $0.journeyDirection == .returnTrip })?.title, "G7028 · 苏州→上海")
        XCTAssertEqual(result.value.first(where: { $0.journeyDirection == .returnTrip })?.quotes.first?.amountCNY, 50)
    }

    @MainActor
    func testPartialOutboundRefreshKeepsTheSavedReturnChoiceVisible() async throws {
        let capturedAt = "2026-08-31T12:00:00Z"
        PricingURLProtocol.requestHandler = { request in
            let body = Data("""
            {
              "options": [{
                "provider": "12306",
                "mode": "train",
                "direction": "outbound",
                "serviceNumber": "G7001",
                "originName": "上海",
                "destinationName": "苏州",
                "departureTime": "2026-08-31T01:00:00Z",
                "arrivalTime": "2026-08-31T01:30:00Z",
                "durationMinutes": 30,
                "amountCNY": 40,
                "fareName": "二等座",
                "availability": "有票",
                "capturedAt": "\(capturedAt)",
                "note": "去程实时"
              }],
              "diagnostics": [{"provider":"12306","status":"failed","detail":"返程查询失败"}],
              "capturedAt": "\(capturedAt)",
              "cached": false
            }
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()
        let outboundEstimate = TransportOption(
            mode: .train,
            title: "高铁抵达苏州",
            originName: "上海",
            destinationName: "苏州"
        )
        let savedReturn = TransportOption(
            mode: .train,
            title: "G7028 · 苏州→上海",
            originName: "苏州",
            destinationName: "上海",
            direction: .returnTrip,
            quotes: [ProviderQuote(provider: .railway12306, amountCNY: 50, unit: .perPerson, kind: .live, note: "上次保存")]
        )

        let result = try await context.client.enrichTransportOptions(
            [outboundEstimate, savedReturn],
            origin: "上海",
            destination: "苏州",
            logistics: datedLogistics(),
            accessPoints: [],
            accommodation: nil
        )

        XCTAssertEqual(result.value.filter { $0.journeyDirection == .outbound }.count, 1)
        XCTAssertEqual(result.value.first(where: { $0.journeyDirection == .returnTrip })?.id, savedReturn.id)
        XCTAssertEqual(result.value.first(where: { $0.journeyDirection == .returnTrip })?.quotes.first?.amountCNY, 50)
        XCTAssertEqual(result.issues.first?.detail, "返程查询失败")
    }

    @MainActor
    func testPublicTicketQuoteIsMergedByPlaceIDIncludingFreeAdmission() async throws {
        let placeID = UUID()
        let capturedAt = "2026-09-01T02:00:00Z"
        PricingURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v1/quotes/tickets")
            let body = Data("""
            {
              "quotes": [{
                "attractionID": "\(placeID.uuidString)",
                "attractionName": "苏州博物馆",
                "provider": "qunar",
                "amountCNY": 0,
                "displayPriceText": "免费",
                "unit": "perPerson",
                "kind": "live",
                "capturedAt": "\(capturedAt)",
                "bookingURL": "https://piao.qunar.com/ticket/detail_123.html",
                "note": "公开页当前标注免费"
              }],
              "diagnostics": [{"provider":"qunar","status":"ok"}],
              "capturedAt": "\(capturedAt)",
              "cached": false
            }
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()
        let day = ItineraryDay(index: 0, stops: [
            TravelPlace(
                id: placeID,
                name: "苏州博物馆",
                address: "东北街204号",
                coordinate: Coordinate(latitude: 31.324, longitude: 120.627),
                interest: .culture
            )
        ])

        let result = try await context.client.enrichTicketQuotes(
            [day],
            destination: "苏州",
            visitDate: Date(timeIntervalSince1970: 2_000_000_000)
        )

        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertEqual(result.value[0].stops[0].ticketQuote?.provider, .qunar)
        XCTAssertEqual(result.value[0].stops[0].ticketQuote?.amountCNY, 0)
        XCTAssertEqual(result.value[0].stops[0].ticketQuote?.priceText, "免费")
    }

    @MainActor
    func testDailyTicketsUseVisitDateAndExcludePackagesAndUnknownAmounts() async throws {
        let palace = UUID(), garden = UUID(), missing = UUID()
        PricingURLProtocol.requestHandler = { @Sendable request in
            let json = try Self.ticketRequestBody(request)
            let attractions = try XCTUnwrap(json["attractions"] as? [[String: Any]])
            let firstDay = attractions.first?["id"] as? String == garden.uuidString
            XCTAssertEqual(json["visitDate"] as? String, firstDay ? "2026-10-31" : "2026-11-01")
            let quotes: [[String: Any]] = attractions.map { item in
                let id = item["id"] as? String
                return ["attractionID": id ?? "", "attractionName": item["name"] ?? "",
                        "provider": firstDay ? "qunar" : "official-policy",
                        "priceType": firstDay ? "relatedProduct" : "admission",
                        "amountCNY": id == missing.uuidString ? NSNull() as Any : (firstDay ? 20 : 40),
                        "unit": "perPerson", "kind": "indicative",
                        "capturedAt": "2026-10-01T00:00:00.000Z", "note": "测试数据"]
            }
            let data = try JSONSerialization.data(withJSONObject: [
                "quotes": quotes, "diagnostics": [["provider": "qunar", "status": "ok"]],
                "capturedAt": "2026-10-01T00:00:00.123Z", "cached": false
            ])
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        func sight(_ id: UUID, _ name: String) -> TravelPlace {
            TravelPlace(id: id, name: name, address: "", coordinate: Coordinate(latitude: 39, longitude: 116), interest: .culture)
        }
        let days = [ItineraryDay(index: 0, stops: [sight(garden, "颐和园")]),
                    ItineraryDay(index: 1, stops: [sight(palace, "故宫"), sight(missing, "待核")])]
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31)))
        let result = try await makeClient().client.enrichTicketQuotes(days, destination: "北京", visitDate: start)
        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertNil(result.value[0].stops[0].ticketQuote)
        XCTAssertEqual(result.value[1].stops[0].ticketQuote?.provider, .attractionOfficial)
        XCTAssertEqual(result.value[1].stops[0].ticketQuote?.amountCNY, 40)
        XCTAssertEqual(result.value[1].stops[0].ticketQuote?.kind, .indicative)
        XCTAssertNil(result.value[1].stops[1].ticketQuote)
        let verified = try XCTUnwrap(result.value[1].stops[0].ticketQuote?.capturedAt)
        XCTAssertEqual(result.capturedAt.timeIntervalSince(verified), 0.123, accuracy: 0.0001)
    }

    @MainActor
    func testMissingVisitDateClearsSavedTicketsWithoutSendingARequest() async throws {
        PricingURLProtocol.requestHandler = { _ in
            XCTFail("An undated trip must not request date-specific prices")
            throw URLError(.badURL)
        }
        let days = [ItineraryDay(index: 1, stops: [previouslyPricedSight("故宫")])]
        let result = try await makeClient().client.enrichTicketQuotes(days, destination: "北京", visitDate: nil)
        XCTAssertEqual(result.receivedCount, 0)
        XCTAssertEqual(result.value[0].stops[0].id, days[0].stops[0].id)
        XCTAssertNil(result.value[0].stops[0].ticketQuote)
        XCTAssertEqual(days[0].stops[0].ticketQuote?.amountCNY, 60)
    }

    @MainActor
    func testTicketRefreshClearsFailedDaysAndKeepsOnlyMatchingNewAdmissions() async throws {
        let palace = previouslyPricedSight("故宫")
        let failed = previouslyPricedSight("颐和园")
        let palaceID = palace.id
        let failedID = failed.id
        let unmatched = previouslyPricedSight("景山")
        let days = [
            ItineraryDay(index: 0, stops: [failed]),
            ItineraryDay(index: 1, stops: [palace]),
            ItineraryDay(index: 2, stops: [unmatched])
        ]
        PricingURLProtocol.requestHandler = { @Sendable request in
            let body = try Self.ticketRequestBody(request)
            let date = try XCTUnwrap(body["visitDate"] as? String)
            let response = HTTPURLResponse(url: request.url!, statusCode: date == "2026-10-31" ? 503 : 200,
                                           httpVersion: nil, headerFields: nil)!
            if date == "2026-10-31" { return (response, Data()) }
            if date == "2026-11-02" {
                return (response, Data("""
                {"quotes":[],"diagnostics":[{"provider":"qunar","status":"failed"}],
                 "capturedAt":"2026-10-01T00:00:00Z","cached":false}
                """.utf8))
            }
            XCTAssertEqual(date, "2026-11-01")
            func quote(_ id: UUID, _ visit: String, _ price: Double, type: String = "admission") -> [String: Any] {
                ["attractionID": id.uuidString, "attractionName": "故宫", "provider": "official-policy",
                 "priceType": type, "amountCNY": price, "visitDate": visit, "unit": "perPerson",
                 "kind": "indicative", "capturedAt": "2026-10-01T00:00:00.000Z", "note": "测试数据"]
            }
            let quotes = [
                quote(palaceID, "2026-10-31", 60),
                quote(failedID, date, 88),
                quote(palaceID, date, 15.5, type: "relatedProduct"),
                quote(palaceID, date, 40)
            ]
            let data = try JSONSerialization.data(withJSONObject: [
                "visitDate": date, "quotes": quotes, "diagnostics": [["provider": "official-policy", "status": "ok"]],
                "capturedAt": "2026-10-01T00:00:00.456Z", "cached": false
            ])
            return (response, data)
        }
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31)))
        let result = try await makeClient().client.enrichTicketQuotes(days, destination: "北京", visitDate: start)
        XCTAssertEqual(result.receivedCount, 1)
        XCTAssertEqual(result.issues.count, 2)
        XCTAssertEqual(result.value.map(\.index), [0, 1, 2])
        XCTAssertNil(result.value[0].stops[0].ticketQuote)
        XCTAssertEqual(result.value[1].stops[0].ticketQuote?.amountCNY, 40)
        XCTAssertNil(result.value[2].stops[0].ticketQuote)
    }

    @MainActor
    func testSingleLaterDayUsesItsIndexAndRejectsResponseForDifferentDay() async throws {
        PricingURLProtocol.requestHandler = { @Sendable request in
            let body = try Self.ticketRequestBody(request)
            XCTAssertEqual(body["visitDate"] as? String, "2026-11-01")
            let data = Data("""
            {"visitDate":"2026-10-31","quotes":[],"diagnostics":[],
             "capturedAt":"2026-10-01T00:00:00.000Z","cached":true}
            """.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, data)
        }
        let start = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 31)))
        let days = [ItineraryDay(index: 1, stops: [previouslyPricedSight("故宫")])]
        do {
            _ = try await makeClient().client.enrichTicketQuotes(days, destination: "北京", visitDate: start)
            XCTFail("The server returned prices for another day")
        } catch let error as PricingBackendError {
            XCTAssertEqual(error, .invalidResponse)
        }
    }

    private static func ticketRequestBody(_ request: URLRequest) throws -> [String: Any] {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let bytes = stream.read(&buffer, maxLength: buffer.count)
                guard bytes > 0 else { break }
                body.append(contentsOf: buffer.prefix(bytes))
            }
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    @MainActor
    private func previouslyPricedSight(_ name: String) -> TravelPlace {
        TravelPlace(name: name, address: "北京", coordinate: Coordinate(latitude: 39, longitude: 116), interest: .culture,
                    ticketQuote: ProviderQuote(provider: .attractionOfficial, amountCNY: 60, unit: .perPerson,
                                               kind: .indicative, note: "改期前保存的价格"))
    }

    @MainActor
    func testHTTPFailureIsReportedInsteadOfSilentlyReturningOldCards() async throws {
        PricingURLProtocol.requestHandler = { request in
            let body = Data(#"{"error":"rate_limit"}"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeClient()
        let hotel = AccommodationOption(
            name: "测试酒店",
            address: "苏州",
            coordinate: Coordinate(latitude: 31.3, longitude: 120.6),
            attractionDistanceMeters: 500
        )

        do {
            _ = try await context.client.enrichAccommodationQuotes(
                [hotel],
                destination: "苏州",
                logistics: datedLogistics()
            )
            XCTFail("HTTP failure should be surfaced")
        } catch let error as PricingBackendError {
            XCTAssertEqual(error, .httpFailure(statusCode: 429, message: "rate_limit"))
        }
    }

    @MainActor
    private func makeClient() throws -> (client: PricingBackendClient, defaults: UserDefaults) {
        let suiteName = "AnyTravel.PricingBackendClientTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set("https://quotes.example/", forKey: PricingBackendClient.serviceURLDefaultsKey)
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PricingURLProtocol.self]
        return (PricingBackendClient(session: URLSession(configuration: configuration), defaults: defaults), defaults)
    }

    @MainActor
    private func datedLogistics() -> TripLogistics {
        var logistics = TripLogistics()
        logistics.startDate = Date(timeIntervalSince1970: 2_000_000_000)
        logistics.endDate = Date(timeIntervalSince1970: 2_000_086_400)
        return logistics
    }
}

private final class PricingURLProtocol: URLProtocol, @unchecked Sendable {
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
}
