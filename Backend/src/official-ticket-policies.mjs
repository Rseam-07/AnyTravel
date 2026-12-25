import knowledge from "../../Web/src/knowledge/cities.json" with { type: "json" };

function baseTicket(attraction, destination) {
  const city = knowledge.cities.find(c => c.city === String(destination).trim().replace(/市$/, ""));
  const place = city?.places.find(p => p.name === attraction.name);
  const ticket = place?.ticket?.trim();
  if (!ticket || /以出发前|待核实|待确认/.test(ticket)) return null;
  const match = ticket.match(/^(?:成人票?|门票)?\s*(\d+)\s*元(?:\/人)?(?:[，,。]|$)/);
  const amountCNY = /^免费(?:[，,。]|$)/.test(ticket) ? 0 : match ? Number(match[1]) : null;
  if (amountCNY === null && !/需预约|提前预约|闭馆|闭园/.test(ticket)) return null;
  return { attractionID: attraction.id, attractionName: attraction.name, provider:"reference", kind:"indicative",
    amountCNY, unit:"perPerson", priceType:"admission", capturedAt: knowledge.harvestedAt,
    note: "参考门票 · " + ticket + "。开放和预约情况请到官方渠道确认。" };
}
// Reviewed against the public booking rules on 2026-09-28. This is the adult
// admission tariff, never an availability or reservation confirmation.
const palace = {
  verifiedAt: "2026-09-28T06:19:52.000Z",
  source: "https://ticket.dpm.org.cn/",
  reviewAfter: "2026-12-28T00:00:00.000Z"
};

export function officialTicketQuote(attraction, destination, visitDate, now = new Date()) {
  if (!/北京/.test(`${destination} ${attraction.address || ""}`) || !/^(故宫|故宫博物院|北京故宫)$/.test(attraction.name) || /台北|沈阳/.test(attraction.name)) return null;
  if (now.getTime() > Date.parse(palace.reviewAfter)) return null;
  const month = Number(visitDate?.slice(5, 7));
  const amount = month >= 4 && month <= 10 ? 60 : month >= 1 && month <= 12 ? 40 : null;
  return { attractionID: attraction.id, attractionName: attraction.name, provider: "official-policy", kind: "indicative",
    amountCNY: amount, unit: "perPerson", priceType: "admission", capturedAt: palace.verifiedAt, bookingURL: palace.source,
    note: `故宫官方成人大门票${amount == null ? "：旺季60元、淡季40元" : `：${amount}元/人`}，珍宝馆、钟表馆各10元另计；这是票价政策，未查询余票。须在官方渠道实名预约。未满18周岁符合官方条件者免费但仍须预约；优惠资格请复核。资料核验于2026-09-28。` };
}

export function referenceTickets(request, { now = () => new Date() } = {}) {
  if (!request?.destination || !Array.isArray(request.attractions) || !request.attractions.length
      || request.attractions.length > 30 || request.attractions.some(p => !p?.id || !p?.name)) {
    throw Object.assign(new Error("invalid_attractions"), { status: 400 });
  }
  const quotes = request.attractions.map(place => officialTicketQuote(place, request.destination, request.visitDate, now()) ?? baseTicket(place, request.destination)).filter(Boolean);
  return { quotes, capturedAt: now().toISOString(), cached: false,
    diagnostics: [{ provider: "official-policy", status: quotes.length ? "ok" : "no_matching_quotes", resultCount: quotes.length }] };
}
