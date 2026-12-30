// Exercise the actual panel transforms without a browser or simulator.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createContext, runInContext } from "node:vm";

const ctx = {
  save(){}, restore(){}, translate(){}, rotate(){}, scale(){}, stroke(){}, fill(){},
  measureText(){return {width:42}}, strokeText(){}, fillText(){}
};
const element = {clientWidth:900,clientHeight:600,append(){},getContext:()=>ctx};
const page = createContext({
  document:{querySelector:()=>element,createElement:()=>element},
  WebSocket:class {}, ResizeObserver:class {observe(){}}, Path2D:class {lineTo(){} closePath(){}},
  URLSearchParams, location:{search:""}, fetch:()=>new Promise(()=>{}), setInterval(){}
});
const run = code => runInContext(code,page);
run(readFileSync(new URL("../windows-bridge/wwwroot/panel.js",import.meta.url),"utf8"));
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
