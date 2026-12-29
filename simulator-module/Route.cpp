// Standalone MSFS 2024 module. Reads the in-sim EFB, never writes to the avionics.
#include <MSFS/MSFS.h>
#include <MSFS/MSFS_PlannedRoute.h>
#include <MSFS/MSFS_IO.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <math.h>

namespace {
constexpr int capacity = 512 * 1024;
char output[capacity], previous[capacity];
int length, previousLength;
bool busy, dirty;
float elapsed;

void append(const char* fmt, ...) {
    if (length >= capacity) return;
    va_list args;
    va_start(args, fmt);
    int n = vsnprintf(output + length, capacity - length, fmt, args);
    va_end(args);
    length = n < 0 || n >= capacity - length ? capacity : length + n;
}
void field(const char* tag, const char* v, int limit = 8) {
    if (!v || !*v) return;
    append("<%s>", tag);
    for (int i = 0; i < limit && v[i]; ++i) {
        if (v[i] == '&') append("&amp;");
        else if (v[i] == '<') append("&lt;");
        else if (v[i] == '>') append("&gt;");
        else if (static_cast<unsigned char>(v[i]) >= 32) append("%c",v[i]);
    }
    append("</%s>", tag);
}
void runway(const FsRunwayIdentifier& rw) {
    const char* suffix[] = {"NONE","LEFT","RIGHT","CENTER","WATER","A","B"};
    if (rw.number < 1 || rw.number > 36 || unsigned(rw.designator) > 6) return;
    append("<RunwayNumberFP>%d</RunwayNumberFP>",int(rw.number));
    field("RunwayDesignatorFP",suffix[rw.designator]);
}
void encode(const FsPlannedRoute& r) {
    length = 0;
    if (!r.departureAirport.ident[0] || !r.destinationAirport.ident[0]) {
        append("<Cleared/>");
        return;
    }
    append("<SimBase.Document><FlightPlan.FlightPlan>");
    field("DepartureID", r.departureAirport.ident);
    field("DestinationID", r.destinationAirport.ident);
    if (r.cruiseAltitude.type != FsFlightAltitudeType_None && r.cruiseAltitude.altitude > 0)
        append("<CruisingAlt>%d</CruisingAlt>",r.cruiseAltitude.altitude *
               (r.cruiseAltitude.type == FsFlightAltitudeType_FlightLevel ? 100 : 1));
    append("<DepartureDetails>");
    runway(r.departureRunway);
    field("DepartureFP", r.departure);
    field("TransitionFP", r.departureTransition);
    append("</DepartureDetails>");
    for (int i = 0; i < r.numEnrouteLegs; ++i) {
        const auto& leg = r.enrouteLegs[i];
        const auto& fix = leg.fixIcao;
        const char* type = fix.type=='W' ? "Intersection" : fix.type=='V' ? "VOR" :
                           fix.type=='N' ? "NDB" : fix.type=='A' ? "Airport" : "User";
        append("<ATCWaypoint>");
        field("ATCWaypointType",leg.type==FsEnrouteLegType_Normal ? type : "User",16);
        append("<ICAO>");
        field("ICAORegion",fix.region,2);
        if (fix.ident[0]) field("ICAOIdent",fix.ident);
        else if (leg.name && *leg.name) field("ICAOIdent",leg.name,64);
        else append("<ICAOIdent>USER%d</ICAOIdent>",i+1);
        append("</ICAO>");
        if (leg.type == FsEnrouteLegType_LatLon && isfinite(leg.lat) && isfinite(leg.lon))
            append("<WorldPosition>%.9f,%.9f</WorldPosition>",leg.lat,leg.lon);
        field("ATCAirway",leg.via);
        append("</ATCWaypoint>");
    }
    append("<ArrivalDetails>");
    runway(r.destinationRunway);
    field("ArrivalFP",r.arrival);
    field("TransitionFP",r.arrivalTransition);
    append("</ArrivalDetails><ApproachDetails>");
    const char* types[] = {"","GPS","VOR","NDB","ILS","LOCALIZER","SDF","LDA","VORDME","NDBDME","RNAV","LOCALIZER_BACK_COURSE"};
    if (unsigned(r.approach.type) < 12) field("ApproachTypeFP",types[r.approach.type],24);
    runway(r.approach.runway);
    field("ApproachSuffixFP",r.approach.suffix,1);
    field("TransitionFP",r.approachTransition);
    append("</ApproachDetails></FlightPlan.FlightPlan></SimBase.Document>");
}

void written(FsIOFile file, const char*, int, int count, void*) {
    fsIOClose(file);
    if (count == length) {
        memcpy(previous,output,length);
        previousLength = length;
    }
    busy = false;
}
void opened(FsIOFile file, void*) {
    if (file && fsIOWrite(file,output,0,length,written,nullptr) == FsIOErr_Success) return;
    if (file) fsIOClose(file);
    busy = false;
}
void publish(const FsPlannedRoute* route) {
    if (busy) { dirty = true; return; }
    if (!route || route->numEnrouteLegs < 0 || route->numEnrouteLegs > 998 ||
        (route->numEnrouteLegs && !route->enrouteLegs)) return;
    encode(*route);
    if (length >= capacity || (length == previousLength && !memcmp(output,previous,length))) return;
    busy = true;
    if (!fsIOOpen("/work/AeroEFB.PLN",FsIOOpenFlag_WRONLY|FsIOOpenFlag_CREAT|FsIOOpenFlag_TRUNC,opened,nullptr))
        busy = false;
}
void broadcast(const FsPlannedRoute* route,void*) { publish(route); }
}
extern "C" MSFS_CALLBACK void module_init() {
    dirty = true;
    fsPlannedRouteRegisterForBroadcast(broadcast,nullptr);
}
extern "C" MSFS_CALLBACK void module_late_update(float dt) {
    if (busy) return;
    elapsed += dt;
    if (!dirty && elapsed < 2.f) return;
    dirty = false;
    elapsed = 0;
    auto* route = fsPlannedRouteGetEfbRoute();
    if (!route) return;
    publish(route);
    if (route->enrouteLegs)
        for (int i=0;i<route->numEnrouteLegs;++i) free(route->enrouteLegs[i].name);
    free(route->enrouteLegs);
    free(route);
}
extern "C" MSFS_CALLBACK void module_deinit() {
    fsPlannedRouteUnregisterForBroadcast(broadcast);
}
