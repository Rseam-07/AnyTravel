import test from "node:test";
import assert from "node:assert/strict";
import { normalizeChildrenAges } from "../src/quote-service.mjs";
import { officialTicketQuote, referenceTickets } from "../src/official-ticket-policies.mjs";

test("same-age children remain separate travelers", () => {
  assert.deepEqual(normalizeChildrenAges([5, 5, 0, 18, -1, "9"]), [5, 5, 0, 9]);
});

test("Palace official admission replaces unrelated packages and expires for review", async () => {
  const attraction = { id: "palace", name: "故宫博物院" };
  const now = () => new Date("2026-09-28T08:00:00Z");
  const result = await referenceTickets({ destination: "北京", visitDate: "2026-10-06", attractions: [attraction] }, { now });
  assert.equal(result.quotes[0].amountCNY, 60);
  assert.equal(result.quotes[0].priceType, "admission");
  assert.match(result.quotes[0].bookingURL, /ticket.dpm.org.cn/);
  assert.equal(officialTicketQuote(attraction, "北京", "2026-11-06", now()).amountCNY, 40);
  assert.equal(officialTicketQuote(attraction, "台北", "2026-10-06", now()), null);
  assert.equal(officialTicketQuote(attraction, "北京", "2027-01-06", new Date("2027-01-01")), null);
});
