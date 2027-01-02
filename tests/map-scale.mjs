// Exercise the actual panel transforms without a browser or simulator.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createContext, runInContext } from "node:vm";

const ctx = {
  save(){}, restore(){}, translate(){}, rotate(){}, scale(){}, stroke(){}, fill(){},
  measureText(){return {width:42}}, strokeText(){}, fillText(){}
};
const element = {clientWidth:900,clientHeight:600,append(){},classList:{toggle(){}},getContext:()=>ctx};
const page = createContext({
  document:{querySelector:()=>element,createElement:()=>element},
  WebSocket:class {}, ResizeObserver:class {observe(){}}, Path2D:class {lineTo(){} closePath(){}},
  URLSearchParams, location:{search:""}, fetch:()=>new Promise(()=>{}), setInterval(){}
});
const run = code => runInContext(code,page);
for (const script of ["map/airport-stands","map/airports","map/zuck-stands","map/positron","map/map","panel"]) {
  run(readFileSync(new URL("../windows-bridge/wwwroot/"+script+".js",import.meta.url),"utf8"));
}
run(`
  layout={metresPerDegree:111195*Math.cos(51.47*rad)};
  const jumbo=silhouette({spanM:79.75,lengthM:72.72,outline:[0,-210,230,50,0,210]});
  plane={position:{lat:51.47,lon:0}};
  focus=xy(plane.position);
`);
const close = (actual,expected) => assert.ok(Math.abs(actual-expected)<1e-6,actual+" vs "+expected);
for (const ppm of [.05,.5,1,2,3.5]) {
  run("scale=layout.metresPerDegree*"+ppm);
  for (const own of [true,false]) {
    const {sx,sy}=run("aircraftSize(jumbo,"+own+")");
    const expected=Math.max(14,79.75*ppm);
    close(46*sx,expected);
    close(42*sy,expected*72.72/79.75);
  }
}
run(`
  scale=layout.metresPerDegree*.2;
  traffic=[0,45].map((offset,id)=>({id,lat:51.47,lon:(100+offset)/layout.metresPerDegree,
    headingTrue:270,callsign:"Test"+id,shape:{spanM:35.8,lengthM:37.57,halfSpan:13,halfLength:14}}));
  drawTraffic([]);
`);
const [a,b]=run("visibleTargets");
close(b.x-a.x,9);
close(a.size.radius,4);
assert.ok(a.size.radius+b.size.radius<b.x-a.x);
run("scale*=5;drawTraffic([])");
close(run("visibleTargets[0].size.radius*2"),37.57);
console.log("Airport scale, minimum size and adjacent stands passed");

run(`
  const styled=airportStyle({layers:[
    {id:"background",type:"background"},
    {id:"building",type:"fill","source-layer":"building",paint:{}},
    {id:"old-runway",type:"line","source-layer":"aeroway"},
    {id:"road",type:"line"},
    {id:"city",type:"symbol"}
  ]});
`);
const ids=Array.from(run("styled.layers.map(l=>l.id)"));
assert.ok(!ids.includes("old-runway"));
for(const layer of ["apron","taxiway","taxi-area","runway","runway-area"]) {
  const spec=run('styled.layers.find(l=>l.id==="osm-'+layer+'")');
  assert.equal(spec.source,"openmaptiles");
  assert.equal(spec["source-layer"],"aeroway");
}
assert.ok(ids.indexOf("road")<ids.indexOf("osm-runway"));
assert.ok(ids.indexOf("building")>ids.indexOf("osm-apron"));
assert.ok(ids.indexOf("building")<ids.indexOf("city"));
run("bearing=90;scale=1000;focus=[179.99,0]");
const [x,y]=run("loc([-179.99,0])");
close(x,450);close(y,280);
run("setLayout({icao:'VHHH',source:'DEMO',center:{lon:113.9185,lat:22.308},features:[]})");
assert.equal(run("bearing"),0);
assert.ok(run("scale*360/512")>=2**12);
run("drawLayout(true)"); // No synthetic paths over the OSM airport.
console.log("Positron airport layers, rotated dateline and demo framing passed");

assert.ok(!ids.includes("osm-runway-ref"));
const signs=[];
ctx.fillRect=()=>{};
ctx.fillText=(text,x,y)=>signs.push({text,x,y});
run(`
  const way=(ref,a,b,kind="runway")=>({properties:{class:kind,ref},
    geometry:{type:"LineString",coordinates:[a,b]}});
  osmLabels=airportReferences([
    way("25R/07L",[.024,.008],[0,0]),
    way("07L/25R",[-.024,-.008],[.002,.001]),
    way("D7",[-.012,.02],[.012,.02],"taxiway"),
    {properties:{class:"gate",ref:"E01"},geometry:{type:"Point",coordinates:[.03,0]}}
  ]);
  airportStandCoordinates["0,-1"]=[["217",0,-.02]];
  focus=[0,0];scale=2**11*512/360;
  drawAirportLabels(true);
`);
assert.deepEqual(signs.map(s=>s.text).sort(),["07L","217","25R","D7"]);
assert.ok(signs[0].x<450 && signs[1].x>450);
signs.length=0;
run("bearing=180;drawAirportLabels(true)");
assert.ok(signs[0].x>450 && signs[1].x<450);
signs.length=0;
run("scale/=2;drawAirportLabels(true)");
assert.equal(signs.length,0);
run(`
  layout.demo=false;
  layout.stands=[{name:"A12",point:[0,-.02]}];
  layout.lines=[{name:"C3",points:[[-.001,.02],[.001,.02]]}];
  scale*=2;drawAirportLabels(true);
`);
assert.deepEqual(signs.map(s=>s.text).sort(),["07L","217","25R","C3"]);
console.log("Runway ends, rotation and stand label sources passed");
assert.deepEqual(Array.from(run("zuckStands.map(s=>s.name)")),
  Array.from({length:62},(_,i)=>String(301+i)));

run(`
  layout=undefined;
  bearing=0;scale=2**15*512/360;
  focus=zuckStands[0].point;
`);
for (const online of [true,false]) {
  signs.length=0;
  run("drawAirportLabels("+online+")");
  const first=signs.find(s=>s.text==="301");
  assert.ok(first,"The chart stand is visible without Bridge");
  close(first.x,450);close(first.y,300.5);
  assert.ok(!signs.some(s=>s.text==="E01"));
}
// Check known stand refs from several regions, using their mapped coordinates.
for (const [icao,ref,lon,lat] of [
  ["EGLL","591",-.470410,51.469855],
  ["KJFK","90",-73.784816,40.636853],
  ["VHHH","N64",113.924568,22.314665],
  // Reversed lines near a terminal and at a remote stand.
  ["VHHH","N68",113.923218,22.314991],
  ["VHHH","N70",113.922962,22.314909],
  ["VHHH","S31",113.929533,22.313524],
  ["VHHH","W124",113.923400,22.312056],
  ["YSSY","99A",151.191050,-33.934763],
  ["FAOR","P1",28.228801,-26.138875],
  ["SBGR","601",-46.472797,-23.427519]
]) {
  page.sample={icao,ref,lon,lat};
  signs.length=0;
  run(`
    setLayout({icao:sample.icao,source:"MSFS",center:sample,features:[
      {geometry:{coordinates:[sample.lon,sample.lat]},properties:{kind:"stand",name:"FAKE GATE"}}
    ]});
    focus=xy(sample);
    scale=260000;
    if (![...airportStandsInView()].some(([name,lon,lat])=>name===sample.ref && lon===sample.lon && lat===sample.lat)) {
      throw new Error("Missing mapped stand: "+sample.icao+" "+sample.ref);
    }
    drawAirportLabels(false);
  `);
  assert.ok(signs.some(s=>s.text===ref),icao+" "+ref+" stand shows without online tiles");
  assert.ok(!signs.some(s=>s.text==="FAKE GATE"),icao+" scenery names are never used as stand refs");
}

signs.length=0;
run(`
  airportStandCoordinates["-180,0"]=[["DATELINE",-179.99,0]];
  focus=[179.99,0];bearing=90;scale=2**12*512/360;
  drawAirportLabels(false);
`);
assert.ok(signs.some(s=>s.text==="DATELINE"),"Stand lookup wraps across the date line");
console.log("Worldwide and ZUCK chart stands display without online tiles or scenery names");


// VHHH has gate points and footways with the same ref (for example, 68).
// Positron's ref-length filter alone treats both footways and roads as shields.
const shieldIds = ["highway-shield-non-us","highway-shield-us-interstate","road_shield_us"];
const shieldFilter = ["<=",["get","ref_length"],6];
const roadNameFilter = ["has","name"];
page.transportationLayers = [
  ...shieldIds.map(id=>({id,type:"symbol","source-layer":"transportation_name",filter:shieldFilter})),
  {id:"highway-name-path",type:"symbol","source-layer":"transportation_name",filter:roadNameFilter}
];
const labelFilters = JSON.parse(run(`JSON.stringify(
  airportStyle({layers:transportationLayers}).layers
    .filter(l=>l["source-layer"]==="transportation_name").map(l=>l.filter)
)`));
assert.deepEqual(labelFilters,[
  ...shieldIds.map(()=>["all",shieldFilter,["!=",["get","class"],"path"]]),
  roadNameFilter
]);
assert.deepEqual(page.transportationLayers.map(l=>l.filter),[
  ...shieldIds.map(()=>shieldFilter),roadNameFilter
]);
console.log("Jet bridge road shields are suppressed without changing road name labels");

for (const bearing of [0, 19, 90, 270]) {
  run("focus=xy({lat:22.3216,lon:179.99});scale=8500;bearing="+bearing);
  for (const [x,y] of [[0,0],[450,300],[789,543]]) {
    const point=run("chartCoordinate("+x+","+y+")");
    const [u,v]=run("loc(xy({lat:"+point[0]+",lon:"+point[1]+"}))");
    close(u,x);
    close(v,y);
  }
}
console.log("Chart picker coordinate round trips passed");

run(readFileSync(new URL("../windows-bridge/wwwroot/map/ipad.js",import.meta.url),"utf8"));
Object.assign(ctx,{
  setTransform(){}, clearRect(){}, beginPath(){}, moveTo(){}, lineTo(){}, arc(){}
});
element.style = {};
page.window = {devicePixelRatio:1};
run(`
  bearing=0;
  layout=undefined;
  canvas.clientWidth=0;
  const chartViewport={
    center:[22.31,179.98],bounds:[[22.28,179.95],[22.33,180.03]],isProcedure:false
  };
  const chartState={frame:null,pins:[],paired:0,chartViewport};
  updateMap(chartState);
  canvas.clientWidth=360;
  draw();
`);
const groundScale = run("scale");
for (const [lat,lon] of [[22.28,179.95],[22.33,-179.97]]) {
  const [x,y] = run(`loc(xy({lat:${lat},lon:${lon}}))`);
  assert.ok(x>=35 && x<=325 && y>=60 && y<=540,"Airport bounds fit inside the narrow pane");
}
run("updateMap({...chartState,chartViewport:{...chartViewport,isProcedure:true}})");
close(run("wrap(focus[0]-179.98)"),0);
close(run("unmerc(focus[1])"),22.31);
assert.ok(run("scale")<groundScale/3,"Procedure view is wider and stays centered on the airport");

run("updateMap({...chartState,chartViewport:{...chartViewport,bounds:[]}})");
const fallbackScale = run("scale");
close(run("wrap(focus[0]-179.98)"),0);
run("updateMap(chartState)");
close(run("scale"),groundScale);
assert.ok(fallbackScale>0);

run("panMap(24,12);zoom(1.5)");
const userView = run("JSON.stringify([focus,scale])");
run("updateMap({...chartState,pins:[[22.31,179.98]]}); updateMap(chartState)");
assert.equal(run("JSON.stringify([focus,scale])"),userView);

run(`
  chartPicker=undefined;
  updateMap({...chartState,chartViewport:{...chartViewport,bounds:[]}});
  drag=[180,300,...focus];
  canvas.onpointerup({clientX:180,clientY:300});
  drag=null;
  updateMap(chartState);
`);
close(run("scale"),fallbackScale);
console.log("Chart airport framing, procedure zoom, delayed layout and manual view passed");

page.document.createElement=()=>({getContext:()=>({...ctx})});
ctx.drawImage=()=>{};
run(`
  chartPicker=undefined;
  canvas.clientWidth=900;
  bearing=0;focus=[0,0];scale=1;
  const world=[...airportsInView(900,600)];
`);
assert.ok(run("world.length")>80000);
assert.equal(run("world.length"),run("Object.values(airportCells).flat().length"));
assert.equal(run("new Set(world.map(p=>p.ident)).size"),run("world.length"));
assert.deepEqual(Array.from(run("Array.from(new Set(world.map(p=>p.tier))).sort()")),[0,1,2,3,4]);
run(`
  focus=xy({lat:22.31184,lon:113.914862});bearing=67;scale=2**9*512/360;
  drawAirports(900,600,2,false);
  const hongKong=airportHits.find(p=>p.ident==="VHHH");
`);
close(run("hongKong.x"),450); close(run("hongKong.y"),300);
assert.equal(run("airportAt(450,285)"),"VHHH");
run(`
  setPlan({waypoints:[{ident:"FIX",lat:22.31184,lon:113.914862}]});
  drawAirports(900,600,2,false);
`);
assert.equal(run('airportHits.find(p=>p.ident==="VHHH").half'),undefined,"Reserve space for the route label");
assert.equal(run("airportAt(450,300)"),"VHHH","Keep the point selectable");
run("setPlan(null)");
const taps=[];
page.window.webkit={messageHandlers:{airportTap:{postMessage:code=>taps.push(code)}}};
run(`
  drag=[450,300,...focus];visibleTargets=[];
  canvas.onpointerup({clientX:450,clientY:300,offsetX:450,offsetY:300});
  drag=null;
  updateMap({frame:null,airportCenter:[22.31184,113.914862],following:false,nearby:0,fit:0});
`);
assert.deepEqual(taps,["VHHH"]);
assert.equal(run("airportHits.length"),0);
assert.equal(run("bearing"),0);
assert.ok(run("Math.log2(scale*360/512)")>=11);
close(run("focus[0]"),113.914862);
run("scale=2**10*512/360;drawAirports(900,600,1,true)");
assert.equal(run("airportAt(450,300)"),"VHHH");
run("chartPicker={};drawAirports(900,600,1,true)");
assert.equal(run("airportHits.length"),0);
console.log("OurAirports world coverage, rotation, taps, ground zoom and chart isolation passed");
