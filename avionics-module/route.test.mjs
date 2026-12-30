import test from 'node:test';
import assert from 'node:assert/strict';
import { connect,project,requestEvent,replyEvent } from './route.js';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';

const route = {departureAirport:{ident:'VHHH'},destinationAirport:{ident:'RJAA'},
    departureRunway:{number:'07',designator:'C'},departure:'ADLA1T',arrival:'RUTASE',
    approach:{type:'ILS',runway:{number:'34',designator:'L'}},
    enroute:[{fixIcao:{ident:'TEGUB',type:'W',region:'VH'}},{name:'CUST',hasLatLon:true,lat:23,lon:114}],
    cruiseAltitude:{isFlightLevel:true,altitude:350}};
function harness() {
    const replies = [];
    const bus = {
        on(name,fn){assert.equal(name,requestEvent);this.callback=fn;},
        callSimConnect(name,payload){assert.equal(name,replyEvent);replies.push(JSON.parse(payload));},
        query(token='a'.repeat(32),sent=Date.now()){return this.callback(JSON.stringify({token,sent}));}
    };
    let handle;
    const manager = {avionicsRouteRequestResponse:{on(fn){handle=fn;}},
        requestAvionicsRoute:async()=>42,
        emit(requestId,value=route){handle(null,{requestId,route:value});}};
    return {bus,replies,manager};
}

test('flight plan projection preserves procedures, lat/lon and discontinuities',()=>{
    const data = project(route);
    assert.equal(data.cruise,35000);
    assert.equal(data.dep,'07C');
    assert.equal(data.runway,'34L');
    assert.equal(data.legs[1].lon,114);
    assert.equal(project({...route,enroute:[{isPpos:true}]}).legs[0].kind,'?');
    assert.throws(()=>project({}));
});
test('A330 supplies custom fixes without a destination, including its discontinuity marker',()=>{
    const enroute=['HH852','PORPA','DISCONTI'].map(ident=>({
        fixIcao:{type:'U',ident,region:''},hasLatLon:true,lat:22.33,lon:114.02
    }));
    const result=project({departureAirport:{ident:'VHHH'},destinationAirport:{ident:''},enroute});
    assert.equal(result.destination,'');
    assert.deepEqual(result.legs.map(l=>l.ident),['HH852','PORPA','DISCONTI']);
    assert.equal(result.legs[1].lon,114.02);
});
test('only an answer with the requested ID is exported, including a synchronous response',async()=>{
    const {bus,replies,manager}=harness();
    manager.requestAvionicsRoute = async()=>{manager.emit(41);manager.emit(42);return 42;};
    connect(bus,async()=>manager,()=>{});
    await bus.query();
    manager.emit(42);
    assert.deepEqual(replies.map(e=>e.state),['connected','requested','reply']);
    assert.equal(replies[2].route.legs[0].ident,'TEGUB');
});
test('ignore stale Bridge commands, other instruments’ requests and late responses',async()=>{
    const {bus,replies,manager}=harness();
    connect(bus,async()=>manager,()=>{});
    await bus.query('bad');
    await bus.query(undefined,Date.now()-20000);
    assert.equal(replies.length,0);
    await bus.query();
    manager.emit(77);
    manager.requestAvionicsRoute=async()=>88;
    await bus.query('b'.repeat(32));
    manager.emit(42);
    assert.equal(replies.length,4);
    manager.emit(88,null);
    assert.equal(replies.at(-1).state,'invalid');
});
for (const wrapper of [true,false]) test('app answers before opening its view, SDK wrapper = '+wrapper,async()=>{
    const {bus,replies,manager}=harness();
    const placeholder = new Proxy(class {}, {get:(obj,prop)=> prop===Symbol.toPrimitive ? ()=>"unit" : prop in obj ? obj[prop] : placeholder,
        apply:()=>placeholder});
    const msfssdk = new Proxy({FlightPlanRouteManager:wrapper ? {getManager:async()=>manager} : undefined,
        Subject:{create:()=>({set(){}})}},{get:(obj,key)=>key in obj ? obj[key] : placeholder});
    let app;
    let reply;
    const context = {Blob:class {},ViewListener:placeholder,msfssdk,EFB_API:{use:ctor=>{app=new ctor();}},RegisterCommBusListener:()=>bus,
        RegisterViewListener(name,ready) {
            if (name!=='JS_LISTENER_PLANNEDROUTE') return placeholder;
            queueMicrotask(ready);
            return {
                on(event,fn) { assert.equal(event,'AvionicsRouteRequestResponse'); reply=fn; },
                async call(event) { assert.equal(event,'REQUEST_AVIONICS_ROUTE'); return 42; }
            };
        },Coherent:{trigger(){}},console,setTimeout,clearTimeout};
    context.window=context;
    const js=await readFile(new URL('../dist/aeroefb-avionics/html_ui/efb_ui/efb_apps/AeroEFB/AeroEFB.js',import.meta.url),'utf8');
    // Coherent GT in MSFS 1.9 rejects optional catch bindings at parse time.
    assert.doesNotMatch(js,/\bcatch\s*\{/);
    runInNewContext(js,context);
    await app._install({bus:{}});
    await bus.query();
    if (wrapper) manager.emit(42); else reply(route,42);
    assert.equal(replies.at(-1).route.destination,'RJAA');
});
