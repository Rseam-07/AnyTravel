import CoreLocation
import Foundation
import MapKit

@MainActor
struct MapSearchService {
    typealias PlaceLookup = @MainActor (String, DestinationResolution, TripInterest) async throws -> [TravelPlace]
    private let amapClient: AMapPlaceClient
    private let guideKnowledge: DomesticGuideKnowledgeStore
    private let placeLookup: PlaceLookup?

    init(
        amapClient: AMapPlaceClient = AMapPlaceClient(),
        guideKnowledge: DomesticGuideKnowledgeStore = .shared,
        placeLookup: PlaceLookup? = nil
    ) {
        self.amapClient = amapClient
        self.guideKnowledge = guideKnowledge
        self.placeLookup = placeLookup
    }

    func resolveDestination(_ query: String) async throws -> DestinationResolution {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw PlanningError.emptyDestination }
        try Task.checkCancellation()
        // Only use the guide to disambiguate the city. No bundled stops enter a search.
        let hint = guideKnowledge.resolveDestination(trimmed)
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.resultTypes = .address
        if let hint { request.region = hint.region }
        async let verification = independentlyLocate(trimmed, hint: hint)
        let response = try? await MKLocalSearch(request: request).start()
        let anchor = await verification
        try Task.checkCancellation()
        let expectedZone = DomesticGuideKnowledgeStore.timeZone(for: trimmed, country: nil)
        let item = response?.mapItems.first(where: { item in
            if let anchor {
                return distance(
                    from: CLLocation(latitude: anchor.latitude, longitude: anchor.longitude),
                    to: Coordinate(item.anyTravelCoordinate)
                ) <= 45_000
            }
            // The first fuzzy result for a city may be in a different country.
            let city = canonicalName(trimmed)
            let name = canonicalName((item.name ?? "") + item.anyTravelAddress)
            return !city.isEmpty && name.contains(city)
                && (expectedZone == .current || item.timeZone == nil || item.timeZone == expectedZone)
        })
        if let item, let response {
            let coordinate = item.anyTravelCoordinate
            return DestinationResolution(
                title: hint?.title ?? trimmed, coordinate: Coordinate(coordinate),
                region: normalizedCityRegion(proposed: response.boundingRegion, around: coordinate),
                timeZone: item.timeZone ?? hint?.timeZone ?? expectedZone
            )
        }
        if let hint { return hint }
        guard let anchor else { throw PlanningError.destinationNotFound }
        let zone = await Self.timeZone(at: anchor) ?? expectedZone
        return DestinationResolution(
            title: trimmed, coordinate: anchor,
            region: MKCoordinateRegion(center: anchor.clLocationCoordinate, latitudinalMeters: 28_000, longitudinalMeters: 28_000),
            timeZone: zone
        )
    }

    @concurrent
    private static func timeZone(at coordinate: Coordinate) async -> TimeZone? {
        if #available(iOS 26.0, *) {
            let request = MKReverseGeocodingRequest(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            )
            return try? await request?.mapItems.first?.timeZone
        }
        return nil
    }

    private func independentlyLocate(_ name: String, hint: DestinationResolution?) async -> Coordinate? {
        if let hint { return hint.coordinate }
        return try? await amapClient.geocode(name)
    }

    func discoverPlaces(
        around destination: DestinationResolution, draft: TripDraft,
        requested: [String] = []
    ) async throws -> [TravelPlace] {
        let target = min(max(draft.dayCount, 1) * draft.pace.stopsPerDay, 20)
        let candidates = try await discoverAttractionCandidates(
            around: destination, draft: draft, limit: 60, requested: requested
        )
        var selected = candidates.filter { $0.planningPriority == .primary }
        let preferred = TripInterest.allCases.filter(draft.interests.contains)
        let buckets = Dictionary(grouping: candidates.filter { $0.planningPriority != .primary }, by: \.interest)
        for index in 0..<target {
            for interest in preferred where selected.count < target {
                if let bucket = buckets[interest], bucket.indices.contains(index) {
                    selected.append(bucket[index])
                }
            }
        }
        var seen = Set(selected.map(\.id))
        for place in candidates where selected.count < target && seen.insert(place.id).inserted {
            selected.append(place)
        }
        return selected
    }

    private struct Query: Sendable {
        let text: String
        let interest: TripInterest
        var explicit = false
    }

    private func terms(for interest: TripInterest) -> (String, [MKPointOfInterestCategory]) {
        switch interest {
        case .culture: ("博物馆", [.museum, .theater])
        case .gardens: ("景点", [.park, .museum])
        case .nature: ("公园", [.park, .nationalPark, .beach])
        case .family: ("动物园", [.zoo, .aquarium, .amusementPark])
        case .food: ("餐馆", [.restaurant])
        case .night: ("夜市", [.nightlife, .theater])
        }
    }

    func discoverAttractionCandidates(
        around destination: DestinationResolution, draft: TripDraft,
        limit: Int = 60, requested: [String] = []
    ) async throws -> [TravelPlace] {
        let active = TripInterest.allCases.filter(draft.interests.contains)
        var queries = requested.prefix(10).map { Query(text: $0, interest: .culture, explicit: true) }
        var seen = Set(queries.map(\.text))
        for interest in active + [.gardens, .culture, .nature] {
            let term = terms(for: interest).0
            if seen.insert(term).inserted { queries.append(Query(text: term, interest: interest)) }
        }
        var candidates: [TravelPlace] = []
        var lookedUpArea = false
        let target = min(max(draft.dayCount, 1) * draft.pace.stopsPerDay, 20)
        // Keep explicit names and selected interests ahead of generic discovery.
        // At most three MapKit searches at once. Network fallbacks run only for gaps.
        for start in stride(from: 0, to: queries.count, by: 3) {
            try Task.checkCancellation()
            if start >= requested.count + active.count && candidates.count >= target { break }
            let batch = Array(queries[start..<min(start + 3, queries.count)])
            let batches = await withTaskGroup(of: (Int, [TravelPlace]).self) { group in
                for (index, query) in batch.enumerated() {
                    group.addTask { (index, (try? await localResults(query, around: destination)) ?? []) }
                }
                var replies: [Int: [TravelPlace]] = [:]
                for await (index, places) in group { replies[index] = places }
                return replies
            }
            try Task.checkCancellation()
            var gaps: [Query] = []
            for (index, query) in batch.enumerated() {
                let matches = matching(batches[index] ?? [], query: query)
                if matches.isEmpty { gaps.append(query) }
                for place in matches { mergeCandidate(place, into: &candidates) }
            }
            if placeLookup == nil {
                if !lookedUpArea && candidates.count < target {
                    lookedUpArea = true
                    let nearby = (try? await nearbyLandmarks(around: destination)) ?? []
                    for item in nearby {
                        var place = item
                        if requested.contains(where: { canonicalName($0) == canonicalName(place.name) }) {
                            place.planningPriority = .primary
                        }
                        mergeCandidate(place, into: &candidates)
                    }
                }
                for query in gaps where query.explicit || candidates.count < target {
                    if query.explicit && candidates.contains(where: {
                        $0.planningPriority == .primary && canonicalName($0.name) == canonicalName(query.text)
                    }) { continue }
                    try Task.checkCancellation()
                    let other = await companionResults(query, around: destination)
                    for place in matching(other, query: query) {
                        mergeCandidate(place, into: &candidates)
                    }
                }
            }
        }
        try Task.checkCancellation()
        let center = CLLocation(latitude: destination.coordinate.latitude, longitude: destination.coordinate.longitude)
        // Online providers may be unreachable or have no catalogue for a city
        // (for example outside mainland China). Use the bundled snapshot only
        // when online results are below the plan's needs, and keep its source
        // label so the UI never presents it as a live lookup.
        if placeLookup == nil, candidates.count < target {
            let fallback = guideKnowledge.places(for: destination.title).filter {
                distance(from: center, to: $0.coordinate) <= 45_000
            }
            for place in fallback where candidates.count < target {
                var candidate = place
                if requested.contains(where: { canonicalName($0) == canonicalName(place.name) }) {
                    candidate.planningPriority = .primary
                }
                mergeCandidate(candidate, into: &candidates)
            }
        }
        var ranked = candidates.sorted {
            if ($0.planningPriority == .primary) != ($1.planningPriority == .primary) { return $0.planningPriority == .primary }
            let lhs = ($0.popularity?.score ?? 0) + (active.contains($0.interest) ? 25 : 0)
            let rhs = ($1.popularity?.score ?? 0) + (active.contains($1.interest) ? 25 : 0)
            if lhs != rhs { return lhs > rhs }
            return distance(from: center, to: $0.coordinate) < distance(from: center, to: $1.coordinate)
        }
        for index in ranked.indices {
            ranked[index].popularity?.rank = index + 1
        }
        guard ranked.count >= 2 || ranked.first?.planningPriority == .primary else {
            throw PlanningError.placesNotFound
        }
        return Array(ranked.prefix(min(max(limit, 1), 80)))
    }

    private func matching(_ places: [TravelPlace], query: Query) -> [TravelPlace] {
        guard query.explicit else { return places }
        let key = canonicalName(query.text)
        let matches = places.filter { canonicalName($0.name).contains(key) }
        let exact = matches.filter { canonicalName($0.name) == key }
        guard var match = exact.first ?? (matches.count == 1 ? matches.first : nil) else { return [] }
        match.planningPriority = .primary
        return [match]
    }

    private func localResults(_ query: Query, around destination: DestinationResolution) async throws -> [TravelPlace] {
        if let placeLookup { return try await placeLookup(query.text, destination, query.interest) }
        try Task.checkCancellation()
        let center = CLLocation(latitude: destination.coordinate.latitude, longitude: destination.coordinate.longitude)
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query.explicit ? "\(destination.title) \(query.text)" : query.text
        if #available(iOS 18.0, *), !query.explicit { request.regionPriority = .required }
        request.region = destination.region
        request.resultTypes = .pointOfInterest
        let response = try? await MKLocalSearch(request: request).start()
        let filters = terms(for: query.interest).1
        var items = (response?.mapItems ?? []).filter { item in
            if query.explicit { return true }
            if let category = item.pointOfInterestCategory, query.interest != .gardens {
                return filters.contains(category)
            }
            return item.name?.contains(query.text) == true
        }
        if !query.explicit && items.count < 5 {
            try Task.checkCancellation()
            let nearby = MKLocalPointsOfInterestRequest(center: center.coordinate, radius: 12_000)
            nearby.pointOfInterestFilter = MKPointOfInterestFilter(including: terms(for: query.interest).1)
            let result = try? await MKLocalSearch(request: nearby).start()
            items += result?.mapItems ?? []
        }
        try Task.checkCancellation()
        return items.prefix(25).enumerated().compactMap { index, item in
            guard let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty,
                  query.explicit || isLikelyAttraction(name, interest: query.interest) else { return nil }
            let coordinate = Coordinate(item.anyTravelCoordinate)
            let meters = distance(from: center, to: coordinate)
            guard meters < (query.explicit ? 65_000 : 35_000) else { return nil }
            return TravelPlace(
                name: name, address: item.anyTravelAddress, coordinate: coordinate, interest: query.interest,
                source: "Apple Maps", retrievedAt: .now,
                popularity: AttractionPopularity(
                    score: 100 - Double(index) * 2 - meters / 1_800,
                    evidence: ["Apple Maps · \(query.text)"]
                )
            )
        }
    }

    // A single bounded geosearch can supply named landmarks when local category
    // search is sparse. Coordinates are article locations, not verified entrances.
    private func nearbyLandmarks(around destination: DestinationResolution) async throws -> [TravelPlace] {
        let center = destination.coordinate
        var components = URLComponents(string: "https://zh.wikipedia.org/w/api.php")!
        components.queryItems = [
            .init(name: "action", value: "query"), .init(name: "list", value: "geosearch"),
            .init(name: "gscoord", value: "\(center.latitude)|\(center.longitude)"),
            .init(name: "gsradius", value: "10000"), .init(name: "gslimit", value: "100"),
            .init(name: "format", value: "json")
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 4)
        request.setValue("AnyTravel-iOS/0.8.3 (+https://github.com/Rseam-07/AnyTravel)", forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        struct Result: Decodable {
            struct Places: Decodable {
                struct Item: Decodable {
                    let title: String
                    let lat: Double
                    let lon: Double
                }
                let geosearch: [Item]
            }
            let query: Places
        }
        let location = CLLocation(latitude: center.latitude, longitude: center.longitude)
        return try JSONDecoder().decode(Result.self, from: data).query.geosearch.compactMap { item in
            let title = item.title.components(separatedBy: " (").first ?? item.title
            let name = title.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? title
            let interest: TripInterest
            if name.range(of: #"(博物馆|美术馆|纪念馆|科技馆|纪念堂|美术中心|文学馆|展览馆)$"#, options: .regularExpression) != nil {
                interest = .culture
            } else if name.range(of: #"(公园|风景区|植物园|生态园|花园|森林公园|海滩|海滨浴场|海水浴场)$"#, options: .regularExpression) != nil {
                interest = .nature
            } else if name.range(of: #"(动物园|水族馆|游乐园|海洋馆|乐园)$"#, options: .regularExpression) != nil {
                interest = .family
            } else if name.range(of: #"(祠|城堡|寺|神社|教堂|学宫|古城|古镇|故居|古街|步行街|古塔|清真寺|书院|园林|城墙|宫殿)$"#, options: .regularExpression) != nil {
                interest = .gardens
            } else { return nil }
            let coordinate = Coordinate(latitude: item.lat, longitude: item.lon)
            let meters = distance(from: location, to: coordinate)
            guard meters <= 10_000 else { return nil }
            return TravelPlace(
                name: name, address: "\(destination.title) · 地标位置，入口请复核", coordinate: coordinate,
                interest: interest, source: "Wikipedia · 地理搜索", retrievedAt: .now,
                popularity: AttractionPopularity(score: 74 - meters / 700, evidence: ["Wikipedia · 附近地标"])
            )
        }
    }

    private func companionResults(_ query: Query, around destination: DestinationResolution) async -> [TravelPlace] {
        guard amapClient.isConfigured, !Task.isCancelled else { return [] }
        let center = CLLocation(latitude: destination.coordinate.latitude, longitude: destination.coordinate.longitude)
        let results = (try? await amapClient.search(
            keywords: query.text, city: destination.title, interest: query.interest, limit: 16
        )) ?? []
        var output: [TravelPlace] = []
        for (index, original) in results.enumerated() {
            let meters = distance(from: center, to: original.coordinate)
            guard meters < (query.explicit ? 65_000 : 35_000),
                  query.explicit || isLikelyAttraction(original.name, interest: query.interest) else { continue }
            var place = original
            let previous = original.popularity
            place.popularity = AttractionPopularity(
                score: 100 - Double(index) * 2 - meters / 1_800 + (previous?.rating ?? 0),
                rating: previous?.rating, evidence: (previous?.evidence ?? []) + [original.source]
            )
            output.append(place)
        }
        return output
    }

    func searchPlaces(
        matching query: String, around destination: DestinationResolution, interest: TripInterest
    ) async throws -> [TravelPlace] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let spec = Query(text: trimmed, interest: interest, explicit: true)
        var places = try await localResults(spec, around: destination)
        if placeLookup == nil && matching(places, query: spec).isEmpty {
            for item in await companionResults(spec, around: destination) {
                mergeCandidate(item, into: &places)
            }
        }
        try Task.checkCancellation()
        return Array(places.prefix(12))
    }

    private func normalizedCityRegion(
        proposed: MKCoordinateRegion,
        around coordinate: CLLocationCoordinate2D
    ) -> MKCoordinateRegion {
        let latitudeDelta = proposed.span.latitudeDelta
        let longitudeDelta = proposed.span.longitudeDelta
        let isUsefulCitySpan = latitudeDelta >= 0.04 && latitudeDelta <= 1.2
            && longitudeDelta >= 0.04 && longitudeDelta <= 1.2

        if isUsefulCitySpan {
            return proposed
        }

        return MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.24, longitudeDelta: 0.24)
        )
    }

    private func distance(from center: CLLocation, to coordinate: Coordinate) -> CLLocationDistance {
        center.distance(
            from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        )
    }

    private func mergeCandidate(_ candidate: TravelPlace, into candidates: inout [TravelPlace]) {
        let candidateName = canonicalName(candidate.name)
        let candidateLocation = CLLocation(
            latitude: candidate.coordinate.latitude,
            longitude: candidate.coordinate.longitude
        )
        let duplicateIndex = candidates.firstIndex { existing in
            let existingName = canonicalName(existing.name)
            let comparableName = existingName == candidateName
                || min(existingName.count, candidateName.count) >= 4
                    && (existingName.contains(candidateName) || candidateName.contains(existingName))
            guard comparableName else { return false }
            return candidateLocation.distance(
                from: CLLocation(
                    latitude: existing.coordinate.latitude,
                    longitude: existing.coordinate.longitude
                )
            ) < 500
        }
        guard let duplicateIndex else {
            candidates.append(candidate)
            return
        }

        let old = candidates[duplicateIndex]
        let oldPopularity = old.popularity ?? AttractionPopularity(score: 0)
        let newPopularity = candidate.popularity ?? AttractionPopularity(score: 0)
        let shouldUseCandidate = informationScore(candidate) > informationScore(old)
        var merged = shouldUseCandidate ? candidate : old
        let independent = old.source != candidate.source
        if old.planningPriority == .primary || candidate.planningPriority == .primary { merged.planningPriority = .primary }
        merged.popularity = AttractionPopularity(
            score: max(oldPopularity.score, newPopularity.score) + (independent ? 8 : 0),
            rating: max(oldPopularity.rating ?? 0, newPopularity.rating ?? 0).nonZero,
            evidence: Array((oldPopularity.evidence + newPopularity.evidence.filter { !oldPopularity.evidence.contains($0) }).prefix(3))
        )
        candidates[duplicateIndex] = merged
    }

    private func canonicalName(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private func informationScore(_ place: TravelPlace) -> Int {
        var score = min(place.address.count, 30)
        if place.openingHoursToday != nil { score += 20 }
        if place.openingHoursWeek != nil { score += 12 }
        if place.popularity?.rating != nil { score += 10 }
        if place.source.contains("高德") { score += 5 }
        return score
    }

    private func isLikelyAttraction(_ name: String, interest: TripInterest) -> Bool {
        if interest == .food { return true }
        let excluded = ["咨询窗口", "咨询处", "游客服务", "接待处", "售票", "事務所", "办公室", "旅行社", "停车场", "游客中心", "售票处", "洗手间", "酒店", "宾馆", "公寓", "公交站", "停车位", "服务处", "出入口", "派出所", "管理处", "幼儿园", "写字楼", "便利店", "卫生间"]
        return !excluded.contains(where: name.contains)
    }
}

private extension Double {
    var nonZero: Double? { self > 0 ? self : nil }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension MKMapItem {
    var anyTravelCoordinate: CLLocationCoordinate2D {
        if #available(iOS 26.0, *) {
            location.coordinate
        } else {
            placemark.coordinate
        }
    }

    var anyTravelAddress: String {
        if #available(iOS 26.0, *) {
            return address?.shortAddress ?? address?.fullAddress ?? "地址以地图详情为准"
        }

        return placemark.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? "地址以地图详情为准"
    }
}
