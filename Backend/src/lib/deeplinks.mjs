import codes from "./flight-city-codes.json" with { type: "json" };

function link(provider, title, base, fields) {
  const url = new URL(base);
  for (const [key, value] of Object.entries(fields))
    if (value !== undefined && value !== null && value !== "") url.searchParams.set(key, String(value));
  return { provider, title, url: url.href };
}

const brands = [
  [/希尔顿|Hilton|Hampton|欢朋|DoubleTree/i, "https://www.hilton.com/zh-hans/search/"],
  [/雅高|索菲特|美居|诺富特|Accor|Sofitel|Novotel/i, "https://all.accor.com/booking/zh/accor/search-results.shtml"],
  [/万豪|喜来登|威斯汀|Marriott|Westin|Sheraton/i, "https://www.marriott.com/search/findHotels.mi"],
  [/洲际|智选假日|皇冠假日|IHG|InterContinental/i, "https://www.ihg.com/hotels/cn/zh/find-hotels/hotel/list"]
];
export function hotelLinks({destination, checkIn, checkOut, adults, rooms, childrenAges = []}, hotel) {
  const common = { cityName: destination, keyword: hotel.name, checkIn, checkOut, adults, rooms,
    children: childrenAges.length, childAges: childrenAges.join(",") };
  const links = [
    link("ctrip", "携程", "https://m.ctrip.com/webapp/hotel/hotellist", { ...common, city: destination, checkin: checkIn, checkout: checkOut, adult: adults, room: rooms }),
    link("fliggy", "飞猪", "https://hotel.fliggy.com/hotel_list3.htm", { ...common, city: destination, checkInDate: checkIn, checkOutDate: checkOut, q: hotel.name }),
    link("meituan", "美团", "https://i.meituan.com/awp/h5/hotel/search/search.html", { ...common, query: hotel.name, checkInDate: checkIn, checkOutDate: checkOut }),
    link("qunar", "去哪儿", "https://hotel.qunar.com/cn/list.htm", { ...common, cityName: destination, fromDate: checkIn, toDate: checkOut, q: hotel.name })
  ];
  const brand = brands.find(([re]) => re.test([hotel.brand, hotel.name].join(" ")));
  if (brand) links.push(link("official", "品牌官网", brand[1], { ...common,
    query: [destination, hotel.name].join(" "), arrivalDate: checkIn, departureDate: checkOut,
    destinationAddress: [destination, hotel.name].join(" "), numberOfRooms: rooms, numberOfGuests: adults }));
  return links;
}

const airports = { 上海浦东:"PVG",上海虹桥:"SHA",北京大兴:"PKX",北京首都:"PEK",成都天府:"TFU",成都双流:"CTU",
  北京:"PEK",上海:"SHA",成都:"CTU",香港:"HKG",澳门:"MFM",台北:"TPE",东京:"HND",成田:"NRT",东京成田:"NRT",
  大阪:"KIX",京都:"KIX",名古屋:"NGO",福冈:"FUK",札幌:"CTS",冲绳:"OKA",首尔:"ICN",釜山:"PUS",济州:"CJU",
  新加坡:"SIN",曼谷:"BKK",清迈:"CNX",普吉岛:"HKT",河内:"HAN",胡志明市:"SGN",岘港:"DAD",吉隆坡:"KUL",
  马尼拉:"MNL",巴厘岛:"DPS",峇厘岛:"DPS",雅加达:"CGK",苏州:"WUX",无锡:"WUX" };
export function airportCode(city) {
  const name = city.trim().replace(/(国际)?机场$|市$/u, "");
  if (/^[A-Z]{3}$/.test(name)) return name;
  return Object.hasOwn(airports, name) ? airports[name] : Object.hasOwn(codes, name) ? codes[name] : null;
}

export function flightLinks({origin, destination, date, adults, childrenAges = []}) {
  const from = airportCode(origin), to = airportCode(destination);
  const params = { fromCity: origin, toCity: destination, adults, children: childrenAges.length, date };
  return [
    link("ctrip", "携程", "https://m.ctrip.com/html5/flight/taro/first", { ...params, dcode: from, acode: to, ddate: date }),
    link("fliggy", "飞猪", "https://sjipiao.fliggy.com/flight_search_result.htm", { ...params, depCity: origin, arrCity: destination, depCityCode: from, arrCityCode: to, depDate: date, tripType: 0 }),
    link("qunar", "去哪儿", "https://flight.qunar.com/site/oneway_list.htm", { ...params, from, to, fromDate: date }),
    link("umetrip", "航旅纵横", "https://www.umetrip.com/", { ...params, dep: from, arr: to, depDate: date })
  ];
}

export function railwayLink(from, to, date) {
  return link("12306", "铁路 12306", "https://kyfw.12306.cn/otn/leftTicket/init", {
    linktypeid: "dc", fs: [from.name, from.code].join(","), ts: [to.name, to.code].join(","), date, flag: "N,N,Y"
  });
}
