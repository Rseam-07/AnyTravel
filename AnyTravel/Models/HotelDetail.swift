import Foundation

/// One room-rate plan returned by RollingGo's getHotelDetail tool.
struct RollingGoRoomRatePlan: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let roomName: String
    let ratePlanName: String?
    let bedType: String?
    let currency: String
    let totalPrice: Decimal
    let inventoryCount: Int?
    let isOnRequest: Bool?
    let cancellationPolicy: String?
    let bookingURL: URL?

    let breakfastIncluded: Bool?
    let freeCancellation: Bool?
    let nightlyPrice: Decimal
    let fetchedAt: Date

    var totalPriceText: String {
        let number = NSDecimalNumber(decimal: totalPrice)
        return "¥" + number.stringValue
    }
}

struct RollingGoHotelDetail: Codable, Hashable, Sendable {
    let hotelID: String?
    let name: String
    let checkIn: String
    let checkOut: String
    let bookingURL: URL?
    let roomRatePlans: [RollingGoRoomRatePlan]
    let capturedAt: Date
}
