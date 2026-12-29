// Exercise the compiled WASM using MSFS SDK 1.8.3 packed layouts and mock simulator imports.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const binary = await readFile(new URL("../dist/aeroefb-route/modules/AeroEFB.wasm", import.meta.url));
const snapshots = [];
let broadcast, variant = "ARODI", pending;
const memory = () => Buffer.from(api.memory.buffer);
const callback = i => api.__indirect_function_table.get(i);
const empty = size => { const p=api.malloc(size); memory().fill(0,p,p+size); return p; };
function fixture() {
  const p=empty(164);
  if (!variant) return p;
  const legs=empty(220);
  const b=memory();
  b.write("VHHH",p+13);
  b.writeInt32LE(7,p+22); b.writeInt32LE(3,p+26); b.write("ADLA1T",p+30);
  b.write("RJAA",p+61+13); b.write("RUTASE",p+91);
  b.writeInt32LE(4,p+109); b.writeInt32LE(34,p+113); b.writeInt32LE(1,p+117);
  b.write("ELGAR",p+125);
  b.writeInt32LE(2,p+147); b.writeInt32LE(350,p+151);
  b.writeInt32LE(2,p+156); b.writeInt32LE(legs,p+160);
  b.write("WZG",legs+4); b.write(variant,legs+17);
  const second=legs+101;
  b.writeInt32LE(1,second); b.write("CUSTOM",second+17);
  b.writeDoubleLE(24.5,second+47); b.writeDoubleLE(119.25,second+55);
  return p;
}
const env = {
  fsPlannedRouteGetEfbRoute:fixture,
  fsPlannedRouteRegisterForBroadcast(cb){broadcast=callback(cb);return 1;},
  fsPlannedRouteUnregisterForBroadcast(){broadcast=null;return 1;},
  fsIOOpen(path,flags,cb){
    assert.equal(memory().toString("utf8",path,memory().indexOf(0,path)),"/work/AeroEFB.PLN");
    pending=()=>callback(cb)(1n,0);
    return 1n;
  },
  fsIOWrite(f,ptr,offset,size,cb){
    snapshots.push(memory().toString("utf8",ptr,ptr+size));
    pending=()=>callback(cb)(f,ptr,offset,size,0);
    return 0;
  },
  fsIOClose:()=>0
};
const wasi_snapshot_preview1={fd_write:()=>0,fd_seek:()=>0,fd_close:()=>0,commit_pages:()=>0};
const {instance:{exports:api}}=await WebAssembly.instantiate(binary,{env,wasi_snapshot_preview1});
api.__wasm_call_ctors();
api.module_init();
api.module_late_update(0.1);
pending();pending();
assert.match(snapshots[0],/<ICAOIdent>ARODI<\/ICAOIdent>/);
assert.match(snapshots[0],/24\.500000000,119\.250000000/);
assert.match(snapshots[0],/<CruisingAlt>35000/);
assert.match(snapshots[0],/<TransitionFP>ELGAR/);
api.module_late_update(3);
assert.equal(snapshots.length,1);
variant="ODIVO";
const route=fixture();
broadcast(route,0);
pending();pending();
assert.match(snapshots[1],/ODIVO/);
variant=null;
api.module_late_update(3);
pending();pending();
assert.equal(snapshots[2],"<Cleared/>");
api.module_deinit();
assert.equal(broadcast,null);
console.log("WASM poll, broadcast, deduplication, coordinate, procedure and clear checks passed");
