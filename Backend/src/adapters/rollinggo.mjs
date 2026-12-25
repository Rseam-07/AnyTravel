import { catalogHotelFromObject, parseMCPPayload, quoteForRequestedHotel } from "../lib/rollinggo-parser.mjs";
import { QueryError, QueryGate, diagnostic } from "../lib/query-gate.mjs";
import { hotelLinks } from "../lib/deeplinks.mjs";

const catalog = new QueryGate({ ttl: 180_000, limit: 35 });
const details = new QueryGate({ ttl: 120_000, limit: 45 });

export class RollingGoAdapter {
  constructor(env = process.env) { this.env = env; }

  async query(tool, args) {
    const response = await fetch(this.env.ROLLINGGO_ENDPOINT || "https://mcp.rollinggo.cn/mcp", {
      method: "POST", redirect: "error",
      headers: { "content-type": "application/json", accept: "application/json, text/event-stream",
        authorization: "Bearer " + this.env.ROLLINGGO_API_KEY },
      body: JSON.stringify({ jsonrpc: "2.0", id: Date.now(), method: "tools/call", params: { name: tool, arguments: args } }),
      signal: AbortSignal.timeout(7500)
    });
    if (response.status === 429) throw new QueryError("rate_limited");
    if (!response.ok) throw new QueryError("failed");
    const parsed = parseMCPPayload(await response.text());
    const items = Array.isArray(parsed) ? parsed : [parsed];
    if (!items.some(i => i && typeof i === "object" && i.success !== false)) throw new QueryError("failed");
    return items;
  }

  async lookup(request, candidates = false) {
    const { destination, checkIn, checkOut, adults, rooms, childrenAges } = request;
    const stayNights = daysBetween(checkIn, checkOut);
    const key = JSON.stringify([this.env.ROLLINGGO_ENDPOINT, destination, checkIn, checkOut, adults, rooms, childrenAges]);
    try {
      if (!this.env.ROLLINGGO_API_KEY) throw new QueryError("disabled");
      const { value, cached } = await catalog.run(key, async () => {
        const result = await this.query("searchHotels", {
          originQuery: "查找" + destination + "的可订酒店和公寓，比较入住期间的房费",
          place: destination, placeType: "城市", size: 20,
          checkInParam: { checkInDate: checkIn, stayNights, adultCount: adults, childrenAges, rooms }
        });
        const items = collectHotelObjects(result).slice(0, 50);
        return { items, capturedAt: new Date().toISOString() };
      });
      const { items, capturedAt } = value;
      const rows = candidates
        ? request.hotels.map(h => quoteForRequestedHotel(items, h, stayNights, capturedAt)).filter(Boolean)
        : items.map(h => catalogHotelFromObject(h, stayNights, capturedAt)).filter(Boolean)
          .map(h => ({ ...h, provider: "rollinggo", source: "rollinggo" }));
      return { rows, capturedAt, cached, diagnostics: [{ provider: "rollinggo", status: rows.length ? "ok" : "no_matching_quotes",
        resultCount: rows.length, capturedAt, cached }] };
    } catch (error) {
      return { rows: [], capturedAt: new Date().toISOString(), cached: false, diagnostics: [diagnostic("rollinggo", error)] };
    }
  }

  async getHotelDetail(request) {
    const { hotelID, name, checkIn, checkOut, adults, rooms, childrenAges } = request;
    const args = {
      hotelId: Number(hotelID),
      dateParam: { checkInDate: checkIn, checkOutDate: checkOut },
      occupancyParam: { adultCount: Math.ceil(adults / rooms), childCount: childrenAges.length,
        childAgeDetails: childrenAges, roomCount: rooms },
      localeParam: { countryCode: "CN", currency: "CNY" }
    };
    const links = hotelLinks(request, {name});
    try {
      if (!this.env.ROLLINGGO_API_KEY) throw new QueryError("disabled");
      const key = JSON.stringify([this.env.ROLLINGGO_ENDPOINT, args]);
      const { value, cached } = await details.run(key, async () => {
        const items = await this.query("getHotelDetail", args);
        const raw = items.find(i => i?.success === true && String(i.hotelId) === String(hotelID)
          && i.checkIn === checkIn && i.checkOut === checkOut);
        if (!raw || !Array.isArray(raw.roomRatePlans)) throw new QueryError("invalid_detail");
        const capturedAt = new Date().toISOString();
        const bookingURL = /^https:\/\//i.test(raw.bookingUrl) ? raw.bookingUrl : null;
        const roomRatePlans = raw.roomRatePlans.map((p, index) =>
          normalizeRoom(p, index, daysBetween(checkIn, checkOut), capturedAt, bookingURL, rooms))
          .filter(Boolean).sort((a,b) => a.totalPrice - b.totalPrice).slice(0, 16);
        return { hotelID: String(hotelID), name: raw.name || name, checkIn, checkOut, capturedAt, bookingURL, roomRatePlans };
      });
      return { ...value, cached, links, diagnostics: [{ provider:"rollinggo", status: value.roomRatePlans.length ? "ok" : "no_matching_quotes" }] };
    } catch (error) {
      return { hotelID: String(hotelID), name, checkIn, checkOut, links, capturedAt: new Date().toISOString(),
        cached: false, roomRatePlans: [], diagnostics: [diagnostic("rollinggo", error)] };
    }
  }
}

function normalizeRoom(p, index, nights, fetchedAt, bookingURL, rooms) {
  if (!p || String(p.currency).toUpperCase() !== "CNY" || !/^\d{1,8}(\.\d{1,4})?$/.test(p.totalPrice)
      || Number(p.totalPrice) <= 0) return null;
  const inventoryCount = p.inventoryCount == null ? null : Number(p.inventoryCount);
  if (inventoryCount != null && (!Number.isInteger(inventoryCount) || inventoryCount < rooms)) return null;
  const totalPrice = Number(p.totalPrice);
  const cancellationPolicy = (p.cancellationPolicies || []).map(v => v.description).filter(Boolean).join(" · ") || null;
  const ratePlanName = p.ratePlanName || null;
  const meal = String(p.mealPlan || ratePlanName || "");
  return { id: String(p.ratePlanId || p.roomTypeId || "rate") + "-" + index,
    roomName: p.roomNameCn || p.roomName || ratePlanName || "房型待核", ratePlanName,
    bedType: p.bedTypeDescription && p.bedTypeDescription !== "unknown" ? p.bedTypeDescription : null,
    currency: "CNY", totalPrice, nightlyPrice: Math.round(100 * totalPrice / nights) / 100,
    inventoryCount, isOnRequest: typeof p.isOnRequest === "boolean" ? p.isOnRequest : null,
    breakfastIncluded: typeof p.breakfastIncluded === "boolean" ? p.breakfastIncluded
      : /无早|不含早|room only/i.test(meal) ? false : /含早|双早|单早|早餐包含|breakfast included/i.test(meal) ? true : null,
    freeCancellation: typeof p.freeCancellation === "boolean" ? p.freeCancellation
      : /不可取消|不可退|不支持免费取消|non.refundable/i.test(cancellationPolicy) ? false : null,
    cancellationPolicy, fetchedAt, bookingURL };
}

function collectHotelObjects(value, output = []) {
  if (Array.isArray(value)) {
    for (const item of value) collectHotelObjects(item, output);
  } else if (value && typeof value === "object") {
    const hasName = ["name", "hotelName", "nameCn", "hotel_name"].some((key) => value[key]);
    const hasPrice = ["displayPrice", "minPrice", "price", "lowestPrice", "totalPrice"].some((key) => value[key] != null);
    const hasLocation = ["latitude", "lat", "hotelLat", "hotelLatitude"].some((key) => value[key] != null)
      && ["longitude", "lng", "lon", "hotelLng", "hotelLongitude"].some((key) => value[key] != null);
    const hasHotelMetadata = ["address", "hotelAddress", "brand", "starRating", "amenities"].some((key) => value[key] != null);
    if (hasName && (hasPrice || hasLocation || hasHotelMetadata)) output.push(value);
    for (const nested of Object.values(value)) collectHotelObjects(nested, output);
  }
  return output;
}

function daysBetween(start, end) {
  return Math.round((Date.parse(`${end}T00:00:00Z`) - Date.parse(`${start}T00:00:00Z`)) / 86_400_000);
}
