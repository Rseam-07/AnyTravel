import Foundation

struct PricingEnrichmentResult<Value: Sendable>: Sendable {
    var value: Value
    var receivedCount: Int
    var capturedAt: Date
    var isCached: Bool
    var issues: [PricingProviderIssue]
}

struct PricingProviderIssue: Hashable, Sendable {
    var provider: String
    var status: String
    var detail: String?

    var message: String {
        let name = providerDisplayName
        switch status {
        case "disabled": return "\(name)暂未启用"
        case "rate_limited", "circuit_open": return "\(name)请求较多，请稍后再查"
        case "timeout": return "\(name)请求超时，请重试"
        case "no_matching_quotes": return "\(name)未返回匹配的价格"
        case "station_not_found": return "\(name)暂时无法识别出发地或到达地"
        case "failed":
            let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "\(name)本次没有返回结果" : "\(name)：\(trimmed)"
        default:
            let trimmed = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? "\(name)本次没有返回结果" : trimmed
        }
    }

    private var providerDisplayName: String {
        switch provider.lowercased() {
        case "rollinggo": "道旅 RollingGo"
        case "accor-official": "雅高集团官网"
        case "hilton-official": "希尔顿官网"
        case "ctrip", "ctrip-flight": "携程"
        case "onebound-ctrip": "万邦携程目录"
        case "elong-open-api": "艺龙开放平台"
        case "qunar": "去哪儿"
        case "tongcheng", "ly": "同程旅行"
        case "fliggy", "feizhu": "飞猪旅行"
        case "trip.com", "tripcom": "Trip.com"
        case "12306", "railway12306": "铁路 12306"
        case "unknown": "报价渠道"
        default: provider
        }
    }
}

enum PricingBackendError: LocalizedError, Equatable {
    case serviceNotConfigured
    case missingDates
    case invalidResponse
    case httpFailure(statusCode: Int, message: String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .serviceNotConfigured:
            "默认在线服务暂未连接，已有行程仍可查看。"
        case .missingDates:
            "先添上出发与返程日期，才能查询当天价格。"
        case .invalidResponse:
            "在线服务返回了无法识别的数据。"
        case let .httpFailure(statusCode, message):
            if let message, !message.isEmpty {
                "在线服务暂时拒绝了请求（\(statusCode)：\(message)）。"
            } else {
                "在线服务暂时拒绝了请求（\(statusCode)）。"
            }
        case let .network(message):
            "暂时没有接上在线服务：\(message)"
        }
    }
}

struct PricingBackendClient {
    static let serviceURLDefaultsKey = "AnyTravelPricingServiceURL"

    private let session: URLSession
    private let defaults: UserDefaults

    init(session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
    }

    var isConfigured: Bool { configuredBaseURL() != nil }

    func hotelDetail(hotelID: String, name: String, destination: String, logistics: TripLogistics) async throws -> RollingGoHotelDetail {
        struct DetailRequest: Encodable {
            let hotelID, name, destination, checkIn, checkOut: String
            let adults, rooms: Int
            let childrenAges: [Int]
        }
        guard let base = configuredBaseURL() else { throw PricingBackendError.serviceNotConfigured }
        guard let start = logistics.startDate, let end = logistics.endDate,
              let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: start) else { throw PricingBackendError.missingDates }
        let body = DetailRequest(hotelID: hotelID, name: name, destination: destination,
            checkIn: Self.dayFormatter.string(from: start), checkOut: Self.dayFormatter.string(from: max(end,tomorrow)),
            adults: logistics.effectiveAdults, rooms: logistics.effectiveRooms, childrenAges: logistics.effectiveChildrenAges)
        var request = URLRequest(url: base.appendingPathComponent("v1/accommodations/detail"), timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw Self.httpError(response: response, data: data)
        }
        let detail = try JSONDecoder.anyTravelPricing.decode(RollingGoHotelDetail.self, from: data)
        guard detail.hotelID == hotelID, detail.checkIn == body.checkIn, detail.checkOut == body.checkOut,
              detail.roomRatePlans.allSatisfy({ $0.currency == "CNY" && $0.totalPrice > 0 }) else {
            throw PricingBackendError.invalidResponse
        }
        return detail
    }

    func searchAccommodationCatalog(
        destination: String,
        logistics: TripLogistics,
        anchors: [String] = []
    ) async throws -> PricingEnrichmentResult<[AccommodationCatalogEntry]> {
        guard let baseURL = configuredBaseURL() else { throw PricingBackendError.serviceNotConfigured }
        guard let startDate = logistics.startDate, let requestedEndDate = logistics.endDate else {
            throw PricingBackendError.missingDates
        }
        let minimumEnd = Calendar.current.date(byAdding: .day, value: 1, to: startDate) ?? requestedEndDate
        let endDate = max(requestedEndDate, minimumEnd)
        let endpoint = baseURL.appendingPathComponent("v1/accommodations/search")
        let requestBody = AccommodationCatalogRequest(
            destination: destination,
            checkIn: Self.dayFormatter.string(from: startDate),
            checkOut: Self.dayFormatter.string(from: endDate),
            adults: logistics.effectiveAdults,
            childrenAges: logistics.effectiveChildrenAges,
            rooms: logistics.effectiveRooms,
            size: 20,
            anchors: Array(anchors
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(3))
        )
        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 32
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(requestBody)
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                throw Self.httpError(response: response, data: data)
            }
            let payload = try JSONDecoder.anyTravelPricing.decode(AccommodationCatalogResponse.self, from: data)
            let entries = payload.hotels.map { hotel in
                let backendOffers = hotel.offers ?? []
                var quotes = backendOffers.compactMap {
                    Self.providerQuote(from: $0, fallbackCapturedAt: payload.capturedAt)
                }
                if quotes.isEmpty,
                   let provider = TravelProvider(backendName: hotel.provider ?? "rollinggo") {
                    quotes = [
                        ProviderQuote(
                            provider: provider,
                            amountCNY: hotel.amountCNY,
                            unit: Self.priceUnit(hotel.unit),
                            kind: Self.quoteKind(hotel.kind, amountCNY: hotel.amountCNY),
                            capturedAt: hotel.capturedAt ?? payload.capturedAt,
                            bookingURL: hotel.bookingURL,
                            note: hotel.note ?? "到渠道查看当前房型和价格",
                            sourceLabel: Self.sourceLabel(hotel.source)
                        )
                    ]
                }
                let providers = Array(Set(quotes.map(\.provider))).sorted { $0.title < $1.title }
                let coordinate = hotel.latitude.flatMap { latitude in
                    hotel.longitude.map { Coordinate(latitude: latitude, longitude: $0) }
                }
                return AccommodationCatalogEntry(
                    providerHotelID: hotel.providerHotelID,
                    providerHotelIDs: hotel.providerHotelIDs ?? [:],
                    providers: providers,
                    sources: hotel.sources ?? hotel.source.map { [$0] } ?? [],
                    name: hotel.name,
                    brand: hotel.brand,
                    address: hotel.address,
                    coordinate: coordinate,
                    starRating: hotel.starRating,
                    guestRating: hotel.guestRating,
                    description: hotel.description,
                    imageURL: hotel.imageURL,
                    amenities: hotel.amenities,
                    tags: hotel.tags,
                    quotes: quotes, links: hotel.links
                )
            }
            return PricingEnrichmentResult(
                value: entries,
                receivedCount: entries.flatMap(\.quotes).filter { $0.amountCNY != nil }.count,
                capturedAt: payload.capturedAt,
                isCached: payload.cached,
                issues: payload.diagnostics.compactMap(\.providerIssue)
            )
        } catch let error as PricingBackendError {
            throw error
        } catch is DecodingError {
            throw PricingBackendError.invalidResponse
        } catch {
            throw PricingBackendError.network(error.localizedDescription)
        }
    }

    func enrichAccommodationQuotes(
        _ accommodations: [AccommodationOption],
        destination: String,
        logistics: TripLogistics
    ) async throws -> PricingEnrichmentResult<[AccommodationOption]> {
        guard let baseURL = configuredBaseURL() else { throw PricingBackendError.serviceNotConfigured }
        guard let startDate = logistics.startDate, let endDate = logistics.endDate else {
            throw PricingBackendError.missingDates
        }
        guard !accommodations.isEmpty else {
            return PricingEnrichmentResult(
                value: accommodations,
                receivedCount: 0,
                capturedAt: .now,
                isCached: false,
                issues: []
            )
        }

        let endpoint = baseURL.appendingPathComponent("v1/quotes/accommodations")
        let requestBody = AccommodationQuoteRequest(
            destination: destination,
            checkIn: Self.dayFormatter.string(from: startDate),
            checkOut: Self.dayFormatter.string(from: endDate),
            adults: logistics.effectiveAdults,
            childrenAges: logistics.effectiveChildrenAges,
            rooms: logistics.effectiveRooms,
            hotels: accommodations.map {
                .init(
                    id: $0.id,
                    name: $0.name,
                    latitude: $0.coordinate.latitude,
                    longitude: $0.coordinate.longitude,
                    officialWebsiteURL: $0.officialWebsiteURL
                )
            }
        )

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 25
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(requestBody)
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                throw Self.httpError(response: response, data: data)
            }
            let payload = try JSONDecoder.anyTravelPricing.decode(AccommodationQuoteResponse.self, from: data)
            let recognizedCount = payload.quotes.filter {
                TravelProvider(backendName: $0.provider) != nil && $0.amountCNY > 0
            }.count
            return PricingEnrichmentResult(
                value: merge(payload.quotes, into: accommodations).map { option in
                    var option = option
                    option.links = payload.checks?.first { $0.hotelID == option.id }?.links ?? option.links
                    return option
                },
                receivedCount: recognizedCount,
                capturedAt: payload.capturedAt,
                isCached: payload.cached,
                issues: payload.diagnostics.compactMap(\.providerIssue)
            )
        } catch let error as PricingBackendError {
            throw error
        } catch is DecodingError {
            throw PricingBackendError.invalidResponse
        } catch {
            throw PricingBackendError.network(error.localizedDescription)
        }
    }

    func enrichTransportOptions(
        _ currentOptions: [TransportOption],
        origin: String,
        destination: String,
        logistics: TripLogistics,
        accessPoints: [AccessPoint],
        accommodation: AccommodationOption?,
        originCoordinate: Coordinate? = nil, destinationCoordinate: Coordinate? = nil,
        modes: [String] = ["train", "flight"]
    ) async throws -> PricingEnrichmentResult<[TransportOption]> {
        guard let baseURL = configuredBaseURL() else { throw PricingBackendError.serviceNotConfigured }
        guard let departureDate = logistics.startDate else { throw PricingBackendError.missingDates }
        guard !origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return PricingEnrichmentResult(
                value: currentOptions,
                receivedCount: 0,
                capturedAt: .now,
                isCached: false,
                issues: []
            )
        }

        let endpoint = baseURL.appendingPathComponent("v1/quotes/transport")
        let requestBody = TransportQuoteRequest(
            origin: origin,
            destination: destination,
            departureDate: Self.dayFormatter.string(from: departureDate),
            returnDate: logistics.endDate.map { Self.dayFormatter.string(from: $0) },
            adults: logistics.effectiveAdults,
            childrenAges: logistics.effectiveChildrenAges,
            modes: modes, originCoordinate: originCoordinate, destinationCoordinate: destinationCoordinate
        )

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 35
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(requestBody)
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                throw Self.httpError(response: response, data: data)
            }
            let payload = try JSONDecoder.anyTravelPricing.decode(TransportQuoteResponse.self, from: data)
            var liveOptions = payload.options.compactMap { backendOption in
                let mode = LongDistanceMode(rawValue: backendOption.mode)
                let fallbackAccessPoint = mode.flatMap { liveMode in
                    currentOptions.first(where: { $0.mode == liveMode })?.arrivalAccessPoint
                }
                return makeTransportOption(
                    from: backendOption,
                    accessPoints: accessPoints,
                    accommodation: accommodation,
                    fallbackAccessPoint: fallbackAccessPoint
                )
            }
            for ref in payload.flightReferences ?? [] {
                guard ref.date == (ref.direction == .outbound ? requestBody.departureDate : requestBody.returnDate) else { continue }
                let airport = currentOptions.first(where: { $0.mode == .flight })?.arrivalAccessPoint
                var option = TransportOption(mode: .flight, title: "机票 · \(ref.from ?? ref.origin) → \(ref.to ?? ref.destination)",
                    originName: ref.origin, destinationName: ref.destination, direction: ref.direction,
                    durationMinutes: ref.durationMinutes, arrivalAccessPoint: airport,
                    recommendationReasons: ["\(ref.date) · 距离估算，需核实直飞与机场"])
                option.airReference = ref
                liveOptions.append(option)
            }
            guard !liveOptions.isEmpty else {
                return PricingEnrichmentResult(
                    value: currentOptions,
                    receivedCount: 0,
                    capturedAt: payload.capturedAt,
                    isCached: payload.cached,
                    issues: payload.diagnostics.compactMap(\.providerIssue)
                )
            }
            let recommendedMode = logistics.preferredLongDistanceMode
            var recommendedDirections: Set<TransportDirection> = []
            for index in liveOptions.indices {
                let direction = liveOptions[index].journeyDirection
                let matchesPreference = recommendedMode == nil || recommendedMode == liveOptions[index].mode
                liveOptions[index].isRecommended = matchesPreference && !recommendedDirections.contains(direction)
                if liveOptions[index].isRecommended { recommendedDirections.insert(direction) }
            }
            let liveJourneyModes = Set(liveOptions.map {
                "\($0.journeyDirection.rawValue):\($0.mode.rawValue)"
            })
            let merged = (liveOptions + currentOptions.filter {
                !liveJourneyModes.contains("\($0.journeyDirection.rawValue):\($0.mode.rawValue)")
            })
                .sorted { lhs, rhs in
                    if lhs.journeyDirection != rhs.journeyDirection {
                        return lhs.journeyDirection == .outbound
                    }
                    if lhs.isRecommended != rhs.isRecommended { return lhs.isRecommended }
                    return (lhs.durationMinutes ?? .max) < (rhs.durationMinutes ?? .max)
                }
            return PricingEnrichmentResult(
                value: merged,
                receivedCount: liveOptions.flatMap(\.quotes).filter { $0.amountCNY != nil }.count,
                capturedAt: payload.capturedAt,
                isCached: payload.cached,
                issues: payload.diagnostics.compactMap(\.providerIssue)
            )
        } catch let error as PricingBackendError {
            throw error
        } catch is DecodingError {
            throw PricingBackendError.invalidResponse
        } catch {
            throw PricingBackendError.network(error.localizedDescription)
        }
    }

    // A saved quote's capturedAt is its retrieval time, not its visit date.
    // Invalidate before changing dates, even if the subsequent lookup fails.
    static func clearingTicketQuotes(in days: [ItineraryDay]) -> [ItineraryDay] {
        var cleared = days
        for day in cleared.indices {
            for stop in cleared[day].stops.indices where cleared[day].stops[stop].ticketQuote != nil {
                cleared[day].stops[stop].ticketQuote = nil
            }
        }
        return cleared
    }

    func enrichTicketQuotes(
        _ days: [ItineraryDay],
        destination: String,
        visitDate: Date?
    ) async throws -> PricingEnrichmentResult<[ItineraryDay]> {
        try Task.checkCancellation()
        let unpriced = Self.clearingTicketQuotes(in: days)
        guard let start = visitDate, !days.isEmpty else {
            return PricingEnrichmentResult(value: unpriced, receivedCount: 0, capturedAt: .now,
                                           isCached: false, issues: [])
        }
        guard let baseURL = configuredBaseURL() else { throw PricingBackendError.serviceNotConfigured }
        // visitDate is the start of the trip, even for a single nonzero day index.
        // The service accepts one visit date per request. Keep at most two
        // dated requests in flight. Preserve day order even if they finish out of order.
        var combined = PricingEnrichmentResult(value: unpriced, receivedCount: 0, capturedAt: Date.distantPast,
                                               isCached: true, issues: [])
        for first in stride(from: 0, to: days.count, by: 2) {
            try Task.checkCancellation()
            let indices = first..<min(first + 2, days.count)
            let tasks = indices.map { index in
                let day = unpriced[index]
                return Task {
                    try Task.checkCancellation()
                    guard let date = Calendar.current.date(byAdding: .day, value: day.index, to: start) else {
                        throw PricingBackendError.missingDates
                    }
                    return try await self.fetchDayTickets(day, destination: day.city ?? destination, visitDate: date, baseURL: baseURL)
                }
            }
            for (index, task) in zip(indices, tasks) {
                do {
                    let result = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: {
                        tasks.forEach { $0.cancel() }
                    }
                    try Task.checkCancellation()
                    combined.value[index] = result.value
                    combined.receivedCount += result.receivedCount
                    combined.capturedAt = max(combined.capturedAt, result.capturedAt)
                    combined.isCached = combined.isCached && result.isCached
                    combined.issues += result.issues
                } catch {
                    try Task.checkCancellation()
                    combined.issues.append(.init(provider: "景点门票", status: "failed",
                                                 detail: "第\(days[index].index + 1)天查询失败"))
                }
            }
        }
        if combined.capturedAt == .distantPast { throw PricingBackendError.invalidResponse }
        return combined
    }

    private func fetchDayTickets(
        _ day: ItineraryDay, destination: String, visitDate: Date, baseURL: URL
    ) async throws -> PricingEnrichmentResult<ItineraryDay> {
        let attractions = day.stops.filter { $0.interest != .food }
        guard !attractions.isEmpty else {
            return PricingEnrichmentResult(
                value: day,
                receivedCount: 0,
                capturedAt: .now,
                isCached: false,
                issues: []
            )
        }

        let endpoint = baseURL.appendingPathComponent("v1/quotes/tickets")
        let requestBody = TicketQuoteRequest(
            destination: destination,
            visitDate: Self.dayFormatter.string(from: visitDate),
            attractions: attractions.map {
                .init(id: $0.id, name: $0.name, address: $0.address)
            }
        )

        do {
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.timeoutInterval = 25
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(requestBody)
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                throw Self.httpError(response: response, data: data)
            }
            let payload = try JSONDecoder.anyTravelPricing.decode(TicketQuoteResponse.self, from: data)
            if let returnedDate = payload.visitDate, returnedDate != requestBody.visitDate {
                throw PricingBackendError.invalidResponse
            }
            let requestedIDs = Set(attractions.map(\.id))
            let admissions = payload.quotes.filter {
                $0.isAdmission && requestedIDs.contains($0.attractionID)
                    && ($0.visitDate == nil || $0.visitDate == requestBody.visitDate)
            }
            let quotesByID = Dictionary(admissions.map { ($0.attractionID, $0) }, uniquingKeysWith: { first, _ in first })
            return PricingEnrichmentResult(
                value: merge(quotesByID, into: day),
                receivedCount: quotesByID.count,
                capturedAt: payload.capturedAt,
                isCached: payload.cached,
                issues: payload.diagnostics.compactMap(\.providerIssue)
            )
        } catch let error as PricingBackendError {
            throw error
        } catch is DecodingError {
            throw PricingBackendError.invalidResponse
        } catch {
            throw PricingBackendError.network(error.localizedDescription)
        }
    }

    func healthCheck(urlText: String) async -> Bool {
        let text = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let baseURL = text.isEmpty ? configuredBaseURL() : Self.normalizedURL(text),
              let healthURL = URL(string: "health", relativeTo: baseURL)?.absoluteURL else {
            return false
        }
        do {
            var request = URLRequest(url: healthURL)
            request.timeoutInterval = 6
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else { return false }
            let health = try? JSONDecoder().decode(ServiceHealth.self, from: data)
            return (200..<300).contains(httpResponse.statusCode)
                && health?.service == "anytravel-companion" && health?.status == "ok"
        } catch {
            return false
        }
    }

    private func configuredBaseURL() -> URL? {
        Self.normalizedURL(AssistantSettingsStore(defaults: defaults).managedServiceURLText())
    }

    private struct ServiceHealth: Decodable { var service: String; var status: String }

    private static func httpError(response: URLResponse, data: Data) -> PricingBackendError {
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        let message = (try? JSONDecoder().decode(BackendErrorResponse.self, from: data))?.error
        return .httpFailure(statusCode: statusCode, message: message)
    }

    nonisolated static func normalizedURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else { return nil }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isLocal = ["localhost", "127.0.0.1", "::1"].contains(host)
        guard scheme == "https" || (scheme == "http" && isLocal) else { return nil }
        guard components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else { return nil }
        components.scheme = scheme
        if components.percentEncodedPath.isEmpty {
            components.path = "/"
        } else if !components.percentEncodedPath.hasSuffix("/") {
            components.percentEncodedPath += "/"
        }
        return components.url
    }

    private func merge(
        _ backendQuotes: [BackendAccommodationQuote],
        into accommodations: [AccommodationOption]
    ) -> [AccommodationOption] {
        accommodations.map { option in
            let matching = backendQuotes.filter { quote in
                if let hotelID = quote.hotelID, hotelID == option.id { return true }
                return AccommodationIdentity.namesLikelyMatch(quote.hotelName, option.name)
            }
            guard !matching.isEmpty else { return option }

            var updated = option
            let liveQuotes = matching.compactMap { quote -> ProviderQuote? in
                guard let provider = TravelProvider(backendName: quote.provider), quote.amountCNY > 0 else {
                    return nil
                }
                return ProviderQuote(
                    provider: provider,
                    amountCNY: quote.amountCNY,
                    unit: quote.unit == "total" ? .total : .perNight,
                    kind: provider != .attractionOfficial && quote.kind == "live" ? .live : .indicative,
                    capturedAt: quote.capturedAt,
                    bookingURL: quote.bookingURL,
                    note: quote.note,
                    sourceLabel: Self.sourceLabel(quote.source),
                    totalAmountCNY: quote.totalAmountCNY,
                    roomName: quote.roomName,
                    bedType: quote.bedType,
                    mealPlan: quote.mealPlan,
                    cancellationPolicy: quote.cancellationPolicy,
                    taxesIncluded: quote.taxesIncluded,
                    availability: quote.availability
                )
            }
            let liveProviders = Set(liveQuotes.map(\.provider))
            updated.quotes.removeAll { liveProviders.contains($0.provider) }
            updated.quotes.insert(contentsOf: liveQuotes, at: 0)
            return updated
        }
    }

    private func merge(_ quotesByID: [UUID: BackendTicketQuote], into day: ItineraryDay) -> ItineraryDay {
        var updated = day
        for index in day.stops.indices {
            guard let quote = quotesByID[day.stops[index].id],
                  let provider = TravelProvider(backendName: quote.provider) else { continue }
            updated.stops[index].ticketQuote = ProviderQuote(
                provider: provider,
                amountCNY: quote.admissionAmount,
                unit: quote.unit == "total" ? .total : .perPerson,
                kind: quote.kind == "indicative" ? .indicative : .live,
                capturedAt: quote.capturedAt,
                bookingURL: quote.bookingURL,
                note: quote.note,
                displayPriceText: quote.displayPriceText
            )
        }
        return updated
    }

    private func makeTransportOption(
        from option: BackendTransportOption,
        accessPoints: [AccessPoint],
        accommodation: AccommodationOption?,
        fallbackAccessPoint: AccessPoint?
    ) -> TransportOption? {
        guard let mode = LongDistanceMode(rawValue: option.mode) else { return nil }
        let direction = option.direction.flatMap(TransportDirection.init(rawValue:)) ?? .outbound
        let localStationName = direction == .returnTrip ? option.originName : option.destinationName
        let bestNamedPoint = accessPoints
            .filter { $0.kind == (mode == .flight ? .airport : .rail) }
            .min { lhs, rhs in
                Self.stationNameScore(lhs.name, target: localStationName)
                    < Self.stationNameScore(rhs.name, target: localStationName)
            }
        let arrivalPoint: AccessPoint?
        if let bestNamedPoint,
           Self.stationNameScore(bestNamedPoint.name, target: localStationName) < 10 {
            arrivalPoint = bestNamedPoint
        } else {
            arrivalPoint = fallbackAccessPoint
        }
        let transferMeters = arrivalPoint.flatMap { point in
            accommodation.map {
                LogisticsSearchService.distance(from: point.coordinate, to: $0.coordinate)
            }
        }
        var quotes = (option.offers ?? []).compactMap { offer -> ProviderQuote? in
            guard let provider = TravelProvider(backendName: offer.provider) else { return nil }
            return ProviderQuote(
                provider: provider,
                amountCNY: offer.amountCNY,
                unit: .perPerson,
                kind: Self.quoteKind(offer.kind, amountCNY: offer.amountCNY),
                capturedAt: offer.capturedAt,
                bookingURL: offer.bookingURL,
                note: "\(offer.fareName) · \(offer.note)",
                sourceLabel: Self.sourceLabel(offer.source),
                availability: offer.availability
            )
        }
        if quotes.isEmpty, let provider = TravelProvider(backendName: option.provider) {
            quotes = [
                ProviderQuote(
                    provider: provider,
                    amountCNY: option.amountCNY,
                    unit: .perPerson,
                    kind: Self.quoteKind(nil, amountCNY: option.amountCNY),
                    capturedAt: option.capturedAt,
                    bookingURL: option.bookingURL,
                    note: "\(option.fareName) · \(option.note)",
                    sourceLabel: Self.sourceLabel(option.source),
                    availability: option.availability
                )
            ]
        }
        guard !quotes.isEmpty else { return nil }
        var reasons = ["\(Self.clockText(option.departureTime))–\(Self.clockText(option.arrivalTime)) · \(option.availability)"]
        if let transferMeters, let arrivalPoint {
            let transferText = direction == .returnTrip
                ? "住宿到\(arrivalPoint.name)约\(transferMeters.anyTravelDistanceText)"
                : "\(arrivalPoint.name)到住宿约\(transferMeters.anyTravelDistanceText)"
            reasons.append(transferText)
        }
        return TransportOption(
            mode: mode,
            title: "\(option.serviceNumber) · \(option.originName)→\(option.destinationName)",
            originName: option.originName,
            destinationName: option.destinationName,
            direction: direction,
            durationMinutes: option.durationMinutes,
            departureTime: option.departureTime,
            arrivalTime: option.arrivalTime,
            arrivalAccessPoint: arrivalPoint,
            hotelTransferMeters: transferMeters,
            quotes: quotes,
            recommendationReasons: reasons,
            isRecommended: false
        )
    }

    private static func providerQuote(
        from offer: BackendAccommodationOffer,
        fallbackCapturedAt: Date
    ) -> ProviderQuote? {
        guard let provider = TravelProvider(backendName: offer.provider) else { return nil }
        return ProviderQuote(
            provider: provider,
            amountCNY: offer.amountCNY,
            unit: priceUnit(offer.unit),
            kind: quoteKind(offer.kind, amountCNY: offer.amountCNY),
            capturedAt: offer.capturedAt ?? fallbackCapturedAt,
            bookingURL: offer.bookingURL,
            note: offer.note,
            sourceLabel: sourceLabel(offer.source),
            totalAmountCNY: offer.totalAmountCNY,
            roomName: offer.roomName,
            bedType: offer.bedType,
            mealPlan: offer.mealPlan,
            cancellationPolicy: offer.cancellationPolicy,
            taxesIncluded: offer.taxesIncluded,
            availability: offer.availability
        )
    }

    private static func priceUnit(_ value: String?) -> PriceUnit {
        switch value {
        case "total": .total
        case "perPerson": .perPerson
        default: .perNight
        }
    }

    private static func quoteKind(_ value: String?, amountCNY: Int?) -> QuoteKind {
        switch value {
        case "live": .live
        case "indicative": .indicative
        case "budgetEstimate": .budgetEstimate
        case "demo": .demo
        case "requiresPartnerAccess": .requiresPartnerAccess
        case "checkOnProvider": .checkOnProvider
        default: amountCNY == nil ? .checkOnProvider : .live
        }
    }

    private static func sourceLabel(_ value: String?) -> String? {
        switch value?.lowercased() {
        case "onebound-ctrip": "万邦携程目录"
        case "ctrip-session": "登录会话"
        case "tongcheng-session": "登录会话"
        case "elong-open-api": "艺龙开放平台"
        case "qunar-session": "登录会话"
        case "rollinggo": "RollingGo"
        case "accor-official": "雅高集团官网"
        case "hilton-official": "希尔顿官网"
        case .some(let value) where !value.isEmpty: value
        default: nil
        }
    }

    private static func normalizedName(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .replacingOccurrences(of: "酒店", with: "")
            .replacingOccurrences(of: "宾馆", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
    }

    private static func stationNameScore(_ value: String, target: String) -> Int {
        let name = normalizedStationName(value)
        let target = normalizedStationName(target)
        if name == target { return 0 }
        if name.contains(target) || target.contains(name) { return 1 }
        return 10
    }

    private static func normalizedStationName(_ value: String) -> String {
        value.replacingOccurrences(of: "站", with: "").replacingOccurrences(of: " ", with: "")
    }

    private static func clockText(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private struct AccommodationQuoteRequest: Codable {
    struct Hotel: Codable {
        let id: UUID
        let name: String
        let latitude: Double
        let longitude: Double
        let officialWebsiteURL: URL?
    }

    let destination: String
    let checkIn: String
    let checkOut: String
    let adults: Int
    let childrenAges: [Int]
    let rooms: Int
    let hotels: [Hotel]
}

private struct AccommodationCatalogRequest: Codable {
    var destination: String
    var checkIn: String
    var checkOut: String
    var adults: Int
    var childrenAges: [Int]
    var rooms: Int
    var size: Int
    var anchors: [String]
}

private struct AccommodationCatalogResponse: Codable {
    var hotels: [BackendAccommodationCatalogHotel]
    var diagnostics: [BackendDiagnostic]
    var capturedAt: Date
    var cached: Bool
}

private struct AccommodationQuoteResponse: Codable {
    struct HotelCheck: Codable { let hotelID: UUID; let links: [CheckLink] }
    var checks: [HotelCheck]?
    var quotes: [BackendAccommodationQuote]
    var diagnostics: [BackendDiagnostic]
    var capturedAt: Date
    var cached: Bool
}

private struct TransportQuoteRequest: Codable {
    var origin: String
    var destination: String
    var departureDate: String
    var returnDate: String?
    var adults: Int
    var childrenAges: [Int]
    var modes: [String]
    var originCoordinate: Coordinate?
    var destinationCoordinate: Coordinate?
}

private struct TransportQuoteResponse: Codable {
    var flightReferences: [AirReference]?
    var options: [BackendTransportOption]
    var diagnostics: [BackendDiagnostic]
    var capturedAt: Date
    var cached: Bool
}

private struct TicketQuoteRequest: Codable {
    struct Attraction: Codable {
        var id: UUID
        var name: String
        var address: String
    }

    var destination: String
    var visitDate: String
    var attractions: [Attraction]
}

private struct TicketQuoteResponse: Codable {
    var visitDate: String?
    var quotes: [BackendTicketQuote]
    var diagnostics: [BackendDiagnostic]
    var capturedAt: Date
    var cached: Bool
}

private struct BackendDiagnostic: Codable {
    var provider: String
    var status: String
    var detail: String?

    var providerIssue: PricingProviderIssue? {
        guard status != "ok" else { return nil }
        return PricingProviderIssue(provider: provider, status: status, detail: detail)
    }
}

private struct BackendErrorResponse: Codable {
    var error: String
}

private struct BackendTransportOption: Codable {
    var provider: String
    var source: String?
    var sources: [String]?
    var mode: String
    var direction: String?
    var serviceNumber: String
    var originName: String
    var destinationName: String
    var departureTime: Date
    var arrivalTime: Date
    var durationMinutes: Int
    var amountCNY: Int?
    var fareName: String
    var availability: String
    var bookingURL: URL?
    var capturedAt: Date
    var note: String
    var offers: [BackendTransportOffer]?
}

private struct BackendAccommodationQuote: Codable {
    var hotelID: UUID?
    var hotelName: String
    var provider: String
    var amountCNY: Int
    var unit: String
    var kind: String
    var capturedAt: Date
    var bookingURL: URL?
    var note: String
    var source: String?
    var totalAmountCNY: Int?
    var roomName: String?
    var bedType: String?
    var mealPlan: String?
    var cancellationPolicy: String?
    var taxesIncluded: Bool?
    var availability: String?
}

private struct BackendAccommodationCatalogHotel: Codable {
    var links: [CheckLink]?
    var providerHotelID: String
    var providerHotelIDs: [String: String]?
    var provider: String?
    var source: String?
    var sources: [String]?
    var name: String
    var brand: String?
    var address: String
    var latitude: Double?
    var longitude: Double?
    var starRating: Double?
    var guestRating: Double?
    var description: String?
    var imageURL: URL?
    var bookingURL: URL?
    var amenities: [String]
    var tags: [String]
    var amountCNY: Int?
    var unit: String?
    var kind: String?
    var capturedAt: Date?
    var note: String?
    var offers: [BackendAccommodationOffer]?
}

private struct BackendAccommodationOffer: Codable {
    var provider: String
    var source: String?
    var amountCNY: Int?
    var totalAmountCNY: Int?
    var unit: String?
    var kind: String?
    var capturedAt: Date?
    var bookingURL: URL?
    var note: String
    var roomName: String?
    var bedType: String?
    var mealPlan: String?
    var cancellationPolicy: String?
    var taxesIncluded: Bool?
    var availability: String?
}

private struct BackendTransportOffer: Codable {
    var provider: String
    var source: String?
    var amountCNY: Int?
    var kind: String?
    var fareName: String
    var availability: String
    var bookingURL: URL?
    var capturedAt: Date
    var note: String
}

private struct BackendTicketQuote: Codable {
    var attractionID: UUID
    var attractionName: String
    var provider: String
    var priceType: String?
    var visitDate: String?
    // Related products may have fractional prices. They must not make a
    // valid admission quote elsewhere in the same response undecodable.
    var amountCNY: Double?
    var admissionAmount: Int? { amountCNY.flatMap { Int(exactly: $0) } }

    var isAdmission: Bool {
        if provider == "reference", priceType == "admission", amountCNY == nil { return true }
        guard let amount = admissionAmount, amount >= 0, TravelProvider(backendName: provider) != nil else { return false }
        // Legacy free admission responses predate priceType. Older paid floor prices are ambiguous.
        return priceType == "admission" || (priceType == nil && amount == 0)
    }
    var unit: String
    var kind: String
    var capturedAt: Date
    var bookingURL: URL?
    var note: String
    var displayPriceText: String?
}

private extension JSONDecoder {
    static let anyTravelPricing: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { value in
            let container = try value.singleValueContainer()
            let text = try container.decode(String.self)
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: text.contains("."))
            guard let date = try? format.parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date")
            }
            return date
        }
        return decoder
    }()
}

private extension TravelProvider {
    init?(backendName: String) {
        switch backendName.lowercased() {
        case "ctrip", "ctrip-flight", "携程": self = .ctrip
        case "qunar", "去哪儿": self = .qunar
        case "tongcheng", "ly", "同程旅行", "elong-open-api": self = .tongcheng
        case "fliggy", "feizhu", "飞猪", "飞猪旅行": self = .fliggy
        case "trip.com", "tripcom": self = .tripCom
        case "skyscanner": self = .skyscanner
        case "rollinggo", "dida": self = .rollingGo
        case "12306", "railway12306": self = .railway12306
        case "official-policy": self = .attractionOfficial
        case "reference": self = .anyTravelEstimate
        case "official", "propertyofficial", "hilton-official", "accor-official": self = .propertyOfficial
        default: return nil
        }
    }
}
