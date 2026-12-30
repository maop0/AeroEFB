// Read-only check of an already running MSFS bridge. Never starts a demo or changes the flight.
import assert from "node:assert/strict";
import { once } from "node:events";
import { setTimeout as delay } from "node:timers/promises";

const port = Number(process.argv[2] || 8380);
assert.ok(Number.isInteger(port) && port > 0 && port <= 65535);
const base = "http://127.0.0.1:" + port + "/api/v1/";
async function get(path) {
  const res = await fetch(base + path, {signal: AbortSignal.timeout(15000)});
  if (path === "flightplan" && res.status === 204) return null;
  assert.equal(res.status, 200, path + " HTTP " + res.status);
  return res.json();
}
const status = await get("status");
console.log("Bridge", status.mode, status.state);
assert.equal(status.mode, "msfs", "Requires a real simulator connection");
assert.ok(status.connected && status.valid, "Load a flight in MSFS before running this check");
const snapshot = await get("telemetry");
const plan = await get("flightplan");
const ws = new WebSocket(base.replace("http:", "ws:") + "stream");
const received = [];
ws.onmessage = e => received.push(JSON.parse(e.data));
try {
  await once(ws, "open", {signal: AbortSignal.timeout(4000)});
  await delay(3000);
  assert.equal(ws.readyState, WebSocket.OPEN);
} finally {
  ws.close();
}
assert.equal(received[0]?.mode, "msfs");
assert.deepEqual(received[1]?.plan, plan);
const frames = received.filter(m => m.type === "telemetry");
assert.ok(frames.length >= 2, "No new telemetry");
for (const [i,f] of frames.entries()) {
  assert.equal(f.version, 1);
  assert.ok(Math.abs(f.position.lat) <= 90 && Math.abs(f.position.lon) <= 180);
  assert.ok([f.speed.gsKt, f.attitude.headingTrue, f.position.altitudeFt].every(Number.isFinite));
  if (i) assert.ok(f.sequence > frames[i-1].sequence, "Repeated or reordered frame");
}
const last = frames.at(-1);
const scans = received.filter(m => m.type === "traffic" && m.timestamp);
assert.ok(scans.length >= 2, "No fresh SimConnect traffic scans");
for (const [i,scan] of scans.entries()) {
  assert.equal(scan.version,1);
  if (i) assert.ok(Date.parse(scan.timestamp)>Date.parse(scans[i-1].timestamp));
  assert.equal(new Set(scan.targets.map(t=>t.id)).size,scan.targets.length);
  for (const t of scan.targets) {
    assert.ok(t.id>0 && t.callsign.trim());
    assert.ok(Math.abs(t.lat)<=90 && Math.abs(t.lon)<=180);
    assert.ok(t.headingTrue>=0 && t.headingTrue<360);
    assert.ok(Number.isFinite(t.gsKt) && Number.isFinite(t.altitudeFt));
    assert.equal(typeof t.onGround,"boolean");
    const {model,engines,outline,spanM,lengthM}=t.icon;
    assert.ok(spanM>0 && lengthM>0);
    const span=Math.max(...outline.filter((_,i)=>i%2===0));
    const length=Math.max(...outline.filter((_,i)=>i%2===1));
    assert.ok(Math.abs(span/length-spanM/lengthM)<0.02,model+" silhouette aspect ratio");
    assert.ok(model && outline.length>=12 && outline.length%2===0);
    assert.ok(outline.every(n=>Number.isInteger(n) && Math.abs(n)<=250));
    if (/^(A380|A388|B747|A340)/.test(model)) assert.equal(engines,4);
    if (/^(A320|B737|A350)/.test(model)) assert.equal(engines,2);
  }
}
const traffic = await get("traffic");
assert.equal(traffic.type,"traffic");
assert.ok(Math.abs(Date.now()-Date.parse(traffic.timestamp))<3000);
console.log(scans.length,"traffic scans / 3 s,",traffic.targets.length,"nearby aircraft",
            traffic.targets.map(t=>t.callsign).join(" "));
if (last.avionics) {
  const a = await get("avionics");
  assert.equal(a.source,last.avionics.source);
  assert.equal(a.hasFullPlan,false);
  console.log("Avionics response", a.routeState,a.departureIcao,a.arrivalIcao);
  if (plan?.source==="MSFS AVIONICS") {
    if (a.departureIcao) assert.equal(a.departureIcao, plan.origin);
    if (a.arrivalIcao) assert.equal(a.arrivalIcao, plan.destination);
    assert.ok(Array.isArray(plan.reportedLegs));
    console.log("Reported enroute fixes",plan.reportedLegs.join(" "));
  }
  if (process.argv[5]) {
    assert.equal(plan?.source,"MSFS AVIONICS","Missing native avionics reply");
    const native = await get("avionics/route");
    assert.equal(native.source,"MSFS AVIONICS");
    const expectedDestination=process.argv[4]==="-" ? "" : process.argv[4];
    assert.equal(native.origin, process.argv[3]);
    assert.equal(native.destination,expectedDestination);
    assert.equal(plan.origin,native.origin);
    assert.equal(plan.destination,native.destination);
    if (!expectedDestination) assert.equal(plan.trailingDiscontinuity,native.trailingDiscontinuity);
    assert.deepEqual(native.legs.map(leg=>leg.ident),plan.reportedLegs);
    let previous=-1, lastFix=-1;
    for (const ident of process.argv.slice(5)) {
      const idx=native.legs.findIndex((leg,i)=>i>previous && leg.ident===ident);
      assert.ok(idx>previous,"Missing or out of order in native response: "+ident);
      const pos=plan.waypoints.findIndex((f,i)=>i>lastFix && f.ident===ident);
      assert.ok(pos>lastFix,"Missing or out of order on map: "+ident);
      const location=native.legs[idx].location;
      if (location) {
        assert.equal(plan.waypoints[pos].lat,location.lat);
        assert.equal(plan.waypoints[pos].lon,location.lon);
      }
      previous=idx; lastFix=pos;
    }
    assert.ok(plan.waypoints.every(f=>f.ident!=="DISCONTI"));
    console.log("Destination",native.destination||"unset","trailing discontinuity",plan.trailingDiscontinuity);
  }
  assert.ok(!a.dashed || a.selectedDegrees == null);
  assert.ok(a.ilsMhz == null || a.ilsMhz>=108 && a.ilsMhz<112);
  console.log(a.source,a.selector,a.selectedDegrees??"---",a.managed?"managed":"selected","ILS",a.ilsMhz,
              "FMGS",a.from,"→",a.to, "plan NM",a.planDistanceNm);
  if (last.navigation) {
    const n=last.navigation;
    assert.equal(plan.waypoints[n.index].ident,n.ident);
    assert.ok(["DIR EST","FMGS EST","TRACK EST"].includes(n.method));
    console.log(n.method,n.ident,n.distanceNm.toFixed(2),"NM");
  }
  if (a.guidance) {
    for (const axis of [a.guidance.localizer,a.guidance.glideslope])
      assert.ok(["unknown","armed","captured"].includes(axis));
    console.log("AP guidance",a.guidance);
  }
}
if (process.argv[5]) assert.ok(last.avionics, "A330 telemetry unavailable");
assert.ok(last.sequence > snapshot.sequence && Math.abs(Date.now() - Date.parse(last.timestamp)) < 3000);
console.log(frames.length, "frames / 3 s", frames[0].sequence, "→", last.sequence);
console.log(last.aircraft, last.position, {onGround:last.onGround, gsKt:last.speed.gsKt, magnetic:last.attitude.headingMagnetic});
if (plan) {
  console.log(plan.source, plan.origin, plan.departureRunway ?? "", "→", plan.destination,
              plan.arrivalRunway ?? "", plan.waypoints.length, "points");
  if (plan.endpointsOnly) {
    assert.equal(plan.waypoints.length, 2);
    assert.equal(plan.waypoints[1].breakBefore, true);
    assert.equal(last.navigation, null);
  }
}
// Compare the simulated aircraft reference point to the nearest runway segment, in local metres.
function distance([[ax,ay],[bx,by]]) {
  const {lat, lon} = last.position;
  const metre = 111195, east = metre * Math.cos(lat * Math.PI / 180);
  const dx = (bx-ax)*east, dy = (by-ay)*metre;
  const x = (lon-ax)*east, y = (lat-ay)*metre;
  const t = Math.max(0, Math.min(1, (dx*x+dy*y)/(dx*dx+dy*dy)));
  return Math.hypot(x-t*dx, y-t*dy);
}
for (const code of new Set(process.argv.slice(3,5))) {
  if (code==="-") continue;
  assert.match(code, /^[A-Z0-9]{4}$/);
  const airport = await get("airports/" + code + "/layout");
  assert.equal(airport.source, "MSFS");
  assert.equal(airport.icao, code);
  const byKind = kind => airport.features.filter(f => f.properties.kind === kind);
  const runways = byKind("runway");
  console.log(code, airport.name, runways.length, "runways,", byKind("stand").length, "stands,",
              byKind("taxi").length, "taxi segments,", airport.frequencies.length, "frequencies");
  const nearest = runways.map(r => ({name:r.properties.name, metres:distance(r.geometry.coordinates)}))
    .sort((a,b) => a.metres-b.metres)[0];
  if (nearest?.metres < 5000) console.log("Nearest runway", nearest.name, nearest.metres.toFixed(1), "m");
}
console.log("Live MSFS HTTP + WebSocket checks passed");
