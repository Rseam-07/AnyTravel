import test from "node:test";
import assert from "node:assert/strict";
import { QueryGate } from "../src/lib/query-gate.mjs";
import { accommodationDetail, searchAccommodationCatalog, searchTransportOptions } from "../src/quote-service.mjs";
import { hotelLinks, railwayLink } from "../src/lib/deeplinks.mjs";
import { referenceTickets } from "../src/official-ticket-policies.mjs";
import { extractPrice } from "../src/lib/rollinggo-parser.mjs";
import knowledge from "../../Web/src/knowledge/cities.json" with { type: "json" };

const stay = { destination:"青岛", checkIn:"2027-02-28", checkOut:"2027-03-02", adults:2, rooms:1, childrenAges:[7,7] };
const env = { ROLLINGGO_API_KEY:"test", ROLLINGGO_ENDPOINT:"https://example.test/" };
test("coalesce requests, separate travel dates, expire and refuse excessive starts", async () => {
  let now=0, n=0;
  const gate=new QueryGate({ttl:720000,limit:2,now:()=>now});
  const hit=key=>gate.run(key, async()=>++n);
  const results=await Promise.all([hit("A-B-1"),hit("A-B-1"),hit("A-B-2")]);
  assert.deepEqual(results.map(r=>r.value),[1,1,2]);
  assert.equal((await hit("A-B-1")).cached,true);
  await assert.rejects(hit("B-A-1"), {code:"rate_limited"});
  now+=720000;
  assert.equal((await hit("A-B-1")).value,3);
});
test("circuit opens after three failures and recovers, no cached failure", async () => {
  let now=0;
  const gate=new QueryGate({ttl:1000,now:()=>now});
  for(let i=0;i<3;i++) await assert.rejects(gate.run("city",()=>{throw new Error("bad")}));
  await assert.rejects(gate.run("city",()=>2),{code:"circuit_open"});
  now=30000;
  assert.equal((await gate.run("city",()=>2)).value,2);
});
test("hotel links are isolated per hotel with dates, occupancy and no parameter injection",()=>{
  const name="希尔顿 & 酒店#1?rooms=99";
  const links=hotelLinks(stay,{name});
  assert.equal(links.length,5);
  for(const link of links){
    const url=new URL(link.url);
    assert.equal(url.protocol,"https:");
    assert.deepEqual(["keyword","rooms","adults","checkIn","childAges"].map(k=>url.searchParams.get(k)),[name,"1","2",stay.checkIn,"7,7"]);
  }
  assert.equal(new URL(railwayLink({name:"青岛",code:"QDK"},{name:"济南",code:"JNK"},stay.checkIn).url).searchParams.get("date"),stay.checkIn);
});
test("detail enforces exact date, room inventory, CNY, range and tri-state policies",async t=>{
  const req={...stay,hotelID:"713",name:"海边酒店"};
  const mock=t.mock.method(globalThis,"fetch",async(_,opts)=>{
    const {name,arguments:args}=JSON.parse(opts.body).params;
    assert.equal(name,"getHotelDetail");
    assert.deepEqual(args.occupancyParam.childAgeDetails,[7,7]);
    const plan={roomNameCn:"大床",currency:"CNY",totalPrice:"638.50",ratePlanName:"双早",freeCancellation:false};
    return Response.json({success:true,hotelId:713,checkIn:stay.checkIn,checkOut:stay.checkOut,roomRatePlans:[plan,
      {...plan, inventoryCount:0},{...plan,currency:"JPY"},{...plan,totalPrice:"-2"},{...plan,roomNameCn:"双床",ratePlanName:"未知"}]});
  });
  const result=await accommodationDetail(req,env);
  assert.equal(result.roomRatePlans.length,2);
  const [a,b]=result.roomRatePlans;
  assert.deepEqual([a.breakfastIncluded,a.freeCancellation,a.nightlyPrice,b.breakfastIncluded],[true,false,319.25,null]);
  assert.ok((await accommodationDetail(req,env)).cached);
  assert.equal(mock.mock.callCount(),1);
  assert.deepEqual((await accommodationDetail({...req,checkOut:"2027-03-03"},env)).roomRatePlans,[]);
  await assert.rejects(accommodationDetail({...req,checkIn:"2027-02-29"},env));
  assert.equal(extractPrice({price:{currency:"USD",lowestPrice:200}},2),null);
});
test("different map anchors share a city request, changing children re-queries",async t=>{
  const mock=t.mock.method(globalThis,"fetch",async()=>Response.json({hotelInformationList:[
    {hotelId:713,hotelName:"青岛海边酒店",latitude:36,longitude:120,price:{lowestPrice:227,currency:"CNY"}}]}));
  const a=await searchAccommodationCatalog(stay,env);
  assert.equal(a.hotels[0].amountCNY,227);
  assert.ok((await searchAccommodationCatalog({...stay,anchors:["崂山"]},env)).cached);
  await searchAccommodationCatalog({...stay,childrenAges:[7]},env);
  assert.equal(mock.mock.callCount(),2);
  assert.equal((await searchAccommodationCatalog(stay,{})).hotels.length,0);
});
test("flight check is a range, never an invented service, dates and airports reverse", async()=>{
  const result=await searchTransportOptions({origin:"上海浦东",destination:"大阪",modes:["flight"],
    departureDate:stay.checkIn,returnDate:stay.checkOut,originCoordinate:{latitude:31,longitude:121},destinationCoordinate:{latitude:34.68,longitude:135.5}});
  assert.deepEqual(result.options,[]);
  const [out,back]=result.flightReferences;
  assert.ok(out.lowCNY>0 && out.highCNY>out.lowCNY);
  assert.deepEqual([out.from,out.to,back.from,back.to],["PVG","KIX","KIX","PVG"]);
  assert.equal(new URL(back.links[0].url).searchParams.get("ddate"),stay.checkOut);
});
test("only exact city plus attraction gets an admission reference",()=>{
  const city=knowledge.cities.find(c=>c.places.some(p=>p.ticket==="免费"));
  const name=city.places.find(p=>p.ticket==="免费").name;
  const query=destination=>referenceTickets({destination,attractions:[{id:"p",name}]}).quotes;
  assert.equal(query(city.city)[0].amountCNY,0);
  assert.equal(query(city.city)[0].kind,"indicative");
  assert.deepEqual(query("未知"),[]);
});
