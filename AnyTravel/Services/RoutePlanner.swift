import CoreLocation
import Foundation
import MapKit

struct RoutePlanner {
    private let policy = TourismPlanningPolicy()

    func orderPlaces(
        _ places: [TravelPlace],
        from center: Coordinate,
        draft: TripDraft,
        timeZone: TimeZone = .current
    ) -> [ItineraryDay] {
        let uniquePlaces = deduplicatedPlaces(places)
        guard !uniquePlaces.isEmpty else { return [] }
        let dayCount = min(max(draft.dayCount, 1), uniquePlaces.count)
        var groups = spatiallyBalancedGroups(uniquePlaces, dayCount: dayCount, center: center)
            .sorted {
                distance(from: center, to: centroid(of: $0))
                    < distance(from: center, to: centroid(of: $1))
            }
        groups = avoidingRegularClosures(groups, draft: draft, timeZone: timeZone)

        return groups.enumerated().map { dayIndex, group in
            let date = draft.logistics.visitDay(dayIndex, in: timeZone)
            return ItineraryDay(
                index: dayIndex,
                stops: orderWithinDay(group, from: centroid(of: group), on: date, timeZone: timeZone)
            )
        }
    }

    func deduplicatedPlaces(_ places: [TravelPlace]) -> [TravelPlace] {
        var result: [TravelPlace] = []
        for place in places {
            if let duplicateIndex = result.firstIndex(where: { equivalentPlace($0, place) }) {
                if informationScore(for: place) > informationScore(for: result[duplicateIndex]) {
                    result[duplicateIndex] = place
                }
            } else {
                result.append(place)
            }
        }
        return result
    }

    func buildRoutes(
        for day: ItineraryDay, mode: TravelMode,
        departure: ((UUID) -> Date?)? = nil,
        onLeg: ((PlannedLeg) -> Void)? = nil
    ) async throws -> RouteBuildResult {
        var legs: [PlannedLeg] = []
        var failures = 0
        let router = MapRoutingService()
        for (source, destination) in zip(day.stops, day.stops.dropFirst()) {
            try Task.checkCancellation()
            do {
                let route = try await router.route(
                    from: source, to: destination, mode: mode, departure: departure?(source.id)
                )
                try Task.checkCancellation()
                let leg = PlannedLeg(dayIndex: day.index, sourceID: source.id, destinationID: destination.id, route: route)
                legs.append(leg)
                onLeg?(leg)
            } catch {
                try Task.checkCancellation()
                failures += 1
            }
        }
        if legs.isEmpty && failures > 0 { throw PlanningError.routeUnavailable }
        return RouteBuildResult(legs: legs, failedSegments: failures)
    }

    private func distance(from source: Coordinate, to destination: Coordinate) -> CLLocationDistance {
        policy.distanceMeters(from: source, to: destination)
    }

    private func equivalentPlace(_ lhs: TravelPlace, _ rhs: TravelPlace) -> Bool {
        let lhsName = canonicalName(lhs.name)
        let rhsName = canonicalName(rhs.name)
        guard !lhsName.isEmpty, !rhsName.isEmpty else { return false }
        let separation = distance(from: lhs.coordinate, to: rhs.coordinate)
        if lhsName == rhsName {
            return separation < 600
        }
        let shorterCount = min(lhsName.count, rhsName.count)
        return separation < 120
            && shorterCount >= 4
            && (lhsName.contains(rhsName) || rhsName.contains(lhsName))
    }

    private func canonicalName(_ name: String) -> String {
        let folded = name.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "zh_Hans_CN")
        )
        return folded.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private func informationScore(for place: TravelPlace) -> Int {
        var score = min(place.address.count, 30)
        if place.openingHoursToday != nil { score += 20 }
        if place.openingHoursWeek != nil { score += 12 }
        if place.ticketQuote != nil { score += 18 }
        if place.source != "Apple Maps" { score += 4 }
        return score
    }

    private func spatiallyBalancedGroups(
        _ places: [TravelPlace],
        dayCount: Int,
        center: Coordinate
    ) -> [[TravelPlace]] {
        let baseSize = places.count / dayCount
        let remainder = places.count % dayCount
        let capacities = (0..<dayCount).map { baseSize + ($0 < remainder ? 1 : 0) }

        let ordinary = places.filter { $0.interest != .food && $0.interest != .night }
        let seedPool = ordinary.count >= dayCount ? ordinary : places
        var seeds: [TravelPlace] = []
        if let first = seedPool.min(by: {
            distance(from: center, to: $0.coordinate) < distance(from: center, to: $1.coordinate)
        }) {
            seeds.append(first)
        }
        while seeds.count < dayCount {
            let candidates = seedPool.filter { candidate in
                !seeds.contains(where: { $0.id == candidate.id })
            }
            guard let next = candidates.max(by: { lhs, rhs in
                minimumDistance(from: lhs, to: seeds) < minimumDistance(from: rhs, to: seeds)
            }) else { break }
            seeds.append(next)
        }

        var groups = seeds.map { [$0] }
        var remaining = places.filter { place in !seeds.contains(where: { $0.id == place.id }) }
        remaining.sort { lhs, rhs in
            specialPriority(lhs) > specialPriority(rhs)
        }

        for place in remaining {
            let candidates = groups.indices.filter { groups[$0].count < capacities[$0] }
            let selectedIndex = (candidates.isEmpty ? Array(groups.indices) : candidates).min { lhs, rhs in
                assignmentCost(place, group: groups[lhs]) < assignmentCost(place, group: groups[rhs])
            } ?? 0
            groups[selectedIndex].append(place)
        }
        return groups.filter { !$0.isEmpty }
    }

    private func orderWithinDay(
        _ places: [TravelPlace],
        from start: Coordinate,
        on date: Date?,
        timeZone: TimeZone = .current
    ) -> [TravelPlace] {
        var ordinary = places.filter { $0.interest != .food && $0.interest != .night }
        var foods = places.filter { $0.interest == .food }
        var nights = places.filter { $0.interest == .night }
        var ordered: [TravelPlace] = []
        var cursor = start

        if !ordinary.isEmpty {
            let first = removeNearest(from: cursor, in: &ordinary, on: date, timeZone: timeZone)
            ordered.append(first)
            cursor = first.coordinate
        }

        // A food stop after the first main visit naturally becomes lunch and
        // prevents a duplicate generic meal break in the timeline.
        if !foods.isEmpty {
            let meal = removeNearest(from: cursor, in: &foods, on: date, timeZone: timeZone)
            ordered.append(meal)
            cursor = meal.coordinate
        }

        while !ordinary.isEmpty {
            let next = removeNearest(from: cursor, in: &ordinary, on: date, timeZone: timeZone)
            ordered.append(next)
            cursor = next.coordinate
        }
        while !foods.isEmpty {
            let next = removeNearest(from: cursor, in: &foods, on: date, timeZone: timeZone)
            ordered.append(next)
            cursor = next.coordinate
        }
        while !nights.isEmpty {
            let next = removeNearest(from: cursor, in: &nights, on: date, timeZone: timeZone)
            ordered.append(next)
            cursor = next.coordinate
        }
        return refineOrder(ordered, on: date, timeZone: timeZone)
    }

    /// Swift adaptation of AaronShawn/trip-optimizer, scripts/trip_opt.py
    /// (_two_opt, 53f8152112). See trip-optimizer-LICENSE.txt in the app bundle.
    /// Keep the original first stop. Never reorder across a meal, night activity
    /// or a known opening restriction. Only used for automatically generated days.
    func refineOrder(
        _ stops: [TravelPlace],
        on date: Date?,
        timeZone: TimeZone = .current
    ) -> [TravelPlace] {
        guard (3...20).contains(stops.count) else { return stops }
        let movable = stops.map { stop in
            guard stop.interest != .food, stop.interest != .night else { return false }
            switch policy.openingState(for: stop, on: date, timeZone: timeZone) {
            case .unknown:
                return true
            case let .open(window):
                // Broad daytime windows (open by 09:00 and open until >= 17:00) can
                // safely participate in 2-opt detour reduction; narrow reservation
                // or early-closing windows stay anchored.
                return window.startMinute <= 9 * 60 && window.endMinute >= 17 * 60
            case .normallyClosed:
                return false
            }
        }
        let matrix = stops.map { source in
            stops.map { distance(from: source.coordinate, to: $0.coordinate) }
        }
        var best = Array(stops.indices)
        func length(_ route: [Int]) -> Double {
            zip(route, route.dropFirst()).reduce(0.0) { $0 + matrix[$1.0][$1.1] }
        }
        var cost = length(best)
        for _ in 0..<stops.count {
            var improved = false
            for i in 1..<(best.count - 1) where movable[i] {
                for j in (i + 1)..<best.count {
                    guard movable[j] else { break }
                    var candidate = best
                    candidate[i...j].reverse()
                    let nextCost = length(candidate)
                    if nextCost + 1 < cost {
                        best = candidate
                        cost = nextCost
                        improved = true
                    }
                }
            }
            if !improved { break }
        }
        return best.map { stops[$0] }
    }

    private func removeNearest(
        from coordinate: Coordinate,
        in places: inout [TravelPlace],
        on date: Date?,
        timeZone: TimeZone
    ) -> TravelPlace {
        let index = places.indices.min {
            nextStopCost(places[$0], from: coordinate, on: date, timeZone: timeZone)
                < nextStopCost(places[$1], from: coordinate, on: date, timeZone: timeZone)
        } ?? places.startIndex
        return places.remove(at: index)
    }

    private func nextStopCost(
        _ place: TravelPlace,
        from coordinate: Coordinate,
        on date: Date?,
        timeZone: TimeZone
    ) -> Double {
        let spatial = distance(from: coordinate, to: place.coordinate)
        if case .normallyClosed = policy.openingState(for: place, on: date, timeZone: timeZone) {
            return spatial + 100_000
        }
        guard let window = policy.primaryOpeningWindow(for: place, on: date, timeZone: timeZone) else {
            return spatial + 1_800
        }
        // A venue closing earlier (e.g. 16:30) moves ahead of a slightly nearer venue.
        let minutesAfterHalfPastFour = max(window.endMinute - (16 * 60 + 30), 0)
        return spatial + Double(min(minutesAfterHalfPastFour * 10, 3_600))
    }

    private func avoidingRegularClosures(
        _ groups: [[TravelPlace]],
        draft: TripDraft,
        timeZone: TimeZone
    ) -> [[TravelPlace]] {
        guard let startDate = draft.logistics.visitDay(0, in: timeZone), groups.count > 1 else { return groups }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var result = groups
        for dayIndex in result.indices {
            guard let currentDate = calendar.date(byAdding: .day, value: dayIndex, to: startDate) else { continue }
            for stopIndex in result[dayIndex].indices {
                let closedPlace = result[dayIndex][stopIndex]
                guard case .normallyClosed = policy.openingState(for: closedPlace, on: currentDate, timeZone: timeZone) else { continue }

                var bestSwap: (day: Int, stop: Int, cost: Double)?
                for otherDay in result.indices where otherDay != dayIndex {
                    guard let otherDate = calendar.date(byAdding: .day, value: otherDay, to: startDate),
                          !isClosed(closedPlace, on: otherDate, timeZone: timeZone) else { continue }
                    for otherStop in result[otherDay].indices {
                        let replacement = result[otherDay][otherStop]
                        guard !isClosed(replacement, on: currentDate, timeZone: timeZone) else { continue }
                        let interestPenalty = replacement.interest == closedPlace.interest ? 0.0 : 4_000.0
                        let cost = distance(from: replacement.coordinate, to: centroid(of: result[dayIndex]))
                            + distance(from: closedPlace.coordinate, to: centroid(of: result[otherDay]))
                            + interestPenalty
                        if bestSwap == nil || cost < bestSwap!.cost {
                            bestSwap = (otherDay, otherStop, cost)
                        }
                    }
                }
                if let bestSwap {
                    result[dayIndex][stopIndex] = result[bestSwap.day][bestSwap.stop]
                    result[bestSwap.day][bestSwap.stop] = closedPlace
                }
            }
        }
        return result
    }

    private func isClosed(_ place: TravelPlace, on date: Date, timeZone: TimeZone) -> Bool {
        if case .normallyClosed = policy.openingState(for: place, on: date, timeZone: timeZone) { return true }
        return false
    }

    private func minimumDistance(from place: TravelPlace, to seeds: [TravelPlace]) -> Double {
        seeds.map { distance(from: place.coordinate, to: $0.coordinate) }.min() ?? 0
    }

    private func assignmentCost(_ place: TravelPlace, group: [TravelPlace]) -> Double {
        let spatial = distance(from: place.coordinate, to: centroid(of: group))
        let duplicateTimeWindowPenalty: Double
        if place.interest == .night, group.contains(where: { $0.interest == .night }) {
            duplicateTimeWindowPenalty = 20_000
        } else if place.interest == .food, group.contains(where: { $0.interest == .food }) {
            duplicateTimeWindowPenalty = 12_000
        } else {
            duplicateTimeWindowPenalty = 0
        }
        return spatial + duplicateTimeWindowPenalty
    }

    private func specialPriority(_ place: TravelPlace) -> Int {
        switch place.interest {
        case .night: 2
        case .food: 1
        default: 0
        }
    }

    private func centroid(of places: [TravelPlace]) -> Coordinate {
        guard !places.isEmpty else { return Coordinate(latitude: 0, longitude: 0) }
        let latitude = places.reduce(0) { $0 + $1.coordinate.latitude } / Double(places.count)
        let longitude = places.reduce(0) { $0 + $1.coordinate.longitude } / Double(places.count)
        return Coordinate(latitude: latitude, longitude: longitude)
    }
}
