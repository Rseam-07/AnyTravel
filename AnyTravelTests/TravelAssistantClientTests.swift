import XCTest
@testable import AnyTravel

@MainActor
final class TravelAssistantClientTests: XCTestCase {
    func testCompanionCannotTurnADayIndexAndRoomCapIntoDurationAndBudget() async throws {
        AssistantURLProtocol.requestHandler = { request in
            let body = Data(#"{"reply":"已筛选酒店","actions":[{"type":"set_day_count","value":"2"},{"type":"set_budget","value":"1000"},{"type":"set_accommodation_max_price","value":"500"}]}"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeContext(mode: .managed)
        let response = try await context.client.interpret(
            input: "第2天住酒店，每晚不超过500元", context: travelContext, settings: context.settings
        )
        XCTAssertEqual(response.actions, [.init(type: .setAccommodationMaxPrice, value: "500")])
    }

    func testReplyIsDiscardedWhenUserEditsWhileWaiting() async throws {
        AssistantURLProtocol.requestHandler = Self.delayedRoomCapReply
        let (model, days) = try makePlannerModel()
        let removed = days[0].stops[1]

        model.adjustmentText = "酒店每晚不超过500元"
        let request = Task { await model.applyAdjustment() }
        try await waitUntilResponding(model)
        XCTAssertTrue(model.removePlace(removed, from: 0, refreshRoute: false))
        await request.value

        XCTAssertNil(model.accommodationMaxNightlyPrice)
        XCTAssertEqual(model.itineraryDays[0].stops.map(\.id), [days[0].stops[0].id])
        XCTAssertEqual(model.adjustmentText, "酒店每晚不超过500元")
        XCTAssertNil(model.assistantReply)
        XCTAssertTrue(model.noticeMessage?.contains("没有套用") == true)
        XCTAssertFalse(model.isAssistantResponding)
    }

    func testFailedRequestCannotApplyLocalFallbackOverManualEdit() async throws {
        AssistantURLProtocol.requestHandler = { _ in
            Thread.sleep(forTimeInterval: 0.18)
            throw URLError(.notConnectedToInternet)
        }
        let (model, days) = try makePlannerModel()
        model.adjustmentText = "酒店每晚不超过500元"
        let request = Task { await model.applyAdjustment() }
        try await waitUntilResponding(model)
        model.toggleVisitLock(days[0].stops[0], in: 0)
        model.adjustmentText = "改成地铁优先"
        await request.value
        XCTAssertTrue(model.isVisitLocked(days[0].stops[0]))
        XCTAssertNil(model.accommodationMaxNightlyPrice)
        XCTAssertEqual(model.adjustmentText, "改成地铁优先")
        XCTAssertTrue(model.noticeMessage?.contains("没有套用") == true)
    }

    func testFailedRequestKeepsTextTypedWhileWaitingAndAppliesUnchangedPlan() async throws {
        AssistantURLProtocol.requestHandler = { _ in
            Thread.sleep(forTimeInterval: 0.18)
            throw URLError(.timedOut)
        }
        let (model, _) = try makePlannerModel()
        model.adjustmentText = "酒店每晚不超过500元"
        let request = Task { await model.applyAdjustment() }
        try await waitUntilResponding(model)
        model.adjustmentText = "去掉留园"
        await request.value
        XCTAssertEqual(model.accommodationMaxNightlyPrice, 500)
        XCTAssertEqual(model.adjustmentText, "去掉留园")
    }

    func testResetDoesNotRestoreAnOldSentence() async throws {
        AssistantURLProtocol.requestHandler = Self.delayedRoomCapReply
        let (model, _) = try makePlannerModel()
        model.adjustmentText = "酒店每晚不超过500元"
        let request = Task { await model.applyAdjustment() }
        try await waitUntilResponding(model)
        model.reset()
        await request.value
        XCTAssertNil(model.assistantReply)
        XCTAssertNil(model.noticeMessage)
        XCTAssertEqual(model.adjustmentText, "")
        XCTAssertFalse(model.isAssistantResponding)
    }

    func testReplyAppliesWhenPlanIsUnchangedWhileWaiting() async throws {
        AssistantURLProtocol.requestHandler = Self.delayedRoomCapReply
        let (model, days) = try makePlannerModel()

        model.adjustmentText = "酒店每晚不超过500元"
        await model.applyAdjustment()

        XCTAssertEqual(model.accommodationMaxNightlyPrice, 500)
        XCTAssertEqual(model.itineraryDays.map { $0.stops.map(\.id) }, days.map { $0.stops.map(\.id) })
        XCTAssertEqual(model.adjustmentText, "")
        XCTAssertEqual(model.assistantReply, "已筛选酒店")
    }

    func testTextTypedWhileWaitingIsNotClearedByTheReply() async throws {
        AssistantURLProtocol.requestHandler = Self.delayedRoomCapReply
        let (model, _) = try makePlannerModel()

        model.adjustmentText = "酒店每晚不超过500元"
        let request = Task { await model.applyAdjustment() }
        try await waitUntilResponding(model)
        model.adjustmentText = "再轻松一点"
        await request.value

        XCTAssertEqual(model.accommodationMaxNightlyPrice, 500)
        XCTAssertEqual(model.adjustmentText, "再轻松一点")
    }

    func testFollowUpRequestCarriesRecentConversationHistory() async throws {
        let recorder = AssistantRequestRecorder()
        AssistantURLProtocol.requestHandler = { request in
            recorder.record(try AssistantURLProtocol.bodyData(from: request))
            let body = Data(#"{"reply":"已记下","actions":[{"type":"set_accommodation_max_price","value":"500"}]}"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let (model, _) = try makePlannerModel()
        model.adjustmentText = "酒店每晚不超过500元"
        await model.applyAdjustment()
        model.adjustmentText = "再便宜一点，酒店每晚不超过400元"
        await model.applyAdjustment()

        let bodies = recorder.snapshot()
        XCTAssertEqual(bodies.count, 2)
        func history(_ body: String) throws -> [[String: Any]] {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            let context = try XCTUnwrap(json["context"] as? [String: Any])
            return context["history"] as? [[String: Any]] ?? []
        }
        XCTAssertTrue(try history(bodies[0]).isEmpty)
        let followUp = try history(bodies[1])
        XCTAssertEqual(followUp.count, 2)
        XCTAssertEqual(followUp[0]["role"] as? String, "user")
        XCTAssertEqual(followUp[0]["content"] as? String, "酒店每晚不超过500元")
        XCTAssertEqual(followUp[1]["role"] as? String, "assistant")
        XCTAssertEqual(followUp[1]["content"] as? String, "已记下")
    }

    private nonisolated static func delayedRoomCapReply(
        _ request: URLRequest
    ) throws -> (HTTPURLResponse, Data) {
        Thread.sleep(forTimeInterval: 0.4)
        let body = Data(#"{"reply":"已筛选酒店","actions":[{"type":"set_accommodation_max_price","value":"500"}]}"#.utf8)
        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
    }

    private func waitUntilResponding(_ model: PlannerViewModel) async throws {
        for _ in 0..<100 where !model.isAssistantResponding {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(model.isAssistantResponding)
    }

    private func makePlannerModel() throws -> (PlannerViewModel, [ItineraryDay]) {
        let context = try makeContext(mode: .managed)
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnyTravel-AssistantStaleReply-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: fileURL) }
        let model = PlannerViewModel(
            assistantClient: context.client,
            assistantSettings: context.settings,
            preferencesStore: PlannerPreferencesStore(defaults: context.defaults),
            tripStore: TripStore(fileURL: fileURL)
        )
        XCTAssertTrue(context.settings.isConfigured)
        func stop(_ name: String, _ latitude: Double) -> TravelPlace {
            TravelPlace(name: name, address: "苏州市姑苏区",
                        coordinate: Coordinate(latitude: latitude, longitude: 120.625), interest: .gardens)
        }
        let days = [
            ItineraryDay(index: 0, stops: [stop("拙政园", 31.32), stop("苏州博物馆", 31.323)]),
            ItineraryDay(index: 1, stops: [stop("留园", 31.317)])
        ]
        model.phase = .ready
        model.draft.destination = "苏州"
        model.itineraryDays = days
        return (model, days)
    }

    override func tearDown() {
        AssistantURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testManagedModeUsesCompanionEndpointWithoutClientAuthorization() async throws {
        AssistantURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/v1/assistant/interpret")
            XCTAssertNil(request.value(forHTTPHeaderField: "authorization"))
            let body = Data(#"{"reply":"脚步已经放慢。","actions":[{"type":"set_pace","value":"relaxed"}],"model":"glm-5.3-flash","capturedAt":"2026-08-31T12:00:00.000Z"}"#.utf8)
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeContext(mode: .managed)

        let result = try await context.client.interpret(
            input: "轻松一点",
            context: travelContext,
            settings: context.settings
        )

        XCTAssertEqual(result.actions, [.init(type: .setPace, value: "relaxed")])
        XCTAssertEqual(result.model, "glm-5.3-flash")
    }

    func testManagedModeFallsBackToEmbeddedGLMWhenCompanionIsAbsent() async throws {
        AssistantURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.host, "open.bigmodel.cn")
            XCTAssertEqual(request.url?.path, "/api/paas/v4/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer embedded-secret")
            let content = #"{"reply":"把脚步留给园林。","actions":[{"type":"add_interest","value":"gardens"}]}"#
            let body = try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": content]]]
            ])
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let suiteName = "AnyTravel.TravelAssistantClientTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AssistantSettingsStore(
            defaults: defaults,
            secretStore: MemoryAssistantSecretStore(),
            defaultServiceURL: "",
            managedAPIKey: { "embedded-secret" }
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AssistantURLProtocol.self]
        let client = TravelAssistantClient(
            session: URLSession(configuration: configuration),
            managedAPIKey: { "embedded-secret" }
        )

        XCTAssertTrue(settings.isConfigured)
        let result = try await client.interpret(
            input: "想多看看园林",
            context: travelContext,
            settings: settings
        )

        XCTAssertEqual(result.actions, [.init(type: .addInterest, value: "gardens")])
        XCTAssertEqual(result.model, "glm-5.3-flash")
    }

    func testCustomModeUsesKeychainSecretAndOpenAICompatiblePath() async throws {
        AssistantURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/api/paas/v4/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer test-secret")
            let content = #"{"reply":"把地图移到拙政园。","actions":[{"type":"focus_place","value":"拙政园"}]}"#
            let body = try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": content]]]
            ])
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeContext(mode: .custom)
        context.settings.customBaseURL = "https://open.bigmodel.cn/api/paas/v4"
        context.settings.customModel = "glm-5.3-flash"
        try context.settings.saveCustomAPIKey("test-secret")

        let result = try await context.client.interpret(
            input: "看看拙政园",
            context: travelContext,
            settings: context.settings
        )

        XCTAssertEqual(result.actions, [.init(type: .focusPlace, value: "拙政园")])
        XCTAssertEqual(result.model, "glm-5.3-flash")
    }

    func testCustomResponseCannotOperateAnInventedPlace() async throws {
        AssistantURLProtocol.requestHandler = { request in
            let content = #"{"reply":"看看寒山寺。","actions":[{"type":"focus_place","value":"寒山寺"},{"type":"set_budget","value":"999999"}]}"#
            let body = try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": content]]]
            ])
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, body)
        }
        let context = try makeContext(mode: .custom)
        try context.settings.saveCustomAPIKey("test-secret")

        let result = try await context.client.interpret(
            input: "看看寒山寺，预算多一些",
            context: travelContext,
            settings: context.settings
        )

        XCTAssertEqual(result.actions, [.init(type: .setBudget, value: "30000")])
    }

    private func makeContext(mode: AssistantProviderMode) throws -> (
        client: TravelAssistantClient,
        settings: AssistantSettingsStore,
        defaults: UserDefaults
    ) {
        let suiteName = "AnyTravel.TravelAssistantClientTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.set("https://companion.example/", forKey: PricingBackendClient.serviceURLDefaultsKey)
        addTeardownBlock { defaults.removePersistentDomain(forName: suiteName) }
        let secretStore = MemoryAssistantSecretStore()
        let settings = AssistantSettingsStore(defaults: defaults, secretStore: secretStore)
        settings.mode = mode
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AssistantURLProtocol.self]
        return (TravelAssistantClient(session: URLSession(configuration: configuration)), settings, defaults)
    }

    private var travelContext: TravelAssistantContext {
        TravelAssistantContext(
            destination: "苏州",
            dayCount: 3,
            budgetPerPerson: 3_000,
            pace: "full",
            travelMode: "walking",
            selectedDayIndex: 0,
            interests: ["culture", "gardens"],
            places: [
                .init(name: "拙政园", dayIndex: 0, interest: "gardens"),
                .init(name: "苏州博物馆", dayIndex: 0, interest: "culture")
            ]
        )
    }
}

@MainActor
private final class MemoryAssistantSecretStore: AssistantSecretStoring {
    private var value: String?

    func read() throws -> String? { value }
    func save(_ value: String) throws { self.value = value }
    func delete() throws { value = nil }
}

private final class AssistantURLProtocol: URLProtocol, @unchecked Sendable {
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


private final class AssistantRequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [String] = []

    func record(_ data: Data) {
        lock.lock()
        bodies.append(String(decoding: data, as: UTF8.self))
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }
}

private extension AssistantURLProtocol {
    nonisolated static func bodyData(from request: URLRequest) throws -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else {
            throw XCTSkip("URLSession request did not expose its encoded body")
        }
        stream.open()
        defer { stream.close() }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            result.append(contentsOf: buffer.prefix(count))
        }
        return result
    }
}
