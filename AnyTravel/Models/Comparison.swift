import Foundation

struct CheckLink: Codable, Hashable, Identifiable, Sendable {
    let provider, title: String
    let url: URL
    var id: String { provider }

    var safeURL: URL? {
        guard url.scheme == "https", url.user == nil, url.password == nil, let host = url.host?.lowercased(),
              ["ctrip.com", "fliggy.com", "meituan.com", "qunar.com", "umetrip.com", "12306.cn",
               "hilton.com", "accor.com", "marriott.com", "ihg.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { return nil }
        return url
    }
}

struct AirReference: Codable, Hashable, Sendable {
    let direction: TransportDirection
    let origin, destination, date: String
    let from, to: String?
    let lowCNY, highCNY, durationMinutes: Int?
    let links: [CheckLink]

    var range: String {
        guard let lowCNY, let highCNY else { return "到平台查航线与票价" }
        return "参考 ¥\(lowCNY)–\(highCNY)/人"
    }
}

struct ConnectionEstimate: Equatable {
    var minutes = 0
    var costCNY = 0
    static func + (lhs: Self, rhs: Self) -> Self {
        Self(minutes: lhs.minutes + rhs.minutes, costCNY: lhs.costCNY + rhs.costCNY)
    }
    // Comparison only. No synthetic polyline, timetable or provider fare.
    static func estimate(_ meters: Double, travelers: Int) -> Self {
        let road = meters * 1.3
        let walk = road < 950
        let minutes = Int(ceil(road / (walk ? 75 : 390))) + (walk ? 0 : 8)
        let fare = LocalTransferPolicy().estimatedCost(for: walk ? .walking : .publicTransit,
            distanceMeters: road, durationMinutes: minutes, travelers: travelers)
        return Self(minutes: minutes, costCNY: fare)
    }
}

struct HotelComparisonItem {
    var stayCNY: Int?
    var commute: ConnectionEstimate
    var hub: ConnectionEstimate?
    var confirmed: Bool
    var transfers: ConnectionEstimate { commute + (hub ?? .init()) }
    var totalCostScore: Int? { stayCNY.map { $0 + transfers.costCNY } }
    var summary: String {
        let room = stayCNY.map { "\(confirmed ? "实付" : "房费") ¥\($0)" } ?? "房价待核"
        return "\(room) + 通勤约 ¥\(transfers.costCNY) · \(transfers.minutes) 分"
    }
}

struct TransportComparisonItem {
    let transfer: ConnectionEstimate
    let doorMinutes: Int?
    let totalLowCNY, totalHighCNY: Int?
    var amount: String {
        guard let low = totalLowCNY, let high = totalHighCNY else { return "票价待核" }
        return low == high ? "约 ¥\(low)" : "约 ¥\(low)–\(high)"
    }
    var duration: String {
        guard let m = doorMinutes else { return "时间待核" }
        return m < 60 ? "\(m) 分" : "\(m / 60) 时 \(m % 60) 分"
    }
}

extension PlannerViewModel {
    func stayComparison(_ hotel: AccommodationOption) -> HotelComparisonItem {
        let party = draft.logistics.effectiveTotalTravelers
        let paid = bookingConfirmation(kind: .accommodation, itemID: hotel.id)?.actualAmountCNY
        let nights = max(draft.logistics.nights, draft.dayCount - 1)
        let room = hotel.bestPricedQuote.flatMap { q -> Int? in
            if let total = q.totalAmountCNY { return total }
            return q.amountCNY.map { $0 * (q.unit == .perNight ? nights * draft.logistics.effectiveRooms : 1) }
        }
        func estimate(_ point: Coordinate) -> ConnectionEstimate {
            .estimate(LogisticsSearchService.distance(from: hotel.coordinate, to: point), travelers: party)
        }
        var commute = ConnectionEstimate()
        for day in itineraryDays where day.city == nil || day.city == draft.destination {
            if let first = day.stops.first, let last = day.stops.last {
                commute = commute + estimate(first.coordinate) + estimate(last.coordinate)
            }
        }
        var hub: ConnectionEstimate?
        if !draft.logistics.skipTransport {
            for route in [selectedTransport, selectedReturnTransport].compactMap({ $0 }) {
                if let point = route.arrivalAccessPoint {
                    hub = (hub ?? .init()) + estimate(point.coordinate)
                }
            }
        }
        return .init(stayCNY: nights > 0 ? paid ?? room : nil, commute: commute, hub: hub, confirmed: paid != nil)
    }

    func transportComparison(_ option: TransportOption) -> TransportComparisonItem {
        let party = draft.logistics.effectiveTotalTravelers
        let air = option.mode == .flight
        let choice = option.journeyDirection == .outbound ? selectedTransportID : selectedReturnTransportID
        let chosenTransfer = option.journeyDirection == .outbound ? selectedOutboundTransfer : selectedReturnTransfer
        var local = ConnectionEstimate.estimate(air ? 22_000 : 6_000, travelers: party)
        if let point = option.arrivalAccessPoint, let hotel = selectedAccommodation {
            local = .estimate(LogisticsSearchService.distance(from: point.coordinate, to: hotel.coordinate), travelers: party)
        }
        if choice == option.id, let chosenTransfer {
            local = .init(minutes: chosenTransfer.durationMinutes, costCNY: chosenTransfer.estimatedCostCNY)
        }
        let other = ConnectionEstimate.estimate(air ? 22_000 : 6_000, travelers: party)
        let transfer = local + other
        let paid = bookingConfirmation(kind: .transport, itemID: option.id)?.actualAmountCNY
        let quote = option.quotes.first(where: \.isCurrentPrice)
        let fare = paid ?? quote?.totalAmountCNY ?? quote?.amountCNY.map { $0 * (quote?.unit == .perPerson ? party : 1) }
        let low = fare ?? option.airReference?.lowCNY.map { $0 * party }
        let high = fare ?? option.airReference?.highCNY.map { $0 * party }
        let duration = option.durationMinutes.map { $0 + transfer.minutes + (air ? 100 : 30) }
        return .init(transfer: transfer, doorMinutes: duration, totalLowCNY: low.map { $0 + transfer.costCNY },
                     totalHighCNY: high.map { $0 + transfer.costCNY })
    }
}
