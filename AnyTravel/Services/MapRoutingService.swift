import Foundation
import MapKit
import Polyline

/// Road-only fallback. The FOSSGIS public instance is rate-limited and does not
/// supply reliable public-transport schedules. No stops, names or identities sent.
actor OpenStreetRouteClient {
    static let shared = OpenStreetRouteClient()
    private var earliestRequest = ContinuousClock.now
    private let session: URLSession
    private let endpoint: URL

    init(session: URLSession = .shared, endpoint: URL = URL(string: "https://valhalla1.openstreetmap.de/route")!) {
        self.session = session
        self.endpoint = endpoint
    }

    nonisolated struct Path: Sendable {
        let coordinates: [CLLocationCoordinate2D]
        let distance: Double
        let seconds: Double
    }

    func fetch(from start: Coordinate, to end: Coordinate, mode: TravelMode) async throws -> Path {
        guard mode != .transit, start.latitude != end.latitude || start.longitude != end.longitude else { throw PlanningError.routeUnavailable }
        // Recheck after suspension. Another request may have acquired the slot.
        while earliestRequest > .now {
            try await ContinuousClock().sleep(until: earliestRequest)
        }
        try Task.checkCancellation()
        earliestRequest = .now.advanced(by: .milliseconds(1100))
        let body: [String: Any] = [
            "locations": [start, end].map { ["lat": $0.latitude, "lon": $0.longitude] },
            "costing": mode == .walking ? "pedestrian" : "auto",
            "directions_type": "none", "units": "kilometers", "shape_format": "polyline6"
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "json", value: String(decoding: data, as: UTF8.self))]
        guard let url = components?.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 9)
        request.httpShouldHandleCookies = false
        request.setValue("AnyTravel-iOS/0.8.3 (+https://github.com/Rseam-07/AnyTravel)", forHTTPHeaderField: "User-Agent")
        let (payload, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try Self.decode(payload, from: start, to: end)
    }

    nonisolated static func decode(_ payload: Data, from start: Coordinate, to end: Coordinate) throws -> Path {
        guard payload.count <= 2_097_152,
              let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let trip = object["trip"] as? [String: Any], trip["status"] as? Int == 0,
              trip["units"] as? String == "kilometers",
              let legs = trip["legs"] as? [[String: Any]], legs.count == 1,
              let leg = legs.first, let summary = leg["summary"] as? [String: Any],
              let km = summary["length"] as? Double, km > 0, km < 1_000,
              let seconds = summary["time"] as? Double, seconds > 0, seconds < 172_800,
              let line = leg["shape"] as? String, line.utf8.allSatisfy({ (63...126).contains($0) }),
              let last = line.utf8.last, last < 95,
              let coordinates: [CLLocationCoordinate2D] = decodePolyline(line, precision: 1e6),
              coordinates.count >= 2, coordinates.allSatisfy(CLLocationCoordinate2DIsValid),
              let first = coordinates.first, let final = coordinates.last else { throw URLError(.cannotParseResponse) }
        func distance(_ a: CLLocationCoordinate2D, _ b: Coordinate) -> Double {
            CLLocation(latitude: a.latitude, longitude: a.longitude)
                .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
        }
        // A route snapped to an unrelated road (e.g. across a river) must not be
        // presented as a connection between the two places.
        let snapLimit = min(350, max(60, km * 150))
        guard distance(first, start) <= snapLimit, distance(final, end) <= snapLimit,
              distance(first, end) < km * 1_100 + snapLimit else { throw URLError(.badServerResponse) }
        return Path(coordinates: coordinates, distance: km * 1000, seconds: seconds)
    }
}

struct MapRoutingService {
    var openRoads = OpenStreetRouteClient.shared

    func route(
        from source: TravelPlace, to destination: TravelPlace,
        mode: TravelMode, departure: Date?, arriveBy: Date? = nil
    ) async throws -> MappedRoute {
        try Task.checkCancellation()
        let request = MKDirections.Request()
        request.source = Self.mapItem(source)
        request.destination = Self.mapItem(destination)
        request.transportType = mode.mapKitType
        request.requestsAlternateRoutes = false
        if mode != .walking {
            if let arriveBy, arriveBy > .now {
                request.arrivalDate = arriveBy
            } else if let departure, departure > .now {
                request.departureDate = departure
            }
        }
        let directions = MKDirections(request: request)
        if let response = try? await directions.calculate(),
           let route = response.routes.first(where: {
               $0.expectedTravelTime > 0 && $0.distance > 0 && $0.polyline.pointCount >= 2
                   && $0.transportType.contains(mode.mapKitType)
           }) {
            try Task.checkCancellation()
            return MappedRoute(
                polyline: route.polyline, distance: route.distance, expectedTravelTime: route.expectedTravelTime,
                source: .appleMaps, queriedAt: .now, departure: request.departureDate
            )
        }
        try Task.checkCancellation()
        if mode == .transit {
            // Some cities expose only a transit ETA in MapKit. Never draw it as a path.
            let eta = try await MKDirections(request: request).calculateETA()
            try Task.checkCancellation()
            guard eta.expectedTravelTime > 0, eta.transportType.contains(.transit) else {
                throw PlanningError.routeUnavailable
            }
            return MappedRoute(
                polyline: nil, distance: eta.distance, expectedTravelTime: eta.expectedTravelTime,
                source: .mapETA, queriedAt: .now, departure: eta.expectedDepartureDate
            )
        }
        let path = try await openRoads.fetch(from: source.coordinate, to: destination.coordinate, mode: mode)
        try Task.checkCancellation()
        let line = MKPolyline(coordinates: path.coordinates, count: path.coordinates.count)
        return MappedRoute(
            polyline: line, distance: path.distance, expectedTravelTime: path.seconds,
            source: .openStreetMap, queriedAt: .now, departure: nil
        )
    }

    static func mapItem(_ place: TravelPlace) -> MKMapItem {
        let coordinate = place.coordinate.clLocationCoordinate
        let item: MKMapItem
        if #available(iOS 26.0, *) {
            item = MKMapItem(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil
            )
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        item.name = place.name
        return item
    }
}
