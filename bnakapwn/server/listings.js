'use strict';
// Seed inventory + search for the listings board. Everything is in memory; each
// team gets its own container, so user-posted listings never leak across teams.

const DISTRICTS = [
  'Kentron', 'Arabkir', 'Ajapnyak', 'Davtashen', 'Nor Nork', 'Malatia-Sebastia',
  'Shengavit', 'Avan', 'Erebuni', 'Kanaker-Zeytun',
];
const TAGS = ['balcony', 'furnished', 'pets ok', 'parking', 'new building', 'air conditioning', 'elevator', 'city view'];

const SEED = [
  ['Sunny 2-room near Cascade', 'Kentron', 'Tamanyan St', 650, 2, 64, 5, 9, ['balcony', 'furnished', 'city view'], 'Bright corner flat two minutes from the Cascade. Renovated kitchen, new windows, quiet courtyard side.', 'Ani', 205],
  ['Studio with loft bed', 'Kentron', 'Pushkin St', 420, 1, 31, 3, 5, ['furnished', 'air conditioning'], 'Compact studio in an old stone building. Loft bed frees up the living space. Ideal for one.', 'Gor', 32],
  ['Family 3-room, new building', 'Arabkir', 'Komitas Ave', 900, 3, 98, 11, 16, ['new building', 'elevator', 'parking', 'balcony'], 'Three bedrooms, two bathrooms, underground parking spot included. School and park across the street.', 'Mariam', 160],
  ['Quiet 2-room by the park', 'Arabkir', 'Kievyan St', 560, 2, 58, 2, 9, ['pets ok', 'balcony'], 'Green view over the park, cats and small dogs welcome. Gas heating, recently replaced boiler.', 'Tigran', 120],
  ['Cozy 1-room, metro 5 min', 'Ajapnyak', 'Halabyan St', 330, 1, 38, 4, 9, ['furnished'], 'Furnished one-room close to Barekamutyun metro. Washing machine, fridge, fast internet.', 'Lilit', 45],
  ['Bright 2-room with city view', 'Ajapnyak', 'Margaryan St', 480, 2, 61, 13, 14, ['city view', 'elevator', 'air conditioning'], 'High floor with a wide view of Ararat on clear days. Two AC units, new elevator.', 'Arman', 270],
  ['Garden-level 3-room', 'Davtashen', '3rd District', 610, 3, 84, 1, 9, ['pets ok', 'parking'], 'Ground floor with a small private garden. Good for families with pets. Free street parking.', 'Narek', 95],
  ['Renovated 2-room, top floor', 'Davtashen', 'Davtashen Bridge Rd', 520, 2, 66, 9, 9, ['balcony', 'furnished'], 'Top floor, fully renovated last year. Big closed balcony, works as an office.', 'Sona', 15],
  ['Spacious 4-room for sharing', 'Nor Nork', 'Gai Ave', 700, 4, 112, 6, 12, ['elevator', 'balcony'], 'Four separate rooms, good for students or a shared flat. Two balconies, bus stop outside.', 'Hayk', 140],
  ['1-room near the market', 'Nor Nork', 'Bagratunyats St', 290, 1, 35, 2, 5, [], 'Simple, clean, affordable. Five minutes to the market and the bus terminal.', 'Karen', 300],
  ['Modern 2-room, gated complex', 'Malatia-Sebastia', 'Sebastia St', 590, 2, 70, 7, 12, ['new building', 'parking', 'air conditioning', 'elevator'], 'Gated complex with security and a playground. Underfloor heating, parking spot.', 'Elen', 60],
  ['Budget studio', 'Malatia-Sebastia', 'Raffi St', 250, 1, 27, 1, 5, ['pets ok'], 'Small studio, ground floor, own entrance. Pets welcome. Utilities around 20k AMD in winter.', 'Vahe', 210],
  ['3-room with two balconies', 'Shengavit', 'Shirak St', 540, 3, 90, 4, 9, ['balcony', 'parking'], 'Two balconies, separate kitchen, storage room. Covered parking in the yard.', 'Anahit', 75],
  ['Furnished 2-room near metro', 'Shengavit', 'Garegin Nzhdeh Sq', 470, 2, 57, 6, 9, ['furnished', 'air conditioning'], 'Right next to Garegin Nzhdeh metro. Furnished, AC in the bedroom, dishwasher.', 'Levon', 20],
  ['Hillside 3-room, fresh air', 'Avan', 'Acharyan St', 500, 3, 86, 8, 9, ['city view', 'balcony'], 'Higher up the hill, cooler in summer. Long balcony with a view over the city.', 'Gayane', 130],
  ['Quiet 1-room in Avan', 'Avan', 'Khudyakov St', 280, 1, 40, 3, 5, ['pets ok'], 'Quiet street, friendly neighbours. Long-term tenants preferred.', 'Samvel', 250],
  ['Big 3-room, long-term', 'Erebuni', 'Erebuni St', 520, 3, 95, 5, 9, ['balcony', 'elevator'], 'Large three-room for long-term rent, unfurnished so you can bring your own.', 'Ruzanna', 180],
  ['2-room near the airport road', 'Erebuni', 'Artashisyan St', 380, 2, 55, 2, 5, ['parking'], 'Convenient for frequent flyers. Free parking, small grocery downstairs.', 'Artur', 225],
  ['Penthouse 3-room with terrace', 'Kanaker-Zeytun', 'Azatutyan Ave', 1200, 3, 130, 15, 15, ['new building', 'city view', 'elevator', 'air conditioning', 'parking'], 'Penthouse with a large terrace and panoramic views. Two parking spots, concierge.', 'Diana', 40],
  ['2-room, walking to the center', 'Kanaker-Zeytun', 'Nansen St', 450, 2, 60, 4, 9, ['furnished', 'balcony'], 'Twenty minutes on foot to the Opera. Furnished, new mattress, balcony with plants.', 'Aram', 110],
  ['Designer 1-room, Northern Ave', 'Kentron', 'Northern Ave', 800, 1, 52, 7, 10, ['new building', 'furnished', 'air conditioning', 'elevator'], 'Designer interior on Northern Avenue. Doorman, gym in the building, short walks to everything.', 'Nare', 8],
  ['Old Yerevan 2-room', 'Kentron', 'Abovyan St', 600, 2, 72, 2, 3, ['city view'], 'High ceilings, original wooden floors, tuff stone walls. Character over convenience.', 'Hrant', 190],
  ['3-room near Komitas park', 'Arabkir', 'Vagharshyan St', 750, 3, 88, 3, 9, ['balcony', 'pets ok', 'parking'], 'Big kitchen-living room, three bedrooms, ten minutes to the park. Dogs fine.', 'Astghik', 70],
  ['Starter studio near university', 'Ajapnyak', 'Sasna Tsrer St', 230, 1, 25, 5, 9, ['furnished'], 'Small furnished studio, fifteen minutes to the university by bus. Utilities included.', 'Mher', 280],
];

const listings = SEED.map((r, i) => ({
  id: 1001 + i,
  title: r[0], district: r[1], street: r[2], price: r[3], rooms: r[4], area: r[5],
  floor: r[6], floors: r[7], tags: r[8], description: r[9], owner: r[10],
  posted: new Date(Date.UTC(2026, 11, 1) - r[11] * 3600e3).toISOString(),
  hue: (i * 47) % 360,
}));
let nextId = 1001 + listings.length;
const USER_CAP = 300;            // user-posted listings kept per container
let userCount = 0;

function card(l) {
  const { description, ...c } = l;
  c.excerpt = description.length > 120 ? description.slice(0, 117) + '...' : description;
  return c;
}

function num(v) {
  const n = typeof v === 'string' ? Number(v) : v;
  return typeof n === 'number' && Number.isFinite(n) ? n : undefined;
}

// Multi-value fields arrive as a comma-joined string from the UI (so a normal
// request body stays flat); an array is accepted too.
function asList(v) {
  if (Array.isArray(v)) return v;
  if (typeof v === 'string') return v.split(',').map((s) => s.trim()).filter(Boolean);
  return [];
}

const SORTS = {
  newest:     (a, b) => b.posted.localeCompare(a.posted),
  price_asc:  (a, b) => a.price - b.price,
  price_desc: (a, b) => b.price - a.price,
  area_desc:  (a, b) => b.area - a.area,
};

// Filters come from the request body; anything unexpected is ignored rather
// than rejected so old clients keep working.
function search(f) {
  if (!f || typeof f !== 'object' || Array.isArray(f)) f = {};
  const q = typeof f.q === 'string' ? f.q.trim().toLowerCase() : '';
  const districts = asList(f.district).filter((d) => typeof d === 'string');
  const rooms = asList(f.rooms).map(num).filter((n) => n !== undefined);
  const tags = asList(f.tags).filter((t) => typeof t === 'string');
  const minP = num(f.min_price), maxP = num(f.max_price);
  const perPage = Math.min(Math.max(num(f.per_page) || 12, 1), 48);
  const page = Math.max(Math.floor(num(f.page) || 1), 1);

  let out = listings.filter((l) =>
    (!q || (l.title + ' ' + l.street + ' ' + l.description).toLowerCase().includes(q)) &&
    (!districts.length || districts.includes(l.district)) &&
    (!rooms.length || rooms.some((r) => (r >= 4 ? l.rooms >= 4 : l.rooms === r))) &&
    tags.every((t) => l.tags.includes(t)) &&
    (minP === undefined || l.price >= minP) &&
    (maxP === undefined || l.price <= maxP));
  out.sort(SORTS[f.sort] || SORTS.newest);
  return { total: out.length, page, results: out.slice((page - 1) * perPage, page * perPage).map(card) };
}

function get(id) {
  return listings.find((l) => l.id === id);
}

function str(v, max) {
  return typeof v === 'string' && v.trim() && v.length <= max ? v.trim() : null;
}

function create(b) {
  if (!b || typeof b !== 'object') return { error: 'expected an object' };
  const title = str(b.title, 80), description = str(b.description, 2000), owner = str(b.owner, 40);
  const price = num(b.price), rooms = num(b.rooms), area = num(b.area);
  if (!title || !description || !owner) return { error: 'title, description and owner are required' };
  if (!DISTRICTS.includes(b.district)) return { error: 'unknown district' };
  if (!(price > 0 && price < 100000)) return { error: 'price out of range' };
  if (!(Number.isInteger(rooms) && rooms >= 1 && rooms <= 10)) return { error: 'rooms out of range' };
  if (!(area > 0 && area < 2000)) return { error: 'area out of range' };
  const tags = asList(b.tags).filter((t) => TAGS.includes(t));
  const floors = Math.min(Math.max(Math.floor(num(b.floors) || 5), 1), 40);
  const floor = Math.min(Math.max(Math.floor(num(b.floor) || 1), 1), floors);

  const l = {
    id: nextId++, title, district: b.district, street: str(b.street, 60) || b.district,
    price, rooms, area, floor, floors, tags: [...new Set(tags)], description, owner,
    posted: new Date().toISOString(), hue: Math.floor(Math.random() * 360), user: true,
  };
  if (userCount >= USER_CAP) {
    listings.splice(listings.findIndex((x) => x.user), 1);
  } else {
    userCount++;
  }
  listings.push(l);
  return { id: l.id };
}

module.exports = { DISTRICTS, TAGS, search, get, create, count: () => listings.length };
