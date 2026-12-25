import Foundation

struct TripLogistics: Codable, Equatable, Hashable, Sendable {
    var origin = ""
    var startDate: Date?
    var endDate: Date?
    var travelers = 1
    // Optional so older saved trips decode without migration prompts.
    var adults: Int?
    var childrenAges: [Int]?
    var rooms: Int?
    var seniorTravelers: Int?
    var mobilityNeed: MobilityNeed?
    var preferredLongDistanceMode: LongDistanceMode?
    var skipAccommodation = false
    var skipTransport = false
    /// Checklist entries the user marked as not needed for this trip.
    var checklistSkips: Set<String>? = nil
    var ticketBudgetCNY: Int? = nil

    /// A date picker represents a calendar day in the device zone, not an instant
    /// at the destination. Preserve its year/month/day before adding local hours.
    func visitDay(_ dayIndex: Int, in zone: TimeZone, deviceZone: TimeZone = .current) -> Date? {
        guard let startDate else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = deviceZone
        let components = calendar.dateComponents([.year, .month, .day], from: startDate)
        calendar.timeZone = zone
        guard let start = calendar.date(from: components) else { return nil }
        return calendar.date(byAdding: .day, value: dayIndex, to: start)
    }

    var effectiveAdults: Int {
        min(max(adults ?? max(travelers - effectiveChildrenAges.count, 1), 1), 8)
    }

    var effectiveChildrenAges: [Int] {
        (childrenAges ?? []).filter { (0...17).contains($0) }.prefix(6).map { $0 }
    }

    var effectiveRooms: Int {
        min(max(rooms ?? Int(ceil(Double(max(travelers, 1)) / 2.0)), 1), 4)
    }

    var effectiveSeniorTravelers: Int {
        min(max(seniorTravelers ?? 0, 0), effectiveAdults)
    }

    var effectiveTotalTravelers: Int {
        min(max(effectiveAdults + effectiveChildrenAges.count, 1), 12)
    }

    var hasDates: Bool { startDate != nil && endDate != nil }

    var nights: Int {
        guard !skipAccommodation else { return 0 }
        guard let startDate, let endDate else { return 0 }
        return max(Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0, 0)
    }
}

enum MobilityNeed: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case none
    case stroller
    case wheelchair

    var id: Self { self }

    var title: String {
        switch self {
        case .none: "普通步行"
        case .stroller: "婴儿车友好"
        case .wheelchair: "无障碍优先"
        }
    }
}

enum LongDistanceMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case train
    case flight
    case driving
    case coach

    var id: Self { self }

    var title: String {
        switch self {
        case .train: "高铁/火车"
        case .flight: "飞机"
        case .driving: "自驾"
        case .coach: "长途客运"
        }
    }

    var shortTitle: String {
        switch self {
        case .train: "高铁"
        case .flight: "飞机"
        case .driving: "自驾"
        case .coach: "客运"
        }
    }

    var symbolName: String {
        switch self {
        case .train: "tram.fill"
        case .flight: "airplane"
        case .driving: "car.fill"
        case .coach: "bus.fill"
        }
    }
}

enum TransportDirection: String, Codable, Hashable, Sendable {
    case outbound
    case returnTrip = "return"

    var title: String {
        switch self {
        case .outbound: "去程"
        case .returnTrip: "返程"
        }
    }
}

enum TravelProvider: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case ctrip
    case qunar
    case tongcheng
    case fliggy
    case tripCom
    case tourMind
    case routeAnyDay
    case skyscanner
    case rollingGo
    case railway12306
    case propertyOfficial
    case attractionOfficial
    case anyTravelEstimate

    var id: Self { self }

    var title: String {
        switch self {
        case .ctrip: "携程"
        case .qunar: "去哪儿"
        case .tongcheng: "同程旅行"
        case .fliggy: "飞猪旅行"
        case .tripCom: "Trip.com"
        case .tourMind: "TourMind"
        case .routeAnyDay: "RouteAnyDay"
        case .skyscanner: "Skyscanner"
        case .rollingGo: "道旅 RollingGo"
        case .railway12306: "铁路12306"
        case .propertyOfficial: "住宿官网"
        case .attractionOfficial: "景区官方票价政策"
        case .anyTravelEstimate: "AnyTravel 估算"
        }
    }
}

enum QuoteKind: String, Codable, Hashable, Sendable {
    case live
    case indicative
    case budgetEstimate
    case demo
    case requiresPartnerAccess
    case checkOnProvider

    var title: String {
        switch self {
        case .live: "实时价"
        case .indicative: "参考价"
        case .budgetEstimate: "预算估算"
        case .demo: "演示价"
        case .requiresPartnerAccess: "待渠道授权"
        case .checkOnProvider: "到渠道查询"
        }
    }
}

enum PriceUnit: String, Codable, Hashable, Sendable {
    case perNight
    case perPerson
    case total

    var suffix: String {
        switch self {
        case .perNight: "/晚"
        case .perPerson: "/人"
        case .total: ""
        }
    }
}

struct ProviderQuote: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let provider: TravelProvider
    var amountCNY: Int?
    var unit: PriceUnit
    var kind: QuoteKind
    var capturedAt: Date?
    var bookingURL: URL?
    var note: String
    var displayPriceText: String?
    var sourceLabel: String?
    var totalAmountCNY: Int?
    var roomName: String?
    var bedType: String?
    var mealPlan: String?
    var cancellationPolicy: String?
    var taxesIncluded: Bool?
    var availability: String?

    init(
        id: UUID = UUID(),
        provider: TravelProvider,
        amountCNY: Int? = nil,
        unit: PriceUnit,
        kind: QuoteKind,
        capturedAt: Date? = nil,
        bookingURL: URL? = nil,
        note: String,
        displayPriceText: String? = nil,
        sourceLabel: String? = nil,
        totalAmountCNY: Int? = nil,
        roomName: String? = nil,
        bedType: String? = nil,
        mealPlan: String? = nil,
        cancellationPolicy: String? = nil,
        taxesIncluded: Bool? = nil,
        availability: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.amountCNY = amountCNY
        self.unit = unit
        self.kind = kind
        self.capturedAt = capturedAt
        self.bookingURL = bookingURL
        self.note = note
        self.displayPriceText = displayPriceText
        self.sourceLabel = sourceLabel
        self.totalAmountCNY = totalAmountCNY
        self.roomName = roomName
        self.bedType = bedType
        self.mealPlan = mealPlan
        self.cancellationPolicy = cancellationPolicy
        self.taxesIncluded = taxesIncluded
        self.availability = availability
    }

    var priceText: String {
        if let displayPriceText, !displayPriceText.isEmpty { return displayPriceText }
        guard let amountCNY else { return kind.title }
        return "¥\(amountCNY.formatted(.number.grouping(.automatic)))\(unit.suffix)"
    }

    var freshnessText: String? {
        guard let capturedAt else { return nil }
        let minutes = max(Int(Date.now.timeIntervalSince(capturedAt) / 60), 0)
        switch minutes {
        case 0...2: return "刚刚"
        case 3..<30: return "\(minutes)分钟前"
        case 30..<120: return "\(minutes)分钟前 · 请复核"
        default: return capturedAt.formatted(date: .abbreviated, time: .shortened) + " · 请刷新"
        }
    }

    var isStale: Bool {
        guard let capturedAt else { return false }
        let limit: TimeInterval = provider == .rollingGo ? 180 : provider == .railway12306 ? 720 : 1800
        return Date.now.timeIntervalSince(capturedAt) >= limit
    }

    /// A dated provider result that can be presented as the current price.
    /// Budget envelopes and UI fixtures may carry numbers too, but must not
    /// outrank a live or indicative provider quote.
    var isCurrentPrice: Bool {
        amountCNY != nil && (kind == .live || kind == .indicative)
    }
}

enum AccessPointKind: String, Codable, Hashable, Sendable {
    case rail
    case airport
    case metro

    var title: String {
        switch self {
        case .rail: "高铁站"
        case .airport: "机场"
        case .metro: "地铁站"
        }
    }

    var symbolName: String {
        switch self {
        case .rail: "tram.fill"
        case .airport: "airplane"
        case .metro: "m.circle.fill"
        }
    }
}

struct AccessPoint: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let coordinate: Coordinate
    let kind: AccessPointKind

    init(id: UUID = UUID(), name: String, coordinate: Coordinate, kind: AccessPointKind) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.kind = kind
    }
}

enum AccommodationSort: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case recommended
    case totalCost
    case lowestPrice
    case closestToAttractions
    case closestToTransit

    var id: Self { self }

    var title: String {
        switch self {
        case .recommended: "综合推荐"
        case .totalCost: "房费与通勤合计最低"
        case .lowestPrice: "价格从低到高"
        case .closestToAttractions: "离行程景点最近"
        case .closestToTransit: "离地铁车站最近"
        }
    }

    var shortTitle: String {
        switch self {
        case .recommended: "推荐"
        case .totalCost: "综合成本"
        case .lowestPrice: "低价"
        case .closestToAttractions: "近景点"
        case .closestToTransit: "近交通"
        }
    }
}

struct AccommodationOption: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let address: String
    let coordinate: Coordinate
    var officialWebsiteURL: URL?
    var brand: String?
    var starRating: Double?
    var guestRating: Double?
    var imageURL: URL?
    var amenities: [String]?
    var tags: [String]?
    var attractionDistanceMeters: Double
    var accessDistances: [AccessPointKind: Double]
    var nearestAccessPoints: [AccessPointKind: AccessPoint]
    var quotes: [ProviderQuote]
    var recommendationReasons: [String]
    /// Provider-native identifiers survive merging so a selected hotel can be
    /// re-checked for room-level totals. Optional to keep old saved trips readable.
    var links: [CheckLink]? = nil
    var providerHotelIDs: [String: String]? = nil

    init(
        id: UUID = UUID(),
        name: String,
        address: String,
        coordinate: Coordinate,
        officialWebsiteURL: URL? = nil,
        brand: String? = nil,
        starRating: Double? = nil,
        guestRating: Double? = nil,
        imageURL: URL? = nil,
        amenities: [String]? = nil,
        tags: [String]? = nil,
        attractionDistanceMeters: Double,
        accessDistances: [AccessPointKind: Double] = [:],
        nearestAccessPoints: [AccessPointKind: AccessPoint] = [:],
        quotes: [ProviderQuote] = [],
        recommendationReasons: [String] = [],
        links: [CheckLink]? = nil,
        providerHotelIDs: [String: String]? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.officialWebsiteURL = officialWebsiteURL
        self.brand = brand
        self.starRating = starRating
        self.guestRating = guestRating
        self.imageURL = imageURL
        self.amenities = amenities
        self.tags = tags
        self.attractionDistanceMeters = attractionDistanceMeters
        self.accessDistances = accessDistances
        self.nearestAccessPoints = nearestAccessPoints
        self.quotes = quotes
        self.recommendationReasons = recommendationReasons
        self.links = links
        self.providerHotelIDs = providerHotelIDs
    }

    var bestPricedQuote: ProviderQuote? {
        quotes
            .filter(\.isCurrentPrice)
            .min { ($0.amountCNY ?? .max) < ($1.amountCNY ?? .max) }
    }
}

struct AccommodationCatalogEntry: Hashable, Sendable {
    var providerHotelID: String
    var providerHotelIDs: [String: String]
    var providers: [TravelProvider]
    var sources: [String]
    var name: String
    var brand: String?
    var address: String
    var coordinate: Coordinate?
    var starRating: Double?
    var guestRating: Double?
    var description: String?
    var imageURL: URL?
    var amenities: [String]
    var tags: [String]
    var quotes: [ProviderQuote]

    var links: [CheckLink]? = nil

    var bestQuote: ProviderQuote? {
        quotes
            .filter { $0.amountCNY != nil }
            .min { ($0.amountCNY ?? .max) < ($1.amountCNY ?? .max) }
            ?? quotes.first
    }

    var bookingURL: URL? { bestQuote?.bookingURL }
    var amountCNY: Int? { bestQuote?.amountCNY }
    var quoteKind: QuoteKind { bestQuote?.kind ?? .checkOnProvider }
    var capturedAt: Date { bestQuote?.capturedAt ?? .now }
    var note: String { bestQuote?.note ?? "到渠道查看当前房型和价格" }
}

struct TransportOption: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let mode: LongDistanceMode
    var title: String
    var originName: String
    var destinationName: String
    var direction: TransportDirection?
    var durationMinutes: Int?
    var departureTime: Date?
    var arrivalTime: Date?
    var arrivalAccessPoint: AccessPoint?
    var airReference: AirReference? = nil
    var hotelTransferMeters: Double?
    var quotes: [ProviderQuote]
    var recommendationReasons: [String]
    var isRecommended: Bool

    init(
        id: UUID = UUID(),
        mode: LongDistanceMode,
        title: String,
        originName: String,
        destinationName: String,
        direction: TransportDirection? = .outbound,
        durationMinutes: Int? = nil,
        departureTime: Date? = nil,
        arrivalTime: Date? = nil,
        arrivalAccessPoint: AccessPoint? = nil,
        hotelTransferMeters: Double? = nil,
        quotes: [ProviderQuote] = [],
        recommendationReasons: [String] = [],
        isRecommended: Bool = false
    ) {
        self.id = id
        self.mode = mode
        self.title = title
        self.originName = originName
        self.destinationName = destinationName
        self.direction = direction
        self.durationMinutes = durationMinutes
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.arrivalAccessPoint = arrivalAccessPoint
        self.hotelTransferMeters = hotelTransferMeters
        self.quotes = quotes
        self.recommendationReasons = recommendationReasons
        self.isRecommended = isRecommended
    }

    var journeyDirection: TransportDirection { direction ?? .outbound }
}

enum BookingItemKind: String, Codable, Hashable, Sendable {
    case accommodation
    case transport
}

/// A concrete cheaper alternative the user can apply from the budget page.
struct BudgetSavingSuggestion: Identifiable, Hashable, Sendable {
    enum Kind: String, Sendable {
        case accommodation
        case outboundTransport
        case returnTransport
    }

    let kind: Kind
    let title: String
    let detail: String
    let savingCNY: Int

    var id: String { kind.rawValue }
}

/// One line of the pre-departure checklist. A state of `.ready` means the
/// information is present, never that a booking exists without user confirmation.
struct TripReadinessItem: Identifiable, Hashable, Sendable {
    enum State: String, Sendable {
        case ready
        case actionable
        case skipped

        var title: String {
            switch self {
            case .ready: "已备"
            case .actionable: "待办"
            case .skipped: "暂不需要"
            }
        }
    }

    let id: String
    let title: String
    let detail: String
    let state: State
    var canSkip = false

    var symbolName: String {
        switch state {
        case .ready: "checkmark.circle.fill"
        case .actionable: "exclamationmark.circle.fill"
        case .skipped: "minus.circle"
        }
    }
}

struct BookingConfirmation: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let kind: BookingItemKind
    let itemID: UUID
    var title: String
    var confirmedAt: Date
    var startDate: Date?
    var endDate: Date?
    var direction: TransportDirection?
    var channel: String?
    var roomOrFlight: String?
    var actualAmountCNY: Int?
    var note: String?

    init(
        id: UUID = UUID(),
        kind: BookingItemKind,
        itemID: UUID,
        title: String,
        confirmedAt: Date = .now,
        startDate: Date? = nil,
        endDate: Date? = nil,
        direction: TransportDirection? = nil,
        channel: String? = nil, roomOrFlight: String? = nil,
        actualAmountCNY: Int? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.itemID = itemID
        self.title = title
        self.confirmedAt = confirmedAt
        self.startDate = startDate
        self.endDate = endDate
        self.direction = direction
        self.channel = channel
        self.roomOrFlight = roomOrFlight
        self.actualAmountCNY = actualAmountCNY
        self.note = note
    }

    var dateSummary: String? {
        guard let startDate else { return nil }
        let start = startDate.formatted(date: .abbreviated, time: .omitted)
        guard let endDate, !Calendar.current.isDate(startDate, inSameDayAs: endDate) else { return start }
        return "\(start) 至 \(endDate.formatted(date: .abbreviated, time: .omitted))"
    }
}

enum LocalTransferMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case publicTransit
    case taxi
    case walking

    var id: Self { self }

    var title: String {
        switch self {
        case .publicTransit: "地铁公交"
        case .taxi: "打车"
        case .walking: "步行"
        }
    }

    var symbolName: String {
        switch self {
        case .publicTransit: "tram.fill"
        case .taxi: "car.fill"
        case .walking: "figure.walk"
        }
    }
}

enum LocalTransferRouteKind: String, Codable, Hashable, Sendable {
    case appleMaps
    case mapETA
    case openStreetMap
    case distanceEstimate
    case preview

    var title: String {
        switch self {
        case .appleMaps: "Apple Maps 路线"
        case .mapETA: "Apple Maps 预计用时"
        case .openStreetMap: "OpenStreetMap 道路路线"
        case .distanceEstimate: "距离估算"
        case .preview: "验收样例"
        }
    }
}

struct LocalTransferOption: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var direction: TransportDirection
    var mode: LocalTransferMode
    var originName: String
    var destinationName: String
    var durationMinutes: Int
    var distanceMeters: Double
    var estimatedCostCNY: Int
    var routeKind: LocalTransferRouteKind
    var costNote: String
    var recommendationReasons: [String]
    var isRecommended: Bool
    var capturedAt: Date

    init(
        id: UUID = UUID(),
        direction: TransportDirection,
        mode: LocalTransferMode,
        originName: String,
        destinationName: String,
        durationMinutes: Int,
        distanceMeters: Double,
        estimatedCostCNY: Int,
        routeKind: LocalTransferRouteKind = .appleMaps,
        costNote: String,
        recommendationReasons: [String] = [],
        isRecommended: Bool = false,
        capturedAt: Date = .now
    ) {
        self.id = id
        self.direction = direction
        self.mode = mode
        self.originName = originName
        self.destinationName = destinationName
        self.durationMinutes = durationMinutes
        self.distanceMeters = distanceMeters
        self.estimatedCostCNY = estimatedCostCNY
        self.routeKind = routeKind
        self.costNote = costNote
        self.recommendationReasons = recommendationReasons
        self.isRecommended = isRecommended
        self.capturedAt = capturedAt
    }
}

struct LogisticsSnapshot: Codable, Hashable, Sendable {
    var accommodations: [AccommodationOption]
    var selectedAccommodationID: AccommodationOption.ID?
    var transportOptions: [TransportOption]
    var selectedTransportID: TransportOption.ID?
    var returnTransportOptions: [TransportOption]? = nil
    var selectedReturnTransportID: TransportOption.ID? = nil
    var outboundTransferOptions: [LocalTransferOption]? = nil
    var selectedOutboundTransferID: LocalTransferOption.ID? = nil
    var returnTransferOptions: [LocalTransferOption]? = nil
    var selectedReturnTransferID: LocalTransferOption.ID? = nil
    var bookingConfirmations: [BookingConfirmation]? = nil
    var planLocks: PlanLockState? = nil
}

enum QuoteRefreshState: Equatable, Sendable {
    case idle
    case needsDates
    case needsService
    case stale(String)
    case refreshing
    case updated(capturedAt: Date, count: Int, cached: Bool)
    case partial(capturedAt: Date?, count: Int, message: String)
    case noResults(capturedAt: Date?, message: String)
    case failed(String)

    var title: String {
        switch self {
        case .idle: "价格会在条件齐全后抵达"
        case .needsDates: "日期还没有落定"
        case .needsService: "在线价格暂时没有抵达"
        case .stale: "行程刚刚有了变化"
        case .refreshing: "正在带回这一刻的价格"
        case .updated: "这一刻的价格已经抵达"
        case .partial: "部分价格已经抵达"
        case .noResults: "这一次还没有找到可用价格"
        case .failed: "价格在途中暂时走散了"
        }
    }

    var detail: String {
        switch self {
        case .idle:
            "添上日期后，应用会自动读取当前渠道报价。"
        case .needsDates:
            "添上出发与返程日，才能按当日库存核价。"
        case .needsService:
            "已有路线仍可查看。可以稍后重试；普通使用不需要填写任何接口。"
        case let .stale(message), let .failed(message):
            message
        case .refreshing:
            "住宿、班次与余票会逐一更新，已有方案仍可继续查看。"
        case let .updated(capturedAt, count, cached):
            "共带回\(count)条结果 · \(capturedAt.formatted(date: .omitted, time: .shortened))\(cached ? " · 命中短时缓存" : "")"
        case let .partial(capturedAt, count, message):
            "已带回\(count)条结果\(capturedAt.map { " · \($0.formatted(date: .omitted, time: .shortened))" } ?? "")；\(message)"
        case let .noResults(capturedAt, message):
            "\(capturedAt.map { "\($0.formatted(date: .omitted, time: .shortened)) · " } ?? "")\(message)"
        }
    }

    var symbolName: String {
        switch self {
        case .idle, .needsDates: "calendar.badge.clock"
        case .needsService: "network.slash"
        case .stale: "arrow.trianglehead.2.clockwise.rotate.90"
        case .refreshing: "arrow.trianglehead.2.clockwise.rotate.90"
        case .updated: "checkmark.seal.fill"
        case .partial: "circle.lefthalf.filled"
        case .noResults: "magnifyingglass"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var actionTitle: String? {
        switch self {
        case .idle, .needsDates: "补充条件"
        case .needsService: "查看状态"
        case .stale, .partial, .noResults, .failed: "再试一次"
        case .refreshing, .updated: nil
        }
    }
}

enum ExpenseSource: String, Codable, Hashable, Sendable {
    case confirmed
    case live
    case reference
    case estimate
    case budgetEnvelope

    var title: String {
        switch self {
        case .confirmed: "已确认支出"
        case .live: "渠道查询价"
        case .reference: "参考价"
        case .estimate: "本地估算"
        case .budgetEnvelope: "预算预留"
        }
    }
}

struct ExpenseLine: Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let detail: String
    let amountCNY: Int
    let source: ExpenseSource
    let unpricedComponents: [String]

    init(
        id: String,
        title: String,
        detail: String,
        amountCNY: Int,
        source: ExpenseSource,
        unpricedComponents: [String] = []
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.amountCNY = amountCNY
        self.source = source
        self.unpricedComponents = unpricedComponents
    }
}

struct ScheduleItem: Hashable, Identifiable, Sendable {
    enum ConflictKind: String, Codable, Hashable, Sendable {
        case venueClosed
        case beyondClosingHours
        case missedDepartureCutoff
        case lockedSlotDisplaced
    }

    let id: String
    let timeText: String
    let title: String
    let detail: String
    let placeID: TravelPlace.ID?
    var transferStartMinute: Int? = nil
    var transferIndex: Int? = nil
    var visitStartMinute: Int? = nil
    var hasTimeConflict = false
    var conflictKind: ConflictKind? = nil
    var suggestedAdjustment: String? = nil
}

enum PlanMapFocus: String, CaseIterable, Identifiable {
    case itinerary
    case accommodation
    case transport
    case budget

    var id: Self { self }

    var title: String {
        switch self {
        case .itinerary: "行程"
        case .accommodation: "住宿"
        case .transport: "交通"
        case .budget: "费用"
        }
    }

    var symbolName: String {
        switch self {
        case .itinerary: "map.fill"
        case .accommodation: "bed.double.fill"
        case .transport: "tram.fill"
        case .budget: "list.bullet.rectangle"
        }
    }
}

extension Double {
    var anyTravelDistanceText: String {
        if self >= 1_000 { return String(format: "%.1f公里", self / 1_000) }
        return "\(Int(self.rounded()))米"
    }
}
