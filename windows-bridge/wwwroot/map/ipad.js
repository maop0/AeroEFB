"use strict";
let lastFit=0, lastNearby=0, lastTrack=0, lastSequence;
let receivedTraffic;

function zoomFromTrackpad(amount) {
  // Apply one twentieth of the zoom change on a logarithmic scale.
  zoom(amount**.05);
}

function updateMap(state) {
  plane=state.frame;
  if ("satellite" in state) basemap.setSatellite(state.satellite);
  if (state.pins) {
    chartPicker ??= {moved:false};
    chartPicker.pins=state.pins;
    chartPicker.paired=state.paired;
    if (state.center && !chartPicker.moved && !state.pins.length && width() && height()) {
      const [lat,lon]=state.center;
      mode="pan";
      focus=xy({lat,lon});
      scale=Math.min(width(),height())*111195*Math.cos(lat*rad)/7000;
    }
    draw();
    return;
  }
  if ("plan" in state) {
    setPlan(state.plan);
    if (!state.following) mode="fit";
  }
  if (lastFit!==state.fit) {
    lastFit=state.fit;
    mode="fit";
  }
  if (plane && lastNearby!==state.nearby) {
    lastNearby=state.nearby;
    scale=localScale();
  }
  if (state.following) {
    if (scale===1) scale=width()/32;
    mode="follow";
    bearing=state.bearing??0;
  } else if (mode==="follow") mode="pan";
  if (!plane) {
    trail=[];
    lastTrack=0;
  } else if (lastSequence!==plane.sequence && Date.now()-lastTrack>=900) {
    const p=xy(plane.position), prev=trail.at(-1);
    if (prev && Math.hypot(wrap(p[0]-prev[0]),p[1]-prev[1])*111195*Math.cos(plane.position.lat*rad)>80000)
      trail=[];
    trail.push(p);
    if (trail.length>1800) trail.shift();
    lastTrack=Date.now();
    lastSequence=plane.sequence;
  }
  showTrail=state.showTrail;
  const changed=showTraffic!==state.showTraffic || "traffic" in state;
  showTraffic=state.showTraffic;
  if ("traffic" in state) receivedTraffic=state.traffic;
  if (!plane && traffic) updateTraffic();
  else if (plane && (changed || (!traffic && receivedTraffic?.timestamp))) setTraffic(receivedTraffic);
  else draw();
}
