import Foundation

struct TravelAssistantPlaceContext: Codable, Equatable, Sendable {
    var name: String
    var dayIndex: Int
    var interest: String
}

struct TravelAssistantTurn: Codable, Equatable, Sendable {
    var role: String
    var content: String
}

struct TravelAssistantContext: Codable, Equatable, Sendable {
    var destination: String
    var dayCount: Int
    var budgetPerPerson: Int
    var pace: String
    var travelMode: String
    var selectedDayIndex: Int
    var interests: [String]
    var places: [TravelAssistantPlaceContext]
    var origin = ""
    var travelers = 1
    var adults = 1
    var childrenAges: [Int] = []
    var rooms = 1
    var seniorTravelers = 0
    var mobilityNeed = "none"
    var startDate: String?
    var endDate: String?
    var longDistanceMode: String?
    var accommodationMaxNightlyPrice: Int?
    var accommodationSort = AccommodationSort.recommended.rawValue
    /// Recent user/assistant turns for pronoun and follow-up resolution.
    var history: [TravelAssistantTurn] = []
}

struct TravelAssistantRequest: Codable, Equatable, Sendable {
    var input: String
    var context: TravelAssistantContext
}

enum TravelAssistantActionType: String, Codable, Sendable {
    case setDestination = "set_destination"
    case setOrigin = "set_origin"
    case setPace = "set_pace"
    case setTravelMode = "set_travel_mode"
    case setLongDistanceMode = "set_long_distance_mode"
    case setDayCount = "set_day_count"
    case setTravelers = "set_travelers"
    case setAdults = "set_adults"
    case setChildrenAges = "set_children_ages"
    case setRooms = "set_rooms"
    case setSeniors = "set_seniors"
    case setMobility = "set_mobility"
    case setBudget = "set_budget"
    case setStartDate = "set_start_date"
    case setEndDate = "set_end_date"
    case setAccommodationMaxPrice = "set_accommodation_max_price"
    case setAccommodationSort = "set_accommodation_sort"
    case addInterest = "add_interest"
    case removeInterest = "remove_interest"
    case generatePlan = "generate_plan"
    case focusPlace = "focus_place"
    case removePlace = "remove_place"
}

struct TravelAssistantAction: Codable, Equatable, Sendable {
    var type: TravelAssistantActionType
    var value: String
}

struct TravelAssistantInterpretation: Codable, Equatable, Sendable {
    var reply: String
    var actions: [TravelAssistantAction]
    var model: String?
    var capturedAt: Date?
}

struct TravelAssistantClient {
    private let session: URLSession
    init(session: URLSession = .shared) { self.session = session }

    func interpret(
        input: String,
        context: TravelAssistantContext,
        settings: AssistantSettingsStore
    ) async throws -> TravelAssistantInterpretation {
        let requestPayload = TravelAssistantRequest(input: input, context: context)
        return try await managedInterpretation(requestPayload, settings: settings)
    }

    private func managedInterpretation(
        _ payload: TravelAssistantRequest,
        settings: AssistantSettingsStore
    ) async throws -> TravelAssistantInterpretation {
        if let baseURL = Self.normalizedBaseURL(settings.managedServiceURLText(), allowLocalHTTP: true) {
            let endpoint = baseURL.appendingPathComponent("v1/assistant/interpret")
            let (data, response) = try await sendJSON(payload, to: endpoint)
            try Self.validate(response: response, data: data)
            do {
                let decoded = try JSONDecoder.anyTravelAssistant.decode(TravelAssistantInterpretation.self, from: data)
                return Self.validated(decoded, request: payload)
            } catch let error as TravelAssistantError {
                throw error
            } catch {
                throw TravelAssistantError.invalidResponse
            }
        }

        throw TravelAssistantError.managedServiceNotConfigured
    }

    private func sendJSON<Value: Encodable>(_ value: Value, to url: URL) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONEncoder().encode(value)
        do { return try await session.data(for: request) }
        catch { throw TravelAssistantError.network(error.localizedDescription) }
    }

    private static func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw TravelAssistantError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let backend = try? JSONDecoder().decode(AssistantBackendError.self, from: data)
            throw TravelAssistantError.httpFailure(statusCode: http.statusCode, message: backend?.message ?? backend?.error)
        }
    }

    private static func validated(
        _ interpretation: TravelAssistantInterpretation,
        request: TravelAssistantRequest
    ) -> TravelAssistantInterpretation {
        let intent = PlannerIntentParser().parse(request.input)
        let containsOrdinal = request.input.range(of: #"第\s*[0-9一二两三四五六七八九十]+\s*天"#, options: .regularExpression) != nil
        let canonicalPlaces = Dictionary(grouping: request.context.places, by: { $0.name.normalizedAssistantName })
            .compactMapValues { $0.count == 1 ? $0.first?.name : nil }
        let actions = interpretation.actions.compactMap { action -> TravelAssistantAction? in
            switch action.type {
            case .setDestination, .setOrigin:
                let value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { return nil }
                return TravelAssistantAction(type: action.type, value: String(value.prefix(80)))
            case .setPace:
                return ["relaxed", "balanced", "full"].contains(action.value) ? action : nil
            case .setTravelMode:
                return ["walking", "transit", "driving"].contains(action.value) ? action : nil
            case .setLongDistanceMode:
                return ["train", "flight", "driving", "coach", "auto"].contains(action.value) ? action : nil
            case .setDayCount:
                if containsOrdinal {
                    guard let days = intent.dayCount else { return nil }
                    return .init(type: .setDayCount, value: String(days))
                }
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: .setDayCount, value: String(min(max(number, 1), 7)))
            case .setTravelers:
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: .setTravelers, value: String(min(max(number, 1), 12)))
            case .setAdults:
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: .setAdults, value: String(min(max(number, 1), 8)))
            case .setChildrenAges:
                let ages = action.value.split { ",，、;； ".contains($0) }
                    .compactMap { Int($0) }
                    .filter { (0...17).contains($0) }
                    .prefix(6)
                return TravelAssistantAction(type: .setChildrenAges, value: ages.map(String.init).joined(separator: ","))
            case .setRooms:
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: .setRooms, value: String(min(max(number, 1), 4)))
            case .setSeniors:
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: .setSeniors, value: String(min(max(number, 0), 8)))
            case .setMobility:
                return ["none", "stroller", "wheelchair"].contains(action.value) ? action : nil
            case .setBudget:
                // A nightly cap and the trip budget can appear in the same response.
                let proposed = intent.accommodationMaxPrice != nil ? intent.budgetPerPerson : Int(action.value)
                guard let number = proposed else { return nil }
                return TravelAssistantAction(type: .setBudget, value: String(min(max(number, 1_000), 30_000)))
            case .setStartDate, .setEndDate:
                guard Self.dayFormatter.date(from: action.value) != nil else { return nil }
                return action
            case .setAccommodationMaxPrice:
                guard let number = Int(action.value) else { return nil }
                return TravelAssistantAction(type: action.type, value: String(min(max(number, 100), 10_000)))
            case .setAccommodationSort:
                return AccommodationSort(rawValue: action.value) == nil ? nil : action
            case .addInterest, .removeInterest:
                return TripInterest(rawValue: action.value) == nil ? nil : action
            case .generatePlan:
                return ["true", "false"].contains(action.value.lowercased()) ? action : nil
            case .focusPlace, .removePlace:
                guard let canonical = canonicalPlaces[action.value.normalizedAssistantName] else { return nil }
                return TravelAssistantAction(type: action.type, value: canonical)
            }
        }
        var result = interpretation
        result.reply = String(interpretation.reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        result.actions = Array(actions.prefix(16))
        return result
    }

    static func normalizedBaseURL(_ value: String, allowLocalHTTP: Bool) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed), let host = components.host else {
            return nil
        }
        let isLocal = ["localhost", "127.0.0.1", "::1"].contains(host.lowercased())
        guard components.scheme == "https" || (allowLocalHTTP && isLocal && components.scheme == "http") else {
            return nil
        }
        if components.path.isEmpty { components.path = "/" }
        return components.url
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

enum TravelAssistantError: LocalizedError, Equatable {
    case managedServiceNotConfigured
    case invalidResponse
    case httpFailure(statusCode: Int, message: String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .managedServiceNotConfigured: "在线规划服务暂时无法连接。"
        case .invalidResponse: "智能向导返回了无法辨认的内容。"
        case let .httpFailure(statusCode, message): "智能向导暂时没有接通（\(statusCode)）\(message.map { "：\($0)" } ?? "")"
        case let .network(message): "智能向导暂时走散了：\(message)"
        }
    }
}

private struct AssistantBackendError: Decodable {
    var error: String?
    var message: String?
}

private extension JSONDecoder {
    static let anyTravelAssistant: JSONDecoder = {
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

private extension String {
    var normalizedAssistantName: String {
        precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "zh-Hans"))
    }
}
