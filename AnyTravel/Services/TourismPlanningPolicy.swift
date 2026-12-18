import CoreLocation
import Foundation

/// Shared timing assumptions used by route ordering, the visible timeline and
/// pacing diagnostics. These are planning estimates, not claims about a venue's
/// actual opening hours.
struct TourismPlanningPolicy {
    struct OpeningWindow: Equatable, Sendable {
        let startMinute: Int
        let endMinute: Int
    }

    enum OpeningState: Equatable, Sendable {
        case unknown
        case open(OpeningWindow)
        case normallyClosed(String)
    }

    struct DayRhythm: Equatable, Sendable {
        let startMinute: Int
        let daytimeEndMinute: Int
        let nightEndMinute: Int
        let lunchStartMinute: Int
        let lunchDurationMinutes: Int
        let nightStartMinute: Int
        let transferBufferMinutes: Int
        let contingencyRatio: Double
    }

    struct KnownVenueSchedule: Equatable, Sendable {
        var weeklyHours: String
        var reservationRequired: Bool
    }

    func rhythm(for pace: TripPace) -> DayRhythm {
        switch pace {
        case .relaxed:
            DayRhythm(
                startMinute: 10 * 60,
                daytimeEndMinute: 17 * 60 + 30,
                nightEndMinute: 21 * 60,
                lunchStartMinute: 12 * 60,
                lunchDurationMinutes: 90,
                nightStartMinute: 18 * 60 + 30,
                transferBufferMinutes: 10,
                contingencyRatio: 0.20
            )
        case .balanced:
            DayRhythm(
                startMinute: 9 * 60 + 30,
                daytimeEndMinute: 18 * 60 + 30,
                nightEndMinute: 21 * 60 + 30,
                lunchStartMinute: 12 * 60,
                lunchDurationMinutes: 75,
                nightStartMinute: 18 * 60 + 30,
                transferBufferMinutes: 8,
                contingencyRatio: 0.15
            )
        case .full:
            DayRhythm(
                startMinute: 9 * 60,
                daytimeEndMinute: 20 * 60,
                nightEndMinute: 22 * 60,
                lunchStartMinute: 12 * 60 + 15,
                lunchDurationMinutes: 60,
                nightStartMinute: 18 * 60 + 30,
                transferBufferMinutes: 6,
                contingencyRatio: 0.10
            )
        }
    }

    func visitMinutes(for place: TravelPlace, pace: TripPace, logistics: TripLogistics? = nil) -> Int {
        let base: Int = switch place.interest {
        case .gardens: 105
        case .culture: 120
        case .food: 75
        case .nature: 120
        case .family: 150
        case .night: 100
        }
        let multiplier: Double = switch pace {
        case .relaxed: 1.12
        case .balanced: 1
        case .full: 0.86
        }
        let primaryMultiplier = place.planningPriority == .primary ? 1.28 : 1
        let partyMultiplier = partySlowdownMultiplier(for: logistics)
        return roundedToFive(Int((Double(base) * multiplier * primaryMultiplier * partyMultiplier).rounded()))
    }

    func partyExtraTransferBufferMinutes(for logistics: TripLogistics?) -> Int {
        guard let logistics else { return 0 }
        var extra = 0
        if !logistics.effectiveChildrenAges.isEmpty {
            extra += logistics.effectiveChildrenAges.contains(where: { $0 <= 6 }) ? 12 : 8
        }
        if logistics.effectiveSeniorTravelers > 0 {
            extra += 8
        }
        if let mobility = logistics.mobilityNeed, mobility != .none {
            extra += 8
        }
        return min(extra, 20)
    }

    private func partySlowdownMultiplier(for logistics: TripLogistics?) -> Double {
        guard let logistics else { return 1 }
        var factor = 1.0
        if !logistics.effectiveChildrenAges.isEmpty {
            factor += logistics.effectiveChildrenAges.contains(where: { $0 <= 6 }) ? 0.16 : 0.10
        }
        if logistics.effectiveSeniorTravelers > 0 {
            factor += 0.08
        }
        if let mobility = logistics.mobilityNeed, mobility != .none {
            factor += 0.08
        }
        return min(factor, 1.32)
    }

    func estimatedTravelMinutes(
        from source: Coordinate,
        to destination: Coordinate,
        mode: TravelMode
    ) -> Int {
        let kilometers = distanceMeters(from: source, to: destination) / 1_000
        let speedAndOverhead: (kilometersPerHour: Double, overhead: Double) = switch mode {
        case .walking: (4.5, 4)
        case .transit: (18, 12)
        case .driving: (27, 9)
        }
        let raw = kilometers / speedAndOverhead.kilometersPerHour * 60 + speedAndOverhead.overhead
        return min(max(roundedToFive(Int(raw.rounded())), 5), 120)
    }

    func estimatedTravelMinutes(for day: ItineraryDay, mode: TravelMode) -> Int {
        guard day.stops.count > 1 else { return 0 }
        return zip(day.stops, day.stops.dropFirst()).reduce(0) { total, pair in
            total + estimatedTravelMinutes(
                from: pair.0.coordinate,
                to: pair.1.coordinate,
                mode: mode
            )
        }
    }

    func estimatedDayMinutes(
        for day: ItineraryDay,
        pace: TripPace,
        mode: TravelMode,
        actualTravelMinutes: Int? = nil,
        logistics: TripLogistics? = nil
    ) -> Int {
        let visits = day.stops.reduce(0) { $0 + visitMinutes(for: $1, pace: pace, logistics: logistics) }
        let partyTransferExtra = max(day.stops.count - 1, 0) * partyExtraTransferBufferMinutes(for: logistics)
        let travel = (actualTravelMinutes ?? estimatedTravelMinutes(for: day, mode: mode)) + partyTransferExtra
        let meal = day.stops.contains(where: { $0.interest == .food })
            ? 0
            : rhythm(for: pace).lunchDurationMinutes
        let buffer = Int((Double(visits + travel) * rhythm(for: pace).contingencyRatio).rounded())
        return visits + travel + meal + buffer
    }

    func availableDayMinutes(
        for day: ItineraryDay,
        pace: TripPace,
        constraints: TourismDayConstraints = .none
    ) -> Int {
        let rhythm = rhythm(for: pace)
        let ordinaryEnd = day.stops.contains(where: { $0.interest == .night })
            ? rhythm.nightEndMinute
            : rhythm.daytimeEndMinute
        let start = max(rhythm.startMinute, constraints.earliestStartMinute ?? rhythm.startMinute)
        let end = min(ordinaryEnd, constraints.latestEndMinute ?? ordinaryEnd)
        return max(end - start, 0)
    }

    func distanceMeters(from source: Coordinate, to destination: Coordinate) -> Double {
        CLLocation(latitude: source.latitude, longitude: source.longitude).distance(
            from: CLLocation(latitude: destination.latitude, longitude: destination.longitude)
        )
    }

    func clock(_ minute: Int) -> String {
        let normalized = max(minute, 0)
        return String(format: "%02d:%02d", normalized / 60, normalized % 60)
    }

    func durationText(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "约\(minutes)分钟" }
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "约\(hours)小时" : "约\(hours)小时\(remainder)分钟"
    }

    func primaryOpeningWindow(
        for place: TravelPlace,
        on date: Date? = nil,
        timeZone: TimeZone = .current
    ) -> OpeningWindow? {
        if case let .open(window) = openingState(for: place, on: date, timeZone: timeZone) { return window }
        return nil
    }

    func requiresAdvanceReservation(_ place: TravelPlace) -> Bool {
        knownVenueSchedule(for: place)?.reservationRequired == true
    }

    func openingState(
        for place: TravelPlace,
        on date: Date?,
        timeZone: TimeZone = .current
    ) -> OpeningState {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone

        let explicitWeekly = place.openingHoursWeek?.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitToday = place.openingHoursToday?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackKnown = (explicitWeekly?.isEmpty == false || explicitToday?.isEmpty == false)
            ? nil
            : knownVenueSchedule(for: place)
        let weekly = (explicitWeekly?.isEmpty == false ? explicitWeekly : nil) ?? fallbackKnown?.weeklyHours

        if let date, isKnownRegularClosure(place, on: date, calendar: calendar) {
            return .normallyClosed("常规周一闭馆日，法定节假日安排请出发前复核")
        }

        if let date,
           let weekly,
           !weekly.isEmpty,
           let segment = weeklySegment(in: weekly, for: date, calendar: calendar) {
            if segment.range(of: #"off|closed|闭馆|休息|休业"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return .normallyClosed("常规闭馆日，节假日或临时开放请出发前复核")
            }
            if let window = firstOpeningWindow(in: segment) { return .open(window) }
        }

        let text = date == nil
            ? (explicitToday?.isEmpty == false ? explicitToday : weekly)
            : (weekly ?? explicitToday)
        guard let text, !text.isEmpty else { return .unknown }
        if let window = firstOpeningWindow(in: text) { return .open(window) }
        return .unknown
    }

    private func firstOpeningWindow(in text: String) -> OpeningWindow? {
        guard let expression = try? NSRegularExpression(
            pattern: #"(\d{1,2}):(\d{2})\s*[-–—至]\s*(\d{1,2}):(\d{2})"#
        ) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = expression.firstMatch(in: text, range: range), match.numberOfRanges == 5 else {
            return nil
        }
        let values = (1...4).compactMap { index -> Int? in
            guard let swiftRange = Range(match.range(at: index), in: text) else { return nil }
            return Int(text[swiftRange])
        }
        guard values.count == 4 else { return nil }
        let start = values[0] * 60 + values[1]
        let end = values[2] * 60 + values[3]
        guard start < end, end <= 24 * 60 else { return nil }
        return OpeningWindow(startMinute: start, endMinute: end)
    }

    private func weeklySegment(in text: String, for date: Date, calendar: Calendar) -> String? {
        let segments = text.components(separatedBy: CharacterSet(charactersIn: ";；\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let match = segments.first(where: { dayExpression($0, includes: date, calendar: calendar) }) { return match }
        return segments.count == 1 && !containsWeekdayExpression(segments[0]) ? segments[0] : nil
    }

    private func dayExpression(_ segment: String, includes date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        let englishDays = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]
        let chineseDays = ["日", "一", "二", "三", "四", "五", "六"]

        if let match = segment.range(of: #"(Mo|Tu|We|Th|Fr|Sa|Su)(?:\s*[-–—至]\s*(Mo|Tu|We|Th|Fr|Sa|Su))?"#, options: .regularExpression) {
            let expression = String(segment[match])
            let endpoints = expression.components(separatedBy: CharacterSet(charactersIn: "-–—至 ")).filter { !$0.isEmpty }
            guard let start = englishDays.firstIndex(of: endpoints[0]) else { return false }
            let end = endpoints.count > 1 ? englishDays.firstIndex(of: endpoints[1]) ?? start : start
            return dayIndex(weekday - 1, isBetween: start, and: end)
        }

        if let match = segment.range(of: #"(?:周|星期)([一二三四五六日天])(?:\s*[-–—至]\s*(?:周|星期)?([一二三四五六日天]))?"#, options: .regularExpression) {
            let expression = String(segment[match]).replacingOccurrences(of: "星期", with: "周")
            let tokens = expression.compactMap { character -> Int? in
                let value = character == "天" ? "日" : String(character)
                return chineseDays.firstIndex(of: value)
            }
            guard let start = tokens.first else { return false }
            return dayIndex(weekday - 1, isBetween: start, and: tokens.last ?? start)
        }
        return !containsWeekdayExpression(segment)
    }

    private func containsWeekdayExpression(_ text: String) -> Bool {
        text.range(of: #"Mo|Tu|We|Th|Fr|Sa|Su|周[一二三四五六日天]|星期[一二三四五六日天]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func dayIndex(_ value: Int, isBetween start: Int, and end: Int) -> Bool {
        start <= end ? (start...end).contains(value) : value >= start || value <= end
    }

    private func isKnownRegularClosure(_ place: TravelPlace, on date: Date, calendar: Calendar) -> Bool {
        guard calendar.component(.weekday, from: date) == 2 else { return false }
        let names = [
            "故宫博物院", "中国国家博物馆", "国家博物馆", "苏州博物馆",
            "上海博物馆", "中国茶叶博物馆", "跨湖桥遗址", "浙江省博物馆"
        ]
        return names.contains(where: place.name.contains)
    }

    private func knownVenueSchedule(for place: TravelPlace) -> KnownVenueSchedule? {
        for (keyword, schedule) in Self.domesticVenueCatalog where place.name.contains(keyword) {
            return schedule
        }
        for (keyword, schedule) in Self.asiaVenueCatalog where place.name.contains(keyword) {
            return schedule
        }
        return nil
    }

    // Representative venue hours for the first Asian destinations. These are
    // regular schedules only; holiday and temporary changes still need review
    // before departure, and the schedule text is surfaced to the planner.
    private static let asiaVenueCatalog: [(String, KnownVenueSchedule)] = [
        // Japan
        ("清水寺", .init(weeklyHours: "06:00-18:00", reservationRequired: false)),
        ("金阁寺", .init(weeklyHours: "09:00-17:00", reservationRequired: false)),
        ("二条城", .init(weeklyHours: "09:00-17:00", reservationRequired: false)),
        ("大阪城", .init(weeklyHours: "09:00-17:00", reservationRequired: false)),
        ("东京晴空塔", .init(weeklyHours: "10:00-21:00", reservationRequired: true)),
        ("东京塔", .init(weeklyHours: "09:00-22:30", reservationRequired: false)),
        ("浅草寺", .init(weeklyHours: "06:00-17:00", reservationRequired: false)),
        ("名古屋城", .init(weeklyHours: "09:00-16:30", reservationRequired: false)),
        ("日本环球影城", .init(weeklyHours: "09:00-20:00", reservationRequired: true)),
        // Korea
        ("景福宫", .init(weeklyHours: "Tu off; We-Mo 09:00-18:00", reservationRequired: false)),
        ("昌德宫", .init(weeklyHours: "Mo off; Tu-Su 09:00-18:00", reservationRequired: true)),
        ("N首尔塔", .init(weeklyHours: "10:30-22:30", reservationRequired: false)),
        // Hong Kong / Macau
        ("香港迪士尼乐园", .init(weeklyHours: "10:00-20:00", reservationRequired: true)),
        ("澳门旅游塔", .init(weeklyHours: "10:00-21:00", reservationRequired: false)),
        // Singapore
        ("滨海湾花园", .init(weeklyHours: "09:00-21:00", reservationRequired: false)),
        ("新加坡动物园", .init(weeklyHours: "08:30-18:00", reservationRequired: true)),
        // Thailand
        ("大皇宫", .init(weeklyHours: "08:30-15:30", reservationRequired: false)),
        ("卧佛寺", .init(weeklyHours: "08:00-18:30", reservationRequired: false)),
        ("郑王庙", .init(weeklyHours: "08:00-18:00", reservationRequired: false)),
        // Vietnam / Indonesia
        ("战争遗迹博物馆", .init(weeklyHours: "07:30-17:30", reservationRequired: false)),
        ("海神庙", .init(weeklyHours: "06:00-19:00", reservationRequired: false))
    ]

    private static let domesticVenueCatalog: [(String, KnownVenueSchedule)] = [
        // 北京
        ("故宫博物院", .init(weeklyHours: "Mo off; Tu-Su 08:30-16:30", reservationRequired: true)),
        ("国家博物馆", .init(weeklyHours: "Mo off; Tu-Su 09:00-17:00", reservationRequired: true)),
        ("天安门广场", .init(weeklyHours: "05:00-22:00", reservationRequired: true)),
        ("八达岭长城", .init(weeklyHours: "07:30-16:00", reservationRequired: true)),
        ("颐和园", .init(weeklyHours: "06:30-19:00", reservationRequired: true)),
        ("天坛", .init(weeklyHours: "06:30-21:00", reservationRequired: false)),
        ("雍和宫", .init(weeklyHours: "09:00-16:30", reservationRequired: false)),
        ("798艺术区", .init(weeklyHours: "10:00-18:00", reservationRequired: false)),
        // 苏州
        ("苏州博物馆", .init(weeklyHours: "Mo off; Tu-Su 09:00-17:00", reservationRequired: true)),
        ("拙政园", .init(weeklyHours: "07:30-17:30", reservationRequired: true)),
        ("留园", .init(weeklyHours: "07:30-17:00", reservationRequired: true)),
        ("虎丘", .init(weeklyHours: "07:30-17:30", reservationRequired: false)),
        ("寒山寺", .init(weeklyHours: "07:30-17:00", reservationRequired: false)),
        ("西园戒幢律寺", .init(weeklyHours: "08:00-17:00", reservationRequired: false)),
        // 杭州
        ("灵隐寺", .init(weeklyHours: "07:00-17:30", reservationRequired: false)),
        ("飞来峰", .init(weeklyHours: "07:00-17:30", reservationRequired: false)),
        ("中国茶叶博物馆", .init(weeklyHours: "Mo off; Tu-Su 09:00-16:30", reservationRequired: true)),
        ("跨湖桥遗址", .init(weeklyHours: "Mo off; Tu-Su 09:00-16:30", reservationRequired: false)),
        ("西溪", .init(weeklyHours: "07:30-18:30", reservationRequired: false)),
        ("雷峰塔", .init(weeklyHours: "08:00-20:00", reservationRequired: false)),
        ("六和塔", .init(weeklyHours: "07:00-17:30", reservationRequired: false)),
        ("净慈寺", .init(weeklyHours: "06:30-17:00", reservationRequired: false)),
        // 上海
        ("上海博物馆", .init(weeklyHours: "Mo off; Tu-Su 09:00-17:00", reservationRequired: true)),
        ("豫园", .init(weeklyHours: "Mo off; Tu-Su 09:00-16:30", reservationRequired: false)),
        ("东方明珠", .init(weeklyHours: "09:00-21:00", reservationRequired: false)),
        ("東方明珠", .init(weeklyHours: "09:00-21:00", reservationRequired: false)),
        ("上海迪士尼", .init(weeklyHours: "08:30-21:30", reservationRequired: true)),
        ("玉佛寺", .init(weeklyHours: "08:00-16:30", reservationRequired: false)),
        ("城隍庙", .init(weeklyHours: "08:30-16:30", reservationRequired: false)),
        ("城隍廟", .init(weeklyHours: "08:30-16:30", reservationRequired: false)),
        ("静安寺", .init(weeklyHours: "07:30-17:00", reservationRequired: false))
    ]

    private func roundedToFive(_ value: Int) -> Int {
        max(Int((Double(value) / 5).rounded()) * 5, 5)
    }
}

/// Real first- and last-day limits derived from the selected long-distance
/// journey and its local transfer. Values are estimates shown to the traveler,
/// rather than hidden hard constraints.
struct TourismDayConstraints: Equatable, Sendable {
    var earliestStartMinute: Int?
    var latestEndMinute: Int?
    var startNote: String?
    var endNote: String?

    static let none = TourismDayConstraints()

    init(
        earliestStartMinute: Int? = nil,
        latestEndMinute: Int? = nil,
        startNote: String? = nil,
        endNote: String? = nil
    ) {
        self.earliestStartMinute = earliestStartMinute
        self.latestEndMinute = latestEndMinute
        self.startNote = startNote
        self.endNote = endNote
    }
}

struct TourismDayConflict: Equatable, Sendable {
    let stationTitle: String
    let kind: ScheduleItem.ConflictKind
    let reason: String
    let suggestion: String
}

struct TourismDayAssessment: Equatable, Sendable {
    let title: String
    let detail: String
    let badges: [String]
    let isOverCapacity: Bool
    var conflicts: [TourismDayConflict] = []

    var hasConflicts: Bool { !conflicts.isEmpty }
}

struct TourismDayAssessmentService {
    private let policy = TourismPlanningPolicy()

    func assess(
        day: ItineraryDay,
        pace: TripPace,
        mode: TravelMode,
        actualTravelMinutes: Int? = nil,
        constraints: TourismDayConstraints = .none,
        plannedDate: Date? = nil,
        schedule: [ScheduleItem] = [],
        logistics: TripLogistics? = nil,
        timeZone: TimeZone = .current
    ) -> TourismDayAssessment {
        let visitMinutes = day.stops.reduce(0) { $0 + policy.visitMinutes(for: $1, pace: pace, logistics: logistics) }
        let partyTransferExtra = max(day.stops.count - 1, 0) * policy.partyExtraTransferBufferMinutes(for: logistics)
        let travelMinutes = (actualTravelMinutes ?? policy.estimatedTravelMinutes(for: day, mode: mode)) + partyTransferExtra
        let dayMinutes = policy.estimatedDayMinutes(
            for: day,
            pace: pace,
            mode: mode,
            actualTravelMinutes: actualTravelMinutes,
            logistics: logistics
        )
        let availableMinutes = policy.availableDayMinutes(
            for: day,
            pace: pace,
            constraints: constraints
        )
        let hasMealStop = day.stops.contains { $0.interest == .food }
        let hasNightStop = day.stops.contains { $0.interest == .night }
        let knownOpeningHours = day.stops.filter {
            if case .open = policy.openingState(for: $0, on: plannedDate, timeZone: timeZone) { return true }
            return false
        }.count
        let reservationStops = day.stops.filter { policy.requiresAdvanceReservation($0) }.count
        let knownTicketPrices = day.stops.filter { $0.ticketQuote?.amountCNY != nil }.count
        let overCapacity = dayMinutes > availableMinutes

        let conflicts: [TourismDayConflict] = schedule.compactMap { item in
            guard item.hasTimeConflict, let kind = item.conflictKind else { return nil }
            let station: String
            if kind == .missedDepartureCutoff {
                station = day.stops.last?.name ?? item.title
            } else {
                station = item.title
            }
            return TourismDayConflict(
                stationTitle: station,
                kind: kind,
                reason: item.detail,
                suggestion: item.suggestedAdjustment ?? "请调整当天顺序、减少一站或更换出行日期。"
            )
        }

        var badges = [
            "停留\(policy.durationText(visitMinutes))",
            travelMinutes > 0 ? "移动\(policy.durationText(travelMinutes))" : "少移动",
            hasMealStop ? "餐食已入线" : "午餐有留白"
        ]
        if policy.partyExtraTransferBufferMinutes(for: logistics) > 0 { badges.append("亲子/慢行留余") }
        if hasNightStop { badges.append("夜游置后") }
        if knownOpeningHours > 0 { badges.append("\(knownOpeningHours)处营业时段") }
        if reservationStops > 0 { badges.append("\(reservationStops)处需预约") }
        if knownTicketPrices > 0 { badges.append("\(knownTicketPrices)处门票价") }
        if constraints.earliestStartMinute != nil { badges.append("抵达日减负") }
        if constraints.latestEndMinute != nil { badges.append("返程留余量") }
        if !conflicts.isEmpty { badges.insert("\(conflicts.count)处时段冲突", at: 0) }

        if let primaryConflict = conflicts.first {
            let extraCount = conflicts.count > 1 ? "（另有\(conflicts.count - 1)处冲突）" : ""
            return TourismDayAssessment(
                title: "需调整：\(primaryConflict.stationTitle)\(extraCount)",
                detail: primaryConflict.suggestion,
                badges: badges,
                isOverCapacity: overCapacity || !conflicts.isEmpty,
                conflicts: conflicts
            )
        }

        let arrangement = hasNightStop
            ? "相近地点被放在同一天，夜间体验留到天色落下之后。"
            : "相近地点被放在同一天，并为移动、用餐和临时停留留出余量。"
        let capacity: String
        if overCapacity, let lastStop = day.stops.last {
            capacity = "按当前节奏估算偏满（受“\(lastStop.name)”等站点总时长影响），建议将“\(lastStop.name)”移到次日、减一站或增加一天。"
        } else if overCapacity {
            capacity = "按当前节奏估算偏满，建议减一站或增加一天。"
        } else {
            capacity = "预计可在当天舒适时段内完成。"
        }
        let boundaryNote: String
        if constraints.earliestStartMinute != nil, constraints.latestEndMinute != nil {
            boundaryNote = "已扣除抵达安顿与返程进站所需时间。"
        } else if constraints.earliestStartMinute != nil {
            boundaryNote = "已从抵达、接驳与安顿之后开始计算。"
        } else if constraints.latestEndMinute != nil {
            boundaryNote = "已为去返程枢纽和提前进站留出时间。"
        } else {
            boundaryNote = ""
        }
        let openingNote = knownOpeningHours > 0
            ? "已纳入已知营业时段\(reservationStops > 0 ? "与实名预约提醒" : "")，临时闭馆仍需复核。"
            : "开放、闭馆与预约请在出发前复核。"
        return TourismDayAssessment(
            title: overCapacity ? "这一天仍有些拥挤" : "这一天为何这样展开",
            detail: arrangement + capacity + boundaryNote + openingNote,
            badges: badges,
            isOverCapacity: overCapacity,
            conflicts: []
        )
    }
}
