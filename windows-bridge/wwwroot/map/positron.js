"use strict";

// OpenFreeMap serves OSM aeroways and building footprints in the same vector
// tiles as Positron. Keep its roads, boundaries and labels in their usual order.
function airportStyle(style) {
  const source = "openmaptiles";
  const layer = (id,type,kind,geometry,minzoom,paint,layout={}) => ({
    id:"osm-"+id, type, source, "source-layer":"aeroway", minzoom,
    filter:["all",["==",["get","class"],kind],["==",["geometry-type"],geometry]],
    paint, layout
  });
  const width = (low,high) => ["interpolate",["exponential",1.85],["zoom"],11,low,18,high];
  const surfaces = [
    layer("apron","fill","apron","Polygon",12,{"fill-color":"#d1dbe2","fill-outline-color":"#b5c4cf"}),
    layer("helipad","fill","helipad","Polygon",13,{"fill-color":"#9bc8bf","fill-outline-color":"#467b79"}),
    layer("taxi-area","fill","taxiway","Polygon",11,{"fill-color":"#99acbb"}),
    layer("taxiway","line","taxiway","LineString",11,
      {"line-color":"#8298aa","line-width":width(1.7,54)},{"line-cap":"round","line-join":"round"}),
    layer("taxi-center","line","taxiway","LineString",13,
      {"line-color":"#ffe793","line-width":width(.6,2)}),
    layer("runway-area","fill","runway","Polygon",10,{"fill-color":"#576c80"}),
    layer("runway","line","runway","LineString",10,{"line-color":"#576c80","line-width":width(3,123)}),
    layer("runway-center","line","runway","LineString",12,
      {"line-color":"#fff","line-width":width(.85,2),"line-dasharray":[6,5]})
  ];
  const layers = style.layers.filter(l=>l["source-layer"]!=="aeroway").map(layer=>{
    // Positron treats numbered jet bridges as road shields. The gate
    // overlay already draws their refs from the corresponding aeroway points.
    if (layer["source-layer"]==="transportation_name" && layer.type==="symbol" && layer.id.includes("shield")) {
      return {...layer,filter:["all",layer.filter??true,["!=",["get","class"],"path"]]};
    }
    return layer;
  });
  const building = layers.find(l=>l["source-layer"]==="building" && l.type==="fill");
  if (building) {
    // The building layer has no airport tag. Retain Positron at city scale,
    // then give footprints enough contrast against the apron at ground scale.
    building.paint["fill-color"]=["interpolate",["linear"],["zoom"],12,"#eaeae5",14,"#a9bbc9"];
    building.paint["fill-outline-color"]="#7c94a7";
  }
  // Runways must remain continuous over service roads and tunnels. Buildings
  // belong above the aprons, including piers that extend over the pavement.
  if (building) layers.splice(layers.indexOf(building),1);
  const before = layers.findIndex(l=>l.type==="symbol");
  layers.splice(before<0?layers.length:before,0,...surfaces,...(building?[building]:[]));
  return {...style,layers};
}

function createBasemap(redraw) {
  const container = document.querySelector("#basemap"), credits = document.querySelector("#credits");
  const logo = document.querySelector("#mapbox-logo"), status = document.querySelector("#satellite-status");
  const satellite = "mapbox-satellite";
  const osmCredits = '<a href="https://openfreemap.org/">OpenFreeMap</a> · '+
    '<a href="https://openmaptiles.org/">© OpenMapTiles</a> · ';
  const satelliteCredits = '<a href="https://www.mapbox.com/about/maps/">© Mapbox</a> · '+
    '<a href="https://www.maxar.com/">© Maxar</a> · '+
    '<a href="https://www.mapbox.com/contribute/">改善地图</a> · ';
  const osmCopyright = '<a href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors</a>';
  credits.textContent = "离线底图 · Natural Earth";
  let map, styleReady = false, previous;
  let vectorLoaded = false, satelliteLoaded = false, token = null;
  const airportOpacity = new Map();
  function display() {
    container.classList.toggle("visible",vectorLoaded || satelliteLoaded);
    if (logo) logo.hidden = !satelliteLoaded;
    if (vectorLoaded || satelliteLoaded) {
      credits.innerHTML = (satelliteLoaded?satelliteCredits:"")+(vectorLoaded?osmCredits:"")+osmCopyright;
    } else credits.textContent = "离线底图 · Natural Earth";
    redraw();
  }
  function satelliteStatus(message) {
    if (!status) return;
    status.textContent = message;
    status.hidden = !message;
  }
  function showImagery(loaded) {
    if (satelliteLoaded===loaded) return;
    satelliteLoaded = loaded;
    if (!loaded) {
      for (const [id,{property,value}] of airportOpacity) {
        if (map.getLayer(id)) map.setPaintProperty(id,property,value);
      }
      airportOpacity.clear();
    } else {
      // Keep the airport geometry legible while allowing the imagery to show through.
      for (const layer of map.getStyle().layers) {
        if (layer["source-layer"]!=="aeroway" && layer["source-layer"]!=="building") continue;
        const property = layer.type+"-opacity";
        const value = map.getPaintProperty(layer.id,property);
        airportOpacity.set(layer.id,{property,value});
        map.setPaintProperty(layer.id,property,layer.type==="fill"?.28:.62);
      }
    }
    display();
  }
  function removeImagery() {
    if (!map?.getSource(satellite)) return;
    map.removeLayer(satellite);
    map.removeSource(satellite);
    showImagery(false);
  }
  function installImagery() {
    if (token===null) return;
    if (!/^pk\.[\w-]+\.[\w-]+$/.test(token)) return satelliteStatus("卫星图缺少有效的 Mapbox 公开令牌");
    if (!map || !navigator.onLine) return satelliteStatus("卫星图不可用");
    if (!styleReady || map.getSource(satellite)) return;
    satelliteStatus("正在加载卫星图…");
    // Static Tiles supports Mapbox demo accounts, including satellite-v9.
    map.addSource(satellite,{
      type:"raster",tileSize:512,maxzoom:22,
      tiles:[`https://api.mapbox.com/styles/v1/mapbox/satellite-v9/tiles/512/{z}/{x}/{y}{ratio}?access_token=${encodeURIComponent(token)}`]
    });
    map.addLayer({id:satellite,type:"raster",source:satellite},map.getLayer("osm-apron")?"osm-apron":undefined);
  }
  try {
    map = new maplibregl.Map({
      container, interactive:false, attributionControl:false, trackResize:false,
      // The overlay controls its own Mercator bounds, including world-spanning routes.
      transformConstrain:(center,zoom)=>({center,zoom}),
      style:{version:8,sources:{},layers:[]}
    });
    let pending;
    function updateReferences() {
      pending=undefined;
      if (!vectorLoaded || !map.getSource("openmaptiles")) {
        if (osmLabels) {
          osmLabels=undefined;
          redraw();
        }
        return;
      }
      const features=map.getZoom()>=11 ? map.querySourceFeatures("openmaptiles",{
        sourceLayer:"aeroway",filter:["has","ref"]
      }) : [];
      osmLabels=airportReferences(features);
      redraw();
    }
    map.on("style.load",()=>{
      styleReady=true;
      installImagery();
    });
    map.on("sourcedata",e=>{
      if (e.tile?.state!=="loaded") return;
      if (e.sourceId===satellite && map.getSource(satellite)) {
        satelliteStatus("");
        showImagery(true);
      }
      if (e.sourceId==="openmaptiles") {
        if (!vectorLoaded) {
          vectorLoaded=true;
          display();
        }
        pending??=requestAnimationFrame(updateReferences);
      }
    });
    map.on("idle",updateReferences);
    function hideBasemap() {
      vectorLoaded=false;
      osmLabels=undefined;
      showImagery(false);
      display();
    }
    map.on("webglcontextlost",hideBasemap);
    map.on("webglcontextrestored",()=>{previous=undefined;redraw();});
    map.on("error",e=>{
      if (e.sourceId===satellite) {
        const code = e.error?.status;
        if ([401,403,429].includes(code)) {
          removeImagery();
          satelliteStatus(code===429?"Mapbox 请求超出限额":"Mapbox 卫星图访问受限");
        } else if (!satelliteLoaded) satelliteStatus("卫星图暂不可用");
        return;
      }
      // A failed glyph should not disable the ground map. If the vector
      // source itself fails, keep local overlays usable until a tile arrives.
      if (e.sourceId==="openmaptiles" && !e.tile) {
        vectorLoaded=false;
        osmLabels=undefined;
        display();
      }
      console.warn("OpenFreeMap",e.error);
    });
    const load = async () => {
      try {
        const response=await fetch("https://tiles.openfreemap.org/styles/positron");
        if (!response.ok) throw new Error(`Positron HTTP ${response.status}`);
        const style=airportStyle(await response.json());
        styleReady=false;
        hideBasemap();
        map.setStyle(style,{diff:false});
      } catch (error) {
        console.warn("OpenFreeMap",error);
      }
    };
    load();
    window.addEventListener("offline",()=>{
      removeImagery();
      hideBasemap();
      if (token!==null) satelliteStatus("离线 · 卫星图不可用");
    });
    window.addEventListener("online",()=>{
      installImagery();
      load();
    });
  } catch (error) {
    console.warn("OpenFreeMap",error);
    map=undefined;
  }
  return {
    setSatellite(value) {
      if (value===token) return;
      token=value;
      satelliteStatus("");
      removeImagery();
      installImagery();
    },
    sync(lon,y,scale,bearing,w,h) {
      if (!map) return false;
      if (previous?.w!==w || previous?.h!==h) map.resize();
      if (previous?.lon!==lon || previous.y!==y || previous.scale!==scale || previous.bearing!==bearing) {
        const lat = Math.atan(Math.sinh(y*Math.PI/180))*180/Math.PI;
        map.jumpTo({center:[lon,lat],zoom:Math.log2(scale*360/512),bearing});
      }
      previous={lon,y,scale,bearing,w,h};
      if (vectorLoaded && layout && map.getZoom()>=11 && map.getZoom()<14 &&
          (layout.demo || !layout.stands.length) && !layout.gates) {
        const url=map.getSource("openmaptiles")?.tiles?.[0];
        if (url) loadGates(layout,url,redraw);
      }
      return vectorLoaded || satelliteLoaded;
    }
  };
}

let osmLabels;
function airportReferences(features) {
  const runways=[], lines=[], stands=[];
  const project=([lon,lat])=>[lon,merc(lat)];
  for (const feature of features) {
    const {class:kind,ref}=feature.properties;
    if (!ref) continue;
    const {type,coordinates}=feature.geometry;
    if (kind==="gate" && type==="Point") stands.push({name:ref,point:project(coordinates)});
    if (kind!=="taxiway" && kind!=="runway") continue;
    for (const path of type==="LineString"?[coordinates]:type==="MultiLineString"?coordinates:[]) {
      const points=path.map(project);
      if (kind==="taxiway") {
        lines.push({name:ref,points});
        continue;
      }
      // OSM ways may be reversed, split or repeated across tile boundaries.
      // Project onto the numbered heading to find the two outermost ends.
      const names=ref.toUpperCase().split(/\s*[/;–-]\s*/).sort();
      if (names.length!==2 || !names.every(n=>/^\d{1,2}[LCR]?$/.test(n))) continue;
      const angle=parseInt(names[0],10)*10*rad;
      const along=([x,y])=>wrap(x-points[0][0])*Math.sin(angle)+(y-points[0][1])*Math.cos(angle);
      const name=names.join("/");
      const [x,y]=points[0];
      let strip=runways.find(r=>r.name===name && r.points.some(([u,v])=>
        Math.hypot(wrap(x-u),y-v)*111195/Math.cosh(y*rad)<6000));
      if (!strip) {
        strip={name,points:[points[0],points[0]]};
        runways.push(strip);
      }
      for (const point of points) {
        if (along(point)<along(strip.points[0])) strip.points[0]=point;
        if (along(point)>along(strip.points[1])) strip.points[1]=point;
      }
    }
  }
  return {runways,lines,stands};
}

// Gate points only exist at z14. Keep a bounded patch around the selected
// airport for overview scales, without increasing the entire basemap's zoom.
async function loadGates(airport,template,redraw) {
  const n=2**14, [lon,y]=airport.center;
  const cx=Math.floor((180+lon)*n/360), cy=Math.floor((180-y)*n/360);
  const gates=airport.gates=[];
  const requests=[];
  for (let x=cx-1;x<=cx+1;x++) for (let t=cy-1;t<=cy+1;t++) {
    const col=(x+n)%n;
    const url=template.replace("{z}",14).replace("{x}",col).replace("{y}",t);
    requests.push(fetch(url).then(async response=>{
      if (!response.ok || airport!==layout) return;
      const data=new Uint8Array(await response.arrayBuffer());
      const layer=new airportTiles.VectorTile(new airportTiles.Pbf(data)).layers.aeroway;
      const before=gates.length;
      for (let i=0;i<(layer?.length??0);i++) {
        const f=layer.feature(i);
        if (f.properties.class!=="gate" || !f.properties.ref || f.type!==1) continue;
        const [lon,lat]=f.toGeoJSON(col,t,14).geometry.coordinates;
        gates.push({name:f.properties.ref,point:[lon,merc(lat)]});
      }
      if (gates.length>before && layout===airport) redraw();
    }));
  }
  await Promise.allSettled(requests);
}
