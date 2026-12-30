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
    layer("taxi-area","fill","taxiway","Polygon",12,{"fill-color":"#99acbb"}),
    layer("taxiway","line","taxiway","LineString",12,
      {"line-color":"#94a9b9","line-width":width(1,54)},{"line-cap":"round","line-join":"round"}),
    layer("taxi-center","line","taxiway","LineString",13,
      {"line-color":"#ffe793","line-width":width(.6,2)}),
    layer("runway-area","fill","runway","Polygon",10,{"fill-color":"#576c80"}),
    layer("runway","line","runway","LineString",10,{"line-color":"#576c80","line-width":width(3,123)}),
    layer("runway-center","line","runway","LineString",12,
      {"line-color":"#fff","line-width":width(.85,2),"line-dasharray":[6,5]})
  ];
  const labels = ["runway","taxiway","gate"].map(kind => {
    const gate = kind==="gate", runway = kind==="runway";
    const label = layer(kind+"-ref","symbol",kind,gate?"Point":"LineString",runway?12:gate?16:14,
      {"text-color":runway?"#fff":"#142e46","text-halo-color":runway?"#354c62":"#fff","text-halo-width":1.6},
      {"text-field":["get","ref"],"text-font":["Noto Sans Bold"],"text-size":runway?14:12,
       "symbol-placement":gate?"point":"line","symbol-spacing":runway?380:220,"text-padding":6});
    label.filter.push(["has","ref"]);
    return label;
  });
  const layers = style.layers.filter(l=>l["source-layer"]!=="aeroway");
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
  return {...style,layers:[...layers,...labels]};
}

function createBasemap(redraw) {
  const container = document.querySelector("#basemap"), credits = document.querySelector("#credits");
  credits.textContent = "离线底图 · Natural Earth";
  let map, visible = false, previous;
  function display(loaded) {
    if (visible===loaded) return;
    visible = loaded;
    container.classList.toggle("visible",loaded);
    if (loaded) {
      credits.innerHTML = '<a href="https://openfreemap.org/">OpenFreeMap</a> · '+
        '<a href="https://openmaptiles.org/">© OpenMapTiles</a> · '+
        '<a href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors</a>';
    } else credits.textContent = "离线底图 · Natural Earth";
    redraw();
  }
  try {
    map = new maplibregl.Map({
      container, interactive:false, attributionControl:false, trackResize:false,
      // The overlay controls its own Mercator bounds, including world-spanning routes.
      transformConstrain:(center,zoom)=>({center,zoom}),
      style:{version:8,sources:{},layers:[]}
    });
    map.on("sourcedata",e=>{
      if (e.sourceId==="openmaptiles" && e.tile?.state==="loaded") display(true);
    });
    map.on("webglcontextlost",()=>display(false));
    map.on("webglcontextrestored",()=>{previous=undefined;redraw();});
    map.on("error",e=>{
      // A failed glyph should not disable the ground map. If the vector
      // source itself fails, keep local overlays usable until a tile arrives.
      if (e.sourceId==="openmaptiles" && !e.tile) display(false);
      console.warn("OpenFreeMap",e.error);
    });
    const load = () => map.setStyle("https://tiles.openfreemap.org/styles/positron",
      {diff:false,transformStyle:(_,style)=>airportStyle(style)});
    load();
    window.addEventListener("offline",()=>display(false));
    window.addEventListener("online",load);
  } catch (error) {
    console.warn("OpenFreeMap",error);
    return ()=>false;
  }
  return (lon,y,scale,bearing,w,h)=>{
    if (previous?.w!==w || previous?.h!==h) map.resize();
    if (previous?.lon!==lon || previous.y!==y || previous.scale!==scale || previous.bearing!==bearing) {
      const lat = Math.atan(Math.sinh(y*Math.PI/180))*180/Math.PI;
      map.jumpTo({center:[lon,lat],zoom:Math.log2(scale*360/512),bearing});
    }
    previous={lon,y,scale,bearing,w,h};
    return visible;
  };
}
