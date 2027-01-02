import { spawn } from "node:child_process";
import { once } from "node:events";
import assert from "node:assert/strict";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const dll = fileURLToPath(new URL("../windows-bridge/bin/Debug/net10.0/AeroEFB.Bridge.dll", import.meta.url));
const release = process.argv.includes("--release");
const exe = fileURLToPath(new URL("../dist/Windows/AeroEFB.Bridge.exe", import.meta.url));

async function run(port, args, check) {
  const child = spawn(release ? exe : "dotnet", [...(release ? [] : [dll]), "--port", port, ...args], { windowsHide: true, stdio: "inherit" });
  const base = "http://127.0.0.1:" + port;
  const api = p => fetch(base + "/api/v1/" + p);
  try {
    for (let i = 0; i < 60; ++i) {
      if (child.exitCode != null) throw Error("Bridge exited");
      if (await api("status").catch(() => null)) break;
      await delay(100);
    }
    await check(api, base);
  } finally {
    if (child.exitCode == null) {
      child.kill();
      await once(child, "exit");
    }
  }
}

await run(18380, ["--demo"], async (api, base) => {
  const panel=await fetch(base);
  assert.match(panel.headers.get("content-security-policy"),/connect-src [^;]*https:\/\/tiles\.openfreemap\.org/);
  assert.match(await panel.text(), /AeroEFB/);
  for (const asset of ["vendor/maplibre-gl.js","airport-stands.js","airports.js","zuck-stands.js","map.js","positron.js","map.css"]) {
    assert.equal((await fetch(base+"/map/"+asset)).status,200,asset);
  }
  assert.equal((await (await fetch(base + "/land.json")).json()).length, 128);
  assert.equal((await (await api("status")).json()).mode, "demo");
  const telem = await (await api("telemetry")).json();
  assert.equal(telem.version, 1);
  assert.equal(telem.aircraft.callsign, "CPA123");
  assert.equal(telem.navigation.index, 1);
  assert.equal((await (await api("flightplan")).json()).destination, "RJAA");
  assert.equal((await api("avionics/route")).status, 204);
  assert.equal((await api("traffic")).status, 204);
  assert.equal((await api("airports/VHHH/layout")).status, 200);
  assert.equal((await api("airports/RJAA/layout")).status, 200);
  assert.equal((await api("airports/invalid/layout")).status, 400);
  assert.equal((await api("airports/KLAX")).status, 404);
  assert.equal((await fetch(base + "/api/v1/status", { headers:{ Origin:"https://example.org" } })).status, 403);
  const ws = new WebSocket(base.replace("http:", "ws:") + "/api/v1/stream");
  const messages = [];
  ws.onmessage = e => messages.push(JSON.parse(e.data));
  await once(ws, "open", { signal: AbortSignal.timeout(3000) });
  await delay(1250);
  ws.close();
  await once(ws, "close", { signal: AbortSignal.timeout(3000) });
  assert.equal(messages[0].type, "status");
  assert.equal(messages[1].plan.source, "DEMO");
  const frames = messages.filter(m => m.type === "telemetry");
  assert.ok(frames.length >= 6);
  assert.ok(frames.at(-1).sequence > frames[0].sequence);
  assert.ok(frames.at(-1).position.lon > frames[0].position.lon);
  console.log("WS telemetry frames:", frames.length);
});

await run(18381, ["--dll", "missing-SimConnect.dll"], async api => {
  const status = await (await api("status")).json();
  assert.equal(status.state, "sdkMissing");
  assert.equal(status.valid, false);
  assert.equal((await api("telemetry")).status, 503);
  assert.equal((await api("traffic")).status, 503);
  assert.equal((await api("avionics/route")).status, 503);
  assert.equal((await api("flightplan")).status, 204);
  assert.equal((await api("airports/VHHH/layout")).status, 503);
});
console.log("HTTP + WebSocket smoke tests passed");
