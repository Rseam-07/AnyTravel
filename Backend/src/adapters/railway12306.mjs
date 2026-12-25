import { QueryGate, QueryError, diagnostic } from "../lib/query-gate.mjs";
import { railwayLink } from "../lib/deeplinks.mjs";
import {
  availabilitySummary,
  findStation,
  parseStationNames,
  parseTicketPrice,
  parseTrainRow
} from "../lib/railway-parser.mjs";

const stationURL = "https://kyfw.12306.cn/otn/resources/js/framework/station_name.js";
const baseURL = "https://kyfw.12306.cn/otn";
const publicHeaders = { "accept-language": "zh-CN", referer: `${baseURL}/leftTicket/init` };
const stationGate = new QueryGate({ ttl: 86_400_000, limit: 5 });
const journeysGate = new QueryGate({ ttl: 12 * 60_000, limit: 16, concurrency: 4 });

export class Railway12306Adapter {
  async search(request) {
    if (!request.modes?.includes("train")) return { options: [], diagnostics: [] };
    try {
      const { value: stations } = await stationGate.run("stations", loadStations);
      const from = findStation(stations, request.origin);
      const to = findStation(stations, request.destination);
      if (!from || !to) {
        return {
          options: [],
          diagnostics: [{ provider: "12306", status: "station_not_found", detail: `${request.origin} → ${request.destination}` }]
        };
      }

      const journeys = buildJourneyQueries(request, from, to);
      const settled = await Promise.allSettled(journeys.map(journey =>
        journeysGate.run([journey.from.code, journey.to.code, journey.date].join(":"),
          () => searchJourney(journey))));
      const options = [];
      const diagnostics = [];
      for (let index = 0; index < settled.length; index += 1) {
        const result = settled[index];
        const journey = journeys[index];
        const label = journey.direction === "return" ? "返程" : "去程";
        if (result.status === "fulfilled") {
          options.push(...result.value.value.map(option => ({ ...option, direction: journey.direction })));
          diagnostics.push({ provider: "12306", direction: journey.direction, status: "ok", cached: result.value.cached,
            detail: label + " " + result.value.value.length + " 列" });
        } else {
          diagnostics.push({ ...diagnostic("12306", result.reason), direction: journey.direction });
        }
      }
      return { options, diagnostics, links: journeys.map(j => ({ ...railwayLink(j.from, j.to, j.date), direction: j.direction })) };
    } catch (error) {
      return {
        options: [],
        diagnostics: [diagnostic("12306", error)]
      };
    }
  }
}

export function buildJourneyQueries(request, from, to) {
  const journeys = [{
    direction: "outbound",
    date: request.departureDate,
    from,
    to
  }];
  if (request.returnDate) {
    journeys.push({
      direction: "return",
      date: request.returnDate,
      from: to,
      to: from
    });
  }
  return journeys;
}

async function searchJourney(journey) {
  const cookies = await createAnonymousSession(journey.from, journey.to, journey.date);
  const query = new URL(`${baseURL}/leftTicket/query`);
  query.searchParams.set("leftTicketDTO.train_date", journey.date);
  query.searchParams.set("leftTicketDTO.from_station", journey.from.code);
  query.searchParams.set("leftTicketDTO.to_station", journey.to.code);
  query.searchParams.set("purpose_codes", "ADULT");
  const payload = await fetchJSON(query, cookies);
  if (!Array.isArray(payload?.data?.result)) throw new Error("missing_train_rows");
  const stationMap = payload?.data?.map || {};
  const trains = (payload?.data?.result || [])
    .map((row) => parseTrainRow(row, stationMap))
    .filter((train) => train?.canBuy)
    .sort((a, b) => compareTrains(a, b, journey.from, journey.to))
    .slice(0, Math.min(Number(process.env.RAILWAY_RESULT_LIMIT || 5), 12));

  return Promise.all(trains.map(async (train) => {
    const priceURL = new URL(`${baseURL}/leftTicket/queryTicketPrice`);
    priceURL.searchParams.set("train_no", train.trainNo);
    priceURL.searchParams.set("from_station_no", train.fromStationNo);
    priceURL.searchParams.set("to_station_no", train.toStationNo);
    priceURL.searchParams.set("seat_types", train.seatTypes);
    priceURL.searchParams.set("train_date", journey.date);
    try {
      const price = parseTicketPrice(await fetchJSON(priceURL, cookies));
      return toOption(train, price, journey);
    } catch {
      return toOption(train, null, journey);
    }
  }));
}

async function loadStations() {
  const response = await fetch(stationURL, { headers: publicHeaders, signal: AbortSignal.timeout(2600) });
  if (response.status === 429) throw new QueryError("rate_limited");
  if (!response.ok) throw new Error(`station_list_http_${response.status}`);
  const value = parseStationNames(await response.text());
  if (!value.size) throw new Error("empty_station_list");
  return value;
}

async function createAnonymousSession(from, to, date) {
  const initURL = railwayLink(from, to, date).url;
  const response = await fetch(initURL, {
    headers: publicHeaders,
    redirect: "follow",
    signal: AbortSignal.timeout(2600)
  });
  if (response.status === 429) throw new QueryError("rate_limited");
  if (!response.ok) throw new Error(`session_http_${response.status}`);
  await response.arrayBuffer();
  const setCookies = response.headers.getSetCookie?.() || [response.headers.get("set-cookie")].filter(Boolean);
  return setCookies.map((cookie) => cookie.split(";", 1)[0]).join("; ");
}

async function fetchJSON(url, cookies) {
  const response = await fetch(url, {
    headers: { ...publicHeaders, cookie: cookies },
    redirect: "follow",
    signal: AbortSignal.timeout(2700)
  });
  if (response.status === 429) throw new QueryError("rate_limited");
  if (!response.ok) throw new Error(`http_${response.status}`);
  const contentType = response.headers.get("content-type") || "";
  if (!contentType.includes("json")) throw new Error("unexpected_non_json_response");
  const payload = await response.json();
  if (!payload?.status) throw new Error(payload?.messages || "provider_rejected_query");
  return payload;
}

function compareTrains(a, b, from, to) {
  const stationPenalty = (value) => (value.fromCode === from.code ? 0 : 1) + (value.toCode === to.code ? 0 : 1);
  const prefixScore = (value) => /^[GDC]/u.test(value.serviceNumber) ? 0 : 1;
  const daytimeScore = (value) => value.departureTime >= "06:00" && value.departureTime <= "20:30" ? 0 : 1;
  return stationPenalty(a) - stationPenalty(b)
    || prefixScore(a) - prefixScore(b)
    || daytimeScore(a) - daytimeScore(b)
    || (a.durationMinutes ?? 9_999) - (b.durationMinutes ?? 9_999)
    || a.departureTime.localeCompare(b.departureTime);
}

function toOption(train, price, journey) {
  const capturedAt = new Date().toISOString();
  const bookingURL = railwayLink(journey.from, journey.to, journey.date).url;
  return {
    provider: "12306",
    mode: "train",
    direction: journey.direction,
    serviceNumber: train.serviceNumber,
    originName: train.fromName,
    destinationName: train.toName,
    departureTime: dateTimeISO(journey.date, train.departureTime),
    arrivalTime: train.durationMinutes > 0
      ? new Date(Date.parse(dateTimeISO(journey.date, train.departureTime)) + train.durationMinutes * 60_000).toISOString()
      : arrivalDateTimeISO(journey.date, train.departureTime, train.arrivalTime),
    durationMinutes: train.durationMinutes,
    amountCNY: price?.amountCNY ?? null,
    fareName: price?.fareName ?? "票价待页面确认",
    availability: availabilitySummary(train.availability),
    bookingURL: bookingURL.toString(),
    capturedAt,
    note: "铁路 12306 公开查询，席别票价按单人计，余票和价格以购票时为准"
  };
}

function dateTimeISO(date, time) {
  const local = new Date(`${date}T${time}:00+08:00`);
  return local.toISOString();
}

function arrivalDateTimeISO(date, departureTime, arrivalTime) {
  const departure = new Date(`${date}T${departureTime}:00+08:00`);
  const arrival = new Date(`${date}T${arrivalTime}:00+08:00`);
  if (arrival < departure) arrival.setUTCMinutes(arrival.getUTCMinutes() + 24 * 60);
  return arrival.toISOString();
}
