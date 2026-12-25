import { RollingGoAdapter } from "./adapters/rollinggo.mjs";
import { Railway12306Adapter } from "./adapters/railway12306.mjs";
import { mergeAccommodationCatalogResults } from "./lib/accommodation-merge.mjs";
import { hotelLinks, airportCode, flightLinks } from "./lib/deeplinks.mjs";
import knowledge from "../../Web/src/knowledge/cities.json" with { type: "json" };

export class RequestError extends Error {}

function text(value) {
  if (typeof value !== "string" || !value.trim() || value.length > 120) throw new RequestError("invalid_name");
  return value.trim();
}
function date(value) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value) || !Number.isFinite(Date.parse(value))
    || new Date(value).toISOString().slice(0,10) !== value) throw new RequestError("invalid_date");
  return value;
}
function count(value, max) {
  if (!Number.isInteger(value) || value < 1 || value > max) throw new RequestError("invalid_count");
  return value;
}
export function normalizeChildrenAges(ages) {
  return (Array.isArray(ages) ? ages : []).map(Number)
    .filter(value => Number.isInteger(value) && value >= 0 && value <= 17).slice(0, 6);
}
function party(body) {
  const childrenAges = normalizeChildrenAges(body?.childrenAges);
  if (body?.childrenAges != null && (!Array.isArray(body.childrenAges) || body.childrenAges.length !== childrenAges.length))
    throw new RequestError("invalid_child_age");
  return { destination: text(body?.destination), adults: count(body.adults ?? 1, 8), childrenAges };
}
function stay(body) {
  const request = { ...party(body), checkIn: date(body.checkIn), checkOut: date(body.checkOut), rooms: count(body.rooms ?? 1, 4) };
  if (request.checkOut <= request.checkIn || request.rooms > request.adults) throw new RequestError("invalid_stay");
  return request;
}

export async function searchAccommodationCatalog(body, env) {
  const request = stay(body);
  const size = count(body.size ?? 20, 20);
  const { rows, ...meta } = await new RollingGoAdapter(env).lookup(request);
  const hotels = mergeAccommodationCatalogResults(rows, size).map(h => ({ ...h, links: hotelLinks(request, h) }));
  return { hotels, ...meta };
}

export async function searchAccommodationQuotes(body, env) {
  const request = stay(body);
  if (!Array.isArray(body.hotels) || body.hotels.length < 1 || body.hotels.length > 30) throw new RequestError("invalid_hotels");
  request.hotels = body.hotels.map(h => ({ id: text(h?.id), name: text(h?.name) }));
  const { rows, ...meta } = await new RollingGoAdapter(env).lookup(request, true);
  return { quotes: rows, checks: request.hotels.map(h => ({ hotelID: h.id, links: hotelLinks(request,h) })), ...meta };
}

export async function accommodationDetail(body, env) {
  const request = stay(body);
  if (!/^[1-9]\d{0,15}$/.test(body.hotelID) || !Number.isSafeInteger(Number(body.hotelID))) throw new RequestError("invalid_hotel");
  return new RollingGoAdapter(env).getHotelDetail({ ...request, name: text(body.name), hotelID: String(body.hotelID) });
}

function coordinate(city, point) {
  if (Number.isFinite(point?.latitude) && Number.isFinite(point?.longitude)
      && Math.abs(point.latitude) <= 90 && Math.abs(point.longitude) <= 180)
    return { lat: point.latitude, lng: point.longitude };
  return knowledge.cities.find(c => c.city === city.replace(/市$/,""))?.coord;
}
function distance(a,b) {
  if (!a || !b) return null;
  const rad = Math.PI / 180;
  const d = Math.sin(rad*(a.lat-b.lat)/2)**2 + Math.cos(a.lat*rad)*Math.cos(b.lat*rad)*Math.sin(rad*(a.lng-b.lng)/2)**2;
  return Math.round(12742 * Math.asin(Math.sqrt(Math.min(1,d))));
}
function flights(request, body) {
  const { origin, destination, departureDate, returnDate } = request;
  const km = distance(coordinate(origin,body.originCoordinate),coordinate(destination,body.destinationCoordinate));
  const routes = [{ direction:"outbound", origin, destination, date: departureDate }];
  if (returnDate) routes.push({ direction:"return", origin:destination, destination:origin, date:returnDate });
  return routes.map(route => {
    const from = airportCode(route.origin), to = airportCode(route.destination);
    const estimate = km >= 200 && from && to && from !== to;
    return { ...route, mode:"flight", kind:"indicative", from, to, distanceKm:km,
      lowCNY: estimate ? Math.max(200, Math.round(km * 0.32 / 10)*10) : null,
      highCNY: estimate ? Math.max(680, Math.round(km * 1.15 / 10)*10) : null,
      durationMinutes: estimate ? Math.round(40 + km / 750 * 60) : null,
      links: flightLinks({ ...request, ...route }) };
  });
}

export async function searchTransportOptions(body) {
  const request = { ...party(body), origin: text(body.origin), departureDate: date(body.departureDate),
    returnDate: body.returnDate ? date(body.returnDate) : null, modes: body.modes };
  if (request.returnDate && request.returnDate < request.departureDate) throw new RequestError("invalid_return");
  if (!Array.isArray(request.modes) || !request.modes.length || request.modes.some(m => !["train","flight"].includes(m)))
    throw new RequestError("invalid_modes");
  const result = await new Railway12306Adapter().search(request);
  return { ...result, flightReferences: request.modes.includes("flight") ? flights(request,body) : [],
    capturedAt: new Date().toISOString(), cached: result.diagnostics.length > 0 && result.diagnostics.every(d => d.cached === true) };
}
