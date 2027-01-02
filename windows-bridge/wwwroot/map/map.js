"use strict";
const $ = selector => document.querySelector(selector);
const canvas = $("#overlay"), ctx = canvas.getContext("2d");
const rad = Math.PI/180;
const wrap = x => ((x+180)%360+360)%360-180;
const merc = lat => Math.asinh(Math.tan(rad*Math.min(85,Math.max(-85,lat))))/rad;
const unmerc = y => Math.atan(Math.sinh(y*rad))/rad;
const xy = fix => [fix.lon,merc(fix.lat)];
const zuckStands = zuckStandCoordinates.map(([name,lon,lat])=>({name,point:[lon,merc(lat)]}));
let plane, plan, land = [], trail = [], legs = [];
let focus = [126,32], scale = 1, mode = "fit", drag;
let layout, showTrail = true, bearing = 0;
let traffic, ownIcon, showTraffic = true, visibleTargets = [], selectedTarget;
const icon = new Path2D("M0 -19 Q2.1 -18 2.2 -14 L2.3 -6 9 -2 17 5.8 16.8 6.7 9 4.1 2.2 2.6 Q2 8 1.6 11.8 L6.3 16.6 6.2 17.5 1 16 0 19 -1 16 -6.2 17.5 -6.3 16.6 -1.6 11.8 Q-2 8 -2.2 2.6 L-9 4.1 -16.8 6.7 -17 5.8 -9 -2 -2.3 -6 -2.2 -14 Q-2.1 -18 0 -19Z");
const width = () => canvas.clientWidth, height = () => canvas.clientHeight;
function rotate(x,y,angle) {
  const c=Math.cos(angle*rad), s=Math.sin(angle*rad);
  return [x*c-y*s,x*s+y*c];
}
function loc([lon,y]) {
  const [x,dy]=rotate(wrap(lon-focus[0])*scale,(focus[1]-y)*scale,-bearing);
  return [width()/2+x,height()/2+dy];
}
let chartPicker;
const basemap = createBasemap(draw);

function chartCoordinate(x,y) {
  const [dx,dy]=rotate(x-width()/2,y-height()/2,bearing);
  return [unmerc(focus[1]-dy/scale),wrap(focus[0]+dx/scale)];
}

function frameChartAirport({center, bounds, isProcedure}, w, h) {
  const project = ([lat,lon]) => xy({lat,lon});
  const [lon,y] = project(center);
  let x = lon, midpointY = y;
  let extentScale = Infinity;
  if (bounds.length) {
    const [[west,south],[east,north]] = bounds.map(project);
    if (!isProcedure) {
      x = (west+east)/2;
      midpointY = (south+north)/2;
    }
    const spanX = 2*Math.max(x-west,east-x);
    const spanY = 2*Math.max(midpointY-south,north-midpointY);
    const fill = isProcedure ? .45 : .8;
    extentScale = Math.min(w*fill/spanX,h*fill/spanY);
  }
  // Use a wider area for terminal procedures and a fixed span without airport geometry.
  const metres = isProcedure ? 40000 : bounds.length ? 2000 : 7000;
  const metresPerDegree = 111195/Math.cosh(midpointY*rad);
  focus = [wrap(x),midpointY];
  scale = Math.min(260000,extentScale,Math.min(w,h)*metresPerDegree/metres);
  mode = "pan";
}

function setPlan(value) {
  plan = value;
  airportView=undefined;
  legs = (plan?.waypoints || []).map((f,i,all)=>i ? greatCircle(all[i-1],f) : []);
}

function setTraffic(msg) {
  ownIcon=silhouette(msg?.ownIcon);
  for (const t of msg?.targets??[]) t.shape=silhouette(t.icon);
  updateTraffic(msg?.timestamp ? msg.targets : undefined);
}

// Spherical interpolation for the route. Compute once per plan revision.
function greatCircle(a,b) {
  const unit = p => [Math.cos(p.lat*rad)*Math.cos(p.lon*rad),Math.cos(p.lat*rad)*Math.sin(p.lon*rad),Math.sin(p.lat*rad)];
  const u = unit(a), v = unit(b);
  const angle = Math.acos(Math.max(-1,Math.min(1,u.reduce((s,n,i)=>s+n*v[i],0))));
  if (Math.sin(angle)<1e-7) return [xy(a),xy(b)];
  const count = Math.ceil(angle/rad);
  return Array.from({length:count+1},(_,i)=>{
    const t = angle*i/count;
    const [x,y,z] = u.map((n,j)=>n*Math.sin(angle-t)+v[j]*Math.sin(t));
    return [Math.atan2(y,x)/rad,merc(Math.atan2(z,Math.hypot(x,y))/rad)];
  });
}

function localScale() {
  // Show about 2 NM across the short side on the ground, 50 NM in flight.
  const lat=Math.min(Math.abs(plane.position.lat),85);
  return Math.min(width(),height())*60*Math.cos(lat*rad)/(plane.onGround?2:50);
}
function fit(points = (plan?.waypoints || []).map(xy), minSpan = .1) {
  bearing=0;
  if (!points.length) {
    if (plane) focus = xy(plane.position);
    scale = plane ? localScale() : width()/24;
    return;
  }
  const x = points.map(p => points[0][0]+wrap(p[0]-points[0][0])), y = points.map(p=>p[1]);
  const mid = a => (Math.min(...a)+Math.max(...a))/2;
  const span = a => Math.max(minSpan,Math.max(...a)-Math.min(...a));
  focus = [mid(x),mid(y)];
  scale = Math.max(1,Math.min((width()-112)/span(x),(height()-142)/span(y)));
}

function setLayout(airport,runway) {
  const project = ([lon,lat]) => [lon,merc(lat)];
  const lines = [], stands = [], runways = [];
  for (const {geometry:g,properties:p} of airport.features) {
    if (p.kind==="stand") stands.push({name:p.name, point:project(g.coordinates)});
    else (p.kind==="runway"?runways:lines).push({...p,points:g.coordinates.map(project)});
  }
  const demo = airport.source==="DEMO";
  layout = {lines, stands, runways, runway, demo, metresPerDegree:111195*Math.cos(airport.center.lat*rad)};
  const bounds = [...runways.flatMap(r=>r.points),...stands.map(s=>s.point),xy(airport.center)];
  // The two synthetic runways do not span the real airport footprints.
  if (demo && airport.icao==="VHHH") fit([[113.878,merc(22.291)],[113.947,merc(22.335)]],.015);
  else if (demo && airport.icao==="RJAA") fit([[140.36,merc(35.733)],[140.413,merc(35.807)]],.015);
  else fit(bounds,.015);
  // Leave room for the end signs below the Bridge toolbar.
  const tools=$(".tools");
  if (tools?.offsetHeight) {
    const inset=Math.min(height()*.12,Math.max(0,tools.offsetTop+tools.offsetHeight-35));
    focus[1]+=inset/scale;
  }
  mode = "pan";
}

function drawLayout(online) {
  // Synthetic DEMO paths cross real buildings. Only use them as a fallback.
  if (online && layout.demo) return;
  const {lines,stands,runways,runway,metresPerDegree} = layout;
  const px = scale / metresPerDegree;
  ctx.beginPath();
  for (const line of lines) {
    const [x,y]=loc(line.points[0]), [x2,y2]=loc(line.points[1]);
    if (Math.max(x,x2)<0 || Math.max(y,y2)<0 || Math.min(x,x2)>width() || Math.min(y,y2)>height()) continue;
    ctx.moveTo(x,y);ctx.lineTo(x2,y2);
  }
  ctx.strokeStyle=online?"#344e6099":"#344e60";ctx.lineWidth=online?2.5:Math.max(2,px*16);ctx.stroke();
  ctx.strokeStyle=online?"#ffcf59":"#daa960";ctx.lineWidth=online?1:Math.max(.6,px*.9);ctx.stroke();
  for (const stand of stands) {
    const [x,y]=loc(stand.point);
    if (x<0 || y<0 || x>width() || y>height()) continue;
    ctx.fillStyle=online?"#17577a":"#8ebad0";ctx.fillRect(x-1.5,y-1.5,3,3);
  }
  for (const r of runways) {
    const [a,b]=r.points.map(loc), names=r.name.split("/");
    const selected=names.includes(runway);
    const stroke=(color,size)=>{
      ctx.beginPath();ctx.moveTo(...a);ctx.lineTo(...b);
      ctx.strokeStyle=color;ctx.lineWidth=size;ctx.stroke();
    };
    const size=Math.max(5,(r.width||45)*px);
    if (!online || selected) stroke(selected?"#58d9eb":"#9badc1",size+2);
    stroke(selected?"#216079":online?"#4b607277":"#4b6072",size);
    ctx.setLineDash([8,6]);stroke("#edf8ff",1);ctx.setLineDash([]);
  }
}

function* airportStandsInView() {
  // Use the viewport diagonal so rotated views include all visible cells.
  const radius=Math.hypot(width(),height())/(2*scale);
  const west=Math.floor(focus[0]-radius), east=Math.floor(focus[0]+radius);
  const south=Math.floor(unmerc(focus[1]-radius)), north=Math.floor(unmerc(focus[1]+radius));
  for (let lon=west;lon<=east;lon++) {
    for (let lat=south;lat<=north;lat++) {
      const cell=airportStandCoordinates[wrap(lon)+","+lat];
      if (cell) yield* cell;
    }
  }
}

const groundZoom = 11;
let airportLayer, airportView, airportHits = [];

// Bound the rotated viewport by its diagonal. Visit each five-degree cell
// at most once even when the whole world fits or the view crosses 180°.
function* airportsInView(w,h) {
  const radius=Math.hypot(w,h)/(2*scale);
  const west=Math.floor((focus[0]+180-radius)/5);
  const east=Math.min(west+71,Math.floor((focus[0]+180+radius)/5));
  const south=Math.floor(unmerc(focus[1]-radius)/5);
  const north=Math.floor(unmerc(focus[1]+radius)/5);
  const c=Math.cos(bearing*rad), s=Math.sin(bearing*rad);
  for (let i=west;i<=east;i++) {
    for (let j=south;j<=north;j++) {
      const cell=airportCells[((i%72+72)%72)+","+j];
      if (!cell) continue;
      for (const [ident,lon,lat,tier] of cell) {
        const dx=wrap(lon-focus[0])*scale, dy=(focus[1]-merc(lat))*scale;
        const x=w/2+c*dx+s*dy, y=h/2-s*dx+c*dy;
        if (x>=0 && x<=w && y>=0 && y<=h) yield {ident,x,y,tier};
      }
    }
  }
}

function drawAirports(w,h,ratio,online) {
  const z=Math.log2(scale*360/512);
  if (chartPicker || z>=groundZoom) {
    airportView=undefined;
    airportHits=[];
    return;
  }
  // Telemetry and tile updates often repaint an unchanged worldwide view.
  const view=[w,h,ratio,...focus,scale,bearing,online,!!layout].join("/");
  if (airportView!==view) {
    airportLayer ??= document.createElement("canvas");
    airportLayer.width=Math.round(w*ratio);
    airportLayer.height=Math.round(h*ratio);
    const pen=airportLayer.getContext("2d");
    pen.setTransform(ratio,0,0,ratio,0,0);
    const colors=online ? ["#1252ad","#166ba9","#398799","#687899","#888888"] :
                          ["#7ccfff","#60b4eb","#5aaab8","#8a9bb5","#888888"];
    const groups=colors.map(()=>[]);
    for (const point of airportsInView(w,h)) groups[point.tier].push(point);
    // Draw every point, with major airports on top. Only text is thinned.
    for (let tier=groups.length-1;tier>=0;tier--) {
      const r=Math.max(.65,Math.min(5,z-2)-tier*.95);
      pen.fillStyle=colors[tier];
      pen.globalAlpha=z<5 && tier>1 ? .55 : 1;
      for (const {x,y} of groups[tier]) {
        if (r<2) pen.fillRect(x-r,y-r,2*r,2*r);
        else {
          pen.beginPath();pen.arc(x,y,r,0,2*Math.PI);pen.fill();
          pen.strokeStyle=online || tier<2 ? "white" : "#132c43";
          pen.lineWidth=tier<2 ? 1.2 : .8;pen.stroke();
        }
      }
    }
    airportHits=groups.flat();
    pen.globalAlpha=1;
    pen.font="bold 12px Arial, sans-serif";
    pen.textAlign="center";pen.textBaseline="middle";pen.lineWidth=3;pen.lineJoin="round";
    pen.strokeStyle=online?"#ffffffef":"#10202fec";
    // Flight plan labels are drawn last. Reserve space for them first.
    const fixes=layout && mode!=="fit" ? [] : plan?.waypoints ?? [];
    const placed=fixes.map(f=>{
      const [x,y]=loc(xy(f));
      return {x,y,half:34};
    });
    const labelZoom=[4,6,8,9,10];
    for (const point of airportHits) {
      const {ident,x,y,tier}=point;
      if (z<labelZoom[tier] || ident===plan?.origin || ident===plan?.destination) continue;
      const half=pen.measureText(ident).width/2+4;
      if (x<half || x>w-half || y<24 ||
          placed.some(p=>Math.abs(x-p.x)<half+p.half && Math.abs(y-p.y)<28)) continue;
      placed.push({x,y,half});
      point.half=half;
      pen.fillStyle=colors[tier];
      pen.strokeText(ident,x,y-15);pen.fillText(ident,x,y-15);
    }
    airportView=view;
  }
  ctx.drawImage(airportLayer,0,0,w,h);
}

function airportAt(x,y) {
  let best, distance=14;
  for (const point of airportHits) {
    const dx=Math.abs(point.x-x), dy=point.y-y;
    if (point.half && dx<point.half && Math.abs(dy-15)<8) return point.ident;
    if (dx>distance || Math.abs(dy)>distance) continue;
    const d=Math.hypot(dx,dy);
    if (d<distance) { best=point.ident; distance=d; }
  }
  return best;
}

function drawAirportLabels(online) {
  const z=Math.log2(scale*360/512);
  if (z<groundZoom) return;
  const sim=layout && !(online && layout.demo) ? layout : null;
  const osm=online ? osmLabels : null;
  const runways=sim?.runways.length ? sim.runways : osm?.runways??[];
  const lines=sim?.lines.length ? sim.lines : osm?.lines??[];
  const placed=[], w=width(), h=height();
  ctx.save();
  ctx.textAlign="center";
  ctx.textBaseline="middle";
  function label(text,x,y,kind) {
    if (!text || x<0 || x>w || y<0 || y>h) return;
    const end=kind==="runway", taxi=kind==="taxi";
    const size=end?15:(taxi?12:11)+(z>=14?2:0);
    ctx.font="bold "+size+"px Arial, sans-serif";
    const half=Math.ceil(ctx.measureText(text).width/2)+3;
    if (!end && placed.some(p=>Math.abs(p.y-y)<size+5 && Math.abs(p.x-x)<p.half+half+2)) return;
    placed.push({x,y,half});
    if (taxi) {
      ctx.lineWidth=3;
      ctx.strokeStyle="#fff";
      ctx.strokeText(text,x,y+.5);
      ctx.fillStyle="#172638";
      ctx.fillText(text,x,y+.5);
      return;
    }
    ctx.fillStyle=end?"#19354f":"#ffffffed";
    ctx.fillRect(x-half,y-size/2-2,half*2,size+4);
    ctx.fillStyle=end?(text===layout?.runway?"#55edff":"white"):"#064f7b";
    ctx.fillText(text,x,y+.5);
  }
  const strips=[];
  for (const r of runways) {
    const [a,b]=r.points.map(loc), names=r.name.split("/");
    const angle=Math.atan2(b[1]-a[1],b[0]-a[0]);
    strips.push({a,b,length:Math.hypot(b[1]-a[1],b[0]-a[0])});
    for (const [i,[x,y]] of [a,b].entries()) {
      const offset=i===0?-23:23;
      label(names[i],x+offset*Math.cos(angle),y+offset*Math.sin(angle),"runway");
    }
  }
  for (const {name,point} of zuckStands) {
    label(name,...loc(point),"stand");
  }
  // MSFS parking labels describe scenery and can use boarding gate numbers.
  for (const [name,lon,lat] of airportStandsInView()) {
    label(name,...loc([lon,merc(lat)]),"stand");
  }
  // Try long sections first. Short links can still carry a label at overview scale.
  const candidates=[];
  for (const {name,points} of lines) {
    if (!name) continue;
    for (let i=1;i<points.length;i++) {
      const [x,y]=loc(points[i-1]), [u,v]=loc(points[i]);
      const length=Math.hypot(u-x,v-y);
      const count=Math.ceil(length/220);
      for (let j=0;j<count;j++) {
        const t=(j+.5)/count, cx=x+t*(u-x), cy=y+t*(v-y);
        if (cx>=0 && cy>=0 && cx<=w && cy<=h) candidates.push({name,x:cx,y:cy,length});
      }
    }
  }
  const repeats=new Map();
  for (const {name,x,y} of candidates.sort((a,b)=>b.length-a.length)) {
    // Keep taxiway signs clear of the runway centreline at intersections.
    if (strips.some(({a,b,length})=>Math.abs((x-a[0])*(b[1]-a[1])-(y-a[1])*(b[0]-a[0]))<length*10 &&
        (x-a[0])*(x-b[0])+(y-a[1])*(y-b[1])<0)) continue;
    const previous=repeats.get(name)??[];
    if (previous.some(p=>Math.hypot(p.x-x,p.y-y)<125)) continue;
    const before=placed.length;
    label(name,x,y,"taxi");
    if (placed.length>before) {
      previous.push({x,y});
      repeats.set(name,previous);
    }
  }
  ctx.restore();
}
function silhouette(spec) {
  if (!spec?.outline) return;
  const p=spec.outline, path=new Path2D();
  let halfSpan=0, halfLength=0;
  for (let i=0;i<p.length;i+=2) {
    path.lineTo(p[i]/10,p[i+1]/10);
    halfSpan=Math.max(halfSpan,p[i]/10);
    halfLength=Math.max(halfLength,Math.abs(p[i+1])/10);
  }
  for (let i=p.length-2;i>=0;i-=2) path.lineTo(-p[i]/10,p[i+1]/10);
  path.closePath();
  return {path,halfSpan,halfLength,spanM:spec.spanM,lengthM:spec.lengthM};
}

function aircraftSize(shape,own=false,minimum=14) {
  if (layout && shape?.spanM && shape.lengthM) {
    // Same projection as runway widths. Apply one minimum to both axes.
    const extent=Math.max(shape.spanM,shape.lengthM);
    const diameter=Math.max(scale/layout.metresPerDegree*extent,minimum);
    const px=diameter/extent;
    return {sx:px*shape.spanM/(2*shape.halfSpan),sy:px*shape.lengthM/(2*shape.halfLength),
            radius:diameter/2};
  }
  const size=own ? 1 : shape ? Math.min(1.35,Math.max(.73,Math.sqrt(scale/14000))) : .58;
  return {sx:size,sy:size,radius:(shape?Math.max(shape.halfSpan,shape.halfLength):19)*size};
}

function drawAircraft(shape,heading,x,y,{sx,sy},color) {
  ctx.save();
  ctx.translate(x,y);ctx.rotate((heading-bearing)*rad);
  ctx.scale(sx,sy);
  ctx.lineWidth=(layout?1.15:1.55)/Math.max(sx,sy);
  ctx.strokeStyle="#071624";ctx.fillStyle=color;
  const path=shape?.path??icon;
  ctx.stroke(path);ctx.fill(path);ctx.restore();
}
function updateTraffic(value) {
  if (!value) ownIcon=undefined;
  traffic=value;
  const count=$("#traffic span");
  if (count) count.textContent=traffic?.length??"—";
  const target=traffic?.find(t=>t.id===selectedTarget);
  if (!target || !showTraffic) selectedTarget=undefined;
  $("#target").hidden=selectedTarget==null;
  if (target) $("#target").textContent=target.callsign+(target.icon?" · "+target.icon.model:"")+"  ·  "+(target.onGround?"地面":Math.round(target.altitudeFt)+" ft")+
    "  ·  "+Math.round(target.gsKt)+" kt  ·  "+(Math.round(target.headingTrue)%360)+"°T    ×";
  draw();
}

function drawTraffic(placed) {
  visibleTargets=[];
  if (!plane || !showTraffic || !traffic?.length) return;
  const [ownX,ownY]=loc(xy(plane.position));
  const ownRadius=aircraftSize(ownIcon,true).radius;
  const occupied=[{x:ownX,y:ownY,w:ownRadius,h:ownRadius},...placed.map(p=>({x:p.x,y:p.y-15,w:34,h:10}))];
  const w=width(), h=height();
  ctx.save();
  ctx.font="bold 12px Consolas, monospace";ctx.textAlign="center";
  ctx.lineJoin="round";ctx.strokeStyle="#071624";ctx.fillStyle="#ffda76";
  for (const t of traffic) {
    const [x,y]=loc(xy(t));
    const size=aircraftSize(t.shape);
    const radius=Math.ceil(size.radius);
    if (x < -radius || y < -radius || x > w+radius || y > h+radius) continue;
    visibleTargets.push({x,y,t,radius,size});
  }
  for (const item of visibleTargets) {
    const {x,y,t}=item;
    // Only reduce the readability floor. Never shrink a true-scale airframe
    // or move a plane away from the stand where the simulator put it.
    if (layout && item.radius<=7) {
      let minimum=Math.min(14,2*(Math.hypot(ownX-x,ownY-y)-ownRadius-1));
      for (const other of visibleTargets) {
        if (item===other) continue;
        const gap=Math.hypot(other.x-x,other.y-y)-1;
        minimum=Math.min(minimum,other.size.radius<=7 ? gap : 2*(gap-other.size.radius));
      }
      item.size=aircraftSize(t.shape,false,Math.max(8,minimum));
      item.radius=Math.ceil(item.size.radius);
    }
    const {size,radius}=item;
    occupied.push({x,y,w:radius,h:radius});
    drawAircraft(t.shape,t.headingTrue,x,y,size,t.id===selectedTarget?"#fff":"#ffda76");
  }
  ctx.lineWidth=4;
  for (const {x,y,t,radius} of visibleTargets) {
    const half=ctx.measureText(t.callsign).width/2+4;
    const dy=radius+10, dx=half+radius+2;
    for (const [cx,cy] of [[x,y-dy],[x,y+dy],[x+dx,y],[x-dx,y]]) {
      if (cx<half || cx>w-half || cy<10 || cy>h-10 ||
          occupied.some(p=>Math.abs(p.x-cx)<p.w+half && Math.abs(p.y-cy)<p.h+9)) continue;
      occupied.push({x:cx,y:cy,w:half,h:9});
      ctx.strokeText(t.callsign,cx,cy+4);ctx.fillText(t.callsign,cx,cy+4);
      break;
    }
  }
  ctx.restore();
}
function drawOffline(w,h) {
  ctx.save();
  ctx.translate(w/2,h/2);
  ctx.rotate(-bearing*rad);
  if (bearing) w=h=Math.hypot(w,h);
  ctx.translate(-w/2,-h/2);
  for (const ring of layout ? [] : land) {
    if (ring.max < focus[1]-h/(2*scale) || ring.min > focus[1]+h/(2*scale)) continue;
    for (const offset of [-360,0,360]) {
      if (ring.east+offset < focus[0]-w/(2*scale) || ring.west+offset > focus[0]+w/(2*scale)) continue;
      ctx.beginPath();
      for (const [x,y] of ring.points) ctx.lineTo(w/2+(x+offset-focus[0])*scale,h/2-(y-focus[1])*scale);
      ctx.closePath();
      ctx.fillStyle="#1a3342";ctx.fill();ctx.strokeStyle="#375565";ctx.lineWidth=1;ctx.stroke();
    }
  }
  const step = 10**Math.floor(Math.log10(180/scale));
  ctx.strokeStyle="#87c5e718"; ctx.lineWidth=1;
  ctx.beginPath();
  for (let i=0; i<w; i+=step*scale) {
    const x = i+((w/2-focus[0]*scale)%(step*scale)+step*scale)%(step*scale);
    ctx.moveTo(x,0);ctx.lineTo(x,h);
  }
  for (let i=0; i<h; i+=step*scale) {
    const y = i+((h/2+focus[1]*scale)%(step*scale)+step*scale)%(step*scale);
    ctx.moveTo(0,y);ctx.lineTo(w,y);
  }
  ctx.stroke();
  ctx.restore();
}

function draw() {
  const w = width(), h = height(), ratio = window.devicePixelRatio;
  if (!w || !h) return;
  if (chartPicker?.viewport && !chartPicker.interacted && !drag) frameChartAirport(chartPicker.viewport,w,h);
  if (mode==="fit") fit();
  if (mode==="follow" && plane) focus = xy(plane.position);
  focus[1]=Math.min(180,Math.max(-180,focus[1]));
  const online=basemap.sync(...focus,scale,bearing,w,h);
  const distance=$("#distance");
  if (distance) {
    const metres=111195/Math.cosh(focus[1]*rad)/scale;
    const unit=10**Math.floor(Math.log10(metres*140));
    const length=[5,2,1].find(n=>n*unit<=metres*140)*unit;
    distance.style.width=length/metres+"px";
    distance.textContent=length>=1000 ? length/1000+" km" : length+" m";
  }
  if (canvas.width!==Math.round(w*ratio) || canvas.height!==Math.round(h*ratio)) {
    canvas.width = Math.round(w*ratio); canvas.height = Math.round(h*ratio);
  }
  ctx.setTransform(ratio,0,0,ratio,0,0);
  ctx.clearRect(0,0,w,h);
  ctx.lineJoin = "round";
  function path(points,color,size) {
    ctx.beginPath();
    let prev;
    for (const pt of points) {
      const [x,y] = loc(pt);
      if (!prev || Math.hypot(prev[0]-x,prev[1]-y)>180*scale) ctx.moveTo(x,y);
      else ctx.lineTo(x,y);
      prev=[x,y];
    }
    ctx.strokeStyle=color; ctx.lineWidth=size; ctx.stroke();
  }
  if (!online) drawOffline(w,h);
  drawAirports(w,h,ratio,online);
  if (layout) drawLayout(online);
  drawAirportLabels(online);
  if (chartPicker) {
    ctx.save();
    ctx.font="bold 13px sans-serif"; ctx.textAlign="center"; ctx.textBaseline="middle";
    chartPicker.pins.forEach(([lat,lon],i)=>{
      const [x,y]=loc(xy({lat,lon}));
      ctx.beginPath(); ctx.arc(x,y,11,0,2*Math.PI);
      ctx.fillStyle=i<chartPicker.paired?"#007aff":"#e67700"; ctx.fill();
      ctx.lineWidth=1; ctx.strokeStyle="white"; ctx.stroke();
      ctx.fillStyle="white"; ctx.fillText(String(i+1),x,y);
    });
    ctx.restore();
    return;
  }
  const fixes = layout && mode!=="fit" ? [] : plan?.waypoints || [], next = plane?.navigation?.index;
  const direct=plane?.navigation?.method==="DIR EST" && fixes[next]?.ident===plane.navigation.ident;
  fixes.forEach((f,i) => {
    if (direct && i<=next) return;
    if (i && !f.breakBefore) path(legs[i],i<next?"#8997a5":online?"#bd288a":"#ea76d6",i===next?4:2);
  });
  if (direct) {
    ctx.save();ctx.setLineDash([8,4]);
    path(greatCircle(plane.position,fixes[next]),online?"#bd288a":"#ff9be3",4);
    ctx.restore();
  }
  if (showTrail) path(trail,online?"#008daa":"#49ddef",2.5);
  const labels = [];
  const priority = i => i===next ? 0 : i===0 || i===fixes.length-1 ? 1 : 2;
  fixes.forEach((f,i) => {
    const [x,y]=loc(xy(f));
    const airport = (!i && f.ident===plan.origin) || (i===fixes.length-1 && f.ident===plan.destination);
    ctx.fillStyle="#0d1b29"; ctx.strokeStyle=f.breakBefore?"#ffc560":"#f5c2ec"; ctx.lineWidth=2;
    ctx.beginPath();
    if (airport) ctx.arc(x,y,6,0,2*Math.PI);
    else { ctx.moveTo(x,y-5);ctx.lineTo(x+5,y+4);ctx.lineTo(x-5,y+4);ctx.closePath(); }
    ctx.fill();ctx.stroke();
    labels.push({x,y,f,i,airport});
  });
  const placed = [];
  labels.sort((a,b)=>priority(a.i)-priority(b.i)).forEach(({x,y,f,i,airport})=>{
    if (placed.some(p=>Math.abs(p.x-x)<66 && Math.abs(p.y-y)<23)) return;
    placed.push({x,y});
    ctx.font = airport?"bold 16px Segoe UI":"600 13px Segoe UI";
    ctx.textAlign="center";ctx.lineWidth=5;ctx.strokeStyle="#0a1829";ctx.fillStyle=i===next?"#ff9be3":"#edf3fd";
    ctx.strokeText(f.ident,x,y-16);ctx.fillText(f.ident,x,y-16);
  });
  drawTraffic(placed);
  if (plane) {
    const a=plane.avionics;
    if (!layout && a?.selector==="HDG" && !a.managed && a.selectedDegrees!=null) {
      const dir=a.selectedDegrees+plane.attitude.headingTrue-plane.attitude.headingMagnetic;
      ctx.save();ctx.translate(...loc(xy(plane.position)));ctx.rotate((dir-bearing)*rad);
      ctx.beginPath();ctx.moveTo(0,-22);ctx.lineTo(0,-120);
      ctx.setLineDash([7,5]);ctx.lineWidth=2;ctx.strokeStyle="#55edff";ctx.stroke();ctx.restore();
    }
    drawAircraft(ownIcon,plane.attitude.headingTrue,...loc(xy(plane.position)),aircraftSize(ownIcon,true),"#55edff");
  }
  for (const id of ["fit","follow"]) $("#"+id)?.classList.toggle("active",mode===id);
}
$("#target").onclick=()=>{selectedTarget=undefined;updateTraffic(traffic);};
function zoom(amount){
  if (chartPicker) chartPicker.interacted=true;
  if(mode==="fit")mode="pan";
  scale=Math.min(260000,Math.max(layout?500:width()/355,scale*amount));draw();
}
function panMap(dx,dy,origin=focus) {
  if (chartPicker) chartPicker.interacted=true;
  const [x,y]=rotate(dx,dy,bearing);
  if (mode==="follow") window.webkit?.messageHandlers?.panned?.postMessage(true);
  mode="pan";
  focus=[wrap(origin[0]-x/scale),origin[1]+y/scale];
  draw();
}
const pointers = new Map();
let pinch;
function distance() {
  const [a,b]=pointers.values();
  return Math.hypot(a.clientX-b.clientX,a.clientY-b.clientY);
}
canvas.onpointerdown=e=>{
  canvas.setPointerCapture(e.pointerId);
  pointers.set(e.pointerId,e);
  drag=pointers.size===1?[e.clientX,e.clientY,...focus]:null;
  if (pointers.size===2) pinch=distance();
};
canvas.onpointerup=e=>{
  if (!drag || Math.hypot(e.clientX-drag[0],e.clientY-drag[1])>5) return;
  if (chartPicker) {
    chartPicker.interacted=true;
    window.webkit?.messageHandlers?.chartTap?.postMessage(chartCoordinate(e.offsetX,e.offsetY));
    return;
  }
  let nearest=Infinity;
  selectedTarget=undefined;
  for (const {x,y,t,radius} of visibleTargets) {
    const distance=Math.hypot(x-e.offsetX,y-e.offsetY);
    if (distance<=Math.max(16,radius) && distance<nearest) {nearest=distance;selectedTarget=t.id;}
  }
  const handler=window.webkit?.messageHandlers?.airportTap;
  if (handler && selectedTarget==null) {
    const code=airportAt(e.offsetX,e.offsetY);
    if (code) handler.postMessage(code);
  }
  updateTraffic(traffic);
};
canvas.onpointermove=e=>{
  if (!pointers.has(e.pointerId)) return;
  pointers.set(e.pointerId,e);
  if (pointers.size===2) {
    const span=distance();
    if (pinch && span) zoom(span/pinch);
    pinch=span;
    return;
  }
  if (!drag) return;
  const dx=e.clientX-drag[0],dy=e.clientY-drag[1];
  if (Math.hypot(dx,dy)<=5) return;
  panMap(dx,dy,drag.slice(2));
};
canvas.onlostpointercapture=e=>{pointers.delete(e.pointerId);drag=null;};
new ResizeObserver(draw).observe(canvas);

function setLand(rings) {
  land=rings.map(r=>{
    const points=r.map(([lon,lat])=>[lon,merc(lat)]), ys=points.map(p=>p[1]);
    const xs=points.map(p=>p[0]);
    return {points,min:Math.min(...ys),max:Math.max(...ys),west:Math.min(...xs),east:Math.max(...xs)};
  });
  draw();
}
