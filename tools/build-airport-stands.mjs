import { readFileSync, writeFileSync } from "node:fs";

const files = process.argv.slice(2);
if (!files.length) throw new Error("Provide Overpass JSON extracts covering the world.");

function distinctEnds(geometry) {
  const first = geometry[0];
  const last = geometry.at(-1);
  return first && last && (first.lat !== last.lat || first.lon !== last.lon);
}

const wrap = lon => ((lon + 180) % 360 + 360) % 360 - 180;
const cellKey = (lon, lat) => `${wrap(lon)},${lat}`;
const taxiNodes = new Set();
const terminalEdges = new Map();
const terminalObjects = new Set();

function indexTerminal(element) {
  const id = `${element.type}/${element.id}`;
  if (terminalObjects.has(id)) return;
  terminalObjects.add(id);
  const outlines = element.type === "way"
    ? [element.geometry]
    : element.members?.filter(member => member.role === "outer").map(member => member.geometry) ?? [];
  for (const outline of outlines) {
    for (let i = 1; i < (outline?.length ?? 0); i++) {
      const a = outline[i - 1], b = outline[i];
      if (!a || !b) continue;
      const endLon = a.lon + wrap(b.lon - a.lon);
      for (let lon = Math.floor(Math.min(a.lon, endLon)); lon <= Math.floor(Math.max(a.lon, endLon)); lon++) {
        for (let lat = Math.floor(Math.min(a.lat, b.lat)); lat <= Math.floor(Math.max(a.lat, b.lat)); lat++) {
          const key = cellKey(lon, lat);
          const edges = terminalEdges.get(key) ?? [];
          edges.push([a, b]);
          terminalEdges.set(key, edges);
        }
      }
    }
  }
}

function terminalAnchor(stop, approach) {
  if (Math.abs(stop.lat) > 85) return;
  const metresPerLatitude = 111195;
  const metresPerLongitude = metresPerLatitude * Math.cos(stop.lat * Math.PI / 180);
  const local = point => [wrap(point.lon - stop.lon) * metresPerLongitude,
    (point.lat - stop.lat) * metresPerLatitude];
  const [fromX, fromY] = local(approach);
  const approachLength = Math.hypot(fromX, fromY);
  if (!approachLength || metresPerLongitude <= 0) return;
  // A terminal front within 60 m and ahead of the stop can carry the label.
  const reach = 60;
  const west = Math.floor(stop.lon - reach / metresPerLongitude);
  const east = Math.floor(stop.lon + reach / metresPerLongitude);
  const south = Math.floor(stop.lat - reach / metresPerLatitude);
  const north = Math.floor(stop.lat + reach / metresPerLatitude);
  let bestDistance = reach, anchor;
  for (let lon = west; lon <= east; lon++) {
    for (let lat = south; lat <= north; lat++) {
      for (const [a, b] of terminalEdges.get(cellKey(lon, lat)) ?? []) {
        const [x, y] = local(a), [endX, endY] = local(b);
        const dx = endX - x, dy = endY - y;
        const lengthSquared = dx * dx + dy * dy;
        if (!lengthSquared) continue;
        const fraction = Math.max(0, Math.min(1, -(x * dx + y * dy) / lengthSquared));
        const u = x + fraction * dx, v = y + fraction * dy;
        const distance = Math.hypot(u, v);
        // Keep terminal edges to the side of, or behind, the aircraft out of the match.
        if (distance >= bestDistance || u * fromX + v * fromY > -.5 * distance * approachLength) continue;
        bestDistance = distance;
        anchor = {lon: wrap(stop.lon + u / metresPerLongitude), lat: stop.lat + v / metresPerLatitude};
      }
    }
  }
  return anchor;
}

function standPosition(element) {
  if (element.type === "node") return element;
  const geometry = element.geometry ?? [];
  if (element.type === "way" && distinctEnds(geometry)) {
    const first = geometry[0], last = geometry.at(-1);
    const firstOnTaxiway = taxiNodes.has(element.nodes?.[0]);
    const lastOnTaxiway = taxiNodes.has(element.nodes?.at(-1));
    const reversed = lastOnTaxiway && !firstOnTaxiway;
    const stop = reversed ? first : last;
    const approach = reversed ? geometry[1] : geometry.at(-2);
    return {...stop, anchor: terminalAnchor(stop, approach)};
  }
  const bounds = element.bounds;
  if (bounds && (element.type === "way" || element.tags.type === "multipolygon")) {
    return {
      lat: (bounds.minlat + bounds.maxlat) / 2,
      lon: (bounds.minlon + bounds.maxlon) / 2
    };
  }
}

const extracts = files.map(file => {
  const data = JSON.parse(readFileSync(file, "utf8"));
  if (!Array.isArray(data.elements) || data.remark || !data.osm3s?.timestamp_osm_base) {
    throw new Error(`Invalid or incomplete Overpass extract: ${file}`);
  }
  return data;
});
for (const {elements} of extracts) {
  for (const element of elements) {
    // The context query emits only IDs for nodes shared by stands and taxiways.
    if (element.type === "node" && element.lat === undefined && !element.tags) taxiNodes.add(element.id);
    const tags = element.tags;
    if (tags?.aeroway === "terminal" || tags?.building === "terminal") indexTerminal(element);
  }
}

const positions = new Map();
const timestamps = [];
const objects = new Set();
for (const data of extracts) {
  if (data.elements.some(element => element.tags?.aeroway === "parking_position")) {
    timestamps.push(data.osm3s.timestamp_osm_base);
  }
  for (const element of data.elements) {
    const ref = element.tags?.ref?.trim();
    if (element.tags?.aeroway !== "parking_position" || !ref || !/[\p{L}\p{N}]/u.test(ref)) continue;
    const id = `${element.type}/${element.id}`;
    if (objects.has(id)) continue;
    const point = standPosition(element);
    if (!Number.isFinite(point?.lon) || !Number.isFinite(point?.lat) ||
        Math.abs(point.lon) > 180 || Math.abs(point.lat) > 85) continue;
    objects.add(id);
    const stop = JSON.stringify([ref, point.lon.toFixed(6), point.lat.toFixed(6)]);
    const existing = positions.get(stop);
    if (!existing || (point.anchor && !existing.point.anchor)) positions.set(stop, {ref, point});
  }
}
const buckets = new Map();
for (const {ref, point} of positions.values()) {
  const display = point.anchor ?? point;
  const lon = Number(display.lon.toFixed(6));
  const lat = Number(display.lat.toFixed(6));
  const key = cellKey(Math.floor(lon), Math.floor(lat));
  const bucket = buckets.get(key) ?? new Set();
  bucket.add(JSON.stringify([ref, lon, lat]));
  buckets.set(key, bucket);
}
const dates = [...new Set(timestamps.map(time => time.slice(0, 10)))].sort();
const contents = [
  '"use strict";',
  "",
  "// Generated by tools/build-airport-stands.mjs.",
  `// OpenStreetMap parking_position features with ref, ${dates.join(" to ")}.`,
  "// Label anchors use taxiway connections and terminal outlines when available.",
  "// © OpenStreetMap contributors. Data licensed under ODbL 1.0.",
  "// https://www.openstreetmap.org/copyright",
  "const airportStandCoordinates = {"
];
let total = 0;
for (const [key, bucket] of [...buckets].sort(([a], [b]) => a < b ? -1 : 1)) {
  total += bucket.size;
  contents.push(`  "${key}": [`, ...[...bucket].sort().map(row => "    " + row + ","), "  ],");
}
if (!total) throw new Error("No numbered OpenStreetMap parking positions found.");
const output = new URL("../windows-bridge/wwwroot/map/airport-stands.js", import.meta.url);
writeFileSync(output, [...contents, "};", ""].join("\n"));
console.log(`${total} numbered parking positions in ${buckets.size} cells.`);
