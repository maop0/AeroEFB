// The system EFB is only the JS host. Never load, save, sync or send a route to the aircraft.
export const requestEvent = 'AeroEFB.Route.Request.v1';
export const replyEvent = 'AeroEFB.Route.Reply.v1';

function runway(r) {
    return r && Number(r.number) > 0 ? String(r.number) + (r.designator || '') : '';
}

// Coherent bindings need not expose their properties as enumerable JS keys.
export function project(route) {
    if (!route || !Array.isArray(route.enroute) || route.enroute.length > 998)
        throw Error('Invalid avionics route');
    const a = route.approach || {};
    const cruise = route.cruiseAltitude;
    return {
        origin: (route.departureAirport || {}).ident || '',
        destination: (route.destinationAirport || {}).ident || '',
        dep: runway(route.departureRunway), arr: runway(route.destinationRunway),
        sid: route.departure, sidTransition: route.departureTransition,
        star: route.arrival, starTransition: route.arrivalTransition,
        approach: a.type, suffix: a.suffix, runway: runway(a.runway), via: route.approachTransition,
        cruise: cruise ? cruise.altitude * (cruise.isFlightLevel ? 100 : 1) : null,
        legs: route.enroute.map(leg => {
            const fix = leg.fixIcao || {};
            const unsupported = leg.isPpos || leg.hasPointBearingDistance;
            return {
                ident: leg.isPpos ? 'PPOS' : fix.ident || leg.name || '?',
                kind: unsupported || leg.hasLatLon ? '?' : fix.type,
                region: fix.region, via: leg.via,
                lat: !unsupported && leg.hasLatLon ? leg.lat : null,
                lon: !unsupported && leg.hasLatLon ? leg.lon : null
            };
        })
    };
}

export function connect(bus, getManager, status) {
    let active, manager;
    function send(token, state, route) {
        status(state);
        const message = JSON.stringify({token, state, route});
        Promise.resolve(bus.callSimConnect(replyEvent, message)).catch(() => status('busError'));
    }
    function receive(request, id, route) {
        if (active !== request) return;
        // Some instruments reply in the same frame, before the ID promise resolves.
        if (request.id === undefined) {
            if (request.early.length < 8) request.early.push([id,route]);
            return;
        }
        if (request.id !== id) return;
        active = null;
        try {
            send(request.token, 'reply', project(route));
        } catch (error) {
            send(request.token, 'invalid');
        }
    }
    bus.on(requestEvent, async payload => {
        let input;
        try { input = typeof payload === 'string' ? JSON.parse(payload) : payload; }
        catch (error) { return; }
        if (!input || !/^[0-9a-f]{32}$/.test(input.token || '') || !Number.isFinite(input.sent) ||
            Math.abs(Date.now() - input.sent) > 6000 || (active && input.token === active.token)) return;
        const request = active = {token: input.token, early: []};
        try {
            send(request.token, 'connected');
            if (!manager) {
                const sdk = await getManager();
                if (active !== request) return;
                sdk.avionicsRouteRequestResponse.on((_, result) => {
                    if (active) receive(active, result.requestId, result.route);
                });
                manager = sdk;
            }
            const id = await manager.requestAvionicsRoute();
            if (active !== request) return;
            if (!Number.isInteger(id)) throw Error('No request ID');
            request.id = id;
            send(request.token, 'requested');
            for (const pair of request.early) receive(request, ...pair);
            request.early = [];
        } catch (error) {
            if (active === request) {
                active = null;
                send(request.token, 'unsupported');
            }
        }
    });
}
