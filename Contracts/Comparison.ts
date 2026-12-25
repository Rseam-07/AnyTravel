// Wire fields plus derived iOS view data. Money is CNY, time in minutes, coordinates WGS84.
export type Point = { latitude: number; longitude: number }
export type CheckLink = { provider: string; title: string; url: string }
export type RoomRate = {
  id: string; roomName: string; currency: "CNY"; nightlyPrice: number; totalPrice: number
  fetchedAt: string; breakfastIncluded: boolean | null; freeCancellation: boolean | null
  cancellationPolicy: string | null; inventoryCount: number | null
}
export type HotelSearchResult = Point & {
  name: string; providerHotelID: string; provider: "rollinggo"; links: CheckLink[]
  amountCNY: number | null; unit: "perNight"; capturedAt: string; kind: "live" | "checkOnProvider"
}
export type HotelDetail = {
  hotelID: string; checkIn: string; checkOut: string; capturedAt: string; roomRatePlans: RoomRate[]
}
export type ConnectionEstimate = { minutes: number; costCNY: number }
export type HotelComparisonItem = {
  hotel: HotelSearchResult; detail?: HotelDetail; attractionDistanceMeters: number
  commute: ConnectionEstimate; hub: ConnectionEstimate | null; stayCNY: number | null
  // Lower scores are better. No score when the stay is unpriced.
  totalCostScore: number | null
}
export type Direction = "outbound" | "return"
export type Rail = {
  direction: Direction; mode: "train"; provider: "12306"; serviceNumber: string; originName: string
  destinationName: string; departureTime: string; arrivalTime: string; durationMinutes: number
  amountCNY: number | null; capturedAt: string; availability: string; fareName: string; bookingURL: string
}
export type AirReference = {
  direction: Direction; mode: "flight"; kind: "indicative"; origin: string; destination: string
  from: string | null; to: string | null; date: string; lowCNY: number | null; highCNY: number | null
  durationMinutes: number | null; links: CheckLink[]
}
export type TransportResponse = { options: Rail[]; flightReferences: AirReference[]; capturedAt: string; cached: boolean }
export type TransportComparisonItem = {
  route: Rail | AirReference; transfer: ConnectionEstimate; doorMinutes: number | null
  totalLowCNY: number | null; totalHighCNY: number | null; confirmation?: UserConfirmedBooking
}
// Local only. Removing a confirmation removes the record. Never send notes to a price provider.
export type UserConfirmedBooking = {
  id: string; itemID: string; kind: "accommodation" | "transport"; confirmedAt: string
  actualAmountCNY?: number; channel?: string; roomOrFlight?: string; direction?: Direction
}
export type ItineraryDay = {
  index: number; city?: string; stops: Array<{ id: string; name: string; coordinate: Point }>
  stay?: { name: string; coordinate: Point; amountCNY?: number; paidCNY?: number }
  intercity?: { origin: string; destination: string; title: string; amountCNY?: number }
}
