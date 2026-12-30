"use strict";
const $ = selector => document.querySelector(selector);
const canvas = $("canvas"), ctx = canvas.getContext("2d");
const metrics = [["IAS","kt"],["TAS","kt"],["GS","kt"],["ALT","ft"],["VS","ft/min"],["HDG","°M"],["MACH",""],["WIND","kt"]];
for (const [name, unit] of metrics) {
  const cell = document.createElement("div");
  cell.innerHTML = "<label>" + name + "</label><b>—</b><span>" + unit + "</span>";
  $("footer").append(cell);
}
const rad = Math.PI/180;
const wrap = x => ((x+180)%360+360)%360-180;
const merc = lat => Math.asinh(Math.tan(rad*Math.min(85,Math.max(-85,lat))))/rad;
const xy = fix => [fix.lon,merc(fix.lat)];
let plane, plan, land = [], trail = [], last = 0, socket, legs = [];
let focus = [126,32], scale = 1, mode = "fit", drag;
let layout, layoutRequest;
let traffic, ownIcon, showTraffic = true, visibleTargets = [], selectedTarget;
const icon = new Path2D("M0 -19 Q2.1 -18 2.2 -14 L2.3 -6 9 -2 17 5.8 16.8 6.7 9 4.1 2.2 2.6 Q2 8 1.6 11.8 L6.3 16.6 6.2 17.5 1 16 0 19 -1 16 -6.2 17.5 -6.3 16.6 -1.6 11.8 Q-2 8 -2.2 2.6 L-9 4.1 -16.8 6.7 -17 5.8 -9 -2 -2.3 -6 -2.2 -14 Q-2.1 -18 0 -19Z");
const clock = date => date.toISOString().slice(11,19) + " Z";
const width = () => canvas.clientWidth, height = () => canvas.clientHeight;
const loc = ([lon,y]) => [width()/2 + wrap(lon-focus[0])*scale, height()/2 - (y-focus[1])*scale];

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

function clearLayout() {
  layoutRequest?.abort();
  layoutRequest = layout = undefined;
  $("#surface").textContent = "";
}

async function showLayout(code, runway) {
  clearLayout();
  const request = layoutRequest = new AbortController();
  $("#surface").textContent = code + " · 正在读取机场图";
  try {
    const response = await fetch("/api/v1/airports/"+code+"/layout", { signal:request.signal });
    if (!response.ok) throw Error();
    const airport = await response.json();
    if (request.signal.aborted) return;
    const project = ([lon,lat]) => [lon,merc(lat)];
    const lines = [], stands = [], runways = [];
    for (const {geometry:g,properties:p} of airport.features) {
      if (p.kind==="stand") stands.push({name:p.name, point:project(g.coordinates)});
      else (p.kind==="runway"?runways:lines).push({...p,points:g.coordinates.map(project)});
    }
    layout = {lines, stands, runways, runway, metresPerDegree:111195*Math.cos(airport.center.lat*rad)};
    const bounds = [...runways.flatMap(r=>r.points),...stands.map(s=>s.point),xy(airport.center)];
    fit(bounds,.015);
    mode = "pan";
    $("#surface").textContent = code+" · "+(airport.source==="DEMO"?"演示地面图":airport.name);
    draw();
  } catch {
    if (!request.signal.aborted) $("#surface").textContent = code+" · 暂无机场图";
  }
}

function drawLayout() {
  const {lines,stands,runways,runway,metresPerDegree} = layout;
  const px = scale / metresPerDegree;
  const labels = new Map();
  function label(text,x,y,color,size) {
    ctx.textAlign="center";ctx.font="bold "+size+"px Consolas, monospace";
    ctx.strokeStyle="#0c1c2e";ctx.lineWidth=5;ctx.strokeText(text,x,y);
    ctx.fillStyle=color;ctx.fillText(text,x,y);
  }
  ctx.beginPath();
  for (const line of lines) {
    const [x,y]=loc(line.points[0]), [x2,y2]=loc(line.points[1]);
    if (Math.max(x,x2)<0 || Math.max(y,y2)<0 || Math.min(x,x2)>width() || Math.min(y,y2)>height()) continue;
    ctx.moveTo(x,y);ctx.lineTo(x2,y2);
    if (px>.32 && line.name && Math.hypot(x-x2,y-y2)>40 && x>0 && x<width() && y>0 && y<height())
      labels.set(line.name,[(x+x2)/2,(y+y2)/2]);
  }
  ctx.strokeStyle="#344e60";ctx.lineWidth=Math.max(2,px*16);ctx.stroke();
  ctx.strokeStyle="#daa960";ctx.lineWidth=Math.max(.6,px*.9);ctx.stroke();
  for (const [name,[x,y]] of labels) label(name,x,y+4,"#ffca7c",12);
  for (const stand of stands) {
    const [x,y]=loc(stand.point);
    if (x<0 || y<0 || x>width() || y>height()) continue;
    ctx.fillStyle="#8ebad0";ctx.fillRect(x-1.5,y-1.5,3,3);
    if (px>.83) label(stand.name,x,y-6,"#bee1f2",11);
  }
  for (const r of runways) {
    const [a,b]=r.points.map(loc), names=r.name.split("/");
    const selected=names.includes(runway);
    const stroke=(color,size)=>{
      ctx.beginPath();ctx.moveTo(...a);ctx.lineTo(...b);
      ctx.strokeStyle=color;ctx.lineWidth=size;ctx.stroke();
    };
    const size=Math.max(5,r.width*px);
    stroke(selected?"#58d9eb":"#9badc1",size+2);
    stroke(selected?"#216079":"#4b6072",size);
    ctx.setLineDash([8,6]);stroke("#edf8ff",1);ctx.setLineDash([]);
    const angle=Math.atan2(b[1]-a[1],b[0]-a[0]);
    for (const [i,[x,y]] of [a,b].entries()) {
      const offset=i===0?-23:23;
      if (names[i]) label(names[i],x+offset*Math.cos(angle),y+offset*Math.sin(angle)+4,
                         names[i]===runway?"#55edff":"#eff8ff",15);
    }
  }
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
  ctx.translate(x,y);ctx.rotate(heading*rad);
  ctx.scale(sx,sy);
  ctx.lineWidth=(layout?1.15:1.55)/Math.max(sx,sy);
  ctx.strokeStyle="#071624";ctx.fillStyle=color;
  const path=shape?.path??icon;
  ctx.stroke(path);ctx.fill(path);ctx.restore();
}
function updateTraffic(value) {
  if (!value) ownIcon=undefined;
  traffic=value;
  $("#traffic span").textContent=traffic?.length??"—";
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
function draw() {
  if (mode==="fit") fit();
  if (mode==="follow" && plane) focus = xy(plane.position);
  const w = width(), h = height(), ratio = window.devicePixelRatio;
  if (!w || !h) return;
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
      if (prev===undefined || Math.abs(prev-x)>180*scale) ctx.moveTo(x,y);
      else ctx.lineTo(x,y);
      prev=x;
    }
    ctx.strokeStyle=color; ctx.lineWidth=size; ctx.stroke();
  }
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
  if (layout) drawLayout();
  const fixes = layout ? [] : plan?.waypoints || [], next = plane?.navigation?.index;
  const direct=plane?.navigation?.method==="DIR EST" && fixes[next]?.ident===plane.navigation.ident;
  fixes.forEach((f,i) => {
    if (direct && i<=next) return;
    if (i && !f.breakBefore) path(legs[i],i<next?"#8997a5":"#ea76d6",i===next?4:2);
  });
  if (direct) {
    ctx.save();ctx.setLineDash([8,4]);
    path(greatCircle(plane.position,fixes[next]),"#ff9be3",4);
    ctx.restore();
  }
  path(trail,"#49ddef",2.5);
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
      ctx.save();ctx.translate(...loc(xy(plane.position)));ctx.rotate(dir*rad);
      ctx.beginPath();ctx.moveTo(0,-22);ctx.lineTo(0,-120);
      ctx.setLineDash([7,5]);ctx.lineWidth=2;ctx.strokeStyle="#55edff";ctx.stroke();ctx.restore();
    }
    drawAircraft(ownIcon,plane.attitude.headingTrue,...loc(xy(plane.position)),aircraftSize(ownIcon,true),"#55edff");
  }
  for (const id of ["fit","follow"]) $("#"+id).classList.toggle("active",mode===id);
}
function render() {
  const p=plane, nav=p?.navigation;
  const d = v => Math.round(v).toString().padStart(3,"0");
  const numbers=p?[p.speed.iasKt,p.speed.tasKt,p.speed.gsKt,p.position.altitudeFt,p.speed.verticalFpm,
    d(p.attitude.headingMagnetic),p.speed.mach.toFixed(2),d(p.environment.windDirection)+"°/"+Math.round(p.environment.windSpeedKt)]:[];
  document.querySelectorAll("footer b").forEach((el,i) => el.textContent=typeof numbers[i]==="number"?Math.round(numbers[i]):numbers[i]??"—");
  $("#flight").textContent = p ? p.aircraft.callsign+"  ·  "+p.aircraft.title : "—";
  $("#pos").textContent = p ? p.position.lat.toFixed(5)+"°   "+p.position.lon.toFixed(5)+"°" : "—";
  const a=p?.avionics;
  $("#avionics").hidden=!a;
  $("#leg").hidden=!!a && !nav;
  if (a) {
    $("#provider").textContent=a.source;
    const routeState = {
      waiting:"等待连接", connected:"插件已连接", requested:"等待机载应答",
      resolving:"正在解析机载航点", received:"已收到航电航路", partial:"应答仅含部分可定位航点",
      noPlugin:"插件未连接", notReady:"请求接口未就绪", noReply:"未收到机载应答",
      unsupported:"接口不可用", invalid:"无效应答", mismatch:"与机载机场不符",
      empty:"应答无航路", expired:"应答已过期", unresolved:"机场解析失败", temporary:"临时计划待确认"
    }[a.routeState] ?? "未知";
    const endpoints = a.departureIcao || a.arrivalIcao ?
      (a.departureIcao??"—")+" → "+(a.arrivalIcao??"—")+" · " : "";
    $("#mcdu").textContent="航电 · "+endpoints+routeState+(a.holdActive?" · HOLD":"");
    const mode = value => ({armed:"预位", captured:"截获"})[value] ?? "未知";
    $("#guidance").textContent="模拟器 AP · LOC "+mode(a.guidance?.localizer)+" / G/S "+mode(a.guidance?.glideslope);
    $("#check-procedures").textContent=a.checkProcedures?"机载跑道航向或进近类型变化，请核对程序":"";
    $("#fcu").textContent=a.selector+" "+(a.selectedDegrees==null?"---":d(a.selectedDegrees)+"°")+
      (a.managed?"  ·  管理 ●":a.dashed?"":"  ·  选择");
    $("#ils").textContent="ILS  "+(a.ilsMhz==null?"—":a.ilsMhz.toFixed(2)+" MHz"+(a.autoTune?"  AUTO":""));
    $("#fmgs").textContent="FMGS 序号  "+a.from+" → "+a.to+
      (a.planDistanceNm==null?"":"  ·  "+a.planDistanceNm.toFixed(1)+" NM");
  }
  $("#next").textContent=nav?.ident??"—";
  $("#method").textContent=nav?.method==="DIR EST" ? "直飞目标 · 推算" :
    nav?.method==="FMGS EST" ? "机载下一航点 · 推算" :
    nav?.method==="TRACK EST" ? "下一航点 · 航迹推算" : "下一航点  "+(nav?.method??"");
  $("#eta").textContent=nav ? nav.distanceNm.toFixed(1)+" NM   ·   ETA "+(nav.etaUtc?clock(new Date(nav.etaUtc)):"—") : "—";
  document.querySelectorAll("li").forEach((li,i)=>{
    li.classList.toggle("selected",i===nav?.index);
    li.classList.toggle("skipped",nav?.method==="DIR EST" && i>0 && i<nav.index);
  });
  draw();
}
function route(value) {
  plan = value;
  legs = (plan?.waypoints || []).map((f,i,all)=>i ? greatCircle(all[i-1],f) : []);
  $("#source").textContent=plan?.endpointsOnly ? plan.source+" · 仅起降点" : plan?.source??"—";
  $("#route").textContent=plan ? plan.origin+" → "+(plan.destination||"未设目的地") : "等待航路";
  $("#discontinuity").hidden=!plan?.trailingDiscontinuity;
  $("#changes").textContent=plan?.procedureChanges?.length?"计划变化 · "+plan.procedureChanges.join(" · "):"";
  $("#procedures").textContent=plan ? [plan.sid,plan.star,plan.approach,plan.waypoints.length+" 点"].filter(Boolean).join(" · ") : "";
  const reported=plan?.reportedLegs;
  $("#reported").hidden=!reported;
  $("#reported summary").textContent=reported ? "航电返回的航路段 · "+reported.length : "";
  $("#reported div").textContent=reported?.join(" → ") || "未返回中间航点";
  $("ol").replaceChildren(...(plan?.waypoints||[]).map((f,i,all)=>{
    const row=document.createElement("li");
    const arrival = i===all.length-1 && f.ident===plan.destination;
    const runway = i===0 ? plan.departureRunway : arrival ? plan.arrivalRunway : null;
    row.textContent=(f.breakBefore && !plan.endpointsOnly?"//  ":"")+f.ident+(runway?" · "+runway:"");
    if (f.segment) {
      const badge=document.createElement("span");
      badge.textContent=f.segment;
      row.append(badge);
    }
    row.onclick=()=>{ clearLayout();mode="pan";focus=xy(f);scale=f.segment?950:320;draw(); };
    if ((i===0 || arrival) && /^[A-Z0-9]{4}$/.test(f.ident)) {
      const button=document.createElement("button");
      button.textContent="机场图";
      button.setAttribute("aria-label",f.ident+" 机场图");
      button.onclick=e=>{ e.stopPropagation();showLayout(f.ident,runway); };
      row.append(button);
    }
    return row;
  }));
  render();
}
function connect() {
  const airport=new URLSearchParams(location.search).get("airport")?.toUpperCase();
  let openAirport=airport && /^[A-Z0-9]{4}$/.test(airport);
  socket=new WebSocket("ws://"+location.host+"/api/v1/stream");
  last=Date.now();
  socket.onmessage=e=>{
    last=Date.now();
    const msg=JSON.parse(e.data);
    if (msg.version!==1) return;
    if (msg.type==="status") {
      $("#mode").textContent=msg.mode==="demo"?"DEMO · 加速":"MSFS 2024";
      $("#mode").classList.toggle("demo",msg.mode==="demo");
      $("#link").classList.toggle("off",!msg.valid);
      $("#link").textContent=({paused:"暂停",running:"已连接",sdkMissing:"未找到 SDK",menu:"等待飞行",stale:"数据过期",disconnected:"等待模拟器"})[msg.state]??"等待数据";
      $("#warn").textContent=msg.planError??"";
      if (openAirport && msg.valid) {
        openAirport=false;
        $("#airport input").value=airport;
        showLayout(airport);
      }
      if (!msg.connected && layoutRequest) { clearLayout();mode="fit"; }
      if (!msg.valid) { plane=null; trail=[];updateTraffic();render(); }
    } else if (msg.type==="flightplan") route(msg.plan);
    else if (msg.type==="traffic") {
      ownIcon=silhouette(msg.ownIcon);
      for (const t of msg.targets) t.shape=silhouette(t.icon);
      updateTraffic(msg.timestamp ? msg.targets : undefined);
    }
    else if (msg.type==="telemetry") {
      if (plane && Math.abs(wrap(plane.position.lon-msg.position.lon))>2) trail=[];
      plane=msg;
      if (msg.sequence%5===0) {trail.push(xy(msg.position));if(trail.length>1800)trail.shift();}
      render();
    }
  };
  socket.onclose=()=>{
    if (layoutRequest) { clearLayout();mode="fit"; }
    plane=null;trail=[];updateTraffic();route(null);
    $("#link").textContent="正在重连";$("#link").classList.add("off");
    setTimeout(connect,2000);
  };
}
$("#fit").onclick=()=>{clearLayout();mode="fit";draw();};
$("#follow").onclick=()=>{mode="follow";draw();};
$("#near").onclick=()=>{if (plane) {mode="follow";scale=localScale();draw();}};
$("#airport").onsubmit=e=>{e.preventDefault();showLayout($("#airport input").value.toUpperCase());};
$("#traffic").onclick=()=>{
  showTraffic=!showTraffic;
  $("#traffic").setAttribute("aria-pressed",String(showTraffic));
  updateTraffic(traffic);
};
$("#target").onclick=()=>{selectedTarget=undefined;updateTraffic(traffic);};
function zoom(amount){
  if(mode==="fit")mode="pan";
  scale=Math.min(260000,Math.max(layout?500:width()/355,scale*amount));draw();
}
$("#in").onclick=()=>zoom(1.5);$("#out").onclick=()=>zoom(1/1.5);
canvas.onwheel=e=>{e.preventDefault();zoom(e.deltaY>0?.8:1.25);};
canvas.onpointerdown=e=>{canvas.setPointerCapture(e.pointerId);drag=[e.clientX,e.clientY,...focus];};
canvas.onpointerup=e=>{
  if (!drag || Math.hypot(e.clientX-drag[0],e.clientY-drag[1])>5) return;
  let nearest=Infinity;
  selectedTarget=undefined;
  for (const {x,y,t,radius} of visibleTargets) {
    const distance=Math.hypot(x-e.offsetX,y-e.offsetY);
    if (distance<=Math.max(16,radius) && distance<nearest) {nearest=distance;selectedTarget=t.id;}
  }
  updateTraffic(traffic);
};
canvas.onpointermove=e=>{
  if (!drag) return;
  mode="pan";focus=[wrap(drag[2]+(drag[0]-e.clientX)/scale),drag[3]+(e.clientY-drag[1])/scale];draw();
};
canvas.onlostpointercapture=()=>drag=null;
new ResizeObserver(draw).observe(canvas);
setInterval(()=>{ $("#utc").textContent=clock(new Date()); if(Date.now()-last>4000)socket.close(); },1000);
fetch("/land.json").then(r=>r.json()).then(rings=>{
  land=rings.map(r=>{
    const points=r.map(([lon,lat])=>[lon,merc(lat)]), ys=points.map(p=>p[1]);
    const xs=points.map(p=>p[0]);
    return {points,min:Math.min(...ys),max:Math.max(...ys),west:Math.min(...xs),east:Math.max(...xs)};
  });
  draw();
});
connect();
