import Foundation

/// Read-only adapters for the TourMind flight skill and RouteAnyDay public REST API.
/// Neither adapter needs a login, an offer token or a passenger identity.
nonisolated struct TravelSearchHTTP: Sendable {
    typealias Send = @Sendable (URLRequest) async throws -> Data
    let send: Send

    init(send: @escaping Send = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode,
              (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return data
    }) {
        self.send = send
    }

    func post(_ url: URL, _ body: [String: Any], timeout: TimeInterval = 14) async throws -> [String: Any] {
        try Task.checkCancellation()
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpShouldHandleCookies = false
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await send(request)
        try Task.checkCancellation()
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    static func routeLink(_ raw: Any?) -> URL? {
        guard let text = raw as? String, let url = URL(string: text),
              url.scheme == "https", url.host == "routeanyday.com", url.port == nil,
              url.user == nil, url.password == nil, url.path.hasPrefix("/go/") else { return nil }
        return url
    }

    static func timestamp(_ raw: Any?) -> Date? {
        guard let text = raw as? String else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text))
            ?? (try? Date.ISO8601FormatStyle().parse(text))
    }

    static func decimalPrice(_ value: Any?) -> Decimal? {
        guard let value,
              String(describing: value).range(of: #"^\d{1,8}(\.\d{1,6})?$"#, options: .regularExpression) != nil,
              let amount = Decimal(string: String(describing: value), locale: Locale(identifier: "en_US_POSIX")),
              amount > 0 else { return nil }
        return amount
    }
}

struct LiveFlightSearch: Sendable {
    enum Source: Sendable {
        case tourMind, routeAnyDay

        var provider: TravelProvider { self == .tourMind ? .tourMind : .routeAnyDay }
    }

    nonisolated struct City: Sendable {
        let name: String
        let code: String
        let airports: [String: String]
        let zone: TimeZone

        func matches(_ airport: String) -> Bool {
            airports.isEmpty ? airport == code : airports.keys.contains(airport)
        }

        func label(_ airport: String) -> String {
            let airportName = airports[airport] ?? ""
            return (airportName.hasPrefix(name) ? airportName : name + airportName) + " " + airport
        }
    }

    nonisolated struct Party: Sendable {
        let adults: Int
        let children: Int
        let infants: Int
        var count: Int { adults + children + infants }
        var json: [String: Int] { ["adults": adults, "children": children, "infants": infants] }

        func matches(_ data: [String: Any]) -> Bool {
            data["adults"] as? Int == adults && (data["children"] as? Int ?? 0) == children
                && (data["infants"] as? Int ?? 0) == infants
        }
    }

    nonisolated struct Leg: Sendable {
        let origin: City
        let destination: City
        let day: String
        let direction: TransportDirection
        let party: Party
    }

    nonisolated private struct Fare: Sendable {
        let number: String
        let from: String
        let to: String
        let depart: Date
        let arrive: Date
        let amount: Decimal
        var perAdult = false
        var link: URL?
        var observed = Date.now
        var cached = false
    }

    var http = TravelSearchHTTP()

    func search(
        _ source: Source, origin: String, destination: String, logistics: TripLogistics,
        accessPoints: [AccessPoint] = []
    ) async throws -> PricingEnrichmentResult<[TransportOption]> {
        guard let start = logistics.startDate else { throw FliggyFlightDirectError.missingDates }
        let ages = logistics.effectiveChildrenAges
        let party = Party(
            adults: logistics.effectiveAdults + ages.filter { $0 >= 12 }.count,
            children: ages.filter { (2...11).contains($0) }.count,
            infants: ages.filter { $0 < 2 }.count
        )
        guard party.infants <= party.adults, party.count <= 9,
              party.count == logistics.effectiveTotalTravelers else { throw URLError(.unsupportedURL) }
        async let from = resolve(origin)
        async let to = resolve(destination)
        let (a, b) = try await (from, to)
        guard a.code != b.code else { throw FliggyFlightDirectError.airportCodeUnavailable(destination) }
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = .current
        day.dateFormat = "yyyy-MM-dd"
        var legs = [Leg(origin: a, destination: b, day: day.string(from: start), direction: .outbound, party: party)]
        if let end = logistics.endDate, end >= start {
            legs.append(Leg(origin: b, destination: a, day: day.string(from: end), direction: .returnTrip, party: party))
        }
        var options: [TransportOption] = []
        var issues: [PricingProviderIssue] = []
        var allCached = true
        await withTaskGroup(of: (Leg, [Fare]?).self) { group in
            for leg in legs {
                group.addTask { (leg, try? await fares(source, leg: leg)) }
            }
            for await (leg, fares) in group {
                guard let fares, !fares.isEmpty else {
                    let route = "\(leg.origin.name)到\(leg.destination.name)"
                    issues.append(PricingProviderIssue(
                        provider: source.provider.title,
                        status: fares == nil ? "failed" : "empty",
                        detail: fares == nil ? "\(route)查询未完成" : "\(source.provider.title) 暂无\(route)的可核实直飞报价"
                    ))
                    continue
                }
                allCached = allCached && fares.allSatisfy(\.cached)
                var seen: Set<String> = []
                let unique = fares.sorted {
                    $0.perAdult == $1.perAdult ? $0.amount < $1.amount : !$0.perAdult
                }.filter { seen.insert("\($0.number)-\($0.depart)").inserted }
                options += unique.prefix(12).map { option($0, leg: leg, source: source, accessPoints: accessPoints) }
            }
        }
        try Task.checkCancellation()
        return PricingEnrichmentResult(
            value: options, receivedCount: options.count,
            capturedAt: options.flatMap(\.quotes).compactMap(\.capturedAt).max() ?? .now,
            isCached: !options.isEmpty && allCached, issues: issues
        )
    }

    private func option(_ fare: Fare, leg: Leg, source: Source, accessPoints: [AccessPoint]) -> TransportOption {
        let money = NSDecimalNumber(decimal: fare.amount)
        let rounded = Int(money.doubleValue.rounded())
        let scope = fare.perAdult ? "每位成人参考价" : "\(leg.party.count)人单程总价"
        let text = "¥" + money.stringValue + (fare.perAdult ? "/人" : " · 共\(leg.party.count)人")
        let destination = leg.destination.label(fare.to)
        let arrival = leg.direction == .outbound ? accessPoints.first { point in
            point.kind == .airport && (point.name.contains(fare.to) ||
                (leg.destination.airports[fare.to].map { !$0.isEmpty && point.name.contains($0) } ?? false))
        } : nil
        let quote = ProviderQuote(
            provider: source.provider, amountCNY: rounded, unit: fare.perAdult ? .perPerson : .total,
            kind: fare.perAdult || fare.cached ? .indicative : .live, capturedAt: fare.observed,
            bookingURL: fare.link, note: "\(scope) · 经济舱直飞 · \(leg.day) · 以预订页复核为准",
            displayPriceText: text, totalAmountCNY: fare.perAdult ? nil : rounded
        )
        return TransportOption(
            mode: .flight, title: "\(fare.number) · \(leg.origin.name) → \(leg.destination.name)",
            originName: leg.origin.label(fare.from), destinationName: destination, direction: leg.direction,
            durationMinutes: Int(fare.arrive.timeIntervalSince(fare.depart) / 60),
            departureTime: fare.depart, arrivalTime: fare.arrive, arrivalAccessPoint: arrival,
            quotes: [quote], recommendationReasons: ["直飞", scope]
        )
    }

    /// The city code is a lookup hint, never a source of inventory. Validate the actual airport
    /// on both ends so a nearby-city suggestion cannot silently change the itinerary.
    private func resolve(_ raw: String) async throws -> City {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"(市|特别行政区)$"#, with: "", options: .regularExpression)
        let codeHint = FliggyFlightDirectClient.exactCityCode(name)
        let zone = DomesticGuideKnowledgeStore.timeZone(for: name, country: codeHint == nil ? nil : "中国")
        let multi: [String: (String, [String: String])] = [
            "上海": ("SHA", ["SHA": "虹桥国际机场", "PVG": "浦东国际机场"]),
            "北京": ("BJS", ["PEK": "首都国际机场", "PKX": "大兴国际机场"]),
            "成都": ("CTU", ["CTU": "双流国际机场", "TFU": "天府国际机场"]),
            "东京": ("TYO", ["HND": "羽田机场", "NRT": "成田国际机场"]),
            "大阪": ("OSA", ["KIX": "关西国际机场", "ITM": "伊丹机场"]),
            "首尔": ("SEL", ["ICN": "仁川国际机场", "GMP": "金浦国际机场"]),
            "曼谷": ("BKK", ["BKK": "素万那普机场", "DMK": "廊曼机场"]),
            "台北": ("TPE", ["TPE": "桃园国际机场", "TSA": "松山机场"]),
            "西安": ("SIA", ["XIY": "咸阳国际机场"]),
            "苏州": ("WUX", ["WUX": "（无锡硕放机场）"])
        ]
        if let (code, airports) = multi[name] {
            return City(name: name, code: code, airports: airports, zone: zone)
        }
        if let code = codeHint {
            return City(name: name, code: code, airports: [:], zone: zone)
        }
        return try await lookup(name, zone: zone)
    }

    @concurrent
    private func lookup(_ name: String, zone: TimeZone) async throws -> City {
        let json = try await http.post(
            URL(string: "https://airxapi.hlzinterface.cn/skill/flight/v1/search_airports")!,
            ["keyword": name], timeout: 5
        )
        guard json["code"] as? Int == 0, let data = json["data"] as? [String: Any],
              let cities = data["list"] as? [[String: Any]],
              let match = cities.first(where: {
                  ($0["city_cn"] as? String == name || ($0["city_en"] as? String)?.uppercased() == name.uppercased())
                      && $0["match_city"] as? Bool == true
              }),
              let code = match["city_code"] as? String, code.count == 3,
              let airports = match["airports"] as? [[String: Any]] else {
            throw FliggyFlightDirectError.airportCodeUnavailable(name)
        }
        var labels: [String: String] = [:]
        for airport in airports {
            if let code = airport["airport_code"] as? String, code.count == 3 {
                labels[code] = airport["airport_cn"] as? String ?? ""
            }
        }
        return City(name: name, code: code, airports: labels, zone: zone)
    }

    @concurrent
    private func fares(_ source: Source, leg: Leg) async throws -> [Fare] {
        let origin = leg.origin.code
        let destination = leg.destination.code
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.calendar = Calendar(identifier: .gregorian)
        clock.dateFormat = "yyyy-MM-dd HH:mm"
        clock.isLenient = false
        func parse(_ raw: Any?, zone: TimeZone) -> Date? {
            guard let value = raw as? String else { return nil }
            if let iso = TravelSearchHTTP.timestamp(value) { return iso }
            clock.timeZone = zone
            return clock.date(from: String(value.prefix(16)).replacingOccurrences(of: "T", with: " "))
        }
        func checked(
            number: String, from: Any?, to: Any?, departure: Any?, arrival: Any?, price: Any?,
            duration: Int?
        ) -> Fare? {
            let flight = number.uppercased().replacingOccurrences(of: " ", with: "")
            guard flight.range(of: #"^(?=[A-Z0-9]*[A-Z])[A-Z0-9]{2}\d{1,4}$"#, options: .regularExpression) != nil,
                  let from = from as? String, leg.origin.matches(from),
                  let to = to as? String, leg.destination.matches(to),
                  (departure as? String)?.hasPrefix(leg.day) == true,
                  let depart = parse(departure, zone: leg.origin.zone),
                  let arrive = parse(arrival, zone: leg.destination.zone),
                  let amount = TravelSearchHTTP.decimalPrice(price), amount >= 1 else { return nil }
            let minutes = Int(arrive.timeIntervalSince(depart) / 60)
            guard (15...1440).contains(minutes) else { return nil }
            if let duration, !(15...1440).contains(duration) || abs(minutes - duration) > 10 { return nil }
            return Fare(number: flight, from: from, to: to, depart: depart, arrive: arrive, amount: amount)
        }

        switch source {
        case .tourMind:
            var request: [String: Any] = leg.party.json
            request["trip_type"] = "one_way"
            request["flight_type"] = "direct"
            request["cabin_class"] = "Y"
            request["legs"] = [["departure": origin, "arrival": destination, "departure_date": leg.day]]
            let json = try await http.post(
                URL(string: "https://airxapi.hlzinterface.cn/skill/flight/v1/search_flights")!, request
            )
            guard json["code"] as? Int == 0, let data = json["data"] as? [String: Any],
                  let offers = data["offers"] as? [[String: Any]] else { throw URLError(.cannotParseResponse) }
            return offers.compactMap { offer in
                guard offer["currency"] as? String == "CNY", leg.party.matches(offer),
                      let segments = offer["segments"] as? [[String: Any]], segments.count == 1,
                      let segment = segments.first, segment["cabin_class"] as? String == "Y",
                      let airline = segment["airline"] as? String, let flight = segment["flight_no"] as? String,
                      (segment["available_seats"] as? Int ?? 9) >= leg.party.adults + leg.party.children else { return nil }
                return checked(
                    number: flight.hasPrefix(airline) ? flight : airline + flight,
                    from: segment["departure_airport"], to: segment["arrival_airport"],
                    departure: segment["departure_time"], arrival: segment["arrival_time"],
                    price: offer["total_price"], duration: segment["duration_minutes"] as? Int
                )
            }
        case .routeAnyDay:
            let json = try await http.post(URL(string: "https://routeanyday.com/v1/flights/search")!, [
                "origin": origin, "destination": destination, "departure_date": leg.day,
                "passengers": leg.party.json, "currency": "CNY", "max_stops": 0, "cabin": "economy", "limit": 20
            ])
            guard json["vertical"] as? String == "flight", let items = json["results"] as? [[String: Any]]
            else { throw URLError(.cannotParseResponse) }
            let freshness = json["freshness"] as? [String: Any]
            return items.compactMap { item in
                guard item["departure_date"] as? String == leg.day,
                      let price = item["price"] as? [String: Any], price["currency"] as? String == "CNY",
                      let passengers = item["passengers"] as? [String: Any],
                      let scope = item["price_scope"] as? String,
                      (scope == "party" && leg.party.matches(passengers))
                        || (scope == "per_adult" && leg.party.count == leg.party.adults && passengers["adults"] as? Int == 1),
                      let segments = item["legs"] as? [[String: Any]], segments.count == 1,
                      let segment = segments.first, let number = segment["flight_number"] as? String,
                      var fare = checked(
                        number: number, from: segment["from"], to: segment["to"],
                        departure: segment["departure"], arrival: segment["arrival"],
                        price: price["amount"], duration: segment["duration_minutes"] as? Int
                      ) else { return nil }
                fare.link = TravelSearchHTTP.routeLink(item["booking_url"])
                fare.perAdult = scope == "per_adult"
                fare.cached = freshness?["cached"] as? Bool == true
                if let observed = TravelSearchHTTP.timestamp(item["observed_at"] ?? freshness?["observed_at"]) {
                    fare.observed = observed
                } else if fare.cached { return nil }
                return fare
            }
        }
    }
}
