"use strict";
canvas.onwheel=e=>{e.preventDefault();zoom(e.deltaY>0?.8:1.25);};
const metrics = [["IAS","kt"],["TAS","kt"],["GS","kt"],["ALT IND","ft"],["VS","ft/min"],["HDG","°M"],["MACH",""],["WIND","kt"]];
for (const [name, unit] of metrics) {
  const cell = document.createElement("div");
  cell.innerHTML = "<label>" + name + "</label><b>—</b><span>" + unit + "</span>";
  $("#instruments").append(cell);
}
let last=0, socket, layoutRequest;
const clock = date => date.toISOString().slice(11,19) + " Z";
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
    setLayout(airport,runway);
    $("#surface").textContent = code+" · "+(airport.source==="DEMO"?"演示模式":airport.name);
    draw();
  } catch {
    if (!request.signal.aborted) $("#surface").textContent = code+" · 暂无机场图";
  }
}

function render() {
  const p=plane, nav=p?.navigation;
  const d = v => Math.round(v).toString().padStart(3,"0");
  const numbers=p?[p.speed.iasKt,p.speed.tasKt,p.speed.gsKt,p.position.indicatedFt,p.speed.verticalFpm,
    d(p.attitude.headingMagnetic),p.speed.mach.toFixed(2),d(p.environment.windDirection)+"°/"+Math.round(p.environment.windSpeedKt)]:[];
  document.querySelectorAll("#instruments b").forEach((el,i) => el.textContent=typeof numbers[i]==="number"?Math.round(numbers[i]):numbers[i]??"—");
  $("#flight").textContent = p ? [p.aircraft.callsign, p.aircraft.title].filter(Boolean).join("  ·  ") : "—";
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
  setPlan(value);
  $("#source").textContent=plan?.endpointsOnly ? plan.source+" · 仅起降点" : plan?.source??"—";
  $("#route").textContent=plan ? plan.origin+" → "+(plan.destination||"未设目的地") : "等待航路";
  $("#discontinuity").hidden=!plan?.trailingDiscontinuity;
  $("#changes").textContent=plan?.procedureChanges?.length?"计划变化 · "+plan.procedureChanges.join(" · "):"";
  $("#procedures").textContent=plan ? [plan.sid,plan.star,plan.approach,plan.waypoints.length+" 点"].filter(Boolean).join(" · ") : "";
  const reported=plan?.reportedLegs;
  $("#reported").hidden=!reported;
  $("#reported summary").textContent=reported ? "航电原始航路点（不含程序） · "+reported.length : "";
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
    else if (msg.type==="traffic") setTraffic(msg);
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
$("#in").onclick=()=>zoom(1.5);$("#out").onclick=()=>zoom(1/1.5);
$("#follow").onclick=()=>{mode="follow";draw();};
$("#near").onclick=()=>{if (plane) {mode="follow";scale=localScale();draw();}};
$("#airport").onsubmit=e=>{e.preventDefault();showLayout($("#airport input").value.toUpperCase());};
$("#traffic").onclick=()=>{
  showTraffic=!showTraffic;
  $("#traffic").setAttribute("aria-pressed",String(showTraffic));
  updateTraffic(traffic);
};
setInterval(()=>{ $("#utc").textContent=clock(new Date()); if(Date.now()-last>4000)socket.close(); },1000);
fetch("/land.json").then(r=>r.json()).then(setLand);
connect();
