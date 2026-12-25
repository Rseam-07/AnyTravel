import Foundation

struct AMapPlaceClient {
    private let session: URLSession
    private let defaults: UserDefaults

    init(
        session: URLSession = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.session = session
        self.defaults = defaults
    }

    var isConfigured: Bool {
        configuredBaseURL() != nil
    }

    func search(
        keywords: String,
        city: String,
        interest: TripInterest,
        limit: Int = 12
    ) async throws -> [TravelPlace] {
        guard let baseURL = configuredBaseURL() else { throw AMapPlaceClientError.serviceNotConfigured }
        return try await searchThroughCompanion(baseURL: baseURL, keywords: keywords, city: city, interest: interest, limit: limit)
    }

    private func searchThroughCompanion(
        baseURL: URL,
        keywords: String,
        city: String,
        interest: TripInterest,
        limit: Int
    ) async throws -> [TravelPlace] {
        let endpoint = baseURL.appendingPathComponent("v1/places/search")
        let payload = AMapPlaceRequest(keywords: keywords, city: city, limit: min(max(limit, 1), 20))
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch { throw AMapPlaceClientError.network(error.localizedDescription) }
        guard let http = response as? HTTPURLResponse else { throw AMapPlaceClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode(AMapBackendError.self, from: data)
            throw AMapPlaceClientError.httpFailure(
                statusCode: http.statusCode,
                message: detail?.message ?? detail?.error
            )
        }
        guard let decoded = try? JSONDecoder.anyTravelAMap.decode(AMapPlaceResponse.self, from: data),
              decoded.outputCRS.hasPrefix("WGS84") else {
            throw AMapPlaceClientError.invalidResponse
        }
        let label: String
        switch (decoded.sourceCRS, decoded.source) {
        case ("WGS84", "OpenStreetMap · Nominatim") where decoded.outputCRS == "WGS84":
            label = "© OpenStreetMap contributors"
        case ("GCJ-02", let name) where name.lowercased().contains("amap") || name.contains("高德"):
            label = "高德地图 · Web服务"
        default:
            throw AMapPlaceClientError.invalidResponse
        }
        return decoded.places.compactMap { place in
            guard !place.name.isEmpty,
                  place.sourceCoordinateSystem == nil || place.sourceCoordinateSystem == decoded.sourceCRS,
                  (-90...90).contains(place.coordinate.latitude),
                  (-180...180).contains(place.coordinate.longitude) else { return nil }
            return TravelPlace(
                name: place.name,
                address: place.address,
                coordinate: place.coordinate,
                interest: interest,
                source: label,
                retrievedAt: decoded.capturedAt,
                openingHoursToday: place.openingHoursToday,
                openingHoursWeek: place.openingHoursWeek,
                popularity: AttractionPopularity(
                    score: (place.rating ?? 0) * 12,
                    rating: place.rating,
                    evidence: [place.rating.map { "高德评分 \($0.formatted(.number.precision(.fractionLength(1))))" }].compactMap { $0 }
                )
            )
        }
    }

    func geocode(_ name: String) async throws -> Coordinate? {
        let service = configuredBaseURL() ?? TravelAssistantClient.normalizedBaseURL(
            EmbeddedServiceConfiguration.serviceURL, allowLocalHTTP: false
        )
        guard let service else { return nil }
        var request = URLRequest(url: service.appendingPathComponent("v1/places/geocode"), timeoutInterval: 7)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": name, "limit": 4])
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        struct Result: Decodable {
            struct Entry: Decodable {
                var latitude: Double
                var longitude: Double
                var type: String?
                var addresstype: String?
            }
            var places: [Entry]
        }
        let entries = try JSONDecoder().decode(Result.self, from: data).places
        let allowed = ["city", "town", "county", "municipality", "state", "province", "administrative", "island", "village"]
        guard let match = entries.first(where: {
            (allowed.contains($0.addresstype ?? "") || allowed.contains($0.type ?? ""))
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
        }) else { return nil }
        return Coordinate(latitude: match.latitude, longitude: match.longitude)
    }

    private func configuredBaseURL() -> URL? {
        TravelAssistantClient.normalizedBaseURL(AssistantSettingsStore(defaults: defaults).managedServiceURLText(), allowLocalHTTP: true)
    }
}

enum AMapPlaceClientError: LocalizedError, Equatable {
    case serviceNotConfigured
    case invalidResponse
    case httpFailure(statusCode: Int, message: String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .serviceNotConfigured: "AnyTravel 伴随服务尚未配置。"
        case .invalidResponse: "高德地点响应缺少坐标来源信息。"
        case let .httpFailure(statusCode, message): "高德地点服务暂不可用（\(statusCode)）\(message.map { "：\($0)" } ?? "")"
        case let .network(message): "高德地点服务暂时走散了：\(message)"
        }
    }
}

private struct AMapPlaceRequest: Encodable {
    var keywords: String
    var city: String
    var limit: Int
}

private struct AMapPlaceResponse: Decodable {
    struct Place: Decodable {
        var name: String
        var address: String
        var coordinate: Coordinate
        var sourceCoordinateSystem: String?
        var openingHoursToday: String?
        var openingHoursWeek: String?
        var rating: Double?
        var averageCostCNY: Double?
    }

    var places: [Place]
    var source: String
    var sourceCRS: String
    var outputCRS: String
    var capturedAt: Date
}

private struct AMapBackendError: Decodable {
    var error: String?
    var message: String?
}

private extension JSONDecoder {
    static let anyTravelAMap: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { value in
            let container = try value.singleValueContainer()
            let text = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            if let date = formatter.date(from: text) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date")
        }
        return decoder
    }()
}
