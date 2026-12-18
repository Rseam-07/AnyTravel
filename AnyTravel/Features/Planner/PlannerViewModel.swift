import CoreLocation
import MapKit
import Observation
import SwiftUI
import UIKit

@Observable
final class PlannerViewModel {
    private struct ItineraryEditSnapshot: Equatable {
        var days: [ItineraryDay]
        var selectedDayIndex: Int
        var selectedPlaceID: TravelPlace.ID?
    }

    private struct ReconfigurationSnapshot {
        var draft: TripDraft
        var phase: PlannerPhase
        var destination: DestinationResolution?
        var originResolution: DestinationResolution?
        var days: [ItineraryDay]
        var selectedDayIndex: Int
        var selectedPlaceID: TravelPlace.ID?
        var accommodations: [AccommodationOption]
        var selectedAccommodationID: AccommodationOption.ID?
        var transportOptions: [TransportOption]
        var selectedTransportID: TransportOption.ID?
        var returnTransportOptions: [TransportOption]
        var selectedReturnTransportID: TransportOption.ID?
        var outboundTransferOptions: [LocalTransferOption]
        var selectedOutboundTransferID: LocalTransferOption.ID?
        var returnTransferOptions: [LocalTransferOption]
        var selectedReturnTransferID: LocalTransferOption.ID?
        var bookingConfirmations: [BookingConfirmation]
        var planLocks: PlanLockState
        var planMapFocus: PlanMapFocus
        var accommodationSort: AccommodationSort
        var accommodationMaxNightlyPrice: Int?
        var accommodationMaxAttractionDistanceMeters: Double?
        var accommodationLivePricesOnly: Bool
        var accommodationOfficialSiteOnly: Bool
    }

    /// User-controlled state an assistant reply was computed against. Background
    /// quote, route and hotel-discovery refreshes are deliberately excluded so they
    /// do not invalidate a reply; only edits the user can make while waiting do.
    private struct AssistantEditBaseline: Equatable {
        var draft: TripDraft
        var phase: PlannerPhase
        var stopIDsByDay: [[TravelPlace.ID]]
        var bookings: [BookingConfirmation]
        var planLocks: PlanLockState
        var manuallySelectedAccommodationID: AccommodationOption.ID?
        var accommodationSort: AccommodationSort
        var accommodationMaxNightlyPrice: Int?
        var accommodationMaxAttractionDistanceMeters: Double?
        var accommodationLivePricesOnly: Bool
        var accommodationOfficialSiteOnly: Bool
    }

    @ObservationIgnored private var manuallySelectedTransport: [TransportDirection: UUID] = [:]

    private enum TransportQuoteSource: Int, CaseIterable, Sendable {
        case backend
        case railway
        case fliggy
        case qunar
        case tourMind
        case routeAnyDay
    }

    private struct TransportQuoteOutcome: Sendable {
        var source: TransportQuoteSource
        var result: PricingEnrichmentResult<[TransportOption]>?
        var issue: PricingProviderIssue?
    }

    private struct BackgroundTransportOutcome {
        var result: PricingEnrichmentResult<[TransportOption]>?
        var failure: String?
    }

    enum RecoveryAction {
        case resolveDestination
        case generatePlan
    }

    var draft = TripDraft()
    var phase: PlannerPhase = .destination
    var destination: DestinationResolution?
    var itineraryDays: [ItineraryDay] = []
    var routesByDay: [Int: [PlannedLeg]] = [:]
    var failedSegmentsByDay: [Int: Int] = [:]
    var selectedDayIndex = 0
    var selectedPlaceID: TravelPlace.ID?
    var cameraPosition: MapCameraPosition
    var mapAppearance: MapAppearance = .standard
    var visibleLegCount = 0
    var isRouteLoading = false
    var activityTitle = ""
    var activityDetail = ""
    var noticeMessage: String?
    var errorMessage: String?
    var travelRequestText = ""
    var adjustmentText = ""
    var saveFeedbackTrigger = 0
    var planReadyFeedbackTrigger = 0
    var mapActionFeedbackTrigger = 0
    var libraryPresented = false
    var settingsPresented = false
    var itineraryEditorPresented = false
    var conditionsEditorPresented = false
    var canUndoItineraryChange = false
    var canRedoItineraryChange = false
    var canUndoReconfiguration = false
    var lastConditionChangeSummary: String?
    var planMapFocus: PlanMapFocus = .itinerary
    var accommodations: [AccommodationOption] = []
    var selectedAccommodationID: AccommodationOption.ID?
    var accommodationSort: AccommodationSort = .recommended
    var accommodationMaxNightlyPrice: Int?
    var accommodationMaxAttractionDistanceMeters: Double?
    var accommodationLivePricesOnly = false
    var accommodationOfficialSiteOnly = false
    var accessPoints: [AccessPoint] = []
    var transportOptions: [TransportOption] = []
    var selectedTransportID: TransportOption.ID?
    var returnTransportOptions: [TransportOption] = []
    var selectedReturnTransportID: TransportOption.ID?
    var bookingConfirmations: [BookingConfirmation] = []
    var planLocks = PlanLockState()
    var outboundTransferOptions: [LocalTransferOption] = []
    var selectedOutboundTransferID: LocalTransferOption.ID?
    var returnTransferOptions: [LocalTransferOption] = []
    var selectedReturnTransferID: LocalTransferOption.ID?
    var focusedTransportDirection: TransportDirection = .outbound
    var transferRoutesByOptionID: [LocalTransferOption.ID: MKPolyline] = [:]
    var isTransferLoading = false
    var transferStatusMessage: String?
    var isExportingPlan = false
    var exportStatusMessage: String?
    var sharePayload: PlanSharePayload?
    var exportFeedbackTrigger = 0
    var paceFeedbackTrigger = 0
    var paceStatusMessage: String?
    var isAssistantResponding = false
    @ObservationIgnored private var activeRequestID: UUID?
    @ObservationIgnored private var hotelDetailTask: Task<Void, Never>?
    @ObservationIgnored private var hotelDetailRequestID = UUID()
    @ObservationIgnored private var assistantHistory: [TravelAssistantTurn] = []
    var assistantReply: String?
    var assistantFeedbackTrigger = 0
    var isLogisticsLoading = false
    var logisticsStatusMessage: String?
    var selectedHotelDetail: RollingGoHotelDetail?
    var hotelDetailStatusMessage: String?
    var isCheckingHotelDetail = false
    var forecastDaysByDate: [String: TripWeatherDay] = [:]
    var weatherStatusMessage: String?
    var pendingAutosave: SavedTrip?
    var quoteRefreshState: QuoteRefreshState = .idle
    var originResolution: DestinationResolution?
    var activeProviderPage: ProviderBrowserDestination?
    var attractionPickerPresented = false
    var attractionCandidates: [TravelPlace] = []
    var selectedAttractionIDs: Set<TravelPlace.ID> = []
    var isAttractionDiscoveryLoading = false
    var attractionSelectionMessage: String?

    let tripStore: TripStore
    let assistantSettings: AssistantSettingsStore

    @ObservationIgnored private let searchService: MapSearchService
    @ObservationIgnored private let routePlanner: RoutePlanner
    @ObservationIgnored private let intentParser: PlannerIntentParser
    @ObservationIgnored private let logisticsSearchService: LogisticsSearchService
    @ObservationIgnored private let transportEngine: TransportRecommendationEngine
    @ObservationIgnored private let localTransferService: LocalTransferService
    @ObservationIgnored private let planExportService: PlanExportService
    @ObservationIgnored private let planPacingService: PlanPacingService
    @ObservationIgnored private let tourismDayAssessmentService = TourismDayAssessmentService()
    @ObservationIgnored private let assistantClient: TravelAssistantClient
    @ObservationIgnored private let expensePlanner: ExpensePlanner
    @ObservationIgnored private let scheduleBuilder: ScheduleBuilder
    @ObservationIgnored private let pricingBackendClient: PricingBackendClient
    @ObservationIgnored private let rollingGoDirectClient: RollingGoDirectClient
    @ObservationIgnored private let accorOfficialDirectClient: AccorOfficialDirectClient
    @ObservationIgnored private let hiltonOfficialDirectClient: HiltonOfficialDirectClient
    @ObservationIgnored private let railway12306DirectClient: Railway12306DirectClient
    @ObservationIgnored private let liveFlightSearch: LiveFlightSearch
    @ObservationIgnored private let weatherService: TripWeatherService
    @ObservationIgnored private var weatherTask: Task<Void, Never>?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    @ObservationIgnored private let autosaveStore: PlannerAutosaveStore
    @ObservationIgnored private let fliggyFlightDirectClient: FliggyFlightDirectClient
    @ObservationIgnored private let qunarFlightDirectClient: QunarFlightDirectClient
    @ObservationIgnored private let preferencesStore: PlannerPreferencesStore
    @ObservationIgnored private var routeRequestID = UUID()
    @ObservationIgnored private var ticketTask: Task<PricingEnrichmentResult<[ItineraryDay]>, Error>?
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    @ObservationIgnored private var logisticsTask: Task<Void, Never>?
    @ObservationIgnored private var transferTask: Task<Void, Never>?
    @ObservationIgnored private var exportTask: Task<Void, Never>?
    @ObservationIgnored private var recoveryAction: RecoveryAction?
    @ObservationIgnored private var activeSavedTripID: SavedTrip.ID?
    @ObservationIgnored private var itineraryNeedsLogisticsRefresh = false
    @ObservationIgnored private var itineraryUndoStack: [ItineraryEditSnapshot] = []
    @ObservationIgnored private var itineraryRedoStack: [ItineraryEditSnapshot] = []
    @ObservationIgnored private var reconfigurationUndoSnapshot: ReconfigurationSnapshot?
    @ObservationIgnored private var didBootstrap = false
    @ObservationIgnored private var requestedPlaceNames: [String] = []
    @ObservationIgnored private var planningRequestID = UUID()
    @ObservationIgnored private var plannedAttractionPlaces: [TravelPlace] = []
    @ObservationIgnored private var pendingPlanNoticeMessage: String?
    @ObservationIgnored private var manuallySelectedAccommodationID: AccommodationOption.ID?

    init(
        searchService: MapSearchService = MapSearchService(),
        routePlanner: RoutePlanner = RoutePlanner(),
        intentParser: PlannerIntentParser = PlannerIntentParser(),
        logisticsSearchService: LogisticsSearchService = LogisticsSearchService(),
        transportEngine: TransportRecommendationEngine = TransportRecommendationEngine(),
        localTransferService: LocalTransferService = LocalTransferService(),
        planExportService: PlanExportService = PlanExportService(),
        planPacingService: PlanPacingService = PlanPacingService(),
        assistantClient: TravelAssistantClient = TravelAssistantClient(),
        assistantSettings: AssistantSettingsStore = AssistantSettingsStore(),
        expensePlanner: ExpensePlanner = ExpensePlanner(),
        scheduleBuilder: ScheduleBuilder = ScheduleBuilder(),
        pricingBackendClient: PricingBackendClient = PricingBackendClient(),
        rollingGoDirectClient: RollingGoDirectClient = RollingGoDirectClient(),
        accorOfficialDirectClient: AccorOfficialDirectClient = AccorOfficialDirectClient(),
        hiltonOfficialDirectClient: HiltonOfficialDirectClient = HiltonOfficialDirectClient(),
        railway12306DirectClient: Railway12306DirectClient = Railway12306DirectClient(),
        liveFlightSearch: LiveFlightSearch = LiveFlightSearch(),
        weatherService: TripWeatherService = TripWeatherService(),
        fliggyFlightDirectClient: FliggyFlightDirectClient = FliggyFlightDirectClient(),
        qunarFlightDirectClient: QunarFlightDirectClient = QunarFlightDirectClient(),
        preferencesStore: PlannerPreferencesStore = PlannerPreferencesStore(),
        tripStore: TripStore = TripStore(),
        autosaveStore: PlannerAutosaveStore = PlannerAutosaveStore()
    ) {
        self.searchService = searchService
        self.routePlanner = routePlanner
        self.intentParser = intentParser
        self.logisticsSearchService = logisticsSearchService
        self.transportEngine = transportEngine
        self.localTransferService = localTransferService
        self.planExportService = planExportService
        self.planPacingService = planPacingService
        self.assistantClient = assistantClient
        self.assistantSettings = assistantSettings
        self.expensePlanner = expensePlanner
        self.scheduleBuilder = scheduleBuilder
        self.pricingBackendClient = pricingBackendClient
        self.rollingGoDirectClient = rollingGoDirectClient
        self.accorOfficialDirectClient = accorOfficialDirectClient
        self.hiltonOfficialDirectClient = hiltonOfficialDirectClient
        self.railway12306DirectClient = railway12306DirectClient
        self.liveFlightSearch = liveFlightSearch
        self.weatherService = weatherService
        self.fliggyFlightDirectClient = fliggyFlightDirectClient
        self.qunarFlightDirectClient = qunarFlightDirectClient
        self.preferencesStore = preferencesStore
        self.tripStore = tripStore
        self.autosaveStore = autosaveStore
        draft = preferencesStore.applyingSavedPreferences()
        cameraPosition = .region(Self.initialRegion)
    }

    deinit {
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        logisticsTask?.cancel()
        transferTask?.cancel()
        exportTask?.cancel()
    }

    var currentDay: ItineraryDay? {
        itineraryDays.first { $0.index == selectedDayIndex }
    }

    var currentStops: [TravelPlace] {
        currentDay?.stops ?? []
    }

    var currentLegs: [PlannedLeg] {
        routesByDay[selectedDayIndex] ?? []
    }

    var visibleLegs: [PlannedLeg] {
        Array(currentLegs.prefix(visibleLegCount))
    }

    var selectedPlace: TravelPlace? {
        currentStops.first { $0.id == selectedPlaceID }
    }

    var selectedAccommodation: AccommodationOption? {
        accommodations.first { $0.id == selectedAccommodationID }
    }

    var selectedTransport: TransportOption? {
        transportOptions.first { $0.id == selectedTransportID }
    }

    var selectedReturnTransport: TransportOption? {
        returnTransportOptions.first { $0.id == selectedReturnTransportID }
    }

    var selectedOutboundTransfer: LocalTransferOption? {
        outboundTransferOptions.first { $0.id == selectedOutboundTransferID }
    }

    var selectedReturnTransfer: LocalTransferOption? {
        returnTransferOptions.first { $0.id == selectedReturnTransferID }
    }

    var visibleTransferRoute: MKPolyline? {
        guard planMapFocus == .transport else { return nil }
        let selectedID = focusedTransportDirection == .outbound
            ? selectedOutboundTransferID
            : selectedReturnTransferID
        return selectedID.flatMap { transferRoutesByOptionID[$0] }
    }

    var expenseLines: [ExpenseLine] {
        expensePlanner.buildLines(
            draft: draft,
            accommodation: selectedAccommodation,
            transport: selectedTransport,
            returnTransport: selectedReturnTransport,
            outboundTransfer: selectedOutboundTransfer,
            returnTransfer: selectedReturnTransfer,
            itineraryDays: itineraryDays,
            bookingConfirmations: bookingConfirmations
        )
    }

    var plannedExpenseTotal: Int {
        expenseLines.reduce(0) { $0 + $1.amountCNY }
    }

    var confirmedExpenseTotal: Int {
        expenseLines.filter { $0.source == .confirmed }.reduce(0) { $0 + $1.amountCNY }
    }

    var quotedExpenseTotal: Int {
        expenseLines.filter { $0.source == .live || $0.source == .reference }.reduce(0) { $0 + $1.amountCNY }
    }

    var unpricedExpenseComponents: [String] {
        Array(Set(expenseLines.flatMap(\.unpricedComponents))).sorted()
    }

    var totalBudget: Int {
        draft.budgetPerPerson * max(draft.logistics.effectiveTotalTravelers, 1)
    }

    var canExportCalendar: Bool {
        draft.logistics.startDate != nil && !itineraryDays.isEmpty
    }

    var planPacingAssessment: PlanPacingAssessment {
        planPacingService.assess(
            days: itineraryDays,
            travelMinutesByDay: routeTravelMinutesByDay,
            failedSegmentsByDay: failedSegmentsByDay,
            pace: draft.pace,
            mode: draft.travelMode,
            constraintsByDay: tourismConstraintsByDay,
            logistics: draft.logistics
        )
    }

    private var activeDestinationTimeZone: TimeZone {
        destination?.timeZone ?? DomesticGuideKnowledgeStore.timeZone(for: draft.destination, country: nil)
    }

    private func plannedDate(for dayIndex: Int) -> Date? {
        draft.logistics.visitDay(dayIndex, in: activeDestinationTimeZone)
    }

    private func legDeparture(from id: UUID, on day: ItineraryDay) -> Date? {
        guard let date = plannedDate(for: day.index),
              let index = day.stops.firstIndex(where: { $0.id == id }),
              let start = buildSchedule(for: day).first(where: { $0.transferIndex == index })?.transferStartMinute else {
            return nil
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = activeDestinationTimeZone
        return calendar.date(byAdding: .minute, value: start, to: date)
    }

    private func legDescriptions(for dayIndex: Int) -> [ScheduleBuilder.LegKey: String] {
        var result: [ScheduleBuilder.LegKey: String] = [:]
        for leg in routesByDay[dayIndex] ?? [] {
            let minutes = max(Int((leg.route.expectedTravelTime / 60).rounded(.up)), 1)
            let key = ScheduleBuilder.LegKey(sourceID: leg.sourceID, destinationID: leg.destinationID)
            result[key] = "\(leg.route.source.title)约\(minutes)分钟"
        }
        return result
    }

    private func legTravelMinutes(for dayIndex: Int) -> [ScheduleBuilder.LegKey: Int] {
        guard let legs = routesByDay[dayIndex], !legs.isEmpty else { return [:] }
        var map: [ScheduleBuilder.LegKey: Int] = [:]
        for leg in legs {
            let key = ScheduleBuilder.LegKey(sourceID: leg.sourceID, destinationID: leg.destinationID)
            map[key] = max(Int((leg.route.expectedTravelTime / 60).rounded(.up)), 1)
        }
        return map
    }

    private func buildSchedule(
        for day: ItineraryDay,
        lockedVisitsOverride: [LockedVisit]? = nil
    ) -> [ScheduleItem] {
        scheduleBuilder.build(
            for: day,
            pace: draft.pace,
            accommodation: selectedAccommodation,
            travelMode: draft.travelMode,
            constraints: tourismConstraints(for: day),
            plannedDate: plannedDate(for: day.index),
            lockedVisits: lockedVisitsOverride ?? planLocks.visits.filter { $0.dayIndex == day.index },
            legTravelMinutes: legTravelMinutes(for: day.index),
            legDescriptions: legDescriptions(for: day.index),
            logistics: draft.logistics,
            timeZone: activeDestinationTimeZone
        )
    }

    var currentSchedule: [ScheduleItem] {
        guard let currentDay else { return [] }
        return buildSchedule(for: currentDay)
    }

    var currentDayTourismAssessment: TourismDayAssessment? {
        guard let currentDay else { return nil }
        return tourismDayAssessmentService.assess(
            day: currentDay,
            pace: draft.pace,
            mode: draft.travelMode,
            actualTravelMinutes: routeTravelMinutesByDay[currentDay.index],
            constraints: tourismConstraints(for: currentDay),
            plannedDate: plannedDate(for: currentDay.index),
            schedule: currentSchedule,
            logistics: draft.logistics,
            timeZone: activeDestinationTimeZone
        )
    }

    var visibleAccommodations: [AccommodationOption] {
        planMapFocus == .accommodation ? Array(filteredAccommodations.prefix(16)) : []
    }

    var filteredAccommodations: [AccommodationOption] {
        accommodations
            .filter { option in
                if let maximum = accommodationMaxNightlyPrice {
                    guard let amount = option.bestPricedQuote?.amountCNY, amount <= maximum else { return false }
                }
                if let maximumDistance = accommodationMaxAttractionDistanceMeters,
                   option.attractionDistanceMeters > maximumDistance {
                    return false
                }
                if accommodationLivePricesOnly,
                   !option.quotes.contains(where: { $0.amountCNY != nil && ($0.kind == .live || $0.kind == .indicative) }) {
                    return false
                }
                if accommodationOfficialSiteOnly, option.officialWebsiteURL == nil { return false }
                return true
            }
            .sorted(by: accommodationComparator)
    }

    var activeAccommodationFilterCount: Int {
        [
            accommodationMaxNightlyPrice != nil,
            accommodationMaxAttractionDistanceMeters != nil,
            accommodationLivePricesOnly,
            accommodationOfficialSiteOnly
        ].filter(\.self).count
    }

    private func accommodationComparator(_ lhs: AccommodationOption, _ rhs: AccommodationOption) -> Bool {
        switch accommodationSort {
        case .recommended:
            let lhsPrice = Double(lhs.bestPricedQuote?.amountCNY ?? 2_500)
            let rhsPrice = Double(rhs.bestPricedQuote?.amountCNY ?? 2_500)
            let lhsTransit = lhs.accessDistances[.metro] ?? lhs.accessDistances[.rail] ?? 8_000
            let rhsTransit = rhs.accessDistances[.metro] ?? rhs.accessDistances[.rail] ?? 8_000
            return lhs.attractionDistanceMeters + lhsTransit * 0.22 + lhsPrice * 0.55
                < rhs.attractionDistanceMeters + rhsTransit * 0.22 + rhsPrice * 0.55
        case .lowestPrice:
            return (lhs.bestPricedQuote?.amountCNY ?? .max) < (rhs.bestPricedQuote?.amountCNY ?? .max)
        case .closestToAttractions:
            return lhs.attractionDistanceMeters < rhs.attractionDistanceMeters
        case .closestToTransit:
            let lhsDistance = lhs.accessDistances[.metro] ?? lhs.accessDistances[.rail] ?? .greatestFiniteMagnitude
            let rhsDistance = rhs.accessDistances[.metro] ?? rhs.accessDistances[.rail] ?? .greatestFiniteMagnitude
            return lhsDistance < rhsDistance
        }
    }

    var visibleAccessPoints: [AccessPoint] {
        guard planMapFocus == .transport else { return [] }
        let selectedPoints = [
            selectedTransport?.arrivalAccessPoint,
            selectedReturnTransport?.arrivalAccessPoint
        ].compactMap { $0 }
        if !selectedPoints.isEmpty {
            return selectedPoints.reduce(into: []) { points, point in
                guard !points.contains(where: { $0.name == point.name && $0.kind == point.kind }) else { return }
                points.append(point)
            }
        }
        return Array(accessPoints.filter { $0.kind != .metro }.prefix(6))
    }

    var progressStep: Int {
        switch phase {
        case .destination: 0
        case .preferences: 1
        case .discovering: 2
        case .ready, .failure: 3
        }
    }

    var topTitle: String {
        destination?.title ?? "AnyTravel"
    }

    var topSubtitle: String {
        switch phase {
        case .destination: "地图正等你说出下一处远方"
        case .preferences: draft.summary
        case .discovering: activityTitle
        case .ready: "\(draft.dayCount)天 · 每次选择都落在地图上"
        case .failure: "这一段路需要重新接上"
        }
    }

    var routeStatusText: String? {
        if isLogisticsLoading { return logisticsStatusMessage ?? "正在寻找住处与抵达方式" }
        if isRouteLoading { return "正在请 Apple Maps 铺开当天路线" }
        if phase == .discovering { return activityDetail }
        if !currentLegs.isEmpty, visibleLegCount < currentLegs.count {
            return "路线正沿着地图缓缓展开"
        }
        if phase == .ready, !currentStops.isEmpty {
            return "第 \(selectedDayIndex + 1) 天的脚步已经落在地图上"
        }
        return nil
    }

    var routeSummary: String? {
        guard !currentLegs.isEmpty else { return nil }
        let seconds = currentLegs.reduce(0) { $0 + $1.route.expectedTravelTime }
        let meters = currentLegs.reduce(0) { $0 + $1.route.distance }
        let minutes = max(Int((seconds / 60).rounded()), 1)
        let distance: String
        if meters >= 1_000 {
            distance = String(format: "%.1f公里", meters / 1_000)
        } else {
            distance = "\(Int(meters.rounded()))米"
        }
        let total = max(currentStops.count - 1, 0)
        let partial = currentLegs.count < total ? "已查\(currentLegs.count)/\(total)段 · " : ""
        let hasETA = currentLegs.contains { $0.route.source == .mapETA }
        let summary = hasETA ? "公交预计用时" : draft.travelMode.title
        return "\(partial)约\(minutes)分钟 · \(distance) · \(summary)"
    }

    var canContinueDestination: Bool {
        !draft.destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canSubmitTravelRequest: Bool {
        !travelRequestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var suggestedAttractionCount: Int {
        min(max(draft.dayCount, 1) * draft.pace.stopsPerDay, 20)
    }

    var attractionSelectionPressureMessage: String? {
        let selectedCount = selectedAttractionIDs.count
        guard selectedCount > suggestedAttractionCount else { return nil }
        return "已选 \(selectedCount) 处，超过当前\(draft.pace.title)节奏约 \(suggestedAttractionCount) 处的舒适容量；会全部保留，但部分日期可能偏赶。"
    }

    func bootstrapIfNeeded() async {
        guard !didBootstrap else { return }
        didBootstrap = true

        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-preferences") {
            seedUITestPreferences()
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--ui-test-ready") {
            if ProcessInfo.processInfo.arguments.contains("--ui-test-fresh-library") {
                try? tripStore.clearAll()
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-live-flight") {
                seedUITestLiveFlightTrip()
            } else {
                seedUITestTrip()
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-test-live-pricing") {
                refreshLogisticsInBackground()
            }
            return
        }

        if ProcessInfo.processInfo.arguments.contains("--demo-ready") {
            draft.destination = "苏州"
            await resolveDestination()
            if phase == .preferences {
                await generatePlan()
            }
        }
        #endif

        if phase == .destination, pendingAutosave == nil, let saved = autosaveStore.load() {
            pendingAutosave = saved
        }
    }

    #if DEBUG
    private func seedUITestPreferences() {
        var logistics = TripLogistics()
        logistics.origin = "宁波"
        logistics.startDate = Calendar.current.startOfDay(
            for: Calendar.current.date(byAdding: .day, value: 8, to: .now) ?? .now
        )
        logistics.endDate = Calendar.current.date(byAdding: .day, value: 2, to: logistics.startDate ?? .now)
        logistics.travelers = 2
        draft = TripDraft(destination: "天津市", dayCount: 3, logistics: logistics)
        let center = Coordinate(latitude: 39.0842, longitude: 117.2009)
        destination = DestinationResolution(
            title: "天津市",
            coordinate: center,
            region: MKCoordinateRegion(
                center: center.clLocationCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16)
            )
        )
        cameraPosition = .region(destination?.region ?? Self.initialRegion)
        phase = .preferences
    }

    private func seedUITestTrip() {
        var logistics = TripLogistics()
        logistics.origin = "上海"
        logistics.startDate = Calendar.current.date(byAdding: .day, value: 7, to: .now)
        logistics.endDate = Calendar.current.date(byAdding: .day, value: 9, to: .now)
        logistics.travelers = 2
        logistics.preferredLongDistanceMode = .train
        draft = TripDraft(destination: "苏州市", dayCount: 3, logistics: logistics)
        if ProcessInfo.processInfo.arguments.contains("--ui-test-busy") {
            draft.pace = .full
        }
        let center = Coordinate(latitude: 31.2989, longitude: 120.5853)
        destination = DestinationResolution(
            title: "苏州市",
            coordinate: center,
            region: MKCoordinateRegion(
                center: center.clLocationCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
            )
        )
        itineraryDays = [
            ItineraryDay(
                index: 0,
                stops: [
                    TravelPlace(
                        name: "苏州博物馆",
                        address: "苏州市姑苏区东北街204号",
                        coordinate: Coordinate(latitude: 31.3247, longitude: 120.6230),
                        interest: .culture
                    ),
                    TravelPlace(
                        name: "拙政园",
                        address: "苏州市姑苏区东北街178号",
                        coordinate: Coordinate(latitude: 31.3265, longitude: 120.6251),
                        interest: .gardens
                    ),
                    TravelPlace(
                        name: "狮子林",
                        address: "苏州市姑苏区园林路23号",
                        coordinate: Coordinate(latitude: 31.3231, longitude: 120.6290),
                        interest: .gardens
                    ),
                    TravelPlace(
                        name: "山塘街",
                        address: "苏州市姑苏区山塘街",
                        coordinate: Coordinate(latitude: 31.3173, longitude: 120.5964),
                        interest: .culture
                    ),
                    TravelPlace(
                        name: "网师园",
                        address: "苏州市姑苏区阔家头巷11号",
                        coordinate: Coordinate(latitude: 31.3012, longitude: 120.6301),
                        interest: .gardens
                    )
                ]
            ),
            ItineraryDay(
                index: 1,
                stops: [
                    TravelPlace(
                        name: "平江路",
                        address: "苏州市姑苏区平江路",
                        coordinate: Coordinate(latitude: 31.3114, longitude: 120.6297),
                        interest: .culture
                    )
                ]
            ),
            ItineraryDay(
                index: 2,
                stops: [
                    TravelPlace(
                        name: "虎丘",
                        address: "苏州市姑苏区虎丘山门内8号",
                        coordinate: Coordinate(latitude: 31.3389, longitude: 120.5775),
                        interest: .gardens
                    )
                ]
            )
        ]
        if !ProcessInfo.processInfo.arguments.contains("--ui-test-busy") {
            itineraryDays[0].stops.removeLast(3)
        }
        let hotel = AccommodationOption(
            name: "苏州园林附近酒店",
            address: "苏州市姑苏区",
            coordinate: Coordinate(latitude: 31.3218, longitude: 120.6188),
            attractionDistanceMeters: 780,
            accessDistances: [.metro: 420, .rail: 4_600],
            quotes: [
                ProviderQuote(provider: .ctrip, amountCNY: 468, unit: .perNight, kind: .demo, capturedAt: .now, bookingURL: URL(string: "https://hotels.ctrip.com/"), note: "仅用于界面验收，不作为实时价格"),
                ProviderQuote(provider: .qunar, amountCNY: 489, unit: .perNight, kind: .demo, capturedAt: .now, bookingURL: URL(string: "https://hotel.qunar.com/"), note: "仅用于界面验收，不作为实时价格")
            ],
            recommendationReasons: ["到行程景点平均780米", "距地铁约420米"]
        )
        accommodations = [hotel]
        selectedAccommodationID = hotel.id
        let station = AccessPoint(name: "苏州站", coordinate: Coordinate(latitude: 31.3302, longitude: 120.6060), kind: .rail)
        accessPoints = [station]
        let train = TransportOption(
            mode: .train,
            title: "高铁抵达苏州",
            originName: "上海",
            destinationName: "苏州",
            durationMinutes: 75,
            arrivalAccessPoint: station,
            hotelTransferMeters: 4_600,
            quotes: [ProviderQuote(provider: .railway12306, amountCNY: 39, unit: .perPerson, kind: .demo, capturedAt: .now, bookingURL: URL(string: "https://kyfw.12306.cn/otn/leftTicket/init"), note: "仅用于界面验收")],
            recommendationReasons: ["你已优先选择这种方式", "苏州站到住宿约4.6公里"],
            isRecommended: true
        )
        let returnTrain = TransportOption(
            mode: .train,
            title: "G7028 · 苏州→上海",
            originName: "苏州",
            destinationName: "上海",
            direction: .returnTrip,
            durationMinutes: 32,
            arrivalAccessPoint: station,
            hotelTransferMeters: 4_600,
            quotes: [ProviderQuote(provider: .railway12306, amountCNY: 40, unit: .perPerson, kind: .demo, capturedAt: .now, bookingURL: URL(string: "https://kyfw.12306.cn/otn/leftTicket/init"), note: "返程演示价，仅用于界面验收")],
            recommendationReasons: ["17:02–17:34 · 二等座有票", "住宿到苏州站约4.6公里"],
            isRecommended: true
        )
        transportOptions = [train]
        selectedTransportID = train.id
        returnTransportOptions = [returnTrain]
        selectedReturnTransportID = returnTrain.id
        let arrivalMetro = LocalTransferOption(
            direction: .outbound,
            mode: .publicTransit,
            originName: "苏州站",
            destinationName: hotel.name,
            durationMinutes: 26,
            distanceMeters: 5_200,
            estimatedCostCNY: 8,
            routeKind: .preview,
            costNote: "按 2 人与里程估算，实际票制以当地为准",
            recommendationReasons: ["时间、费用与换乘负担更均衡", "Apple Maps 路线约 5.2公里"],
            isRecommended: true
        )
        let arrivalTaxi = LocalTransferOption(
            direction: .outbound,
            mode: .taxi,
            originName: "苏州站",
            destinationName: hotel.name,
            durationMinutes: 18,
            distanceMeters: 6_100,
            estimatedCostCNY: 28,
            routeKind: .preview,
            costNote: "按里程与行车时间估算，不是网约车实时报价",
            recommendationReasons: ["少一次换乘", "Apple Maps 驾车路线约 6.1公里"]
        )
        let returnMetro = LocalTransferOption(
            direction: .returnTrip,
            mode: .publicTransit,
            originName: hotel.name,
            destinationName: "苏州站",
            durationMinutes: 28,
            distanceMeters: 5_300,
            estimatedCostCNY: 8,
            routeKind: .preview,
            costNote: "按 2 人与里程估算，实际票制以当地为准",
            recommendationReasons: ["时间、费用与换乘负担更均衡", "建议至少提前 50 分钟出发"],
            isRecommended: true
        )
        outboundTransferOptions = [arrivalMetro, arrivalTaxi]
        selectedOutboundTransferID = arrivalMetro.id
        returnTransferOptions = [returnMetro]
        selectedReturnTransferID = returnMetro.id
        selectedDayIndex = 0
        phase = .ready
        fitCurrentDay(animated: false)
    }

    private func seedUITestLiveFlightTrip() {
        seedUITestTrip()
        draft.destination = "天津市"
        draft.logistics.origin = "宁波"
        draft.logistics.preferredLongDistanceMode = .flight
        let center = Coordinate(latitude: 39.0842, longitude: 117.2009)
        destination = DestinationResolution(
            title: "天津市",
            coordinate: center,
            region: MKCoordinateRegion(
                center: center.clLocationCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16)
            )
        )
        itineraryDays = [
            ItineraryDay(
                index: 0,
                stops: [
                    TravelPlace(
                        name: "天津博物馆",
                        address: "天津市河西区平江道62号",
                        coordinate: Coordinate(latitude: 39.0848, longitude: 117.2197),
                        interest: .culture
                    )
                ]
            )
        ]
        accommodations = []
        selectedAccommodationID = nil
        accessPoints = [
            AccessPoint(
                name: "天津滨海国际机场",
                coordinate: Coordinate(latitude: 39.1244, longitude: 117.3462),
                kind: .airport
            )
        ]
        transportOptions = []
        selectedTransportID = nil
        returnTransportOptions = []
        selectedReturnTransportID = nil
        fitCurrentDay(animated: false)
    }
    #endif

    func resolveDestination() async {
        let requestID = UUID()
        planningRequestID = requestID
        let target = draft.destination
        routeTask?.cancel()
        revealTask?.cancel()
        noticeMessage = nil
        errorMessage = nil
        activityTitle = "正在寻找 \(draft.destination)"
        activityDetail = "找到以后，地图会带你向那边移动"
        phase = .discovering

        do {
            let resolution = try await searchService.resolveDestination(target)
            guard !Task.isCancelled, phase == .discovering, planningRequestID == requestID,
                  draft.destination == target else { return }
            destination = resolution
            draft.destination = resolution.title
            plannedAttractionPlaces = []
            attractionCandidates = []
            selectedAttractionIDs = []
            phase = .preferences
            recoveryAction = nil
            setCamera(.region(resolution.region), animated: true)
        } catch is CancellationError {
            return
        } catch {
            guard requestID == planningRequestID, phase == .discovering else { return }
            showFailure(error, recovery: .resolveDestination)
        }
    }

    func requestPlan() async {
        if phase == .preferences {
            await beginAttractionSelection()
        } else {
            await generatePlan()
        }
    }

    func beginAttractionSelection() async {
        guard let destination else {
            await resolveDestination()
            guard self.destination != nil else { return }
            await beginAttractionSelection()
            return
        }
        let requestID = UUID()
        planningRequestID = requestID
        attractionPickerPresented = true
        isAttractionDiscoveryLoading = true
        attractionSelectionMessage = nil
        do {
            let candidates = try await searchService.discoverAttractionCandidates(
                around: destination, draft: draft, requested: requestedPlaceNames
            )
            guard attractionPickerPresented, planningRequestID == requestID, !Task.isCancelled else { return }
            attractionCandidates = candidates
            selectedAttractionIDs = Set(candidates.filter { $0.planningPriority == .primary }.map(\.id))
        } catch {
            guard planningRequestID == requestID else { return }
            attractionSelectionMessage = error.localizedDescription
        }
        isAttractionDiscoveryLoading = false
    }

    func toggleAttractionSelection(_ place: TravelPlace) {
        if selectedAttractionIDs.contains(place.id) {
            selectedAttractionIDs.remove(place.id)
        } else {
            selectedAttractionIDs.insert(place.id)
        }
    }

    func confirmAttractionSelection(automatic: Bool) async {
        guard !attractionCandidates.isEmpty else {
            attractionSelectionMessage = "还没有找到能落在地图上的景点，请稍后重试。"
            return
        }
        let explicitIDs = automatic ? Set<TravelPlace.ID>() : selectedAttractionIDs
        var selected = attractionCandidates.filter { explicitIDs.contains($0.id) }
        selected = selected.map {
            var place = $0
            place.planningPriority = .primary
            return place
        }
        let targetCount = suggestedAttractionCount
        let supplemental = attractionCandidates.filter { !explicitIDs.contains($0.id) }
        for original in supplemental where selected.count < targetCount {
            var place = original
            place.planningPriority = .supplemental
            selected.append(place)
        }
        plannedAttractionPlaces = selected
        attractionPickerPresented = false
        if automatic {
            pendingPlanNoticeMessage = "已按在线地图结果、偏好与距离挑选 \(selected.count) 处停留。"
        } else if explicitIDs.count < targetCount {
            pendingPlanNoticeMessage = "你选的 \(explicitIDs.count) 处会作为主游览点；另补入 \(selected.count - explicitIDs.count) 处顺路停留。"
        } else if explicitIDs.count > targetCount {
            pendingPlanNoticeMessage = "已保留全部 \(explicitIDs.count) 处选择；行程压力会在每天的卡片里标出。"
        } else {
            pendingPlanNoticeMessage = "已按你的选择开始编排行程。"
        }
        await generatePlan()
    }

    func generatePlan() async {
        guard let destination else {
            await resolveDestination()
            guard self.destination != nil else { return }
            await generatePlan()
            return
        }

        let requestID = UUID()
        planningRequestID = requestID
        let wasReplanningExistingTrip = phase == .ready && !itineraryDays.isEmpty
        let previousDays = itineraryDays
        let previousSelectedDayIndex = selectedDayIndex
        let undoSnapshot = wasReplanningExistingTrip ? currentReconfigurationSnapshot() : nil

        routeTask?.cancel()
        revealTask?.cancel()
        routesByDay = [:]
        failedSegmentsByDay = [:]
        selectedPlaceID = nil
        selectedDayIndex = wasReplanningExistingTrip ? previousSelectedDayIndex : 0
        paceStatusMessage = nil
        let selectionNotice = pendingPlanNoticeMessage
        pendingPlanNoticeMessage = nil
        noticeMessage = nil
        errorMessage = nil
        quoteRefreshState = .idle
        if !wasReplanningExistingTrip {
            manuallySelectedAccommodationID = nil
            returnTransportOptions = []
            selectedReturnTransportID = nil
        }
        clearLocalTransfers()
        focusedTransportDirection = .outbound
        activityTitle = "正在搜索\(draft.destination)的地点"
        activityDetail = "核对地图位置，按偏好与距离安排每天的行程"
        phase = .discovering

        do {
            let places = if plannedAttractionPlaces.isEmpty {
                try await searchService.discoverPlaces(around: destination, draft: draft, requested: requestedPlaceNames)
            } else {
                plannedAttractionPlaces
            }
            guard !Task.isCancelled, requestID == planningRequestID, phase == .discovering else { return }
            activityTitle = "正在编排每天的行程"
            activityDetail = "正在衡量距离、停留、用餐、休息与夜游时段"
            let generatedDays = routePlanner.orderPlaces(
                places,
                from: destination.coordinate,
                draft: draft,
                timeZone: destination.timeZone
            )
            itineraryDays = wasReplanningExistingTrip
                ? applyingPlanLocks(to: generatedDays, previousDays: previousDays)
                : generatedDays
            guard !itineraryDays.isEmpty else { throw PlanningError.placesNotFound }

            selectedDayIndex = wasReplanningExistingTrip
                ? min(previousSelectedDayIndex, max(itineraryDays.count - 1, 0))
                : 0
            if let undoSnapshot {
                reconfigurationUndoSnapshot = undoSnapshot
                canUndoReconfiguration = true
                lastConditionChangeSummary = "行程已重新编排；锁定内容保持原位"
            }

            phase = .ready
            let missing = requestedPlaceNames.filter { name in
                !itineraryDays.flatMap(\.stops).contains { $0.name.localizedCaseInsensitiveContains(name) }
            }
            if !missing.isEmpty {
                noticeMessage = "未能唯一定位\(missing.joined(separator: "、"))，可在编辑路线中搜索完整名称。"
            } else if itineraryDays.count < draft.dayCount {
                noticeMessage = "地图只返回了足够安排 \(itineraryDays.count) 天的地点，可重查或手动补充。"
            } else {
                noticeMessage = selectionNotice
            }
            planReadyFeedbackTrigger += 1
            recoveryAction = nil
            fitCurrentDay(animated: true)
            refreshLogisticsInBackground()
            refreshWeather()
            scheduleAutosave()
            routeTask = Task { [weak self] in await self?.loadRoutesForSelectedDay() }
        } catch is CancellationError {
            return
        } catch {
            guard requestID == planningRequestID, phase == .discovering else { return }
            if let undoSnapshot {
                restoreReconfigurationSnapshot(undoSnapshot)
                noticeMessage = "新地点查询失败，已保留原行程。请重试。"
                routeTask = Task { [weak self] in await self?.loadRoutesForSelectedDay() }
            } else {
                showFailure(error, recovery: .generatePlan)
            }
        }
    }

    func selectDay(_ dayIndex: Int) {
        guard itineraryDays.contains(where: { $0.index == dayIndex }) else { return }
        routeTask?.cancel()
        revealTask?.cancel()
        selectedDayIndex = dayIndex
        selectedPlaceID = nil
        visibleLegCount = 0
        noticeMessage = nil
        fitCurrentDay(animated: true)

        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
    }

    func selectPlace(_ place: TravelPlace) {
        revealTask?.cancel()
        visibleLegCount = currentLegs.count
        selectedPlaceID = place.id
        let camera = MapCamera(
            centerCoordinate: place.coordinate.clLocationCoordinate,
            distance: 1_200,
            heading: 0,
            pitch: mapAppearance == .standard ? 34 : 45
        )
        setCamera(.camera(camera), animated: true)
    }

    func dismissSelectedPlace() {
        selectedPlaceID = nil
        fitCurrentDay(animated: true)
    }

    func searchAdditionalPlaces(
        matching query: String,
        interest: TripInterest
    ) async throws -> [TravelPlace] {
        guard let destination else { throw PlanningError.destinationNotFound }
        return try await searchService.searchPlaces(
            matching: query,
            around: destination,
            interest: interest
        )
    }

    func isPlaceIncluded(_ place: TravelPlace) -> Bool {
        containsEquivalentPlace(place)
    }

    func isVisitLocked(_ place: TravelPlace) -> Bool {
        planLocks.visits.contains { $0.placeID == place.id }
    }

    func updatePlaceNote(_ note: String, for place: TravelPlace, in dayIndex: Int) {
        guard let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }),
              let stopIndex = itineraryDays[dayPosition].stops.firstIndex(where: { $0.id == place.id })
        else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : String(trimmed.prefix(300))
        guard itineraryDays[dayPosition].stops[stopIndex].note != value else { return }
        let snapshot = currentItinerarySnapshot()
        itineraryDays[dayPosition].stops[stopIndex].note = value
        rememberItineraryForUndo(snapshot)
        itineraryDidChange(
            dayIndex: dayIndex,
            message: value == nil
                ? "已清除“\(place.name)”的备注。"
                : "已为“\(place.name)”记下备注。",
            refreshRoute: false
        )
    }

    func toggleVisitLock(_ place: TravelPlace, in dayIndex: Int) {
        if let existing = planLocks.visits.firstIndex(where: { $0.placeID == place.id }) {
            planLocks.visits.remove(at: existing)
            noticeMessage = "“\(place.name)”已恢复为可调整停靠。"
            scheduleAutosave()
            return
        }
        guard let day = itineraryDays.first(where: { $0.index == dayIndex }),
              let orderIndex = day.stops.firstIndex(where: { $0.id == place.id }) else { return }
        let schedule = buildSchedule(for: day)
        planLocks.visits.append(
            LockedVisit(
                placeID: place.id,
                placeName: place.name,
                dayIndex: dayIndex,
                orderIndex: orderIndex,
                timeText: schedule.first(where: { $0.placeID == place.id })?.timeText
            )
        )
        noticeMessage = "已锁定“\(place.name)”的日期、顺序与可行时段；后续调整会绕开它。"
        scheduleAutosave()
    }

    var isAccommodationLocked: Bool {
        guard let selectedAccommodationID else { return false }
        return planLocks.accommodationID == selectedAccommodationID
    }

    func toggleAccommodationLock() {
        guard let selectedAccommodationID else { return }
        if bookingConfirmation(kind: .accommodation, itemID: selectedAccommodationID) != nil {
            noticeMessage = "这家住处已确认预订，因此会一直保留；撤销预订确认后才可解锁。"
            return
        }
        if planLocks.accommodationID == selectedAccommodationID {
            planLocks.accommodationID = nil
            noticeMessage = "住处已恢复为可替换选择。"
        } else {
            planLocks.accommodationID = selectedAccommodationID
            noticeMessage = "已锁定当前住处；刷新价格只更新渠道，不会换成另一家。"
        }
        scheduleAutosave()
    }

    func isTransportLocked(_ option: TransportOption) -> Bool {
        option.journeyDirection == .returnTrip
            ? planLocks.returnTransportID == option.id
            : planLocks.outboundTransportID == option.id
    }

    func toggleTransportLock(_ option: TransportOption) {
        if bookingConfirmation(kind: .transport, itemID: option.id) != nil {
            noticeMessage = "这趟班次已确认预订，因此会一直保留；撤销预订确认后才可解锁。"
            return
        }
        if option.journeyDirection == .returnTrip {
            planLocks.returnTransportID = planLocks.returnTransportID == option.id ? nil : option.id
        } else {
            planLocks.outboundTransportID = planLocks.outboundTransportID == option.id ? nil : option.id
        }
        noticeMessage = isTransportLocked(option)
            ? "已锁定这趟\(option.journeyDirection.title)；重新核价不会替换班次。"
            : "这趟\(option.journeyDirection.title)已恢复为可替换选择。"
        scheduleAutosave()
    }

    @discardableResult
    func addPlace(_ place: TravelPlace, to dayIndex: Int, refreshRoute: Bool = true) -> Bool {
        guard let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }) else { return false }
        guard !containsEquivalentPlace(place) else {
            noticeMessage = "“\(place.name)”已经在这段旅程里。"
            return false
        }

        rememberItineraryForUndo()
        itineraryDays[dayPosition].stops.append(place)
        selectedDayIndex = dayIndex
        selectedPlaceID = place.id
        itineraryDidChange(
            dayIndex: dayIndex,
            message: "已把“\(place.name)”放进第 \(dayIndex + 1) 天。",
            refreshRoute: refreshRoute
        )
        return true
    }

    func moveStops(
        fromOffsets: IndexSet,
        toOffset: Int,
        in dayIndex: Int,
        refreshRoute: Bool = true
    ) {
        guard !fromOffsets.isEmpty,
              let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }) else { return }
        if planLocks.visits.contains(where: { $0.dayIndex == dayIndex }) {
            noticeMessage = "当天有锁定停靠。请先解锁，再整体拖动顺序。"
            return
        }
        let snapshot = currentItinerarySnapshot()
        itineraryDays[dayPosition].stops.move(fromOffsets: fromOffsets, toOffset: toOffset)
        guard itineraryDays != snapshot.days else { return }
        rememberItineraryForUndo(snapshot)
        itineraryDidChange(
            dayIndex: dayIndex,
            message: "第 \(dayIndex + 1) 天的先后次序已经重新排好。",
            refreshRoute: refreshRoute
        )
    }

    func movePlace(
        _ place: TravelPlace,
        by offset: Int,
        in dayIndex: Int,
        refreshRoute: Bool = true
    ) {
        guard !isVisitLocked(place) else {
            noticeMessage = "“\(place.name)”已经锁定；解锁后才能改变顺序。"
            return
        }
        if planLocks.visits.contains(where: { $0.dayIndex == dayIndex }) {
            noticeMessage = "当天有锁定停靠。为避免越过固定时段，请先解锁再排序。"
            return
        }
        guard let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }),
              let currentIndex = itineraryDays[dayPosition].stops.firstIndex(where: { $0.id == place.id }) else {
            return
        }
        let targetIndex = currentIndex + offset
        guard itineraryDays[dayPosition].stops.indices.contains(targetIndex) else { return }
        rememberItineraryForUndo()
        let moved = itineraryDays[dayPosition].stops.remove(at: currentIndex)
        itineraryDays[dayPosition].stops.insert(moved, at: targetIndex)
        itineraryDidChange(
            dayIndex: dayIndex,
            message: "“\(place.name)”已经挪到新的顺序。",
            refreshRoute: refreshRoute
        )
    }

    @discardableResult
    func removePlace(
        _ place: TravelPlace,
        from dayIndex: Int,
        refreshRoute: Bool = true
    ) -> Bool {
        guard !isVisitLocked(place) else {
            noticeMessage = "“\(place.name)”已经锁定；解锁后才能移出行程。"
            return false
        }
        guard let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }),
              itineraryDays[dayPosition].stops.contains(where: { $0.id == place.id }) else {
            return false
        }
        guard itineraryDays[dayPosition].stops.count > 1 else {
            noticeMessage = "每一天至少留下一处停靠；可以先添一个地点，再移走这一处。"
            return false
        }
        rememberItineraryForUndo()
        itineraryDays[dayPosition].stops.removeAll { $0.id == place.id }
        if selectedPlaceID == place.id { selectedPlaceID = nil }
        itineraryDidChange(
            dayIndex: dayIndex,
            message: "已把“\(place.name)”移出第 \(dayIndex + 1) 天。",
            refreshRoute: refreshRoute
        )
        return true
    }

    @discardableResult
    func movePlace(
        _ place: TravelPlace,
        from sourceDayIndex: Int,
        to destinationDayIndex: Int,
        insertionIndex: Int? = nil,
        refreshRoute: Bool = true
    ) -> Bool {
        guard !isVisitLocked(place) else {
            noticeMessage = "“\(place.name)”已经锁定在第 \(sourceDayIndex + 1) 天；解锁后才能移动。"
            return false
        }
        guard sourceDayIndex != destinationDayIndex,
              let sourcePosition = itineraryDays.firstIndex(where: { $0.index == sourceDayIndex }),
              let destinationPosition = itineraryDays.firstIndex(where: { $0.index == destinationDayIndex }),
              let placePosition = itineraryDays[sourcePosition].stops.firstIndex(where: { $0.id == place.id }) else {
            return false
        }
        guard itineraryDays[sourcePosition].stops.count > 1 else {
            noticeMessage = "每一天至少留下一处停靠；可以复制这一站，或先为当天添一个地点。"
            return false
        }
        guard !containsEquivalentPlace(place, in: destinationDayIndex) else {
            noticeMessage = "第 \(destinationDayIndex + 1) 天已经有“\(place.name)”。"
            return false
        }

        if let insertionIndex, !(0...itineraryDays[destinationPosition].stops.count).contains(insertionIndex) { return false }
        rememberItineraryForUndo()
        var movedPlace = itineraryDays[sourcePosition].stops.remove(at: placePosition)
        movedPlace.ticketQuote = nil
        let index = insertionIndex ?? itineraryDays[destinationPosition].stops.count
        itineraryDays[destinationPosition].stops.insert(movedPlace, at: index)
        if selectedPlaceID == place.id { selectedPlaceID = nil }
        itineraryDidChange(
            dayIndices: [sourceDayIndex, destinationDayIndex],
            message: "已把“\(place.name)”移到第 \(destinationDayIndex + 1) 天。",
            refreshRoute: refreshRoute
        )
        return true
    }

    @discardableResult
    func duplicatePlace(
        _ place: TravelPlace,
        from sourceDayIndex: Int,
        to destinationDayIndex: Int,
        refreshRoute: Bool = true
    ) -> TravelPlace? {
        guard sourceDayIndex != destinationDayIndex,
              itineraryDays.contains(where: { day in
                  day.index == sourceDayIndex && day.stops.contains(where: { $0.id == place.id })
              }),
              let destinationPosition = itineraryDays.firstIndex(where: { $0.index == destinationDayIndex }) else {
            return nil
        }
        guard !containsEquivalentPlace(place, in: destinationDayIndex) else {
            noticeMessage = "第 \(destinationDayIndex + 1) 天已经有“\(place.name)”。"
            return nil
        }

        let copiedPlace = TravelPlace(
            name: place.name,
            address: place.address,
            coordinate: place.coordinate,
            interest: place.interest,
            source: place.source
        )
        rememberItineraryForUndo()
        itineraryDays[destinationPosition].stops.append(copiedPlace)
        itineraryDidChange(
            dayIndices: [destinationDayIndex],
            message: "已把“\(place.name)”也放进第 \(destinationDayIndex + 1) 天。",
            refreshRoute: refreshRoute
        )
        return copiedPlace
    }

    func beginItineraryEditing() {
        clearItineraryHistory()
        noticeMessage = nil
        itineraryEditorPresented = true
    }

    func undoItineraryChange(refreshRoute: Bool = true) {
        guard let previous = itineraryUndoStack.popLast() else { return }
        itineraryRedoStack.append(currentItinerarySnapshot())
        restoreItinerarySnapshot(
            previous,
            message: "已撤回上一步，地图也回到先前的安排。",
            refreshRoute: refreshRoute
        )
        syncItineraryHistoryAvailability()
    }

    func redoItineraryChange(refreshRoute: Bool = true) {
        guard let next = itineraryRedoStack.popLast() else { return }
        itineraryUndoStack.append(currentItinerarySnapshot())
        restoreItinerarySnapshot(
            next,
            message: "已重新应用这一步，路线正在跟上。",
            refreshRoute: refreshRoute
        )
        syncItineraryHistoryAvailability()
    }

    func finishItineraryEditing() {
        itineraryEditorPresented = false
        clearItineraryHistory()
        guard itineraryNeedsLogisticsRefresh else { return }
        itineraryNeedsLogisticsRefresh = false
        refreshLogisticsInBackground()
    }

    func conditionChangeImpacts(from previous: TripDraft, to next: TripDraft? = nil) -> [String] {
        let next = next ?? draft
        var impacts: [String] = []
        if previous.dayCount != next.dayCount {
            impacts.append("行程会从 \(previous.dayCount) 天调整为 \(next.dayCount) 天；锁定的停靠会优先留在原日与原顺序")
        }
        if previous.logistics.startDate != next.logistics.startDate
            || previous.logistics.endDate != next.logistics.endDate {
            impacts.append("住宿晚数、去返程班次与价格会按新日期重新核验")
        }
        if previous.logistics.effectiveTotalTravelers != next.logistics.effectiveTotalTravelers {
            impacts.append("总价会按 \(next.logistics.effectiveTotalTravelers) 位同行者重新计算")
        }
        if previous.logistics.origin != next.logistics.origin
            || previous.logistics.preferredLongDistanceMode != next.logistics.preferredLongDistanceMode
            || previous.logistics.skipTransport != next.logistics.skipTransport {
            impacts.append("大交通与门到门接驳会重新比较，已锁定或已确认的班次不会被替换")
        }
        if previous.logistics.skipAccommodation != next.logistics.skipAccommodation {
            impacts.append(next.logistics.skipAccommodation ? "住宿模块会收起，已有确认仍会保留" : "会重新寻找符合预算与路线的住处")
        }
        if previous.travelMode != next.travelMode {
            impacts.append("每天的移动时间与地图路线会按“\(next.travelMode.title)”重算")
        }
        if previous.budgetPerPerson != next.budgetPerPerson {
            impacts.append("费用余量与推荐排序会按新预算更新")
        }
        return impacts
    }

    func applyConditionChanges(from previousDraft: TripDraft? = nil) {
        let previousDraft = previousDraft ?? draft
        let impacts = conditionChangeImpacts(from: previousDraft)
        guard !impacts.isEmpty else {
            noticeMessage = "旅行条件没有变化，原来的安排继续保留。"
            return
        }
        reconfigurationUndoSnapshot = currentReconfigurationSnapshot(draftOverride: previousDraft)
        canUndoReconfiguration = true
        lastConditionChangeSummary = impacts.joined(separator: "；")

        invalidateTicketsIfDatesChanged(from: previousDraft)
        if previousDraft.dayCount != draft.dayCount {
            reflowItineraryForCurrentDayCount()
        }
        persistPlanningDefaults()
        routesByDay = [:]
        failedSegmentsByDay = [:]
        visibleLegCount = 0
        selectedPlaceID = nil
        clearLocalTransfers()
        quoteRefreshState = .stale("条件变了，原选择先留在原处，住宿与交通正在重新核价。")
        noticeMessage = "已应用调整。\(impacts.first ?? "相关内容正在重新计算")；可一键撤回。"
        fitCurrentDay(animated: true)
        routeTask?.cancel()
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
        refreshLogisticsInBackground()
    }

    private func invalidateTicketsIfDatesChanged(from previous: TripDraft) {
        guard previous.logistics.startDate != draft.logistics.startDate else { return }
        ticketTask?.cancel()
        itineraryDays = PricingBackendClient.clearingTicketQuotes(in: itineraryDays)
        clearItineraryHistory()
    }

    func undoReconfiguration() {
        guard let snapshot = reconfigurationUndoSnapshot else { return }
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        logisticsTask?.cancel()
        transferTask?.cancel()
        restoreReconfigurationSnapshot(snapshot)
        reconfigurationUndoSnapshot = nil
        canUndoReconfiguration = false
        lastConditionChangeSummary = nil
        persistPlanningDefaults()
        quoteRefreshState = .stale("已恢复调整前的日期与选择；旧报价已保留，刷新前请留意时间。")
        noticeMessage = "已撤回整次调整，景点、住处、班次与选择都回到刚才之前。"
        fitCurrentDay(animated: true)
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
    }

    func handleQuoteRefreshAction() {
        switch quoteRefreshState {
        case .idle, .needsDates:
            conditionsEditorPresented = true
        case .needsService:
            settingsPresented = true
        case .stale, .partial, .noResults, .failed, .updated:
            refreshLogisticsInBackground()
        case .refreshing:
            break
        }
    }

    func userMovedMap() {
        guard cameraPosition.positionedByUser else { return }
        revealTask?.cancel()
        visibleLegCount = currentLegs.count
    }

    func toggleInterest(_ interest: TripInterest) {
        if draft.interests.contains(interest) {
            guard draft.interests.count > 1 else {
                noticeMessage = "至少保留一个旅行偏好。"
                return
            }
            draft.interests.remove(interest)
        } else {
            draft.interests.insert(interest)
        }
    }

    // A locally understood command can supersede an in-flight network request.
    // Only its owner may clear the spinner or apply a fallback after a failure.
    private func beginRequest() -> UUID {
        let id = UUID()
        activeRequestID = id
        isAssistantResponding = false
        assistantReply = nil
        return id
    }

    private func endRequest(_ id: UUID) {
        guard activeRequestID == id else { return }
        activeRequestID = nil
        isAssistantResponding = false
    }

    private func canApplyReply(
        _ id: UUID, baseline: AssistantEditBaseline, text: String,
        field: ReferenceWritableKeyPath<PlannerViewModel, String>
    ) -> Bool {
        guard !Task.isCancelled, activeRequestID == id else { return false }
        guard baseline == assistantEditBaseline else {
            discardStaleAssistantReply(requestText: text, field: field)
            return false
        }
        return true
    }

    private func clearSubmittedText(_ text: String, field: ReferenceWritableKeyPath<PlannerViewModel, String>) {
        if self[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines) == text {
            self[keyPath: field] = ""
        }
    }

    func submitTravelRequest() async {
        let requestText = travelRequestText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestText.isEmpty, !Task.isCancelled else { return }
        let requestID = beginRequest()
        defer { endRequest(requestID) }
        let localIntent = intentParser.parse(requestText)
        requestedPlaceNames = localIntent.requestedPlaces
        if assistantSettings.mode == .managed, localIntent.destination != nil,
           localIntent.dayCount != nil || localIntent.shouldGeneratePlan || !requestedPlaceNames.isEmpty,
           requestText.range(of: #"儿童|岁|长辈|轮椅|婴儿|大人|老人|小孩|成人|带娃|无障碍|亲子"#, options: .regularExpression) == nil {
            await applyInitialIntent(localIntent, rawText: requestText)
            return
        }

        if assistantSettings.isConfigured {
            isAssistantResponding = true
            let baseline = assistantEditBaseline
            do {
                let interpretation = try await assistantClient.interpret(
                    input: requestText,
                    context: assistantContext,
                    settings: assistantSettings
                )
                guard canApplyReply(requestID, baseline: baseline, text: requestText, field: \.travelRequestText) else { return }
                rememberAssistantTurn(requestText, interpretation.reply)
                assistantReply = interpretation.reply
                assistantFeedbackTrigger += 1
                clearSubmittedText(requestText, field: \.travelRequestText)
                if interpretation.model == "local-intent-v1", localIntent.destination != nil {
                    assistantReply = nil
                    await applyInitialIntent(localIntent, rawText: requestText)
                    return
                }
                let actions = supplementedAssistantActions(
                    interpretation.actions,
                    with: localIntent,
                    rawText: requestText
                )
                if actions.isEmpty {
                    await applyInitialIntent(localIntent, rawText: requestText)
                } else {
                    await applyAssistantActions(actions)
                }
                return
            } catch {
                guard canApplyReply(requestID, baseline: baseline, text: requestText, field: \.travelRequestText) else { return }
                let localIntent = intentParser.parse(requestText)
                assistantReply = localIntent.isRecognized
                    ? "云端的回声暂时没有抵达，这句话已由本机继续读懂。"
                    : nil
                if localIntent.isRecognized || Self.looksLikeDestination(requestText) {
                    await applyInitialIntent(localIntent, rawText: requestText)
                    return
                }
                noticeMessage = error.localizedDescription
                return
            }
        }

        await applyInitialIntent(intentParser.parse(requestText), rawText: requestText)
    }

    private func supplementedAssistantActions(
        _ assistantActions: [TravelAssistantAction],
        with intent: AdjustmentIntent,
        rawText: String
    ) -> [TravelAssistantAction] {
        var result = assistantActions
        var existingTypes = Set(result.map { $0.type.rawValue })
        func append(_ type: TravelAssistantActionType, _ value: String?) {
            guard !existingTypes.contains(type.rawValue), let value, !value.isEmpty else { return }
            result.append(TravelAssistantAction(type: type, value: value))
            existingTypes.insert(type.rawValue)
        }

        let fallbackDestination = intent.destination
            ?? (Self.looksLikeDestination(rawText) ? rawText.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        append(.setDestination, fallbackDestination)
        append(.setOrigin, intent.origin)
        append(.setPace, intent.pace?.rawValue)
        append(.setTravelMode, intent.travelMode?.rawValue)
        append(.setLongDistanceMode, intent.longDistanceMode?.rawValue)
        append(.setDayCount, intent.dayCount.map(String.init))
        append(.setTravelers, intent.travelers.map(String.init))
        append(.setRooms, intent.rooms.map(String.init))
        append(.setBudget, intent.budgetPerPerson.map(String.init))
        append(.setStartDate, intent.startDate.map { Self.assistantDayFormatter.string(from: $0) })
        append(.setEndDate, intent.endDate.map { Self.assistantDayFormatter.string(from: $0) })
        append(.setAccommodationMaxPrice, intent.accommodationMaxPrice.map(String.init))
        append(.setAccommodationSort, intent.accommodationSort?.rawValue)
        for interest in intent.addedInterests where !existingTypes.contains(TravelAssistantActionType.addInterest.rawValue) {
            result.append(.init(type: .addInterest, value: interest.rawValue))
        }
        for interest in intent.removedInterests where !existingTypes.contains(TravelAssistantActionType.removeInterest.rawValue) {
            result.append(.init(type: .removeInterest, value: interest.rawValue))
        }
        if intent.shouldGeneratePlan { append(.generatePlan, "true") }
        return Array(result.prefix(20))
    }

    private func applyInitialIntent(_ intent: AdjustmentIntent, rawText: String) async {
        if let destination = intent.destination {
            draft.destination = destination
        } else if Self.looksLikeDestination(rawText) {
            draft.destination = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let origin = intent.origin { draft.logistics.origin = origin }
        if let pace = intent.pace { draft.pace = pace }
        if let travelMode = intent.travelMode { draft.travelMode = travelMode }
        if let longDistanceMode = intent.longDistanceMode {
            draft.logistics.preferredLongDistanceMode = longDistanceMode
        }
        if let dayCount = intent.dayCount { draft.dayCount = dayCount }
        if let travelers = intent.travelers { setTotalTravelerCount(travelers) }
        if let rooms = intent.rooms { setRoomCount(rooms) }
        if let budget = intent.budgetPerPerson { draft.budgetPerPerson = min(max(budget, 1_000), 30_000) }
        if let maximum = intent.accommodationMaxPrice { accommodationMaxNightlyPrice = maximum }
        if let sort = intent.accommodationSort { accommodationSort = sort }
        draft.interests.formUnion(intent.addedInterests)
        draft.interests.subtract(intent.removedInterests)
        if draft.interests.isEmpty { draft.interests = [.gardens] }

        if let startDate = intent.startDate {
            draft.logistics.startDate = startDate
            draft.logistics.endDate = intent.endDate
                ?? Calendar.current.date(byAdding: .day, value: max(draft.dayCount - 1, 1), to: startDate)
            if let endDate = draft.logistics.endDate { updateEndDate(endDate) }
        }

        guard canContinueDestination else {
            noticeMessage = "我听见了旅途偏好，还需要一个能在地图上落下的目的地。"
            return
        }
        clearSubmittedText(rawText, field: \.travelRequestText)
        await resolveDestination()
        if (intent.shouldGeneratePlan || intent.dayCount != nil || !intent.requestedPlaces.isEmpty), phase == .preferences {
            await generatePlan()
        } else if let assistantReply {
            noticeMessage = assistantReply
        }
    }

    private func applyDayMove(_ input: String) {
        let unchanged = "行程没有改动。请确认出发日、景点名和目标日期，例如“把第二天的颐和园挪到第三天上午”。"
        guard let edit = intentParser.dayMove(input),
              let source = itineraryDays.first(where: { $0.index == edit.from }),
              let target = itineraryDays.first(where: { $0.index == edit.to }) else {
            noticeMessage = unchanged
            return
        }
        let exactMatches = source.stops.filter { $0.name == edit.name }
        let matches = exactMatches.isEmpty
            ? source.stops.filter { $0.name.localizedCaseInsensitiveContains(edit.name) }
            : exactMatches
        if matches.count > 1 {
            let names = matches.map(\.name).joined(separator: "、")
            noticeMessage = "第\(edit.from + 1)天有多个匹配站点（\(names)），请说完整名称后再移动。行程没有改动。"
            return
        }
        let isSameDay = edit.from == edit.to
        guard let place = matches.first,
              (isSameDay ? source.stops.count >= 1 : source.stops.count > 1),
              !isVisitLocked(place),
              (isSameDay || !containsEquivalentPlace(place, in: edit.to)) else {
            noticeMessage = "该站可能已锁定、重名、重复，或移走后当天会留空。行程没有改动。"
            return
        }
        var protected = Set(planLocks.visits.map(\.placeID))
        if let name = edit.protectedName {
            let protectedMatches = itineraryDays.flatMap(\.stops).filter { $0.name == name || $0.name.hasPrefix(name) }
            guard protectedMatches.count == 1, let id = protectedMatches.first?.id, id != place.id else {
                noticeMessage = unchanged
                return
            }
            protected.insert(id)
        }
        func schedule(_ day: ItineraryDay, extraLocks: [LockedVisit] = []) -> [ScheduleItem] {
            let locks = planLocks.visits.filter { $0.dayIndex == day.index && $0.placeID != place.id } + extraLocks
            return buildSchedule(for: day, lockedVisitsOverride: locks)
        }
        var baseTarget = target
        if isSameDay {
            baseTarget.stops.removeAll { $0.id == place.id }
        }
        var afterSource = source
        if !isSameDay {
            afterSource.stops.removeAll { $0.id == place.id }
        }

        let candidateIndices: [Int] = switch edit.slot {
        case .morning: [0]
        case .unspecified: [baseTarget.stops.count]
        case .afternoon:
            Array((0...baseTarget.stops.count).reversed())
        case let .clock(minute):
            minute >= 720
                ? Array((0...baseTarget.stops.count).reversed())
                : Array(0...baseTarget.stops.count)
        }

        let originalItems = isSameDay ? schedule(source) : (schedule(source) + schedule(target))
        var chosen: (index: Int, visit: ScheduleItem, pinLock: LockedVisit?)?
        var firstConflictHint: String?

        for candidateIndex in candidateIndices {
            var afterTarget = baseTarget
            afterTarget.stops.insert(place, at: candidateIndex)
            let pinLock: LockedVisit?
            if case let .clock(minute) = edit.slot {
                pinLock = LockedVisit(
                    placeID: place.id,
                    placeName: place.name,
                    dayIndex: edit.to,
                    orderIndex: candidateIndex,
                    timeText: scheduleBuilder.fixedTimeRangeText(
                        for: place,
                        startMinute: minute,
                        pace: draft.pace,
                        logistics: draft.logistics
                    )
                )
            } else {
                pinLock = nil
            }
            let updatedTarget = schedule(afterTarget, extraLocks: pinLock.map { [$0] } ?? [])
            let updated = isSameDay ? updatedTarget : (schedule(afterSource) + updatedTarget)
            let preserved = originalItems.allSatisfy { old in
                guard let id = old.placeID, protected.contains(id) else { return true }
                return updated.contains { $0.placeID == id && $0.timeText == old.timeText }
            }
            if let conflict = updated.first(where: \.hasTimeConflict), firstConflictHint == nil {
                firstConflictHint = conflict.suggestedAdjustment ?? "\(conflict.title)时段冲突"
            }
            guard preserved,
                  let visit = updatedTarget.first(where: { $0.placeID == place.id }),
                  !updated.contains(where: \.hasTimeConflict) else { continue }
            let slotMatches: Bool = switch edit.slot {
            case .unspecified: true
            case .morning: (visit.visitStartMinute ?? 1440) < 720
            case .afternoon:
                (visit.visitStartMinute ?? 0) >= 720 && (visit.visitStartMinute ?? 1440) < 1080
            case let .clock(minute):
                visit.visitStartMinute == minute
            }
            if slotMatches {
                chosen = (candidateIndex, visit, pinLock)
                break
            }
        }

        guard let chosen else {
            if let firstConflictHint {
                noticeMessage = "无法完成调整：\(firstConflictHint) 已保留原行程和房价上限。"
            } else {
                noticeMessage = "移动后与可用时间或锁定站冲突，已保留原行程和房价上限。"
            }
            return
        }

        let snapshot = currentReconfigurationSnapshot()
        if isSameDay {
            guard let targetPosition = itineraryDays.firstIndex(where: { $0.index == edit.to }) else { return }
            rememberItineraryForUndo()
            itineraryDays[targetPosition].stops.removeAll { $0.id == place.id }
            itineraryDays[targetPosition].stops.insert(place, at: chosen.index)
            if let pinLock = chosen.pinLock {
                planLocks.visits.removeAll { $0.placeID == place.id }
                planLocks.visits.append(pinLock)
            }
            itineraryDidChange(
                dayIndices: [edit.to],
                message: "已把“\(place.name)”调到第 \(edit.to + 1) 天 \(chosen.visit.timeText)。",
                refreshRoute: true
            )
        } else {
            guard movePlace(place, from: edit.from, to: edit.to, insertionIndex: chosen.index) else { return }
            if let pinLock = chosen.pinLock {
                planLocks.visits.removeAll { $0.placeID == place.id }
                planLocks.visits.append(pinLock)
            }
        }
        if let cap = edit.nightlyCap { accommodationMaxNightlyPrice = cap }
        let note = "已将\(place.name)移到第\(edit.to + 1)天 \(chosen.visit.timeText)。"
            + (edit.nightlyCap.map { "已按每晚不超过¥\($0)筛选住宿，未更改已选酒店。" } ?? "")
        rememberReconfiguration(snapshot, previousDraft: snapshot.draft, fallbackSummary: note)
        assistantReply = note
        adjustmentText = ""
        refreshLogisticsInBackground()
    }

    private func applyPlaceReplacement(_ input: String, requestID: UUID) async {
        let unchanged = "行程没有改动。请确认要替换的站点名和目标地点，例如“把第二天的北海公园换成景山公园”。"
        guard let edit = intentParser.placeReplacement(input) else {
            noticeMessage = unchanged
            return
        }
        let candidateDays = itineraryDays.filter { edit.dayIndex == nil || $0.index == edit.dayIndex }
        guard !candidateDays.isEmpty else {
            noticeMessage = unchanged
            return
        }
        let exactOld = candidateDays.flatMap { day in
            day.stops.filter { $0.name == edit.oldName }.map { (day.index, $0) }
        }
        let oldMatches = exactOld.isEmpty
            ? candidateDays.flatMap { day in
                day.stops.filter { $0.name.localizedCaseInsensitiveContains(edit.oldName) }.map { (day.index, $0) }
            }
            : exactOld
        guard !oldMatches.isEmpty else {
            noticeMessage = "行程里没有找到“\(edit.oldName)”，行程未改动。"
            return
        }
        if oldMatches.count > 1 {
            let locations = oldMatches.map { "第\($0.0 + 1)天的\($0.1.name)" }.joined(separator: "、")
            noticeMessage = "找到多处匹配（\(locations)），请指明具体第几天或完整名称。行程未改动。"
            return
        }
        let (dayIndex, oldStop) = oldMatches[0]
        guard !isVisitLocked(oldStop) else {
            noticeMessage = "“\(oldStop.name)”已锁定；解锁后才能替换。行程未改动。"
            return
        }

        var protected = Set(planLocks.visits.map(\.placeID))
        if let name = edit.protectedName {
            let protectedMatches = itineraryDays.flatMap(\.stops).filter { $0.name == name || $0.name.hasPrefix(name) }
            guard protectedMatches.count == 1, let id = protectedMatches.first?.id, id != oldStop.id else {
                noticeMessage = unchanged
                return
            }
            protected.insert(id)
        }

        let resolution = destination
            ?? DomesticGuideKnowledgeStore.shared.resolveDestination(draft.destination)
            ?? (itineraryDays.first?.stops.first).map {
                DestinationResolution(
                    title: draft.destination,
                    coordinate: $0.coordinate,
                    region: MKCoordinateRegion(
                        center: $0.coordinate.clLocationCoordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.34, longitudeDelta: 0.34)
                    )
                )
            }
        var candidates: [TravelPlace] = []
        if let resolution {
            isAssistantResponding = true
            let baseline = assistantEditBaseline
            let searched = (try? await searchService.searchPlaces(
                matching: edit.newName,
                around: resolution,
                interest: oldStop.interest
            )) ?? []
            guard canApplyReply(requestID, baseline: baseline, text: input, field: \.adjustmentText) else { return }
            candidates = routePlanner.deduplicatedPlaces(searched).filter {
                $0.name.localizedCaseInsensitiveContains(edit.newName)
            }
        }
        let exactNew = candidates.filter { $0.name.localizedCaseInsensitiveCompare(edit.newName) == .orderedSame }
        let resolvedCandidates = exactNew.count == 1 ? exactNew : candidates
        guard !resolvedCandidates.isEmpty else {
            noticeMessage = "没有找到“\(edit.newName)”的可确认地点，行程未改动。"
            return
        }
        if resolvedCandidates.count > 1 {
            let options = resolvedCandidates.prefix(3).map(\.name).joined(separator: "、")
            noticeMessage = "找到多个候选（\(options)），请说出完整名称后再替换。行程未改动。"
            return
        }
        var replacement = resolvedCandidates[0]
        replacement.ticketQuote = nil

        let otherStops = itineraryDays.flatMap(\.stops).filter { $0.id != oldStop.id }
        guard routePlanner.deduplicatedPlaces(otherStops + [replacement]).count > otherStops.count else {
            noticeMessage = "“\(replacement.name)”已经在这段旅程里，行程未改动。"
            return
        }

        guard let dayPosition = itineraryDays.firstIndex(where: { $0.index == dayIndex }),
              let stopPosition = itineraryDays[dayPosition].stops.firstIndex(where: { $0.id == oldStop.id }) else {
            noticeMessage = unchanged
            return
        }
        let originalDay = itineraryDays[dayPosition]
        var updatedDay = originalDay
        updatedDay.stops[stopPosition] = replacement

        let beforeItems = buildSchedule(for: originalDay)
        let afterItems = buildSchedule(for: updatedDay)
        let preserved = beforeItems.allSatisfy { old in
            guard let id = old.placeID, protected.contains(id) else { return true }
            return afterItems.contains { $0.placeID == id && $0.timeText == old.timeText }
        }
        guard preserved,
              let visit = afterItems.first(where: { $0.placeID == replacement.id }),
              !afterItems.contains(where: \.hasTimeConflict) else {
            if let conflict = afterItems.first(where: \.hasTimeConflict),
               let hint = conflict.suggestedAdjustment {
                noticeMessage = "无法完成替换：\(hint) 已保留原行程和房价上限。"
            } else {
                noticeMessage = "替换后与开放或锁定时段冲突，已保留原行程和房价上限。"
            }
            return
        }

        let snapshot = currentReconfigurationSnapshot()
        rememberItineraryForUndo()
        itineraryDays[dayPosition] = updatedDay
        if selectedPlaceID == oldStop.id { selectedPlaceID = replacement.id }
        itineraryDidChange(
            dayIndices: [dayIndex],
            message: "已把第 \(dayIndex + 1) 天的“\(oldStop.name)”换成“\(replacement.name)”。",
            refreshRoute: true
        )
        if let cap = edit.nightlyCap { accommodationMaxNightlyPrice = cap }
        let note = "已将第\(dayIndex + 1)天的\(oldStop.name)换成\(replacement.name)（\(visit.timeText)）。"
            + (edit.nightlyCap.map { "已按每晚不超过¥\($0)筛选住宿，未更改已选酒店。" } ?? "")
        rememberReconfiguration(snapshot, previousDraft: snapshot.draft, fallbackSummary: note)
        assistantReply = note
        clearSubmittedText(input, field: \.adjustmentText)
        refreshLogisticsInBackground()
    }

    private func applyPlaceRemoval(_ name: String) {
        let matches = itineraryDays.flatMap { day in
            day.stops.filter { $0.name.localizedCaseInsensitiveContains(name) }.map { (day.index, $0) }
        }
        guard matches.count == 1, let (index, stop) = matches.first else {
            noticeMessage = matches.isEmpty
                ? "没有找到“\(name)”，行程未改动。"
                : "行程里有多处“\(name)”，请在对应日期选择要移除的站点。"
            return
        }
        let snapshot = currentReconfigurationSnapshot()
        guard removePlace(stop, from: index) else { return }
        let note = "已将“\(stop.name)”移出第 \(index + 1) 天。"
        rememberReconfiguration(snapshot, previousDraft: snapshot.draft, fallbackSummary: note)
        assistantReply = note
        adjustmentText = ""
        refreshLogisticsInBackground()
    }

    func applyAdjustment() async {
        let requestText = adjustmentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !requestText.isEmpty, !Task.isCancelled else { return }
        let requestID = beginRequest()
        defer { endRequest(requestID) }
        if ["刷新票价", "刷新报价", "重新核价", "刷新价格", "重新查价", "更新价格", "查实时价格"].contains(requestText) {
            adjustmentText = ""
            refreshLogisticsInBackground()
            noticeMessage = "正在按当前日期和人数重新查询价格。"
            return
        }
        if ["重新查路线", "刷新路线", "重新计算路线", "重查路线"].contains(requestText) {
            adjustmentText = ""
            retryCurrentDayRoute()
            return
        }
        if let name = intentParser.parse(requestText).excludedPlaceTerm {
            applyPlaceRemoval(name)
            return
        }
        if intentParser.isDayMove(requestText) {
            applyDayMove(requestText)
            return
        }
        if intentParser.isPlaceReplacement(requestText) {
            await applyPlaceReplacement(requestText, requestID: requestID)
            return
        }
        if let addition = intentParser.addition(requestText), let destination {
            let target = addition.day ?? selectedDayIndex
            guard itineraryDays.contains(where: { $0.index == target }) else {
                noticeMessage = "行程中没有第 \(target + 1) 天，请先调整出行天数。"
                return
            }
            let baseline = assistantEditBaseline
            isAssistantResponding = true
            let found = (try? await searchService.searchPlaces(
                matching: addition.name, around: destination, interest: .culture
            )) ?? []
            guard canApplyReply(requestID, baseline: baseline, text: requestText, field: \.adjustmentText) else { return }
            let matches = routePlanner.deduplicatedPlaces(found).filter { $0.name.localizedCaseInsensitiveContains(addition.name) }
            let exact = matches.filter { $0.name == addition.name }
            guard var place = exact.count == 1 ? exact.first : (matches.count == 1 ? matches.first : nil) else {
                let names = matches.prefix(3).map(\.name).joined(separator: "、")
                noticeMessage = names.isEmpty ? "未查到“\(addition.name)”，请补充完整地名。"
                    : "查到多个地点（\(names)），请说出完整名称。"
                return
            }
            place.planningPriority = .primary
            if addPlace(place, to: target) {
                clearSubmittedText(requestText, field: \.adjustmentText)
                refreshLogisticsInBackground()
            }
            return
        }

        if assistantSettings.isConfigured {
            isAssistantResponding = true
            let baseline = assistantEditBaseline
            do {
                let interpretation = try await assistantClient.interpret(
                    input: requestText,
                    context: assistantContext,
                    settings: assistantSettings
                )
                guard canApplyReply(requestID, baseline: baseline, text: requestText, field: \.adjustmentText) else { return }
                rememberAssistantTurn(requestText, interpretation.reply)
                assistantReply = interpretation.reply
                assistantFeedbackTrigger += 1
                clearSubmittedText(requestText, field: \.adjustmentText)
                if interpretation.actions.isEmpty || interpretation.model == "local-intent-v1" && intentParser.parse(requestText).isRecognized {
                    let localIntent = intentParser.parse(requestText)
                    if localIntent.isRecognized {
                        await applyDeterministicAdjustment(requestText)
                    } else {
                        noticeMessage = interpretation.reply
                    }
                } else {
                    await applyAssistantActions(interpretation.actions)
                }
                return
            } catch {
                guard canApplyReply(requestID, baseline: baseline, text: requestText, field: \.adjustmentText) else { return }
                let localIntent = intentParser.parse(requestText)
                assistantReply = "云端的回声暂时没有抵达。\(localIntent.isRecognized ? "这一步已由本机继续完成。" : "你仍可在设置里检查服务。")"
                if localIntent.isRecognized {
                    await applyDeterministicAdjustment(requestText)
                    return
                }
                noticeMessage = error.localizedDescription
                return
            }
        }

        await applyDeterministicAdjustment(requestText)
    }

    private func applyDeterministicAdjustment(_ requestText: String) async {
        let intent = intentParser.parse(requestText)
        guard intent.isRecognized else {
            noticeMessage = "这句话需要智能向导来听懂；可以先在设置里接通服务，或试试“轻松一点”“公交优先”。"
            return
        }

        let onlyRequestsRelaxedPace = intent.pace == .relaxed
            && intent.destination == nil
            && intent.origin == nil
            && intent.travelMode == nil
            && intent.longDistanceMode == nil
            && intent.dayCount == nil
            && intent.travelers == nil
            && intent.rooms == nil
            && intent.budgetPerPerson == nil
            && intent.startDate == nil
            && intent.endDate == nil
            && intent.accommodationMaxPrice == nil
            && intent.accommodationSort == nil
            && !intent.shouldGeneratePlan
            && intent.addedInterests.isEmpty
            && intent.removedInterests.isEmpty
            && intent.excludedPlaceTerm == nil
        if phase == .ready, onlyRequestsRelaxedPace {
            let snapshot = currentReconfigurationSnapshot()
            let previousDraft = draft
            clearSubmittedText(requestText, field: \.adjustmentText)
            relaxCurrentPlan()
            rememberReconfiguration(
                snapshot,
                previousDraft: previousDraft,
                fallbackSummary: "已把行程铺得更松弛"
            )
            return
        }

        let wasReady = phase == .ready
        let previousDraft = draft
        let reconfigurationSnapshot = wasReady ? currentReconfigurationSnapshot() : nil
        var planNeedsRegeneration = false
        var logisticsNeedRefresh = false
        var filtersChanged = false

        if let destination = intent.destination, destination != draft.destination {
            draft.destination = destination
            self.destination = nil
            requestedPlaceNames = intent.requestedPlaces
            clearPlanContentForNewDestination()
            clearSubmittedText(requestText, field: \.adjustmentText)
            await resolveDestination()
            if (wasReady || intent.shouldGeneratePlan), phase == .preferences { await generatePlan() }
            rememberReconfiguration(
                reconfigurationSnapshot,
                previousDraft: previousDraft,
                fallbackSummary: "目的地与整段路线已经重新展开"
            )
            return
        }
        if let origin = intent.origin {
            draft.logistics.origin = origin
            logisticsNeedRefresh = true
        }
        if let pace = intent.pace {
            draft.pace = pace
            planNeedsRegeneration = true
        }
        if let travelMode = intent.travelMode { draft.travelMode = travelMode }
        if let longDistanceMode = intent.longDistanceMode {
            draft.logistics.preferredLongDistanceMode = longDistanceMode
            logisticsNeedRefresh = true
        }
        if let dayCount = intent.dayCount, dayCount != draft.dayCount {
            adjustDayCount(by: dayCount - draft.dayCount)
            logisticsNeedRefresh = true
        }
        if let rooms = intent.rooms {
            setRoomCount(rooms)
            logisticsNeedRefresh = true
        }
        if let travelers = intent.travelers {
            setTotalTravelerCount(travelers)
            logisticsNeedRefresh = true
        }
        if let budget = intent.budgetPerPerson { draft.budgetPerPerson = budget }
        if let maximum = intent.accommodationMaxPrice {
            accommodationMaxNightlyPrice = maximum
            filtersChanged = true
        }
        if let sort = intent.accommodationSort {
            accommodationSort = sort
            filtersChanged = true
        }
        if let startDate = intent.startDate {
            draft.logistics.startDate = startDate
            draft.logistics.endDate = intent.endDate
                ?? Calendar.current.date(byAdding: .day, value: max(draft.dayCount - 1, 1), to: startDate)
            if let endDate = draft.logistics.endDate { updateEndDate(endDate) }
            logisticsNeedRefresh = true
        }
        draft.interests.formUnion(intent.addedInterests)
        draft.interests.subtract(intent.removedInterests)
        if draft.interests.isEmpty { draft.interests = [.gardens] }
        if !intent.addedInterests.isEmpty || !intent.removedInterests.isEmpty {
            planNeedsRegeneration = true
        }

        invalidateTicketsIfDatesChanged(from: previousDraft)
        clearSubmittedText(requestText, field: \.adjustmentText)
        if intent.shouldGeneratePlan || (planNeedsRegeneration && phase == .ready) {
            await generatePlan()
            if let reconfigurationSnapshot {
                self.reconfigurationUndoSnapshot = reconfigurationSnapshot
                canUndoReconfiguration = true
                let impacts = conditionChangeImpacts(from: previousDraft)
                lastConditionChangeSummary = impacts.isEmpty ? "已按这句话重新编排行程" : impacts.joined(separator: "；")
            }
        } else {
            if let reconfigurationSnapshot,
               logisticsNeedRefresh || filtersChanged || draft != previousDraft {
                self.reconfigurationUndoSnapshot = reconfigurationSnapshot
                canUndoReconfiguration = true
                let impacts = conditionChangeImpacts(from: previousDraft)
                lastConditionChangeSummary = impacts.isEmpty ? "已按这句话更新选择条件" : impacts.joined(separator: "；")
            }
            if previousDraft.dayCount != draft.dayCount { reflowItineraryForCurrentDayCount() }
            if phase == .ready && (previousDraft.travelMode != draft.travelMode
                || previousDraft.dayCount != draft.dayCount || previousDraft.logistics.startDate != draft.logistics.startDate) {
                recalculateRoutes()
            }
            if logisticsNeedRefresh, phase == .ready { refreshLogisticsInBackground() }
            if filtersChanged, phase == .ready {
                planMapFocus = .accommodation
                fitCoordinates(filteredAccommodations.prefix(12).map(\.coordinate), animated: true)
            }
            noticeMessage = "已经照这句话调整，地图会沿新的条件重新展开。"
        }
    }

    private func applyAssistantActions(_ actions: [TravelAssistantAction]) async {
        let previousDraft = draft
        let reconfigurationSnapshot = phase == .ready ? currentReconfigurationSnapshot() : nil
        var routesNeedRefresh = false
        var logisticsNeedRefresh = false
        var planNeedsRegeneration = false
        var destinationChanged = false
        var shouldGeneratePlan = false
        var accommodationFilterChanged = false
        var requestedRelaxation = false
        var placeToFocus: TravelPlace?

        for action in actions {
            switch action.type {
            case .setDestination:
                let value = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { continue }
                destinationChanged = destinationChanged || value != draft.destination
                draft.destination = value
                if destinationChanged { destination = nil }
            case .setOrigin:
                draft.logistics.origin = action.value
                logisticsNeedRefresh = phase == .ready
            case .setPace:
                guard let pace = TripPace(rawValue: action.value) else { continue }
                if pace == .relaxed, phase == .ready {
                    requestedRelaxation = true
                } else {
                    draft.pace = pace
                    paceStatusMessage = nil
                    planNeedsRegeneration = phase == .ready
                }
            case .setTravelMode:
                guard let mode = TravelMode(rawValue: action.value), mode != draft.travelMode else { continue }
                draft.travelMode = mode
                routesNeedRefresh = phase == .ready
            case .setLongDistanceMode:
                draft.logistics.preferredLongDistanceMode = action.value == "auto"
                    ? nil
                    : LongDistanceMode(rawValue: action.value)
                logisticsNeedRefresh = phase == .ready
            case .setDayCount:
                guard let value = Int(action.value) else { continue }
                let next = min(max(value, 1), 7)
                adjustDayCount(by: next - draft.dayCount)
                planNeedsRegeneration = phase == .ready
            case .setTravelers:
                guard let value = Int(action.value) else { continue }
                setTotalTravelerCount(value)
                logisticsNeedRefresh = phase == .ready
            case .setAdults:
                guard let value = Int(action.value) else { continue }
                setAdultCount(value)
                logisticsNeedRefresh = phase == .ready
            case .setChildrenAges:
                let ages = action.value.split { ",，、;； ".contains($0) }
                    .compactMap { Int($0) }
                    .filter { (0...17).contains($0) }
                    .prefix(6)
                draft.logistics.childrenAges = Array(ages)
                draft.logistics.travelers = draft.logistics.effectiveAdults + ages.count
                logisticsNeedRefresh = phase == .ready
            case .setRooms:
                guard let value = Int(action.value) else { continue }
                setRoomCount(value)
                logisticsNeedRefresh = phase == .ready
            case .setSeniors:
                guard let value = Int(action.value) else { continue }
                setSeniorTravelerCount(value)
                logisticsNeedRefresh = phase == .ready
            case .setMobility:
                guard let value = MobilityNeed(rawValue: action.value) else { continue }
                setMobilityNeed(value)
                logisticsNeedRefresh = phase == .ready
            case .setBudget:
                guard let budget = Int(action.value) else { continue }
                draft.budgetPerPerson = min(max(budget, 1_000), 30_000)
            case .setStartDate:
                guard let date = Self.assistantDayFormatter.date(from: action.value) else { continue }
                if draft.logistics.endDate == nil { setDatesEnabled(true) }
                updateStartDate(date)
                logisticsNeedRefresh = phase == .ready
            case .setEndDate:
                guard let date = Self.assistantDayFormatter.date(from: action.value) else { continue }
                if draft.logistics.startDate == nil {
                    draft.logistics.startDate = Calendar.current.startOfDay(for: .now)
                }
                updateEndDate(date)
                logisticsNeedRefresh = phase == .ready
            case .setAccommodationMaxPrice:
                guard let value = Int(action.value) else { continue }
                accommodationMaxNightlyPrice = min(max(value, 100), 10_000)
                planMapFocus = phase == .ready ? .accommodation : planMapFocus
                accommodationFilterChanged = phase == .ready
            case .setAccommodationSort:
                guard let sort = AccommodationSort(rawValue: action.value) else { continue }
                accommodationSort = sort
                planMapFocus = phase == .ready ? .accommodation : planMapFocus
                accommodationFilterChanged = phase == .ready
            case .addInterest:
                guard let interest = TripInterest(rawValue: action.value) else { continue }
                draft.interests.insert(interest)
                planNeedsRegeneration = phase == .ready
            case .removeInterest:
                guard let interest = TripInterest(rawValue: action.value), draft.interests.count > 1 else { continue }
                draft.interests.remove(interest)
                planNeedsRegeneration = phase == .ready
            case .generatePlan:
                shouldGeneratePlan = action.value.lowercased() == "true"
            case .focusPlace:
                placeToFocus = itineraryDays.flatMap(\.stops).first { $0.name == action.value }
            case .removePlace:
                guard let day = itineraryDays.first(where: { day in
                    day.stops.contains(where: { $0.name == action.value })
                }), let place = day.stops.first(where: { $0.name == action.value }) else { continue }
                if removePlace(place, from: day.index, refreshRoute: false) {
                    routesNeedRefresh = true
                    logisticsNeedRefresh = true
                }
            }
        }

        invalidateTicketsIfDatesChanged(from: previousDraft)
        if destinationChanged {
            clearPlanContentForNewDestination()
            await resolveDestination()
            if shouldGeneratePlan, phase == .preferences { await generatePlan() }
            rememberReconfiguration(
                reconfigurationSnapshot,
                previousDraft: previousDraft,
                fallbackSummary: "目的地与整段路线已经重新展开"
            )
            if let assistantReply { noticeMessage = assistantReply }
            return
        }

        if shouldGeneratePlan {
            await generatePlan()
            rememberReconfiguration(
                reconfigurationSnapshot,
                previousDraft: previousDraft,
                fallbackSummary: "已按这句话重新编排行程"
            )
            if let assistantReply { noticeMessage = assistantReply }
            return
        }

        if planNeedsRegeneration, phase == .ready, !requestedRelaxation {
            await generatePlan()
            rememberReconfiguration(
                reconfigurationSnapshot,
                previousDraft: previousDraft,
                fallbackSummary: "已按新的偏好重新编排行程"
            )
            if let assistantReply { noticeMessage = assistantReply }
            return
        }

        if requestedRelaxation {
            relaxCurrentPlan()
        }

        if routesNeedRefresh || previousDraft.logistics.startDate != draft.logistics.startDate, phase == .ready {
            routeTask?.cancel()
            revealTask?.cancel()
            routesByDay = [:]
            failedSegmentsByDay = [:]
            visibleLegCount = 0
            selectedPlaceID = nil
            fitCurrentDay(animated: true)
            routeTask = Task { [weak self] in await self?.loadRoutesForSelectedDay() }
        }
        if logisticsNeedRefresh, !requestedRelaxation {
            refreshLogisticsInBackground()
        }
        if accommodationFilterChanged {
            fitCoordinates(filteredAccommodations.prefix(12).map(\.coordinate), animated: true)
        }

        if let placeToFocus,
           let day = itineraryDays.first(where: { $0.stops.contains(where: { $0.id == placeToFocus.id }) }) {
            selectedDayIndex = day.index
            selectPlace(placeToFocus)
        }
        if routesNeedRefresh || logisticsNeedRefresh || accommodationFilterChanged || requestedRelaxation {
            rememberReconfiguration(
                reconfigurationSnapshot,
                previousDraft: previousDraft,
                fallbackSummary: "已按这句话更新旅行条件"
            )
        }
        persistPlanningDefaults()
        if let assistantReply { noticeMessage = assistantReply }
    }

    func testAssistantConnection() async -> String {
        guard assistantSettings.isConfigured else {
            return assistantSettings.mode == .managed
                ? "先填写并接通 AnyTravel 伴随服务地址。"
                : "请补齐服务地址、模型名，并把 API Key 存入钥匙串。"
        }
        do {
            let result = try await assistantClient.interpret(
                input: "只确认服务已经接通，不要修改行程。",
                context: assistantContext,
                settings: assistantSettings
            )
            return "已接通 \(result.model ?? assistantSettings.customModel)：\(result.reply)"
        } catch {
            return error.localizedDescription
        }
    }

    private var assistantEditBaseline: AssistantEditBaseline {
        AssistantEditBaseline(
            draft: draft,
            phase: phase,
            stopIDsByDay: itineraryDays.map { $0.stops.map(\.id) },
            bookings: bookingConfirmations,
            planLocks: planLocks,
            manuallySelectedAccommodationID: manuallySelectedAccommodationID,
            accommodationSort: accommodationSort,
            accommodationMaxNightlyPrice: accommodationMaxNightlyPrice,
            accommodationMaxAttractionDistanceMeters: accommodationMaxAttractionDistanceMeters,
            accommodationLivePricesOnly: accommodationLivePricesOnly,
            accommodationOfficialSiteOnly: accommodationOfficialSiteOnly
        )
    }

    /// The reply was built for a plan the user has since changed; applying it could
    /// undo their edit. Keep the plan as is and hand the sentence back for a resend.
    private func discardStaleAssistantReply(
        requestText: String,
        field: ReferenceWritableKeyPath<PlannerViewModel, String>
    ) {
        if self[keyPath: field].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self[keyPath: field] = requestText
        }
        assistantReply = nil
        noticeMessage = "等待回复时行程已有改动，这条回复没有套用。请核对输入框里的内容后再发送。"
    }

    private var assistantContext: TravelAssistantContext {
        TravelAssistantContext(
            destination: destination?.title ?? draft.destination,
            dayCount: max(draft.dayCount, itineraryDays.count),
            budgetPerPerson: draft.budgetPerPerson,
            pace: draft.pace.rawValue,
            travelMode: draft.travelMode.rawValue,
            selectedDayIndex: selectedDayIndex,
            interests: draft.interests.map(\.rawValue).sorted(),
            places: itineraryDays.flatMap { day in
                day.stops.map {
                    TravelAssistantPlaceContext(
                        name: $0.name,
                        dayIndex: day.index,
                        interest: $0.interest.rawValue
                    )
                }
            },
            origin: draft.logistics.origin,
            travelers: draft.logistics.effectiveTotalTravelers,
            adults: draft.logistics.effectiveAdults,
            childrenAges: draft.logistics.effectiveChildrenAges,
            rooms: draft.logistics.effectiveRooms,
            seniorTravelers: draft.logistics.effectiveSeniorTravelers,
            mobilityNeed: (draft.logistics.mobilityNeed ?? .none).rawValue,
            startDate: draft.logistics.startDate.map { Self.assistantDayFormatter.string(from: $0) },
            endDate: draft.logistics.endDate.map { Self.assistantDayFormatter.string(from: $0) },
            longDistanceMode: draft.logistics.preferredLongDistanceMode?.rawValue,
            accommodationMaxNightlyPrice: accommodationMaxNightlyPrice,
            accommodationSort: accommodationSort.rawValue,
            history: assistantHistory
        )
    }

    private func rememberAssistantTurn(_ userInput: String, _ reply: String) {
        let input = userInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !answer.isEmpty else { return }
        assistantHistory.append(TravelAssistantTurn(role: "user", content: String(input.prefix(500))))
        assistantHistory.append(TravelAssistantTurn(role: "assistant", content: String(answer.prefix(500))))
        if assistantHistory.count > 6 {
            assistantHistory = Array(assistantHistory.suffix(6))
        }
    }

    var readinessItems: [TripReadinessItem] {
        let skipped = draft.logistics.checklistSkips ?? []
        var items: [TripReadinessItem] = []
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"

        if let start = draft.logistics.startDate {
            let end = draft.logistics.endDate
            let range = end.map { "\(formatter.string(from: start))–\(formatter.string(from: $0))" }
                ?? formatter.string(from: start)
            items.append(TripReadinessItem(
                id: "dates", title: "出发日期", detail: "已定 \(range)，报价与日历按这些日期查询。",
                state: .ready
            ))
        } else {
            items.append(TripReadinessItem(
                id: "dates", title: "出发日期",
                detail: "还没定出发和返程日期，实时价与日历导出需要日期。",
                state: .actionable
            ))
        }

        func transportItem(
            id: String, title: String, option: TransportOption?, skippedByUser: Bool
        ) -> TripReadinessItem {
            if draft.logistics.skipTransport {
                return TripReadinessItem(id: id, title: title, detail: "此行已标记不安排大交通。", state: .skipped)
            }
            if skippedByUser {
                return TripReadinessItem(id: id, title: title, detail: "已标记为暂不需要。", state: .skipped, canSkip: true)
            }
            guard let option else {
                return TripReadinessItem(
                    id: id, title: title, detail: "还没有选定\(title)。",
                    state: .actionable, canSkip: true
                )
            }
            let confirmed = bookingConfirmation(kind: .transport, itemID: option.id) != nil
            return TripReadinessItem(
                id: id, title: title,
                detail: confirmed
                    ? "已确认预订：\(option.title)"
                    : "已选择：\(option.title)，还未标记为已确认预订。",
                state: confirmed ? .ready : .actionable, canSkip: true
            )
        }
        items.append(transportItem(
            id: "outbound", title: "去程交通", option: selectedTransport,
            skippedByUser: skipped.contains("outbound")
        ))
        items.append(transportItem(
            id: "return", title: "返程交通", option: selectedReturnTransport,
            skippedByUser: skipped.contains("return")
        ))

        if draft.logistics.skipAccommodation {
            items.append(TripReadinessItem(
                id: "stay", title: "住处", detail: "此行已标记不安排住宿。", state: .skipped
            ))
        } else if skipped.contains("stay") {
            items.append(TripReadinessItem(
                id: "stay", title: "住处", detail: "已标记为暂不需要。", state: .skipped, canSkip: true
            ))
        } else if let hotel = selectedAccommodation {
            let confirmed = bookingConfirmation(kind: .accommodation, itemID: hotel.id) != nil
            items.append(TripReadinessItem(
                id: "stay", title: "住处",
                detail: confirmed
                    ? "已确认预订：\(hotel.name)"
                    : "已选择：\(hotel.name)，还未标记为已确认预订。",
                state: confirmed ? .ready : .actionable, canSkip: true
            ))
        } else {
            items.append(TripReadinessItem(
                id: "stay", title: "住处", detail: "还没有选定住处。",
                state: .actionable, canSkip: true
            ))
        }

        let stops = itineraryDays.flatMap(\.stops)
        if stops.isEmpty {
            items.append(TripReadinessItem(
                id: "tickets", title: "门票与预约", detail: "行程里还没有景点。",
                state: .actionable, canSkip: true
            ))
        } else if skipped.contains("tickets") {
            items.append(TripReadinessItem(
                id: "tickets", title: "门票与预约", detail: "已标记为暂不需要。", state: .skipped, canSkip: true
            ))
        } else {
            let policy = TourismPlanningPolicy()
            let quoted = stops.filter { $0.ticketQuote?.amountCNY != nil }.count
            let reservations = stops.filter { policy.requiresAdvanceReservation($0) }.count
            var details: [String] = []
            if quoted == stops.count {
                details.append("\(quoted)处景点已有票价或参考价")
            } else {
                details.append("\(stops.count - quoted)处景点票价待查")
            }
            if reservations > 0 {
                details.append("其中\(reservations)处常规需提前实名预约")
            }
            details.append("是否购票、有余票与开放时间仍以官方渠道为准")
            let isReady = quoted == stops.count && reservations == 0
            items.append(TripReadinessItem(
                id: "tickets", title: "门票与预约",
                detail: details.joined(separator: "；") + "。",
                state: isReady ? .ready : .actionable, canSkip: true
            ))
        }

        if unpricedExpenseComponents.isEmpty {
            items.append(TripReadinessItem(
                id: "budget", title: "费用口径",
                detail: "当前费用项都有数值口径，零元以外的金额仍以购买页为准。",
                state: .ready
            ))
        } else {
            items.append(TripReadinessItem(
                id: "budget", title: "费用口径",
                detail: "还有\(unpricedExpenseComponents.count)类金额待确认：\(unpricedExpenseComponents.joined(separator: "、"))。",
                state: .actionable
            ))
        }
        return items
    }

    var readinessPendingCount: Int {
        readinessItems.filter { $0.state == .actionable }.count
    }

    func toggleChecklistSkip(_ id: String) {
        guard readinessItems.first(where: { $0.id == id })?.canSkip == true else { return }
        var skips = draft.logistics.checklistSkips ?? []
        if skips.contains(id) {
            skips.remove(id)
        } else {
            skips.insert(id)
        }
        draft.logistics.checklistSkips = skips.isEmpty ? nil : skips
    }

    private static func usableQuote(in quotes: [ProviderQuote]) -> ProviderQuote? {
        quotes.filter { $0.amountCNY != nil && $0.kind != .demo }
            .min { ($0.amountCNY ?? .max) < ($1.amountCNY ?? .max) }
    }

    private func stayTotal(_ option: AccommodationOption) -> Int? {
        guard let quote = Self.usableQuote(in: option.quotes) else { return nil }
        if let total = quote.totalAmountCNY { return total }
        guard let amount = quote.amountCNY else { return nil }
        switch quote.unit {
        case .total: return amount
        case .perPerson: return amount * max(draft.logistics.effectiveTotalTravelers, 1)
        case .perNight:
            return amount * max(draft.logistics.nights, 1) * max(draft.logistics.effectiveRooms, 1)
        }
    }

    private func transportTotal(_ option: TransportOption) -> Int? {
        guard let quote = Self.usableQuote(in: option.quotes) else { return nil }
        if let total = quote.totalAmountCNY { return total }
        guard let amount = quote.amountCNY else { return nil }
        return quote.unit == .perPerson ? amount * max(draft.logistics.effectiveTotalTravelers, 1) : amount
    }

    private func cheapestAccommodation(
        than currentTotal: Int, excluding currentID: AccommodationOption.ID
    ) -> (option: AccommodationOption, total: Int)? {
        filteredAccommodations
            .filter { $0.id != currentID }
            .compactMap { option in stayTotal(option).map { (option, $0) } }
            .filter { $0.1 < currentTotal }
            .min { $0.1 < $1.1 }
    }

    private func cheapestTransport(
        than currentTotal: Int, excluding currentID: TransportOption.ID, in options: [TransportOption]
    ) -> (option: TransportOption, total: Int)? {
        options
            .filter { $0.id != currentID }
            .compactMap { option in transportTotal(option).map { (option, $0) } }
            .filter { $0.1 < currentTotal }
            .min { $0.1 < $1.1 }
    }

    /// Cheaper alternatives for the current plan. Locked or user-confirmed
    /// choices are never suggested for replacement.
    var budgetSavingSuggestions: [BudgetSavingSuggestion] {
        guard phase == .ready else { return [] }
        var suggestions: [BudgetSavingSuggestion] = []
        if draft.logistics.nights > 0, !draft.logistics.skipAccommodation,
           let current = selectedAccommodation, planLocks.accommodationID == nil,
           bookingConfirmation(kind: .accommodation, itemID: current.id) == nil,
           let currentTotal = stayTotal(current),
           let cheaper = cheapestAccommodation(than: currentTotal, excluding: current.id) {
            suggestions.append(BudgetSavingSuggestion(
                kind: .accommodation, title: "换更省的住处",
                detail: "改选“\(cheaper.option.name)”，住宿可省约 ¥\(currentTotal - cheaper.total)",
                savingCNY: currentTotal - cheaper.total
            ))
        }
        func transportSuggestion(_ direction: TransportDirection) {
            let options = direction == .returnTrip ? returnTransportOptions : transportOptions
            let selectedID = direction == .returnTrip ? selectedReturnTransportID : selectedTransportID
            guard let selected = options.first(where: { $0.id == selectedID }),
                  let currentTotal = transportTotal(selected) else { return }
            if direction == .returnTrip {
                if planLocks.returnTransportID != nil { return }
            } else if planLocks.outboundTransportID != nil {
                return
            }
            guard bookingConfirmation(kind: .transport, itemID: selected.id) == nil,
                  let cheaper = cheapestTransport(than: currentTotal, excluding: selected.id, in: options)
            else { return }
            let label = direction == .returnTrip ? "返程" : "去程"
            suggestions.append(BudgetSavingSuggestion(
                kind: direction == .returnTrip ? .returnTransport : .outboundTransport,
                title: "换更省的\(label)交通",
                detail: "改选“\(cheaper.option.title)”，\(label)可省约 ¥\(currentTotal - cheaper.total)",
                savingCNY: currentTotal - cheaper.total
            ))
        }
        transportSuggestion(.outbound)
        transportSuggestion(.returnTrip)
        return suggestions.sorted { $0.savingCNY > $1.savingCNY }
    }

    func applyBudgetSavingSuggestion(_ suggestion: BudgetSavingSuggestion) {
        let snapshot = currentReconfigurationSnapshot()
        let previousDraft = draft
        switch suggestion.kind {
        case .accommodation:
            guard let current = selectedAccommodation, let currentTotal = stayTotal(current),
                  let cheaper = cheapestAccommodation(than: currentTotal, excluding: current.id) else { return }
            selectAccommodation(cheaper.option)
        case .outboundTransport:
            guard let current = transportOptions.first(where: { $0.id == selectedTransportID }),
                  let currentTotal = transportTotal(current),
                  let cheaper = cheapestTransport(than: currentTotal, excluding: current.id, in: transportOptions)
            else { return }
            selectTransport(cheaper.option)
        case .returnTransport:
            guard let current = returnTransportOptions.first(where: { $0.id == selectedReturnTransportID }),
                  let currentTotal = transportTotal(current),
                  let cheaper = cheapestTransport(than: currentTotal, excluding: current.id, in: returnTransportOptions)
            else { return }
            selectTransport(cheaper.option)
        }
        rememberReconfiguration(snapshot, previousDraft: previousDraft, fallbackSummary: suggestion.detail)
        noticeMessage = "已按更省方案改选：\(suggestion.detail)；可撤回调整恢复原选择。"
    }

    private func weatherKey(for dayIndex: Int) -> String? {
        guard let date = plannedDate(for: dayIndex) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = activeDestinationTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    var selectedDayWeather: TripWeatherDay? {
        guard let currentDay else { return nil }
        return weatherKey(for: currentDay.index).flatMap { forecastDaysByDate[$0] }
    }

    func refreshWeather() {
        weatherTask?.cancel()
        weatherTask = Task { [weak self] in await self?.loadWeather() }
    }

    /// Fetch a bounded forecast for the trip dates. Weather is advisory: a rainy
    /// day is shown beside the plan and never silently reorders the itinerary.
    func loadWeather() async {
        guard phase == .ready, let destination,
              let start = draft.logistics.startDate, let end = draft.logistics.endDate else {
            forecastDaysByDate = [:]
            weatherStatusMessage = nil
            return
        }
        let coordinate = destination.coordinate
        let zone = activeDestinationTimeZone
        do {
            let result = try await weatherService.forecast(
                from: coordinate, start: start, end: end, timeZone: zone
            )
            guard !Task.isCancelled, self.destination?.coordinate == coordinate,
                  draft.logistics.startDate == start, draft.logistics.endDate == end else { return }
            forecastDaysByDate = Dictionary(
                result.days.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first }
            )
            weatherStatusMessage = result.note
        } catch is CancellationError {
            return
        } catch {
            guard self.destination?.coordinate == coordinate else { return }
            forecastDaysByDate = [:]
            weatherStatusMessage = "天气暂时没有获取到，行程仍可继续安排。"
        }
    }

    func relaxCurrentPlan() {
        guard phase == .ready, !itineraryDays.isEmpty else { return }
        let previousDays = itineraryDays
        let previousDayCount = itineraryDays.count
        let totalStops = itineraryDays.reduce(0) { $0 + $1.stops.count }
        // A booked or locked stay/transport fixes the trip length. Relaxing the
        // pace must redistribute within the same days instead of silently
        // extending the trip and invalidating the return arrangement.
        let hasFixedBookings = !bookingConfirmations.isEmpty
            || planLocks.outboundTransportID != nil
            || planLocks.returnTransportID != nil
        let result = planPacingService.makeRelaxedItinerary(
            from: itineraryDays,
            travelMinutesByDay: routeTravelMinutesByDay,
            failedSegmentsByDay: failedSegmentsByDay,
            pace: draft.pace,
            mode: draft.travelMode,
            constraintsByDay: tourismConstraintsByDay,
            logistics: draft.logistics,
            maximumDayCount: hasFixedBookings ? previousDayCount : nil
        )
        let didChange = draft.pace != .relaxed || result.days != itineraryDays
        guard didChange else {
            noticeMessage = "这段行程已经很松弛了，午餐与休息都留有余地。"
            return
        }

        routeTask?.cancel()
        revealTask?.cancel()
        draft.pace = .relaxed
        draft.dayCount = result.days.count
        let relaxedStops = result.days.flatMap(\.stops)
        if let planningCenter = destination?.coordinate ?? relaxedStops.first?.coordinate {
            let generatedDays = routePlanner.orderPlaces(
                relaxedStops,
                from: planningCenter,
                draft: draft,
                timeZone: activeDestinationTimeZone
            )
            itineraryDays = applyingPlanLocks(to: generatedDays, previousDays: previousDays)
        } else {
            itineraryDays = applyingPlanLocks(to: result.days, previousDays: previousDays)
        }
        selectedDayIndex = min(selectedDayIndex, max(result.days.count - 1, 0))
        selectedPlaceID = nil
        routesByDay = [:]
        failedSegmentsByDay = [:]
        visibleLegCount = 0
        if let startDate = draft.logistics.startDate, result.days.count != previousDayCount {
            draft.logistics.endDate = Calendar.current.date(
                byAdding: .day,
                value: max(result.days.count - 1, 0),
                to: startDate
            )
            returnTransportOptions = []
            selectedReturnTransportID = nil
        }
        clearLocalTransfers()
        clearItineraryHistory()
        quoteRefreshState = .stale("行程节奏与日期变了，住宿晚数、返程和接驳需要重新核价。")
        itineraryNeedsLogisticsRefresh = false
        persistPlanningDefaults()
        paceFeedbackTrigger += 1

        if hasFixedBookings && result.wasDayLimited {
            paceStatusMessage = "已保留锁定或已确认的交通与日期，不延长旅行天数；"
                + (result.stillBusy
                    ? "仍拥挤的部分可在路线编辑器里继续取舍。"
                    : "已按当前 \(previousDayCount) 天重新铺开。")
        } else if result.stillBusy {
            paceStatusMessage = "已尽量铺开 \(totalStops) 处停留；七天内仍有一天超过两处，可以在路线编辑器里继续取舍。"
        } else if result.days.count > previousDayCount {
            paceStatusMessage = "已把 \(totalStops) 处停留从 \(previousDayCount) 天铺成 \(result.days.count) 天；返程与住宿正在重新核价。"
        } else {
            paceStatusMessage = "已把每天的时刻改成松弛节奏，路线与住宿距离正在重新丈量。"
        }
        noticeMessage = paceStatusMessage

        fitCurrentDay(animated: true)
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
        refreshLogisticsInBackground()
        refreshWeather()
    }

    private func currentTripSnapshot(id: UUID) -> SavedTrip? {
        guard let destination, !itineraryDays.isEmpty else { return nil }
        return SavedTrip(
            id: id,
            title: "\(destination.title) · \(draft.dayCount)天",
            draft: draft,
            destinationCenter: destination.coordinate,
            days: itineraryDays,
            logisticsSnapshot: LogisticsSnapshot(
                accommodations: accommodations,
                selectedAccommodationID: selectedAccommodationID,
                transportOptions: transportOptions,
                selectedTransportID: selectedTransportID,
                returnTransportOptions: returnTransportOptions,
                selectedReturnTransportID: selectedReturnTransportID,
                outboundTransferOptions: outboundTransferOptions,
                selectedOutboundTransferID: selectedOutboundTransferID,
                returnTransferOptions: returnTransferOptions,
                selectedReturnTransferID: selectedReturnTransferID,
                bookingConfirmations: bookingConfirmations,
                planLocks: planLocks
            )
        )
    }

    /// Keep a local snapshot of the trip in progress so a crash or accidental
    /// close does not lose the plan. Saving to the library clears this draft.
    private func scheduleAutosave() {
        guard phase == .ready, destination != nil, !itineraryDays.isEmpty else { return }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-ready") { return }
        #endif
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            self?.autosaveNow()
        }
    }

    func autosaveNow() {
        guard phase == .ready, let snapshot = currentTripSnapshot(id: UUID()) else { return }
        try? autosaveStore.save(snapshot)
    }

    func resumePendingAutosave() {
        guard let saved = pendingAutosave ?? autosaveStore.load() else {
            pendingAutosave = nil
            return
        }
        pendingAutosave = nil
        loadSavedTrip(saved)
        activeSavedTripID = nil
        autosaveStore.clear()
        noticeMessage = "已恢复上次未保存的行程；保存后会进入旅册。"
    }

    func discardPendingAutosave() {
        autosaveTask?.cancel()
        pendingAutosave = nil
        autosaveStore.clear()
    }

    private func clearAutosave() {
        autosaveTask?.cancel()
        autosaveTask = nil
        pendingAutosave = nil
        autosaveStore.clear()
    }

    func saveCurrentTrip() {
        guard let trip = currentTripSnapshot(id: activeSavedTripID ?? UUID()) else { return }

        do {
            try tripStore.save(trip)
            activeSavedTripID = trip.id
            clearAutosave()
            noticeMessage = "这段旅程已收进本机旅册。"
            saveFeedbackTrigger += 1
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func exportCurrentPlan(_ format: PlanExportFormat, includeExpenses: Bool = true) {
        guard phase == .ready, !itineraryDays.isEmpty else {
            errorMessage = PlanExportError.noItinerary.localizedDescription
            return
        }
        if format == .calendar || format == .pdfAndCalendar, !canExportCalendar {
            errorMessage = PlanExportError.missingDates.localizedDescription
            return
        }

        exportTask?.cancel()
        let payload = currentExportPayload(includeExpenses: includeExpenses)
        isExportingPlan = true
        exportStatusMessage = switch format {
        case .workbook: "正在生成行程和预算表"
        case .calendar: "正在把每天的时刻写进日历"
        case .pdf, .pdfAndCalendar: "正在把地图与行程折成随身文件"
        }
        exportTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isExportingPlan = false }
            do {
                let urls = try await self.planExportService.export(format, payload: payload)
                guard !Task.isCancelled else { return }
                self.exportStatusMessage = nil
                self.noticeMessage = urls.count == 1
                    ? "行程文件已经整理好，正在打开分享。"
                    : "PDF 与日历已经整理好，正在打开分享。"
                self.sharePayload = PlanSharePayload(title: payload.title, urls: urls)
                self.exportFeedbackTrigger += 1
            } catch is CancellationError {
                return
            } catch {
                self.exportStatusMessage = nil
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func loadSavedTrip(_ trip: SavedTrip) {
        if let activeRequestID { endRequest(activeRequestID) }
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        activeSavedTripID = trip.id
        clearHotelDetail()
        clearAutosave()
        assistantHistory = []
        draft = trip.draft
        itineraryDays = PricingBackendClient.clearingTicketQuotes(in: trip.days)
        routesByDay = [:]
        failedSegmentsByDay = [:]
        selectedDayIndex = trip.days.first?.index ?? 0
        selectedPlaceID = nil
        if let snapshot = trip.logisticsSnapshot {
            accommodations = snapshot.accommodations
            selectedAccommodationID = snapshot.selectedAccommodationID
            manuallySelectedAccommodationID = snapshot.selectedAccommodationID
            transportOptions = snapshot.transportOptions
            selectedTransportID = snapshot.selectedTransportID
            returnTransportOptions = snapshot.returnTransportOptions ?? []
            selectedReturnTransportID = snapshot.selectedReturnTransportID
            outboundTransferOptions = snapshot.outboundTransferOptions ?? []
            selectedOutboundTransferID = snapshot.selectedOutboundTransferID
            returnTransferOptions = snapshot.returnTransferOptions ?? []
            selectedReturnTransferID = snapshot.selectedReturnTransferID
            bookingConfirmations = snapshot.bookingConfirmations ?? []
            planLocks = snapshot.planLocks ?? PlanLockState()
            transferRoutesByOptionID = [:]
            let snapshotPoints = (snapshot.transportOptions + returnTransportOptions).compactMap(\.arrivalAccessPoint)
                + snapshot.accommodations.flatMap { Array($0.nearestAccessPoints.values) }
            accessPoints = snapshotPoints.reduce(into: []) { points, point in
                guard !points.contains(where: { $0.name == point.name && $0.kind == point.kind }) else { return }
                points.append(point)
            }
        } else {
            accommodations = []
            selectedAccommodationID = nil
            manuallySelectedAccommodationID = nil
            accessPoints = []
            transportOptions = []
            selectedTransportID = nil
            returnTransportOptions = []
            selectedReturnTransportID = nil
            outboundTransferOptions = []
            selectedOutboundTransferID = nil
            returnTransferOptions = []
            selectedReturnTransferID = nil
            bookingConfirmations = []
            planLocks = PlanLockState()
            transferRoutesByOptionID = [:]
        }
        synchronizeBookingLocks()
        originResolution = nil
        focusedTransportDirection = .outbound
        destination = DestinationResolution(
            title: trip.draft.destination,
            coordinate: trip.destinationCenter,
            region: MKCoordinateRegion(
                center: trip.destinationCenter.clLocationCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.24, longitudeDelta: 0.24)
            ),
            timeZone: DomesticGuideKnowledgeStore.timeZone(for: draft.destination, country: nil)
        )
        phase = .ready
        quoteRefreshState = .stale("正在复核旅册里留下的价格与班次。")
        reconfigurationUndoSnapshot = nil
        canUndoReconfiguration = false
        lastConditionChangeSummary = nil
        libraryPresented = false
        fitCurrentDay(animated: true)
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
        refreshLogisticsInBackground()
        refreshWeather()
    }

    private func currentExportPayload(includeExpenses: Bool = true) -> PlanExportPayload {
        let exportDays = itineraryDays.map { day in
            let date = plannedDate(for: day.index)
            let segments = (routesByDay[day.index] ?? []).compactMap { leg in
                leg.route.polyline.map(Self.coordinates(from:))
            }
            return PlanExportDay(
                itinerary: day,
                date: date,
                schedule: buildSchedule(for: day),
                routeSegments: segments
            )
        }
        let destinationName = destination?.title ?? draft.destination
        return PlanExportPayload(
            title: "\(destinationName) · \(draft.dayCount)天旅行方案",
            draft: draft,
            days: exportDays,
            accommodation: selectedAccommodation,
            outboundTransport: selectedTransport,
            returnTransport: selectedReturnTransport,
            outboundTransfer: selectedOutboundTransfer,
            returnTransfer: selectedReturnTransfer,
            expenses: expenseLines,
            generatedAt: .now,
            includeExpenses: includeExpenses
        )
    }

    private static func coordinates(from polyline: MKPolyline) -> [Coordinate] {
        guard polyline.pointCount > 0 else { return [] }
        var coordinates = [CLLocationCoordinate2D](
            repeating: CLLocationCoordinate2D(latitude: 0, longitude: 0),
            count: polyline.pointCount
        )
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
        return coordinates.map(Coordinate.init)
    }

    func restoreSavedTripVersion(_ version: SavedTripVersion, of trip: SavedTrip) {
        do {
            guard let restored = try tripStore.restore(version, for: trip.id) else { return }
            if activeSavedTripID == restored.id { loadSavedTrip(restored) }
            noticeMessage = "已恢复 \(version.savedAt.formatted(date: .abbreviated, time: .shortened)) 的版本；恢复前的内容也已保留为可回退版本。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteSavedTrip(_ trip: SavedTrip) {
        do {
            try tripStore.delete(trip)
            if activeSavedTripID == trip.id { activeSavedTripID = nil }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func restoreDeletedTrip(_ trip: SavedTrip) {
        do {
            try tripStore.restore(trip)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearAllSavedTrips() {
        do {
            try tripStore.clearAll()
            activeSavedTripID = nil
            noticeMessage = "本机旅册与最近删除已清空。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func permanentlyDeleteTrip(_ trip: SavedTrip) {
        do {
            try tripStore.permanentlyDelete(trip)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func retry() async {
        switch recoveryAction {
        case .resolveDestination: await resolveDestination()
        case .generatePlan: await generatePlan()
        case nil: reset()
        }
    }

    func returnToEditing() {
        if let activeRequestID { endRequest(activeRequestID) }
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        logisticsTask?.cancel()
        isRouteLoading = false
        errorMessage = nil
        noticeMessage = nil
        phase = destination == nil ? .destination : .preferences
    }

    func recalculateRoutes(mode: TravelMode? = nil) {
        if let mode { draft.travelMode = mode }
        routeTask?.cancel()
        revealTask?.cancel()
        routesByDay = [:]
        failedSegmentsByDay = [:]
        visibleLegCount = 0
        routeTask = Task { [weak self] in await self?.loadRoutesForSelectedDay() }
    }

    func retryCurrentDayRoute() {
        routesByDay[selectedDayIndex] = nil
        failedSegmentsByDay[selectedDayIndex] = nil
        routeTask?.cancel()
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
    }

    func setDatesEnabled(_ enabled: Bool) {
        clearHotelDetail()
        if enabled {
            let start = Calendar.current.startOfDay(
                for: Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
            )
            draft.logistics.startDate = start
            draft.logistics.endDate = Calendar.current.date(
                byAdding: .day,
                value: max(draft.dayCount - 1, 1),
                to: start
            )
        } else {
            draft.logistics.startDate = nil
            draft.logistics.endDate = nil
        }
        refreshWeather()
    }

    func adjustDayCount(by delta: Int) {
        let nextValue = min(max(draft.dayCount + delta, 1), 7)
        guard nextValue != draft.dayCount else { return }
        draft.dayCount = nextValue
        guard let start = draft.logistics.startDate else { return }
        draft.logistics.endDate = Calendar.current.date(
            byAdding: .day,
            value: max(nextValue - 1, 1),
            to: start
        )
    }

    func setTotalTravelerCount(_ value: Int) {
        let total = min(max(value, 1), 8)
        let children = Array(draft.logistics.effectiveChildrenAges.prefix(max(total - 1, 0)))
        draft.logistics.childrenAges = children
        draft.logistics.travelers = total
        draft.logistics.adults = max(total - children.count, 1)
        draft.logistics.seniorTravelers = min(draft.logistics.effectiveSeniorTravelers, draft.logistics.effectiveAdults)
    }

    func setAdultCount(_ value: Int) {
        let adults = min(max(value, 1), 8)
        draft.logistics.adults = adults
        draft.logistics.travelers = adults + draft.logistics.effectiveChildrenAges.count
        draft.logistics.seniorTravelers = min(draft.logistics.effectiveSeniorTravelers, adults)
    }

    func setChildAge(at index: Int, age: Int) {
        var ages = draft.logistics.effectiveChildrenAges
        guard ages.indices.contains(index) else { return }
        ages[index] = min(max(age, 0), 17)
        draft.logistics.childrenAges = ages
    }

    func addChild() {
        var ages = draft.logistics.effectiveChildrenAges
        guard ages.count < 6 else { return }
        let adults = draft.logistics.effectiveAdults
        ages.append(8)
        draft.logistics.childrenAges = ages
        draft.logistics.adults = adults
        draft.logistics.travelers = adults + ages.count
    }

    func removeChild(at index: Int) {
        var ages = draft.logistics.effectiveChildrenAges
        guard ages.indices.contains(index) else { return }
        let adults = draft.logistics.effectiveAdults
        ages.remove(at: index)
        draft.logistics.childrenAges = ages
        draft.logistics.adults = adults
        draft.logistics.travelers = adults + ages.count
    }

    func setRoomCount(_ value: Int) {
        draft.logistics.rooms = min(max(value, 1), 4)
    }

    func setSeniorTravelerCount(_ value: Int) {
        draft.logistics.seniorTravelers = min(max(value, 0), draft.logistics.effectiveAdults)
    }

    func setMobilityNeed(_ value: MobilityNeed) {
        draft.logistics.mobilityNeed = value
    }

    func adjustStartDate(by dayOffset: Int) {
        guard let currentStart = draft.logistics.startDate else { return }
        let calendar = Calendar.current
        let earliest = calendar.startOfDay(for: .now)
        let proposed = calendar.date(byAdding: .day, value: dayOffset, to: currentStart) ?? currentStart
        let nextStart = max(calendar.startOfDay(for: proposed), earliest)
        let currentEnd = draft.logistics.endDate ?? currentStart
        let span = max(calendar.dateComponents([.day], from: currentStart, to: currentEnd).day ?? 1, 1)
        draft.logistics.startDate = nextStart
        draft.logistics.endDate = calendar.date(byAdding: .day, value: span, to: nextStart)
    }

    func adjustEndDate(by dayOffset: Int) {
        guard let currentEnd = draft.logistics.endDate,
              let proposed = Calendar.current.date(byAdding: .day, value: dayOffset, to: currentEnd)
        else { return }
        updateEndDate(proposed)
    }

    func updateStartDate(_ date: Date) {
        clearHotelDetail()
        let calendar = Calendar.current
        let oldStart = draft.logistics.startDate
        let oldEnd = draft.logistics.endDate
        let start = max(calendar.startOfDay(for: date), calendar.startOfDay(for: .now))
        let preservedSpan = if let oldStart, let oldEnd {
            max(calendar.dateComponents([.day], from: oldStart, to: oldEnd).day ?? 1, 1)
        } else {
            max(draft.dayCount - 1, 1)
        }
        draft.logistics.startDate = start
        draft.logistics.endDate = calendar.date(byAdding: .day, value: preservedSpan, to: start)
        refreshWeather()
    }

    func updateEndDate(_ date: Date) {
        clearHotelDetail()
        guard let start = draft.logistics.startDate else {
            draft.logistics.endDate = date
            return
        }
        let calendar = Calendar.current
        let minimumEnd = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let maximumEnd = calendar.date(byAdding: .day, value: 6, to: start) ?? date
        let end = min(max(calendar.startOfDay(for: date), minimumEnd), maximumEnd)
        draft.logistics.endDate = end
        let nights = calendar.dateComponents([.day], from: start, to: end).day ?? 1
        draft.dayCount = min(max(nights + 1, 1), 7)
        refreshWeather()
    }

    func refreshLogisticsInBackground() {
        logisticsTask?.cancel()
        logisticsTask = Task { [weak self] in
            await self?.refreshLogistics()
        }
    }

    func refreshLogistics() async {
        guard let destination else { return }
        isLogisticsLoading = true
        logisticsStatusMessage = "正在寻找落脚处与抵达的车站"
        defer { isLogisticsLoading = false }

        let wantsLiveQuotes = draft.logistics.hasDates
        let trimmedOrigin = draft.logistics.origin.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAccommodationPriceSource = pricingBackendClient.isConfigured
            || rollingGoDirectClient.isConfigured
            || accorOfficialDirectClient.isAvailable
            || hiltonOfficialDirectClient.isAvailable
        let hasTransportPriceSource = !draft.logistics.skipTransport && !trimmedOrigin.isEmpty
        let hasAnyPriceSource = hasAccommodationPriceSource || hasTransportPriceSource
        let canRequestAccommodationQuotes = wantsLiveQuotes && hasAccommodationPriceSource
        let canRequestBackendQuotes = wantsLiveQuotes && pricingBackendClient.isConfigured
        let canRequestTransportQuotes = wantsLiveQuotes && hasTransportPriceSource
        if !wantsLiveQuotes {
            quoteRefreshState = .needsDates
        } else if !hasAnyPriceSource {
            quoteRefreshState = .needsService
        } else {
            quoteRefreshState = .refreshing
        }

        var receivedQuoteCount = 0
        var latestCapture: Date?
        var allResultsCached = true
        var pricingIssues: [String] = []
        var pricingFailures: [String] = []
        if wantsLiveQuotes, !draft.logistics.skipAccommodation, !hasAccommodationPriceSource {
            pricingIssues.append("住宿实时价源尚未连接；交通仍会继续查询")
        }

        let ticketDays = itineraryDays
        let ticketStart = draft.logistics.startDate
        let ticketCity = draft.destination
        // Selecting a hotel supersedes transport work, but does not invalidate a visit date.
        ticketTask?.cancel()
        ticketTask = canRequestBackendQuotes ? Task { [weak self, pricingBackendClient] in
            defer { if !Task.isCancelled { self?.ticketTask = nil } }
            let result = try await pricingBackendClient.enrichTicketQuotes(
                ticketDays, destination: ticketCity, visitDate: ticketStart
            )
            try Task.checkCancellation()
            guard let self, self.draft.destination == ticketCity, self.draft.logistics.startDate == ticketStart,
                  self.itineraryDays == ticketDays else { throw CancellationError() }
            self.itineraryDays = result.value
            return result
        } : nil
        let ticketQuery = ticketTask

        let previousAccommodationName = selectedAccommodation?.name
        var accommodationDiscovery: AccommodationDiscoveryResult?
        if draft.logistics.skipAccommodation {
            let fixedAccommodationID = bookingConfirmations.first(where: { $0.kind == .accommodation })?.itemID
                ?? planLocks.accommodationID
            if fixedAccommodationID == nil {
                accommodations = []
                selectedAccommodationID = nil
            }
            accessPoints = await logisticsSearchService.discoverAccessPoints(
                around: destination,
                destinationName: draft.destination
            )
        } else {
            let discovery = await logisticsSearchService.discoverAccommodations(
                around: destination,
                itineraryDays: itineraryDays,
                draft: draft
            )
            guard !Task.isCancelled else { return }
            accommodationDiscovery = discovery
            publishAccommodationDiscovery(discovery, preserving: previousAccommodationName)
        }

        // Put the useful unpriced cards and transport skeleton on screen first.
        // Hotel, rail and flight providers can then work concurrently instead of
        // making the user wait for every upstream source in sequence.
        logisticsStatusMessage = "正在把抵达方式与落脚处接在一起"
        originResolution = nil
        if !trimmedOrigin.isEmpty {
            originResolution = try? await searchService.resolveDestination(trimmedOrigin)
        }
        guard !Task.isCancelled else { return }
        rebuildTransportOptions()
        let transportTask: Task<BackgroundTransportOutcome, Never>? = canRequestTransportQuotes
            ? Task { [weak self] in
                guard let self else { return BackgroundTransportOutcome(result: nil, failure: nil) }
                do {
                    return BackgroundTransportOutcome(result: try await self.refreshTransportQuotes(), failure: nil)
                } catch is CancellationError {
                    return BackgroundTransportOutcome(result: nil, failure: nil)
                } catch {
                    return BackgroundTransportOutcome(result: nil, failure: Self.pricingFailureText(error))
                }
            }
            : nil
        defer { transportTask?.cancel() }

        if var discovery = accommodationDiscovery {
            logisticsStatusMessage = draft.logistics.hasDates
                ? "正在同时读取酒店、班次与这一刻的价格"
                : "正在沿景点整理合适的落脚处"
            if canRequestAccommodationQuotes {
                let anchors = itineraryDays.compactMap { $0.stops.first?.name }
                // Start every source together, then publish in product priority:
                // RollingGo first, selected-date brand rates next, broad backend
                // aggregation after that. This keeps the fastest useful result on
                // screen without making later sources block one another.
                let rollingTask: Task<PricingEnrichmentResult<[AccommodationCatalogEntry]>?, Never>? =
                    rollingGoDirectClient.isConfigured ? Task { [rollingGoDirectClient] in
                        try? await rollingGoDirectClient.searchAccommodationCatalog(
                            destination: draft.destination,
                            logistics: draft.logistics,
                            anchors: anchors
                        )
                    } : nil
                let accorTask = Task { [accorOfficialDirectClient] in
                    try? await accorOfficialDirectClient.searchAccommodationCatalog(
                        destination: draft.destination,
                        logistics: draft.logistics
                    )
                }
                let hiltonTask = Task { [hiltonOfficialDirectClient] in
                    try? await hiltonOfficialDirectClient.searchAccommodationCatalog(
                        destination: draft.destination,
                        logistics: draft.logistics
                    )
                }
                let backendCatalogTask: Task<PricingEnrichmentResult<[AccommodationCatalogEntry]>?, Never>? =
                    pricingBackendClient.isConfigured ? Task { [pricingBackendClient] in
                        try? await pricingBackendClient.searchAccommodationCatalog(
                            destination: draft.destination,
                            logistics: draft.logistics,
                            anchors: anchors
                        )
                    } : nil
                defer {
                    rollingTask?.cancel()
                    accorTask.cancel()
                    hiltonTask.cancel()
                    backendCatalogTask?.cancel()
                }
                let orderedCatalogTasks: [(String, Task<PricingEnrichmentResult<[AccommodationCatalogEntry]>?, Never>?)] = [
                    ("道旅 RollingGo", rollingTask),
                    ("雅高集团官网", accorTask),
                    ("希尔顿官网", hiltonTask),
                    ("多渠道在线服务", backendCatalogTask)
                ]
                for (sourceName, task) in orderedCatalogTasks {
                    guard let task else { continue }
                    guard let catalog = await task.value else {
                        if !Task.isCancelled { pricingFailures.append("\(sourceName)本次没有返回结果") }
                        continue
                    }
                    guard !Task.isCancelled else { return }
                    discovery = await logisticsSearchService.mergingCatalog(
                        catalog.value,
                        into: discovery,
                        around: destination,
                        itineraryDays: itineraryDays,
                        draft: draft
                    )
                    publishAccommodationDiscovery(discovery, preserving: previousAccommodationName)
                    receivedQuoteCount += catalog.receivedCount
                    latestCapture = max(latestCapture ?? catalog.capturedAt, catalog.capturedAt)
                    allResultsCached = allResultsCached && catalog.isCached
                    pricingIssues.append(contentsOf: catalog.issues.map(\.message))
                }
            }
            if canRequestBackendQuotes {
                do {
                    let result = try await pricingBackendClient.enrichAccommodationQuotes(
                        discovery.options,
                        destination: draft.destination,
                        logistics: draft.logistics
                    )
                    discovery.options = result.value
                    publishAccommodationDiscovery(discovery, preserving: previousAccommodationName)
                    receivedQuoteCount += result.receivedCount
                    latestCapture = max(latestCapture ?? result.capturedAt, result.capturedAt)
                    allResultsCached = allResultsCached && result.isCached
                    pricingIssues.append(contentsOf: result.issues.map(\.message))
                } catch {
                    pricingFailures.append(Self.pricingFailureText(error))
                }
            }
        }

        guard !Task.isCancelled else { return }
        if let transportOutcome = await transportTask?.value {
            if let result = transportOutcome.result {
                receivedQuoteCount += result.receivedCount
                latestCapture = max(latestCapture ?? result.capturedAt, result.capturedAt)
                allResultsCached = allResultsCached && result.isCached
                pricingIssues.append(contentsOf: result.issues.map(\.message))
            }
            if let failure = transportOutcome.failure {
                pricingFailures.append(failure)
            }
        }

        logisticsStatusMessage = "正在把车站与住处之间的路接起来"
        await refreshLocalTransfers()

        if let ticketQuery {
            do {
                let result = try await ticketQuery.value
                guard !Task.isCancelled else { return }
                receivedQuoteCount += result.receivedCount
                latestCapture = max(latestCapture ?? result.capturedAt, result.capturedAt)
                allResultsCached = allResultsCached && result.isCached
                pricingIssues.append(contentsOf: result.issues.map(\.message))
            } catch is CancellationError {
                pricingIssues.append("行程已修改，请重新核对门票")
            } catch {
                if wantsLiveQuotes { pricingFailures.append(Self.pricingFailureText(error)) }
            }
        }

        if wantsLiveQuotes, !draft.logistics.skipTransport, trimmedOrigin.isEmpty {
            pricingIssues.append("补充出发地后，才能读取班次与交通价格")
        }

        guard !Task.isCancelled else { return }
        let issueMessage = Self.firstUniqueMessages(in: pricingIssues).joined(separator: "；")
        let failureMessage = Self.firstUniqueMessages(in: pricingFailures).joined(separator: "；")
        if wantsLiveQuotes, hasAnyPriceSource {
            if receivedQuoteCount > 0, (!failureMessage.isEmpty || !issueMessage.isEmpty) {
                quoteRefreshState = .partial(
                    capturedAt: latestCapture,
                    count: receivedQuoteCount,
                    message: [failureMessage, issueMessage].filter { !$0.isEmpty }.joined(separator: "；")
                )
            } else if receivedQuoteCount > 0, let latestCapture {
                quoteRefreshState = .updated(
                    capturedAt: latestCapture,
                    count: receivedQuoteCount,
                    cached: allResultsCached
                )
            } else if !failureMessage.isEmpty {
                quoteRefreshState = .failed(failureMessage)
            } else {
                quoteRefreshState = .noResults(
                    capturedAt: latestCapture,
                    message: issueMessage.isEmpty ? "渠道没有返回匹配的房型或班次，可以稍后再试。" : issueMessage
                )
            }
        }

        if accommodations.isEmpty, !draft.logistics.skipAccommodation {
            logisticsStatusMessage = "附近住宿暂未返回，可稍后刷新"
        } else if originResolution == nil, !trimmedOrigin.isEmpty {
            logisticsStatusMessage = "出发地未定位，交通先按待定展示"
        } else {
            logisticsStatusMessage = nil
        }
    }

    private func publishAccommodationDiscovery(
        _ discovery: AccommodationDiscoveryResult,
        preserving previousName: String?
    ) {
        // Catalog refreshes may contain dozens of hotels. A broad array animation
        // makes every Map annotation interpolate together and stalls older devices.
        let previousOptions = accommodations
        let confirmedID = bookingConfirmations.first(where: { $0.kind == .accommodation })?.itemID
        let fixedID = confirmedID
            ?? planLocks.accommodationID
            ?? manuallySelectedAccommodationID
            ?? selectedAccommodationID
        let fixedOption = fixedID.flatMap { id in previousOptions.first(where: { $0.id == id }) }
        var refreshedOptions = discovery.options
        if var fixedOption {
            if let matchingIndex = refreshedOptions.firstIndex(where: {
                $0.id == fixedOption.id
                    || $0.name.localizedCaseInsensitiveCompare(fixedOption.name) == .orderedSame
            }) {
                let incoming = refreshedOptions[matchingIndex]
                fixedOption.officialWebsiteURL = incoming.officialWebsiteURL ?? fixedOption.officialWebsiteURL
                fixedOption.brand = incoming.brand ?? fixedOption.brand
                fixedOption.starRating = incoming.starRating ?? fixedOption.starRating
                fixedOption.guestRating = incoming.guestRating ?? fixedOption.guestRating
                fixedOption.imageURL = incoming.imageURL ?? fixedOption.imageURL
                fixedOption.amenities = incoming.amenities ?? fixedOption.amenities
                fixedOption.tags = incoming.tags ?? fixedOption.tags
                fixedOption.attractionDistanceMeters = incoming.attractionDistanceMeters
                fixedOption.accessDistances = incoming.accessDistances
                fixedOption.nearestAccessPoints = incoming.nearestAccessPoints
                fixedOption.quotes = incoming.quotes.isEmpty ? fixedOption.quotes : incoming.quotes
                fixedOption.recommendationReasons = incoming.recommendationReasons
                refreshedOptions[matchingIndex] = fixedOption
            } else {
                refreshedOptions.append(fixedOption)
            }
        }
        accommodations = refreshedOptions
        accessPoints = discovery.accessPoints
        let manualChoice = manuallySelectedAccommodationID.flatMap { currentID in
            accommodations.first(where: { $0.id == currentID })
        }
        let previousChoice = accommodations.first(where: { $0.name == previousName })
            ?? selectedAccommodationID.flatMap { currentID in
                accommodations.first(where: { $0.id == currentID })
            }
        let lowestCurrentPrice = accommodations
            .filter { $0.bestPricedQuote != nil }
            .min {
                ($0.bestPricedQuote?.amountCNY ?? .max) < ($1.bestPricedQuote?.amountCNY ?? .max)
            }
        let fixedChoice = fixedID.flatMap { currentID in
            accommodations.first(where: { $0.id == currentID })
        }
        selectedAccommodationID = fixedChoice?.id
            ?? manualChoice?.id
            ?? (previousChoice?.bestPricedQuote != nil ? previousChoice?.id : nil)
            ?? lowestCurrentPrice?.id
            ?? previousChoice?.id
            ?? accommodations.first?.id
    }

    var canCheckSelectedHotelRooms: Bool {
        selectedAccommodation?.providerHotelIDs?["rollinggo"] != nil
            && draft.logistics.hasDates
            && rollingGoDirectClient.isConfigured
    }

    private func clearHotelDetail() {
        hotelDetailTask?.cancel()
        hotelDetailTask = nil
        hotelDetailRequestID = UUID()
        selectedHotelDetail = nil
        hotelDetailStatusMessage = nil
        isCheckingHotelDetail = false
    }

    /// Ask RollingGo for room-level totals for the currently selected hotel.
    /// The result is kept separate from the catalog quotes so a failed or stale
    /// detail request can never blank the card that is already on screen.
    func checkSelectedHotelRooms() {
        guard let selected = selectedAccommodation else { return }
        guard let hotelID = selected.providerHotelIDs?["rollinggo"] else {
            hotelDetailStatusMessage = "这家住处没有可复核房型的渠道编号。"
            return
        }
        guard draft.logistics.hasDates else {
            hotelDetailStatusMessage = "先补充入住和离店日期，再核对房型与总价。"
            return
        }
        guard rollingGoDirectClient.isConfigured else {
            hotelDetailStatusMessage = "内置酒店价格源尚未配置，无法核对房型。"
            return
        }
        hotelDetailTask?.cancel()
        let requestID = UUID()
        hotelDetailRequestID = requestID
        let logistics = draft.logistics
        selectedHotelDetail = nil
        hotelDetailStatusMessage = "正在核对所选住处的房型与总价"
        isCheckingHotelDetail = true
        hotelDetailTask = Task { [weak self] in
            guard let self else { return }
            do {
                let detail = try await self.rollingGoDirectClient.hotelDetail(
                    hotelID: hotelID, name: selected.name, logistics: logistics
                )
                guard !Task.isCancelled, self.hotelDetailRequestID == requestID,
                      self.selectedAccommodationID == selected.id else { return }
                self.selectedHotelDetail = detail
                self.isCheckingHotelDetail = false
                let checkedAt = detail.capturedAt.formatted(date: .omitted, time: .shortened)
                self.hotelDetailStatusMessage = detail.roomRatePlans.isEmpty
                    ? "渠道没有返回可用于当前日期的房型报价"
                    : "已核对 \(detail.roomRatePlans.count) 个房型，查询于 \(checkedAt)；仍以预订页为准"
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.hotelDetailRequestID == requestID,
                      self.selectedAccommodationID == selected.id else { return }
                self.isCheckingHotelDetail = false
                self.hotelDetailStatusMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }

    func selectAccommodation(_ option: AccommodationOption) {
        if let bookedID = bookingConfirmations.first(where: { $0.kind == .accommodation })?.itemID,
           bookedID != option.id {
            noticeMessage = "已有住处被标记为已确认预订。请先撤销那条确认，再改选其他住处。"
            return
        }
        let transfersExistingLock = planLocks.accommodationID != nil
        if selectedAccommodationID != option.id { clearHotelDetail() }
        selectedAccommodationID = option.id
        manuallySelectedAccommodationID = option.id
        scheduleAutosave()
        if transfersExistingLock { planLocks.accommodationID = option.id }
        selectedPlaceID = nil
        if fixedTransportID(for: .returnTrip) == nil {
            returnTransportOptions = []
            selectedReturnTransportID = nil
        }
        clearLocalTransfers()
        rebuildTransportOptions()
        if draft.logistics.hasDates,
           !draft.logistics.origin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !draft.logistics.skipTransport {
            logisticsTask?.cancel()
            logisticsTask = Task { [weak self] in
                guard let self else { return }
                self.isLogisticsLoading = true
                self.logisticsStatusMessage = "正在从新住处重新丈量抵达的路"
                self.quoteRefreshState = .refreshing
                do {
                    let result = try await self.refreshTransportQuotes()
                    let issues = result.issues.map(\.message).joined(separator: "；")
                    if result.receivedCount > 0, issues.isEmpty {
                        self.quoteRefreshState = .updated(
                            capturedAt: result.capturedAt,
                            count: result.receivedCount,
                            cached: result.isCached
                        )
                    } else if result.receivedCount > 0 {
                        self.quoteRefreshState = .partial(
                            capturedAt: result.capturedAt,
                            count: result.receivedCount,
                            message: issues
                        )
                    } else {
                        self.quoteRefreshState = .noResults(
                            capturedAt: result.capturedAt,
                            message: issues.isEmpty ? "当前住处暂时没有匹配的交通报价。" : issues
                        )
                    }
                } catch {
                    self.quoteRefreshState = .failed(Self.pricingFailureText(error))
                }
                await self.refreshLocalTransfers()
                self.isLogisticsLoading = false
                self.logisticsStatusMessage = nil
            }
        } else {
            refreshLocalTransfersInBackground()
        }
        let camera = MapCamera(
            centerCoordinate: option.coordinate.clLocationCoordinate,
            distance: 1_500,
            heading: 0,
            pitch: mapAppearance == .standard ? 32 : 44
        )
        setCamera(.camera(camera), animated: true)
    }

    func selectTransport(_ option: TransportOption) {
        if let bookedID = bookingConfirmations.first(where: {
            $0.kind == .transport && ($0.direction ?? .outbound) == option.journeyDirection
        })?.itemID,
           bookedID != option.id {
            noticeMessage = "这一路已有班次被标记为已确认预订。请先撤销确认，再改选其他班次。"
            return
        }
        focusedTransportDirection = option.journeyDirection
        manuallySelectedTransport[option.journeyDirection] = option.id
        scheduleAutosave()
        if option.journeyDirection == .returnTrip {
            selectedReturnTransportID = option.id
            if planLocks.returnTransportID != nil { planLocks.returnTransportID = option.id }
        } else {
            selectedTransportID = option.id
            if planLocks.outboundTransportID != nil { planLocks.outboundTransportID = option.id }
        }
        if let accessPoint = option.arrivalAccessPoint {
            fitCoordinates(
                [accessPoint.coordinate, selectedAccommodation?.coordinate].compactMap { $0 },
                animated: true
            )
        }
        refreshLocalTransfersInBackground()
    }

    func bookingConfirmation(kind: BookingItemKind, itemID: UUID) -> BookingConfirmation? {
        bookingConfirmations.first { $0.kind == kind && $0.itemID == itemID }
    }

    private func fixedTransportID(for direction: TransportDirection) -> TransportOption.ID? {
        bookingConfirmations.first(where: {
            $0.kind == .transport && ($0.direction ?? .outbound) == direction
        })?.itemID
            ?? (direction == .returnTrip ? planLocks.returnTransportID : planLocks.outboundTransportID)
    }

    private func synchronizeBookingLocks() {
        for confirmation in bookingConfirmations {
            switch confirmation.kind {
            case .accommodation:
                planLocks.accommodationID = confirmation.itemID
            case .transport where confirmation.direction == .returnTrip:
                planLocks.returnTransportID = confirmation.itemID
            case .transport:
                planLocks.outboundTransportID = confirmation.itemID
            }
        }
    }

    func confirmBooking(kind: BookingItemKind, itemID: UUID, note: String, actualAmountCNY: Int? = nil) {
        let accommodation = kind == .accommodation ? accommodations.first { $0.id == itemID } : nil
        let transport = kind == .transport
            ? (transportOptions + returnTransportOptions).first { $0.id == itemID }
            : nil
        guard let title = accommodation?.name ?? transport?.title else { return }
        let existing = bookingConfirmation(kind: kind, itemID: itemID)
        let direction = transport?.journeyDirection
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let confirmation = BookingConfirmation(
            id: existing?.id ?? UUID(),
            kind: kind,
            itemID: itemID,
            title: title,
            confirmedAt: .now,
            startDate: direction == .returnTrip ? draft.logistics.endDate : draft.logistics.startDate,
            endDate: kind == .accommodation ? draft.logistics.endDate : nil,
            direction: direction,
            actualAmountCNY: actualAmountCNY.flatMap { $0 > 0 ? $0 : nil },
            note: trimmedNote.isEmpty ? nil : trimmedNote
        )
        bookingConfirmations.removeAll { $0.kind == kind && $0.itemID == itemID }
        bookingConfirmations.append(confirmation)
        if kind == .accommodation {
            selectedAccommodationID = itemID
            manuallySelectedAccommodationID = itemID
            planLocks.accommodationID = itemID
        } else if direction == .returnTrip {
            selectedReturnTransportID = itemID
            planLocks.returnTransportID = itemID
        } else {
            selectedTransportID = itemID
            planLocks.outboundTransportID = itemID
        }
        noticeMessage = "已记录为你在外部平台完成的预订；库存与付款仍以原平台订单为准。"
        scheduleAutosave()
    }

    func removeBookingConfirmation(kind: BookingItemKind, itemID: UUID) {
        bookingConfirmations.removeAll { $0.kind == kind && $0.itemID == itemID }
        noticeMessage = "已撤销预订确认，当前选择仍然保留。"
        scheduleAutosave()
    }

    func setTransportDirectionFocus(_ direction: TransportDirection) {
        focusedTransportDirection = direction
        let transfer = direction == .outbound ? selectedOutboundTransfer : selectedReturnTransfer
        if let route = transfer.flatMap({ transferRoutesByOptionID[$0.id] }) {
            setCamera(.rect(padded(route.boundingMapRect)), animated: true)
            return
        }
        let transport = direction == .outbound ? selectedTransport : selectedReturnTransport
        let coordinates = [transport?.arrivalAccessPoint?.coordinate, selectedAccommodation?.coordinate]
            .compactMap { $0 }
        if !coordinates.isEmpty { fitCoordinates(coordinates, animated: true) }
    }

    func selectLocalTransfer(_ option: LocalTransferOption) {
        focusedTransportDirection = option.direction
        if option.direction == .outbound {
            selectedOutboundTransferID = option.id
        } else {
            selectedReturnTransferID = option.id
        }
        if let route = transferRoutesByOptionID[option.id] {
            setCamera(.rect(padded(route.boundingMapRect)), animated: true)
        } else {
            let transport = option.direction == .outbound ? selectedTransport : selectedReturnTransport
            fitCoordinates(
                [transport?.arrivalAccessPoint?.coordinate, selectedAccommodation?.coordinate].compactMap { $0 },
                animated: true
            )
        }
    }

    func refreshLocalTransfersInBackground() {
        transferTask?.cancel()
        transferTask = Task { [weak self] in
            await self?.refreshLocalTransfers()
        }
    }

    func setPlanMapFocus(_ focus: PlanMapFocus) {
        planMapFocus = focus
        selectedPlaceID = nil
        switch focus {
        case .itinerary, .budget:
            fitCurrentDay(animated: true)
        case .accommodation:
            let coordinates = accommodations.prefix(8).map(\.coordinate) + currentStops.map(\.coordinate)
            fitCoordinates(coordinates, animated: true)
        case .transport:
            let coordinates = [
                selectedTransport?.arrivalAccessPoint?.coordinate,
                selectedReturnTransport?.arrivalAccessPoint?.coordinate,
                selectedAccommodation?.coordinate
            ]
                .compactMap { $0 }
            if coordinates.isEmpty {
                fitCurrentDay(animated: true)
            } else {
                fitCoordinates(coordinates, animated: true)
            }
        }
    }

    func openQuote(_ quote: ProviderQuote) {
        guard let url = quote.bookingURL else {
            noticeMessage = "\(quote.provider.title) 的购买链接会在报价适配器返回后出现。"
            return
        }
        if let provider = ProviderAccount(travelProvider: quote.provider) {
            activeProviderPage = ProviderBrowserDestination(
                provider: provider,
                url: url,
                title: quote.provider.title
            )
        } else {
            UIApplication.shared.open(url)
        }
    }

    func persistPlanningDefaults() {
        preferencesStore.save(from: draft)
        scheduleAutosave()
    }

    private func clearLocalTransfers() {
        transferTask?.cancel()
        outboundTransferOptions = []
        selectedOutboundTransferID = nil
        returnTransferOptions = []
        selectedReturnTransferID = nil
        transferRoutesByOptionID = [:]
        isTransferLoading = false
        transferStatusMessage = nil
    }

    private func refreshLocalTransfers() async {
        guard !draft.logistics.skipTransport,
              let accommodation = selectedAccommodation else {
            clearLocalTransfers()
            return
        }

        let previousOutboundMode = selectedOutboundTransfer?.mode
        let previousReturnMode = selectedReturnTransfer?.mode
        isTransferLoading = true
        transferStatusMessage = "正在向地图询问接驳路线"
        defer { isTransferLoading = false }

        var outboundResult = LocalTransferResult(options: [], routesByOptionID: [:], failedModes: [])
        if let accessPoint = selectedTransport?.arrivalAccessPoint {
            outboundResult = await localTransferService.buildOptions(
                direction: .outbound,
                accessPoint: accessPoint,
                accommodation: accommodation,
                travelers: draft.logistics.effectiveTotalTravelers,
                referenceDate: selectedTransport?.arrivalTime
            )
        }
        guard !Task.isCancelled else { return }

        var returnResult = LocalTransferResult(options: [], routesByOptionID: [:], failedModes: [])
        if let accessPoint = selectedReturnTransport?.arrivalAccessPoint {
            let leaveHotelAt = selectedReturnTransport?.departureTime?.addingTimeInterval(-90 * 60)
            returnResult = await localTransferService.buildOptions(
                direction: .returnTrip,
                accessPoint: accessPoint,
                accommodation: accommodation,
                travelers: draft.logistics.effectiveTotalTravelers,
                referenceDate: leaveHotelAt
            )
        }
        guard !Task.isCancelled else { return }

        let newRoutes = outboundResult.routesByOptionID.merging(returnResult.routesByOptionID) { _, latest in latest }
        // Replacing several routes in one animated transaction asks MapKit and
        // every transport card to interpolate at the same time. Publish the
        // snapshot atomically; choosing one option still has a local transition.
        outboundTransferOptions = outboundResult.options
        returnTransferOptions = returnResult.options
        transferRoutesByOptionID = newRoutes
        selectedOutboundTransferID = outboundTransferOptions.first(where: { $0.mode == previousOutboundMode })?.id
            ?? outboundTransferOptions.first(where: \.isRecommended)?.id
            ?? outboundTransferOptions.first?.id
        selectedReturnTransferID = returnTransferOptions.first(where: { $0.mode == previousReturnMode })?.id
            ?? returnTransferOptions.first(where: \.isRecommended)?.id
            ?? returnTransferOptions.first?.id

        let failedCount = outboundResult.failedModes.count + returnResult.failedModes.count
        let hasTransitEstimate = (outboundTransferOptions + returnTransferOptions)
            .contains { $0.mode == .publicTransit && $0.routeKind == .distanceEstimate }
        if outboundTransferOptions.isEmpty && returnTransferOptions.isEmpty {
            transferStatusMessage = "Apple Maps 暂时没有带回可用接驳路线"
        } else if hasTransitEstimate {
            transferStatusMessage = "公交路线暂未返回，已按距离估算；出发前请在地图复核"
        } else if failedCount > 0 {
            transferStatusMessage = "部分接驳方式暂未返回，已保留可用路线"
        } else {
            transferStatusMessage = nil
        }
    }

    private func rebuildTransportOptions() {
        guard let destination else { return }
        guard !draft.logistics.skipTransport else {
            if fixedTransportID(for: .outbound) == nil {
                transportOptions = []
                selectedTransportID = nil
            }
            if fixedTransportID(for: .returnTrip) == nil {
                returnTransportOptions = []
                selectedReturnTransportID = nil
            }
            clearLocalTransfers()
            return
        }
        let previousOptions = transportOptions
        let fixedID = fixedTransportID(for: .outbound) ?? selectedTransportID
        let fixedOption = fixedID.flatMap { id in previousOptions.first(where: { $0.id == id }) }
        let previousMode = selectedTransport?.mode ?? draft.logistics.preferredLongDistanceMode
        transportOptions = transportEngine.buildOptions(
            origin: originResolution,
            destination: destination,
            accessPoints: accessPoints,
            selectedAccommodation: selectedAccommodation,
            draft: draft
        )
        if let fixedOption, !transportOptions.contains(where: { $0.id == fixedOption.id }) {
            transportOptions.append(fixedOption)
        }
        selectedTransportID = fixedID.flatMap { id in
            transportOptions.first(where: { $0.id == id })?.id
        }
            ?? transportOptions.first(where: { $0.mode == previousMode })?.id
            ?? transportOptions.first(where: \.isRecommended)?.id
            ?? transportOptions.first?.id
    }

    private func refreshTransportQuotes() async throws -> PricingEnrichmentResult<[TransportOption]> {
        let currentOptions = transportOptions + returnTransportOptions
        let origin = draft.logistics.origin
        let destinationName = draft.destination
        let logistics = draft.logistics
        let currentAccessPoints = accessPoints
        let accommodation = selectedAccommodation
        let backendEnabled = pricingBackendClient.isConfigured
        let preferred = logistics.preferredLongDistanceMode ?? selectedTransport?.mode

        return try await withThrowingTaskGroup(of: TransportQuoteOutcome.self) { group in
            for source in TransportQuoteSource.allCases where source != .backend || backendEnabled {
                group.addTask { [self] in
                    await transportQuoteOutcome(
                        source: source, currentOptions: currentOptions, origin: origin,
                        destination: destinationName, logistics: logistics,
                        accessPoints: currentAccessPoints, accommodation: accommodation
                    )
                }
            }
            // Replay in the same provider order on every arrival. A late aggregate
            // response cannot wipe out direct fares or a selection made while waiting.
            var responses: [TransportQuoteOutcome] = []
            var result = mergedTransportQuotes([], options: currentOptions)
            for try await response in group {
                try Task.checkCancellation()
                guard draft.destination == destinationName, draft.logistics == logistics else {
                    throw CancellationError()
                }
                responses.append(response)
                result = mergedTransportQuotes(responses, options: currentOptions)
                if let count = response.result?.receivedCount, count > 0 {
                    publishTransportQuotes(result.value, preferred: preferred)
                }
            }
            return result
        }
    }

    private func mergedTransportQuotes(
        _ outcomes: [TransportQuoteOutcome], options: [TransportOption]
    ) -> PricingEnrichmentResult<[TransportOption]> {
        var result = PricingEnrichmentResult(
            value: options, receivedCount: 0, capturedAt: Date.distantPast, isCached: true, issues: []
        )
        for outcome in outcomes.sorted(by: { $0.source.rawValue < $1.source.rawValue }) {
            if let issue = outcome.issue { result.issues.append(issue) }
            guard let enrichment = outcome.result else { continue }
            result.issues.append(contentsOf: enrichment.issues)
            guard enrichment.receivedCount > 0 else { continue }
            result.receivedCount += enrichment.receivedCount
            result.capturedAt = max(result.capturedAt, enrichment.capturedAt)
            result.isCached = result.isCached && enrichment.isCached
            switch outcome.source {
            case .backend:
                result.value = enrichment.value
            case .railway:
                let incoming = enrichment.value.filter { option in
                    option.mode == .train && option.quotes.contains { $0.provider == .railway12306 }
                }
                result.value = NativeRailwayOptionMerger.merging(incoming, into: result.value)
            case .fliggy, .qunar, .tourMind, .routeAnyDay:
                let provider: TravelProvider = switch outcome.source {
                case .fliggy: .fliggy
                case .tourMind: .tourMind
                case .routeAnyDay: .routeAnyDay
                default: .qunar
                }
                for direction in [TransportDirection.outbound, .returnTrip] {
                    let incoming = enrichment.value.filter { option in
                        option.mode == .flight && option.journeyDirection == direction
                            && option.quotes.contains { $0.provider == provider }
                    }
                    result.value = NativeFlightOptionMerger.merging(
                        incoming, into: result.value, provider: provider, direction: direction
                    )
                }
            }
        }
        if result.receivedCount == 0 {
            result.capturedAt = .now
            result.isCached = false
        }
        return result
    }

    func publishTransportQuotes(_ options: [TransportOption], preferred: LongDistanceMode?) {
        func selection(
            _ direction: TransportDirection, previous: [TransportOption], selected: UUID?
        ) -> ([TransportOption], UUID?) {
            var candidates = options.filter { $0.journeyDirection == direction }
            let userChoice = manuallySelectedTransport[direction].flatMap { $0 == selected ? $0 : nil }
            if let keep = fixedTransportID(for: direction) ?? userChoice,
               let prior = previous.first(where: { $0.id == keep }) {
                if !candidates.contains(where: { $0.id == keep }) {
                    if let index = candidates.firstIndex(where: {
                        $0.mode == prior.mode && $0.title == prior.title && $0.departureTime == prior.departureTime
                    }) {
                        var retained = prior
                        retained.quotes = candidates[index].quotes
                        candidates[index] = retained
                    } else {
                        candidates.append(prior)
                    }
                }
                return (candidates, keep)
            }
            let priced = candidates.filter { $0.quotes.contains(where: \.isCurrentPrice) }
            let explicit = draft.logistics.preferredLongDistanceMode
            var choice = priced.first { $0.mode == preferred }
            if choice == nil, let explicit { choice = candidates.first { $0.mode == explicit } }
            if choice == nil { choice = priced.first }
            if choice == nil { choice = candidates.first { $0.id == selected } }
            if choice == nil { choice = candidates.first { $0.mode == preferred } }
            if choice == nil { choice = candidates.first(where: \.isRecommended) ?? candidates.first }
            return (candidates, choice?.id)
        }
        let outbound = selection(.outbound, previous: transportOptions, selected: selectedTransportID)
        let inbound = selection(.returnTrip, previous: returnTransportOptions, selected: selectedReturnTransportID)
        if transportOptions != outbound.0 { transportOptions = outbound.0 }
        if returnTransportOptions != inbound.0 { returnTransportOptions = inbound.0 }
        if selectedTransportID != outbound.1 { selectedTransportID = outbound.1 }
        if selectedReturnTransportID != inbound.1 { selectedReturnTransportID = inbound.1 }
    }

    private func transportQuoteOutcome(
        source: TransportQuoteSource,
        currentOptions: [TransportOption],
        origin: String,
        destination: String,
        logistics: TripLogistics,
        accessPoints: [AccessPoint],
        accommodation: AccommodationOption?
    ) async -> TransportQuoteOutcome {
        do {
            let result = switch source {
            case .backend:
                try await pricingBackendClient.enrichTransportOptions(
                    currentOptions,
                    origin: origin,
                    destination: destination,
                    logistics: logistics,
                    accessPoints: accessPoints,
                    accommodation: accommodation
                )
            case .railway:
                try await railway12306DirectClient.enrichTransportOptions(
                    currentOptions,
                    origin: origin,
                    destination: destination,
                    logistics: logistics,
                    accessPoints: accessPoints,
                    accommodation: accommodation
                )
            case .fliggy:
                try await fliggyFlightDirectClient.enrichTransportOptions(
                    currentOptions,
                    origin: origin,
                    destination: destination,
                    logistics: logistics,
                    accessPoints: accessPoints,
                    accommodation: accommodation
                )
            case .tourMind, .routeAnyDay:
                try await liveFlightSearch.search(
                    source == .tourMind ? .tourMind : .routeAnyDay,
                    origin: origin, destination: destination,
                    logistics: logistics, accessPoints: accessPoints
                )
            case .qunar:
                try await qunarFlightDirectClient.enrichTransportOptions(
                    currentOptions,
                    origin: origin,
                    destination: destination,
                    logistics: logistics,
                    accessPoints: accessPoints,
                    accommodation: accommodation
                )
            }
            return TransportQuoteOutcome(source: source, result: result, issue: nil)
        } catch is CancellationError {
            return TransportQuoteOutcome(source: source, result: nil, issue: nil)
        } catch {
            let provider = switch source {
            case .backend: "在线交通服务"
            case .railway: "12306"
            case .fliggy: "fliggy"
            case .qunar: "qunar"
            case .tourMind: "TourMind"
            case .routeAnyDay: "RouteAnyDay"
            }
            let detail = source == .backend
                ? "多渠道结果暂未抵达，已改由应用内实时来源继续：\(Self.pricingFailureText(error))"
                : Self.pricingFailureText(error)
            return TransportQuoteOutcome(
                source: source,
                result: nil,
                issue: PricingProviderIssue(provider: provider, status: "failed", detail: detail)
            )
        }
    }

    private static func pricingFailureText(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private static func firstUniqueMessages(in messages: [String], limit: Int = 2) -> [String] {
        var seen: Set<String> = []
        return messages.filter { seen.insert($0).inserted }.prefix(limit).map(\.self)
    }

    func openInMaps(_ place: TravelPlace) {
        MapRoutingService.mapItem(place).openInMaps()
    }

    func openDirections(for item: ScheduleItem) {
        guard let index = item.transferIndex, index >= 0, index + 1 < currentStops.count else { return }
        let from = MapRoutingService.mapItem(currentStops[index])
        let to = MapRoutingService.mapItem(currentStops[index + 1])
        let mode = switch draft.travelMode {
        case .walking: MKLaunchOptionsDirectionsModeWalking
        case .driving: MKLaunchOptionsDirectionsModeDriving
        case .transit: MKLaunchOptionsDirectionsModeTransit
        }
        MKMapItem.openMaps(with: [from, to], launchOptions: [MKLaunchOptionsDirectionsModeKey: mode])
    }

    var displaysOpenStreetMapData: Bool {
        currentStops.contains { $0.source.contains("OpenStreetMap") }
            || currentLegs.contains { $0.route.source == .openStreetMap }
            || (planMapFocus == .transport && [selectedOutboundTransfer, selectedReturnTransfer].contains {
                $0?.routeKind == .openStreetMap
            })
    }

    func reset() {
        planningRequestID = UUID()
        clearHotelDetail()
        clearAutosave()
        weatherTask?.cancel()
        forecastDaysByDate = [:]
        weatherStatusMessage = nil
        assistantHistory = []
        requestedPlaceNames = []
        plannedAttractionPlaces = []
        attractionCandidates = []
        selectedAttractionIDs = []
        manuallySelectedTransport = [:]
        if let activeRequestID { endRequest(activeRequestID) }
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        logisticsTask?.cancel()
        exportTask?.cancel()
        draft = preferencesStore.applyingSavedPreferences()
        phase = .destination
        destination = nil
        itineraryDays = []
        routesByDay = [:]
        failedSegmentsByDay = [:]
        selectedDayIndex = 0
        selectedPlaceID = nil
        visibleLegCount = 0
        isRouteLoading = false
        noticeMessage = nil
        errorMessage = nil
        travelRequestText = ""
        adjustmentText = ""
        planMapFocus = .itinerary
        accommodations = []
        selectedAccommodationID = nil
        bookingConfirmations = []
        planLocks = PlanLockState()
        manuallySelectedAccommodationID = nil
        accessPoints = []
        transportOptions = []
        selectedTransportID = nil
        returnTransportOptions = []
        selectedReturnTransportID = nil
        clearLocalTransfers()
        focusedTransportDirection = .outbound
        isLogisticsLoading = false
        logisticsStatusMessage = nil
        quoteRefreshState = .idle
        isExportingPlan = false
        exportStatusMessage = nil
        sharePayload = nil
        paceStatusMessage = nil
        originResolution = nil
        activeSavedTripID = nil
        itineraryEditorPresented = false
        conditionsEditorPresented = false
        reconfigurationUndoSnapshot = nil
        canUndoReconfiguration = false
        lastConditionChangeSummary = nil
        itineraryNeedsLogisticsRefresh = false
        clearItineraryHistory()
        cameraPosition = .region(Self.initialRegion)
    }

    private func clearPlanContentForNewDestination() {
        planningRequestID = UUID()
        manuallySelectedTransport = [:]
        plannedAttractionPlaces = []
        originResolution = nil
        attractionCandidates = []
        selectedAttractionIDs = []
        clearItineraryHistory()
        ticketTask?.cancel()
        routeTask?.cancel()
        revealTask?.cancel()
        logisticsTask?.cancel()
        transferTask?.cancel()
        itineraryDays = []
        routesByDay = [:]
        failedSegmentsByDay = [:]
        selectedDayIndex = 0
        selectedPlaceID = nil
        accommodations = []
        selectedAccommodationID = nil
        manuallySelectedAccommodationID = nil
        accessPoints = []
        transportOptions = []
        selectedTransportID = nil
        returnTransportOptions = []
        selectedReturnTransportID = nil
        bookingConfirmations = []
        planLocks = PlanLockState()
        clearLocalTransfers()
    }

    func cycleMapAppearance() {
        let all = MapAppearance.allCases
        guard let index = all.firstIndex(of: mapAppearance) else { return }
        mapAppearance = all[(index + 1) % all.count]
        mapActionFeedbackTrigger += 1
    }

    func focusUserLocation() {
        let fallback: MapCameraPosition = if let destination {
            .region(destination.region)
        } else {
            .region(Self.initialRegion)
        }
        setCamera(.userLocation(followsHeading: false, fallback: fallback), animated: true)
        noticeMessage = "正在回到你的位置；若尚未允许定位，地图会停在当前旅程。"
        mapActionFeedbackTrigger += 1
    }

    func orientMapNorth() {
        if phase == .ready, !currentStops.isEmpty {
            fitCurrentDay(animated: true)
        } else if let destination {
            setCamera(.region(destination.region), animated: true)
        } else {
            setCamera(.region(Self.initialRegion), animated: true)
        }
        noticeMessage = "地图已回到北向。"
        mapActionFeedbackTrigger += 1
    }

    private func itineraryDidChange(dayIndex: Int, message: String, refreshRoute: Bool) {
        itineraryDidChange(dayIndices: [dayIndex], message: message, refreshRoute: refreshRoute)
    }

    private func itineraryDidChange(
        dayIndices: Set<Int>,
        message: String,
        refreshRoute: Bool
    ) {
        synchronizeVisitLocksWithItinerary()
        for dayIndex in dayIndices {
            routesByDay[dayIndex] = nil
            failedSegmentsByDay[dayIndex] = nil
        }
        visibleLegCount = 0
        noticeMessage = message
        paceStatusMessage = nil
        quoteRefreshState = .stale("景点分布变了，住处距离与接驳方式需要重新丈量。")
        itineraryNeedsLogisticsRefresh = true
        fitCurrentDay(animated: true)
        scheduleAutosave()

        guard refreshRoute else { return }
        routeTask?.cancel()
        revealTask?.cancel()
        routeTask = Task { [weak self] in
            await self?.loadRoutesForSelectedDay()
        }
    }

    private func synchronizeVisitLocksWithItinerary() {
        planLocks.visits = planLocks.visits.compactMap { lock in
            for day in itineraryDays {
                if let orderIndex = day.stops.firstIndex(where: { $0.id == lock.placeID }) {
                    var updated = lock
                    updated.dayIndex = day.index
                    updated.orderIndex = orderIndex
                    updated.placeName = day.stops[orderIndex].name
                    return updated
                }
            }
            return nil
        }
    }

    private func currentItinerarySnapshot() -> ItineraryEditSnapshot {
        ItineraryEditSnapshot(
            days: itineraryDays,
            selectedDayIndex: selectedDayIndex,
            selectedPlaceID: selectedPlaceID
        )
    }

    private func currentReconfigurationSnapshot(
        draftOverride: TripDraft? = nil
    ) -> ReconfigurationSnapshot {
        ReconfigurationSnapshot(
            draft: draftOverride ?? draft,
            phase: phase,
            destination: destination,
            originResolution: originResolution,
            days: itineraryDays,
            selectedDayIndex: selectedDayIndex,
            selectedPlaceID: selectedPlaceID,
            accommodations: accommodations,
            selectedAccommodationID: selectedAccommodationID,
            transportOptions: transportOptions,
            selectedTransportID: selectedTransportID,
            returnTransportOptions: returnTransportOptions,
            selectedReturnTransportID: selectedReturnTransportID,
            outboundTransferOptions: outboundTransferOptions,
            selectedOutboundTransferID: selectedOutboundTransferID,
            returnTransferOptions: returnTransferOptions,
            selectedReturnTransferID: selectedReturnTransferID,
            bookingConfirmations: bookingConfirmations,
            planLocks: planLocks,
            planMapFocus: planMapFocus,
            accommodationSort: accommodationSort,
            accommodationMaxNightlyPrice: accommodationMaxNightlyPrice,
            accommodationMaxAttractionDistanceMeters: accommodationMaxAttractionDistanceMeters,
            accommodationLivePricesOnly: accommodationLivePricesOnly,
            accommodationOfficialSiteOnly: accommodationOfficialSiteOnly
        )
    }

    private func rememberReconfiguration(
        _ snapshot: ReconfigurationSnapshot?,
        previousDraft: TripDraft,
        fallbackSummary: String
    ) {
        guard let snapshot else { return }
        reconfigurationUndoSnapshot = snapshot
        canUndoReconfiguration = true
        let impacts = conditionChangeImpacts(from: previousDraft)
        lastConditionChangeSummary = impacts.isEmpty ? fallbackSummary : impacts.joined(separator: "；")
    }

    private func restoreReconfigurationSnapshot(_ snapshot: ReconfigurationSnapshot) {
        draft = snapshot.draft
        phase = snapshot.phase
        destination = snapshot.destination
        originResolution = snapshot.originResolution
        itineraryDays = snapshot.days
        selectedDayIndex = itineraryDays.contains(where: { $0.index == snapshot.selectedDayIndex })
            ? snapshot.selectedDayIndex
            : itineraryDays.first?.index ?? 0
        selectedPlaceID = snapshot.selectedPlaceID
        accommodations = snapshot.accommodations
        selectedAccommodationID = snapshot.selectedAccommodationID
        manuallySelectedAccommodationID = snapshot.selectedAccommodationID
        transportOptions = snapshot.transportOptions
        selectedTransportID = snapshot.selectedTransportID
        returnTransportOptions = snapshot.returnTransportOptions
        selectedReturnTransportID = snapshot.selectedReturnTransportID
        outboundTransferOptions = snapshot.outboundTransferOptions
        selectedOutboundTransferID = snapshot.selectedOutboundTransferID
        returnTransferOptions = snapshot.returnTransferOptions
        selectedReturnTransferID = snapshot.selectedReturnTransferID
        bookingConfirmations = snapshot.bookingConfirmations
        planLocks = snapshot.planLocks
        planMapFocus = snapshot.planMapFocus
        accommodationSort = snapshot.accommodationSort
        accommodationMaxNightlyPrice = snapshot.accommodationMaxNightlyPrice
        accommodationMaxAttractionDistanceMeters = snapshot.accommodationMaxAttractionDistanceMeters
        accommodationLivePricesOnly = snapshot.accommodationLivePricesOnly
        accommodationOfficialSiteOnly = snapshot.accommodationOfficialSiteOnly
        routesByDay = [:]
        failedSegmentsByDay = [:]
        transferRoutesByOptionID = [:]
        visibleLegCount = 0
    }

    private func reflowItineraryForCurrentDayCount() {
        guard let planningCenter = destination?.coordinate ?? itineraryDays.first?.stops.first?.coordinate else { return }
        let previousDays = itineraryDays
        let places = previousDays.flatMap(\.stops)
        guard !places.isEmpty else { return }
        let generated = routePlanner.orderPlaces(
            places,
            from: planningCenter,
            draft: draft,
            timeZone: activeDestinationTimeZone
        )
        itineraryDays = applyingPlanLocks(to: generated, previousDays: previousDays)
        selectedDayIndex = min(selectedDayIndex, max(itineraryDays.count - 1, 0))
    }

    private func applyingPlanLocks(
        to generatedDays: [ItineraryDay],
        previousDays: [ItineraryDay]
    ) -> [ItineraryDay] {
        guard !planLocks.visits.isEmpty, !generatedDays.isEmpty else {
            return PricingBackendClient.clearingTicketQuotes(in: generatedDays)
        }
        var result = generatedDays.enumerated().map { index, day in
            ItineraryDay(index: index, stops: day.stops)
        }
        var retainedLocks: [LockedVisit] = []
        let previousPlaces = previousDays.flatMap(\.stops)
        let locks = planLocks.visits.sorted {
            ($0.dayIndex, $0.orderIndex) < ($1.dayIndex, $1.orderIndex)
        }

        for var lock in locks {
            guard let place = previousPlaces.first(where: { $0.id == lock.placeID })
                ?? previousPlaces.first(where: { $0.name.localizedCaseInsensitiveCompare(lock.placeName) == .orderedSame })
            else { continue }
            for index in result.indices {
                result[index].stops.removeAll {
                    $0.id == place.id || $0.name.localizedCaseInsensitiveCompare(place.name) == .orderedSame
                }
            }
            let targetDay = min(max(lock.dayIndex, 0), result.count - 1)
            let targetOrder = min(max(lock.orderIndex, 0), result[targetDay].stops.count)
            result[targetDay].stops.insert(place, at: targetOrder)
            lock.dayIndex = targetDay
            lock.orderIndex = targetOrder
            retainedLocks.append(lock)
        }
        planLocks.visits = retainedLocks
        return PricingBackendClient.clearingTicketQuotes(in: result)
    }

    private func rememberItineraryForUndo(_ snapshot: ItineraryEditSnapshot? = nil) {
        let snapshot = snapshot ?? currentItinerarySnapshot()
        guard itineraryUndoStack.last != snapshot else { return }
        itineraryUndoStack.append(snapshot)
        if itineraryUndoStack.count > 30 {
            itineraryUndoStack.removeFirst(itineraryUndoStack.count - 30)
        }
        itineraryRedoStack.removeAll()
        syncItineraryHistoryAvailability()
    }

    private func restoreItinerarySnapshot(
        _ snapshot: ItineraryEditSnapshot,
        message: String,
        refreshRoute: Bool
    ) {
        let affectedDays = Set(itineraryDays.map(\.index)).union(snapshot.days.map(\.index))
        itineraryDays = snapshot.days
        selectedDayIndex = itineraryDays.contains(where: { $0.index == snapshot.selectedDayIndex })
            ? snapshot.selectedDayIndex
            : itineraryDays.first?.index ?? 0
        selectedPlaceID = itineraryDays
            .first(where: { $0.index == selectedDayIndex })?
            .stops
            .contains(where: { $0.id == snapshot.selectedPlaceID }) == true
            ? snapshot.selectedPlaceID
            : nil
        itineraryDidChange(
            dayIndices: affectedDays,
            message: message,
            refreshRoute: refreshRoute
        )
    }

    private func clearItineraryHistory() {
        itineraryUndoStack.removeAll()
        itineraryRedoStack.removeAll()
        syncItineraryHistoryAvailability()
    }

    private func syncItineraryHistoryAvailability() {
        canUndoItineraryChange = !itineraryUndoStack.isEmpty
        canRedoItineraryChange = !itineraryRedoStack.isEmpty
    }

    private func containsEquivalentPlace(_ place: TravelPlace, in dayIndex: Int? = nil) -> Bool {
        let existingPlaces = itineraryDays
            .filter { dayIndex == nil || $0.index == dayIndex }
            .flatMap(\.stops)
        return routePlanner.deduplicatedPlaces(existingPlaces + [place]).count == existingPlaces.count
    }

    /// Start with the visible day. Populate later days for the budget, pacing
    /// and exports without blocking the composer or moving the user's camera.
    private func loadRoutesForSelectedDay() async {
        guard !Task.isCancelled, let first = currentDay, phase == .ready else { return }
        let requestID = UUID()
        routeRequestID = requestID
        let mode = draft.travelMode
        let start = draft.logistics.startDate
        let city = draft.destination
        let order = [first] + itineraryDays.filter { $0.index != first.index }
        revealTask?.cancel()
        isRouteLoading = false
        defer { if routeRequestID == requestID { isRouteLoading = false } }
        for day in order {
            let active = day.index == first.index
            let ids = day.stops.map(\.id)
            func isCurrent() -> Bool {
                !Task.isCancelled && routeRequestID == requestID && phase == .ready
                    && draft.travelMode == mode && draft.destination == city && draft.logistics.startDate == start
                    && selectedDayIndex == first.index
                    && itineraryDays.first(where: { $0.index == day.index })?.stops.map(\.id) == ids
            }
            guard isCurrent() else { return }
            if let cached = routesByDay[day.index], failedSegmentsByDay[day.index] != nil {
                if active { visibleLegCount = cached.count }
                continue
            }
            if active { isRouteLoading = day.stops.count > 1 }
            var partial: [PlannedLeg] = []
            do {
                let result = try await routePlanner.buildRoutes(
                    for: day, mode: mode,
                    departure: { [weak self] id in self?.legDeparture(from: id, on: day) },
                    onLeg: { [weak self] leg in
                        guard let self, isCurrent() else { return }
                        partial.append(leg)
                        self.routesByDay[day.index] = partial
                        if active { self.visibleLegCount = partial.count }
                    }
                )
                guard isCurrent() else { return }
                if partial.isEmpty { routesByDay[day.index] = result.legs }
                failedSegmentsByDay[day.index] = result.failedSegments
                if active { visibleLegCount = result.legs.count }
            } catch is CancellationError {
                return
            } catch {
                guard isCurrent() else { return }
                routesByDay[day.index] = nil
                failedSegmentsByDay[day.index] = max(day.stops.count - 1, 0)
                if active { visibleLegCount = 0 }
            }
            if active { isRouteLoading = false }
        }
    }

    // Keep the day overview stable. A late network response must never recenter
    // a map the user has already moved. Bound the number of Map content updates.
    static func routeRevealSteps(legCount: Int, reduceMotion: Bool) -> [Int] {
        guard legCount > 0 else { return [] }
        let count = reduceMotion ? 1 : min(legCount, 6)
        return (1...count).map { ($0 * legCount + count - 1) / count }
    }

    private func revealRoutes(_ legs: [PlannedLeg]) {
        revealTask?.cancel()
        let steps = Self.routeRevealSteps(
            legCount: legs.count,
            reduceMotion: UIAccessibility.isReduceMotionEnabled || cameraPosition.positionedByUser
        )
        visibleLegCount = steps.first ?? 0
        guard steps.count > 1 else { return }
        revealTask = Task { [weak self] in
            for count in steps.dropFirst() {
                do {
                    try await Task.sleep(for: .milliseconds(90))
                } catch {
                    return
                }
                guard let self, !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.16)) { self.visibleLegCount = count }
            }
        }
    }

    private func fitCurrentDay(animated: Bool) {
        guard !currentStops.isEmpty else { return }

        if currentStops.count == 1, let coordinate = currentStops.first?.coordinate.clLocationCoordinate {
            setCamera(
                .region(
                    MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.035)
                    )
                ),
                animated: animated
            )
            return
        }

        var rect = MKMapRect.null
        for stop in currentStops {
            let point = MKMapPoint(stop.coordinate.clLocationCoordinate)
            let pointRect = MKMapRect(x: point.x, y: point.y, width: 1, height: 1)
            rect = rect.union(pointRect)
        }
        setCamera(.rect(padded(rect)), animated: animated)
    }

    private func fitCoordinates(_ coordinates: [Coordinate], animated: Bool) {
        guard !coordinates.isEmpty else { return }
        if coordinates.count == 1, let coordinate = coordinates.first {
            setCamera(
                .region(
                    MKCoordinateRegion(
                        center: coordinate.clLocationCoordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
                    )
                ),
                animated: animated
            )
            return
        }

        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate.clLocationCoordinate)
            rect = rect.union(MKMapRect(x: point.x, y: point.y, width: 1, height: 1))
        }
        setCamera(.rect(padded(rect)), animated: animated)
    }

    private func padded(_ rect: MKMapRect) -> MKMapRect {
        guard !rect.isNull else { return rect }
        let horizontal = max(rect.size.width * 0.40, 3_000)
        // The result panel floats over the lower part of the map. Extra vertical
        // breathing room keeps the first and last stops visible above that panel.
        let vertical = max(rect.size.height * 0.90, 5_000)
        let expanded = rect.insetBy(dx: -horizontal, dy: -vertical)
        return MKMapRect(
            x: expanded.origin.x,
            y: expanded.origin.y + rect.size.height * 0.30,
            width: expanded.size.width,
            height: expanded.size.height
        )
    }

    private func setCamera(_ position: MapCameraPosition, animated: Bool) {
        if animated, !UIAccessibility.isReduceMotionEnabled {
            withAnimation(.spring(response: 0.52, dampingFraction: 0.92)) {
                cameraPosition = position
            }
        } else {
            cameraPosition = position
        }
    }

    private var routeTravelMinutesByDay: [Int: Int] {
        routesByDay.mapValues { legs in
            max(Int((legs.reduce(0) { $0 + $1.route.expectedTravelTime } / 60).rounded()), 0)
        }
    }

    private var tourismConstraintsByDay: [Int: TourismDayConstraints] {
        Dictionary(uniqueKeysWithValues: itineraryDays.compactMap { day in
            let constraints = tourismConstraints(for: day)
            guard constraints != .none else { return nil }
            return (day.index, constraints)
        })
    }

    private func tourismConstraints(for day: ItineraryDay) -> TourismDayConstraints {
        guard !itineraryDays.isEmpty else { return .none }
        let tz = activeDestinationTimeZone
        let partyTransferExtra = TourismPlanningPolicy().partyExtraTransferBufferMinutes(for: draft.logistics)
        let crossHubNote = crossStationMismatchNote()
        var constraints = TourismDayConstraints.none

        if day.index == itineraryDays.first?.index,
           let arrivalTime = selectedTransport?.arrivalTime {
            let transferMinutes = (selectedOutboundTransfer?.durationMinutes
                ?? (draft.logistics.skipAccommodation ? 30 : 45)) + partyTransferExtra
            let exitAndSettleMinutes: Int = switch selectedTransport?.mode {
            case .some(.flight): 45
            case .some(.train): 25
            case .some(.coach): 20
            case .some(.driving): 10
            case .none: 25
            }
            let rawStart = Self.minuteOfDay(arrivalTime, timeZone: tz) + transferMinutes + exitAndSettleMinutes
            constraints.earliestStartMinute = min(rawStart, 23 * 60 + 55)
            let arrivalStation = selectedTransport?.arrivalAccessPoint?.name
                ?? selectedTransport?.destinationName
            let stationPrefix = arrivalStation.map { "抵达\($0)后，" } ?? "按抵达时刻，"
            constraints.startNote = rawStart >= 24 * 60
                ? "抵达、出站与接驳预计跨过午夜，当天不宜再排主要游览"
                : "\(stationPrefix)加上约\(transferMinutes)分钟接驳和\(exitAndSettleMinutes)分钟出站安顿后开始"
        }

        if day.index == itineraryDays.last?.index,
           let departureTime = selectedReturnTransport?.departureTime {
            let transferMinutes = (selectedReturnTransfer?.durationMinutes ?? 45) + partyTransferExtra
            let checkInBufferMinutes: Int = switch selectedReturnTransport?.mode {
            case .some(.flight): 120
            case .some(.train): 60
            case .some(.coach): 60
            case .some(.driving): 15
            case .none: 60
            }
            let leaveBy = Self.minuteOfDay(departureTime, timeZone: tz) - transferMinutes - checkInBufferMinutes
            constraints.latestEndMinute = max(leaveBy, 0)
            let departureStation = selectedReturnTransport?.arrivalAccessPoint?.name
                ?? selectedReturnTransport?.originName
            let stationLabel = departureStation.map { "前往\($0)" } ?? "前往返程枢纽"
            let baseNote = "\(stationLabel)按约\(transferMinutes)分钟接驳，并为\(selectedReturnTransport?.mode.shortTitle ?? "返程")预留\(checkInBufferMinutes)分钟提前进站"
            constraints.endNote = crossHubNote.map { "\(baseNote)（\($0)）" } ?? baseNote
        }

        return constraints
    }

    private func crossStationMismatchNote() -> String? {
        guard let outboundHub = (selectedTransport?.arrivalAccessPoint?.name ?? selectedTransport?.destinationName)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let returnHub = (selectedReturnTransport?.arrivalAccessPoint?.name ?? selectedReturnTransport?.originName)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !outboundHub.isEmpty, !returnHub.isEmpty,
              outboundHub != returnHub else { return nil }
        return "注意去程抵\(outboundHub)、返程从\(returnHub)出发，请勿走错枢纽"
    }

    private static func minuteOfDay(_ date: Date, timeZone: TimeZone = .current) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return max((components.hour ?? 0) * 60 + (components.minute ?? 0), 0)
    }

    private func showFailure(_ error: Error, recovery: RecoveryAction) {
        recoveryAction = recovery
        errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        phase = .failure
    }

    private static func looksLikeDestination(_ value: String) -> Bool {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 24, !text.contains(where: { $0.isNewline }) else { return false }
        let blockedWords = ["预算", "酒店", "住宿", "轻松", "紧凑", "公交", "步行", "自驾", "几天", "价格"]
        return !blockedWords.contains(where: text.contains)
            && text.rangeOfCharacter(from: .punctuationCharacters) == nil
    }

    private static let assistantDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let initialRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 34.35, longitude: 108.94),
        span: MKCoordinateSpan(latitudeDelta: 24, longitudeDelta: 31)
    )
}
