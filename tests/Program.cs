using AeroEFB;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

int checks = 0;
void Check(bool condition, string name)
{
    if (!condition) throw new Exception(name);
    ++checks;
}

var clock = new ManualClock();
var state = new FlightState(new(), clock);
Check(!state.Read().Status.Valid && state.Read().Telemetry == null, "cold start");
var frame = Demo.At(75);
state.SetPlan(Demo.Route);
state.Publish(frame);
var sample = state.Read().Telemetry!;
Check(sample.Position.AltitudeFt > 34000 && sample.Navigation?.Ident == "D02", "demo cruise");
Check(sample.Navigation?.EtaUtc > sample.Timestamp, "ETA");
Check(Demo.Route.Next(frame with { Paused = true }, clock.GetUtcNow())?.EtaUtc == null, "paused ETA");
clock.Advance(3);
Check(state.Read() is { Telemetry: null, Status.State: "stale", Status.Valid: false }, "expire without replay");
state.Publish(frame);
Check(state.Read().Telemetry?.Sequence == 2, "recovery");
{
    static byte[] TrafficReply(uint request, uint entry, uint count, uint id, string callsign,
                        bool user = false, double latitude = 51.47)
    {
        using var stream = new MemoryStream(new byte[280]);
        using var w = new BinaryWriter(stream);
        foreach (uint word in new uint[] { 280, 1, 9, request, id, 7, 0, entry, count, 12 }) w.Write(word);
        foreach (double value in new[] { user ? 1.0 : 0, latitude, -0.47, 97, -90, 4.5, 1 }) w.Write(value);
        w.Write(Encoding.ASCII.GetBytes(callsign));
        stream.Position = 128;
        w.Write(2.0); w.Write(65.0); w.Write(1.0);
        w.Write(Encoding.ASCII.GetBytes(user ? "A330-300 (RR)" : "Asobo PassiveAircraft A350-1000"));
        return stream.ToArray();
    }
    var scan = new TrafficScan();
    var old = scan.Begin(100);
    var request = scan.Begin(1600);
    Check(scan.Receive(TrafficReply(old, 1, 1, 123, "LATE")) == null, "ignore late traffic");
    var other = TrafficReply(request, 2, 4, 42, "BAW211");
    Check(scan.Receive(other.AsSpan(0,279)) == null, "ignore truncated traffic");
    Check(scan.Receive(other) == null && scan.Receive(other) == null, "duplicate traffic entry");
    Check(scan.Receive(TrafficReply(request, 1, 4, 540672, "B-5913", true)) == null, "exclude actual ownship ID");
    Check(scan.Receive(TrafficReply(request, 4, 4, 43, "INVALID", latitude: double.NaN)) == null, "wait for full scan");
    var targets = scan.Receive(TrafficReply(request, 3, 4, 44, ""));
    Check(targets?[0].Icon.Model == "A350-1000" && scan.OwnIcon?.Model == "A330-300", "model from native title");
    var jumbo = AircraftIcon.Identify("Asobo PassiveAircraft A380-800", 2, 80, false);
    var narrow = AircraftIcon.Identify("Asobo PassiveAircraft B737-800", 4, 36, false);
    Check(jumbo.Engines == 4 && narrow.Engines == 2 && jumbo.Outline.Length == narrow.Outline.Length + 12,
        "model overrides incorrect engine count and adds an outboard pod on each wing");
    Check(jumbo.Outline.Max() > narrow.Outline.Max(), "larger A380");
    Check(jumbo is { SpanM: 79.75, LengthM: 72.72, Estimated: false } &&
        narrow is { SpanM: 35.8, LengthM: 39.47, Estimated: false }, "nominal wing and fuselage dimensions");
    Check(Math.Abs(jumbo.Outline[8] * jumbo.SpanM / jumbo.Outline.Max() - 7.14) < .2,
        "A380 external fuselage width");
    Check(AircraftIcon.Identify("A320 CEO", 2, 37, false).LengthM <
        AircraftIcon.Identify("A321 CEO", 2, 37, false).LengthM, "variant-specific length");
    Check(AircraftIcon.Identify("Custom", 2, 47, false) is { Estimated: true, SpanM: 47 },
        "use simulator span on unrecognised aircraft");
    Check(AircraftIcon.Identify("Boeing 747-8", 2, 0, false).Engines == 4 &&
        AircraftIcon.Identify("A346", 2, 0, false).Engines == 4, "four-engine families");
    Check(AircraftIcon.Identify("Cessna 172", 0, 0, false).Engines == 1 &&
        AircraftIcon.Identify("MD-11", 2, 0, false).Engines == 3, "single and triple");
    Check(AircraftIcon.Identify("Unknown", 4, 76, false).Outline.Length == jumbo.Outline.Length,
        "unmatched model uses reported engines");
    Check(targets is [{ Id: 42, Callsign: "BAW211", Lat: 51.47, Lon: -0.47, HeadingTrue: 270,
        AltitudeFt: 97, GsKt: 4.5, OnGround: true }], "traffic fields and filtering");
    state.PublishTraffic(targets!);
    Check(state.Read().Traffic?.Targets.Length == 1, "publish nearby aircraft");
    clock.Advance(2);
    state.Publish(frame);
    clock.Advance(1);
    Check(state.Read() is { Traffic: null, Status.Valid: true }, "traffic expires separately from telemetry");
    Check(scan.Receive(TrafficReply(scan.Begin(2100), 1, 1, 540672, "B-5913", true)) is [], "empty sky");
    request = scan.Begin(2600);
    scan.Reset();
    Check(scan.Receive(TrafficReply(request, 1, 1, 17, "OLD")) == null, "menu cancels traffic scan");
    state.PublishTraffic(targets!);
    state.Invalidate("menu", true);
    state.Publish(frame);
    Check(state.Read().Traffic == null, "no traffic replay after menu");
}
var east = new Point(0, 179);
var west = new Point(0, -179);
Check(Math.Abs(east.Distance(west) - 120.08) < .1, "shortest Pacific crossing");
Check(east.Offset(east.Bearing(west), east.Distance(west)).Distance(west) < 1e-6, "inverse projection");

using var json = new MemoryStream(Encoding.UTF8.GetBytes("""
    {"origin":{"icao_code":"VHHH","pos_lat":"22.31","pos_long":113.92},
     "navlog":{"fix":[{"ident":"VHHH","pos_lat":"22.31","pos_long":113.92},
                      {"ident":"X","pos_lat":-91,"pos_long":0},
                      {"ident":"D1","pos_lat":23,"pos_long":"118.2"}]},
     "destination":{"icao_code":"RJAA","pos_lat":"35.7","pos_long":140.4},
     "params":{"airac":"TEST"}}
    """));
var sb = FlightPlans.SimBrief(json);
Check(sb.Source == "SIMBRIEF" && sb.Airac == "TEST", "SimBrief metadata");
Check(sb.Waypoints.Length == 3 && sb.Waypoints[1].BreakBefore, "duplicate removal and explicit gap");
Check(sb.Next(Demo.At(0), clock.GetUtcNow()) == null, "do not navigate across a gap");

var work = Directory.CreateTempSubdirectory("AeroEFB-tests-");
try
{
    var file = Path.Combine(work.FullName, "test.pln");
    File.WriteAllText(file, """
        <SimBase.Document><FlightPlan.FlightPlan>
            <ATCWaypoint id="TEST"><WorldPosition>N22° 18' 0.00",E113° 55' 0.0",+000001</WorldPosition></ATCWaypoint>
            <ATCWaypoint id="DEST"><WorldPosition>S10° 30' 0",W100° 30' 0",+000002</WorldPosition></ATCWaypoint>
        </FlightPlan.FlightPlan></SimBase.Document>
        """);
    var plan = FlightPlans.Pln(file, true);
    Check(plan.Waypoints[1] is { Lat: -10.5, Lon: -100.5 }, "PLN coordinates");
    Check(plan.Next(frame with { GpsNext = "DEST" }, clock.GetUtcNow())?.Method == "GPS", "GPS match");
    state.SetPlan(sb);
    state.SetPlan(plan, true);
    Check(state.Read().Plan == plan && state.Read().Telemetry?.Navigation == null, "plan switch");
    state.Invalidate("disconnected");
    Check(state.Read() is { Telemetry: null, Status.Connected: false } && state.Read().Plan == sb, "dispatch fallback");
    File.WriteAllText(file, """
        <SimBase.Document><FlightPlan.FlightPlan>
            <DepartureID>VHHH</DepartureID><DestinationID>RJAA</DestinationID><CruisingAlt>-1.000</CruisingAlt>
            <DepartureDetails><RunwayNumberFP>7</RunwayNumberFP><RunwayDesignatorFP>CENTER</RunwayDesignatorFP></DepartureDetails>
            <ArrivalDetails><RunwayNumberFP>34</RunwayNumberFP><RunwayDesignatorFP>LEFT</RunwayDesignatorFP></ArrivalDetails>
        </FlightPlan.FlightPlan></SimBase.Document>
        """);
    var endpoints = FlightPlans.ReadPln(file).Complete(true, new(22.31,113.92), new(35.7,140.4));
    Check(endpoints is {DepartureRunway:"07C", ArrivalRunway:"34L"}, "EFB runway designators");
    Check(endpoints is { EndpointsOnly: true, Cruise: null, Waypoints.Length: 2 } &&
          endpoints.Waypoints[1].BreakBefore && endpoints.Next(frame, clock.GetUtcNow()) == null, "EFB endpoints only");
    state.SetPlan(endpoints, true);
    Check(state.Read().Plan == sb, "matching dispatch route takes priority over endpoints only");
    state.SetPlan(null);
    Check(state.Read().Plan == endpoints, "EFB endpoint plan visible");
    File.WriteAllText(file, """
        <SimBase.Document><FlightPlan.FlightPlan>
            <DepartureID>VHHH</DepartureID><DestinationID>RJAA</DestinationID>
            <ATCWaypoint><ICAO><ICAOIdent>CUST</ICAOIdent></ICAO><WorldPosition>23,118</WorldPosition></ATCWaypoint>
            <ATCWaypoint><ICAO><ICAOIdent>UNRESOLVED</ICAOIdent></ICAO></ATCWaypoint>
        </FlightPlan.FlightPlan></SimBase.Document>
        """);
    var partial = FlightPlans.ReadPln(file).Complete(true, new(22.31,113.92), new(35.7,140.4));
    Check(partial.Waypoints is [{Ident:"VHHH"}, {Ident:"CUST", BreakBefore:false}, {Ident:"RJAA", BreakBefore:true}],
          "2024 EFB custom fix and unresolved final leg");
    var files = new RouteFiles(work.FullName);
    var exported = Path.Combine(work.FullName, "AeroEFB.PLN");
    var liveDir = Directory.CreateDirectory(Path.Combine(work.FullName,"WASM","MSFS2024","aeroefb-route","work"));
    var live = Path.Combine(liveDir.FullName,"AeroEFB.PLN");
    var stamp = DateTime.UtcNow.AddSeconds(-10);
    File.SetLastWriteTimeUtc(file, stamp);
    File.WriteAllText(exported, """
        <SimBase.Document><FlightPlan.FlightPlan>
        <DepartureID>VHHH</DepartureID><DestinationID>RJAA</DestinationID>
        <DepartureDetails><DepartureFP>ADLA1T</DepartureFP></DepartureDetails>
        <ATCWaypoint><ATCWaypointType>Intersection</ATCWaypointType><ICAO><ICAORegion>ZG</ICAORegion><ICAOIdent>ARODI</ICAOIdent></ICAO></ATCWaypoint>
        <ATCWaypoint><ATCWaypointType>VOR</ATCWaypointType><ICAO><ICAORegion>RC</ICAORegion><ICAOIdent>MKG</ICAOIdent></ICAO></ATCWaypoint>
        <ArrivalDetails><ArrivalFP>RUTASE</ArrivalFP></ArrivalDetails>
        <ApproachDetails><ApproachTypeFP>ILS</ApproachTypeFP><RunwayNumberFP>34</RunwayNumberFP><RunwayDesignatorFP>LEFT</RunwayDesignatorFP><TransitionFP>ELGAR</TransitionFP></ApproachDetails>
        </FlightPlan.FlightPlan></SimBase.Document>
        """);
    File.SetLastWriteTimeUtc(exported, stamp.AddSeconds(1));
    var efb = files.Read(files.Current(file))!;
    Check(efb.Source == "MSFS EFB · PLN" && efb.Legs is [{Ident:"ARODI",Region:"ZG",Kind:'W'}, {Ident:"MKG",Kind:'V'}],
          "EFB navdata references keep region and type");
    Check(efb.Procedures is { Sid:"ADLA1T", Star:"RUTASE", ApproachRunway:"34L", ApproachTransition:"ELGAR" }, "procedures");
    var missing = new RouteFacilities(0).Build(efb,new(22,114),new(35,140));
    Check(missing.EndpointsOnly && missing.Waypoints[^1].BreakBefore && missing.Unresolved?.Length==5,"unresolved fixes remain gaps");
    File.Copy(exported,live);
    File.SetLastWriteTimeUtc(live,stamp.AddSeconds(2));
    Check(files.Read(files.Current(file))?.Source == "MSFS EFB · LIVE","live module precedence");
    File.WriteAllText(live,"<Cleared/>");
    Check(files.Read(files.Current(file)) == null,"explicit EFB clear");
    File.Delete(live);
    for (var dir = liveDir; dir.FullName != work.FullName; dir = dir.Parent!) dir.Delete();
    File.WriteAllText(exported,File.ReadAllText(exported).Replace("RJAA","YSSY"));
    Check(files.Read(files.Current(file))?.Source == "MSFS PLN","ignore another flight");
    File.SetLastWriteTimeUtc(exported,stamp.AddSeconds(-5));
    Check(files.Current(file).Selected == file, "ignore older exports");

    var ip = IPAddress.Parse("192.168.0.20");
    using var p = Pairing.Load(ip, work.FullName);
    Check(p.Certificate.HasPrivateKey && p.Code.Length == 40, "TLS identity");
    Check(!p.Matches("") && !p.Matches("Bearer BAD") && p.Matches("Bearer " + p.Code[16..]), "bearer validation");
    using var again = Pairing.Load(ip, work.FullName);
    Check(again.Code == p.Code, "persistence");
    await SecureStream.Verify(p);
    Check(!Options.Private(IPAddress.Any) && !Options.Private(IPAddress.Parse("1.2.3.4")) && Options.Private(ip),
        "private network restriction");
}
finally
{
    // Only files created by this test in its own new temporary directory.
    foreach (var file in work.GetFiles()) file.Delete();
    work.Delete();
}

double[] vars = [22, 114, 35000, 35012, 34000, 268, 473, 498, .82, -1500, 68, 71, 70, 2.1, 1, 245, 32, -51, 1, 2];
var bytes = MemoryMarshal.AsBytes(vars.AsSpan());
var decoded = SimSession.Decode(bytes, false, frame.Aircraft, null);
Check(decoded is { Speed.VerticalFpm: -1500, Speed.Mach: .82, Environment.TemperatureC: -51, OnGround: true }, "SimVars");
Check(SimSession.Decode(bytes[..32], false, frame.Aircraft, null) == null, "short SimConnect packet");
var airbus = new Aircraft("A330-300 (RR)", "TEST");
double[] readings = [0,3,1796.719,0,1,1,75,0,0,1,10930,1,0,0,1,67.371,321.553,0,0,0,4,9,5,6,3,12,8000,
    0,0,0,0,0,0,0,0,34,44];
var instrumentBytes = MemoryMarshal.AsBytes(readings.AsSpan());
var managed = IniA330.Decode(airbus, instrumentBytes)!;
Check(managed is { Managed: true, SelectedDegrees: null, IlsMhz: 109.3, AutoTune: true }, "A330 ILS and dashed heading");
Check(IniA330.Decode(new("B737", ""),instrumentBytes) == null &&
      IniA330.Decode(airbus,instrumentBytes[..32]) == null &&
      IniA330.Decode(airbus,new byte[instrumentBytes.Length]) == null, "reject unrelated and empty avionics");
readings[4] = readings[5] = 0;
var selected = IniA330.Decode(airbus,instrumentBytes)!;
Check(selected is { Managed:false, SelectedDegrees:75 }, "A330 selected heading");
var reference = new FlightPlan("MSFS EFB · PLN","AAAA","BBBB",
    [new("AAAA",0,0),new("RW07C",0,.01),new("HH302",.04,.02),new("TEGUB",0,.1),
     new("FIX",0,.15),new("ALT",0,.2),new("A",0,.25),new("B",0,.3),new("IF",0,.4,Segment:"ILS 34L"),
     new("RW34L",0,.5),new("BBBB",0,.51)], DepartureRunway:"07C", ArrivalRunway:"34L", Sid:"SID", Approach:"ILS 34L");
var ground = frame with { OnGround=true, DemoLeg=null, Aircraft=airbus, Position=new(0,0,0,0,0), GpsNext="HH302", Avionics=managed };
Navigation? Estimate(Avionics? a) => reference.Next(ground with { Avionics = a },clock.GetUtcNow());
Check(Estimate(managed) is { Method:"DIR EST", Ident:"TEGUB", Index:3 }, "A330 DIR estimate uses downstream indices and distance");
Check(Estimate(selected) == null && Estimate(null) == null, "no false GPS leg on A330");
Check(Estimate(managed with { RestrictionDistanceNm=14 }) == null &&
      Estimate(managed with { PreviousPage=22 }) == null &&
      Estimate(managed with { RnavLast=100 }) == null, "reject divergent DIR or missing page evidence");
var normalDistance = ground.Position.Distance(reference.Waypoints[1]) +
    Enumerable.Range(1,4).Sum(i=>reference.Waypoints[i].Distance(reference.Waypoints[i+1]));
Check(Estimate(managed with { RnavFirst=7,RnavLast=8,RestrictionIndex=5,RestrictionDistanceNm=normalDistance,
    PreviousPage=22 }) is { Method:"FMGS EST", Ident:"RW07C" }, "A330 initial runway, same TO number");
Check((reference with {Unresolved=["FIX"]}).Next(ground,clock.GetUtcNow()) == null, "partial plan cannot infer direct");
readings[5]=double.NaN;
Check(IniA330.Decode(airbus,instrumentBytes)==null, "discard invalid avionics");

var tracked = new FlightState(new(),clock);
tracked.SetPlan(reference,true);
tracked.Publish(ground);
var newPage = ground with { Avionics=managed with { PreviousPage=4, McduPage=6 } };
tracked.Publish(newPage);
Check(tracked.Read().Telemetry?.Navigation?.Method == "DIR EST","keep validated DIR on page change");
tracked.Publish(newPage with { Avionics=newPage.Avionics! with { RestrictionDistanceNm=11 } });
Check(tracked.Read().Telemetry?.Navigation == null, "recheck distance even with DIR history");
tracked.Invalidate("menu",true);
tracked.Publish(newPage);
Check(tracked.Read().Telemetry?.Navigation == null,"discard DIR after leaving cockpit");
var revised = reference with { Star="STAR2", Sid="SID2", ArrivalRunway="16R", Approach="ILS 16R", ApproachTransition="ABC" };
tracked.SetPlan(revised,true);
Check(tracked.Read().Plan?.ProcedureChanges is ["SID SID → SID2","ARR 34L → 16R","STAR — → STAR2",
    "APP ILS 34L → ILS 16R","VIA — → ABC"], "detect changed procedures including transitions");
Check((revised with { Destination="TEST" }).ChangesFrom(reference).Length==0,"no delta across flights");
var tracker = new A330Tracker();
var time = clock.GetUtcNow();
tracker.Update(reference,ground,time);
Check(tracker.Update(reference,ground with { Avionics=managed with { ArrivalCourse=321.56 } },time) != null,
      "ignore small runway heading jitter");
var altered = ground with { Avionics=managed with { ArrivalCourse=142 } };
Check(tracker.Update(reference,altered,time)==null && !tracker.CheckProcedures,"suspend on course mismatch");
tracker.Update(reference,altered,time.AddSeconds(3));
Check(tracker.CheckProcedures,"persistent aircraft procedure mismatch");
tracker.Update(reference,ground,time.AddSeconds(4));
Check(!tracker.CheckProcedures,"cleared on return to baseline");

var linear = new FlightPlan("MSFS EFB · LIVE","AAAA","BBBB",
    [new("AAAA",0,0),new("ALPHA",0,.1),new("BRAVO",0,.2),new("BBBB",0,.3)]);
Sample Fly(double lon) => ground with { Position=new(0,lon,4000,4000,4000), OnGround=false,
    Attitude=ground.Attitude with { TrackTrue=90 }, Speed=ground.Speed with { GsKt=180 },
    Avionics=managed with { From=3, To=4, RnavLast=0, RestrictionIndex=0 } };
var track = new A330Tracker();
Navigation? Tick(Sample s) => track.Update(linear,s,time);
Check(Tick(Fly(.075)) is {Ident:"ALPHA", Method:"TRACK EST"},"acquire unique airborne leg");
Tick(Fly(.099));
Check(Tick(Fly(.102) with {Paused=true}) is {Ident:"ALPHA",EtaUtc:null},"no sequencing during pause");
Check(Tick(Fly(.102))?.Ident=="BRAVO","advance when receding toward next fix");
Check(Tick(Fly(.103))?.Ident=="BRAVO","no duplicate sequencing");
Check(Tick(Fly(.104) with {Avionics=selected})==null,"selected HDG suppresses tracking");
Check(Tick(Fly(.105) with {OnGround=true})==null,"do not acquire a track on ground");
var gapPlan = linear with { Waypoints=[..linear.Waypoints.Select(f=>f.Ident=="BRAVO"? f with {BreakBefore=true}:f)] };
track = new();
track.Update(gapPlan,Fly(.098),time);
Check(track.Update(gapPlan,Fly(.103),time)==null,"never step across a discontinuity");
var ambiguous = linear with { Waypoints=[..linear.Waypoints,new("BACK",0,0,true),new("REPEAT",0,.1)] };
Check(new A330Tracker().Update(ambiguous,Fly(.075),time)==null,"ambiguous track suppressed");

double[] radio = [109.3,127,1,1,1,1,0,1,0];
ApproachGuidance? Guidance() => ApproachGuidance.Decode(MemoryMarshal.AsBytes(radio.AsSpan()),109.3);
Check(Guidance() is {Localizer:"armed",Glideslope:"armed"},"LOC and GS armed");
radio[6]=1;
Check(Guidance() is {Localizer:"captured",Glideslope:"armed"},"independent lateral capture");
radio[8]=1;
Check(Guidance() is {Localizer:"captured",Glideslope:"captured"},"glide slope active");
radio[3]=0;
Check(Guidance() is {Localizer:"captured",Glideslope:"unknown"},"no GS without signal");
radio[1]=0;
Check(Guidance() is {Localizer:"unknown",Glideslope:"unknown"},"signal lost");
radio[0]=110.1;
Check(Guidance()==null,"reject mismatched receiver");
Check(IniA330.AirportCode(8672,7272)=="VHHH" && IniA330.AirportCode(8274,6565)=="RJAA" &&
    IniA330.AirportCode(0,0)==null && IniA330.AirportCode(8640,7272)==null,"decode aircraft airport pairs");
var observed = managed with { DepartureIcao="VHHH", ArrivalIcao="RJAA" };
Check(new A330Tracker().Update(reference,ground with {Avionics=observed},time)==null,"suppress estimates from foreign EFB");
Check(new A330Tracker().Update(reference,ground with {Avionics=managed with {TemporaryPlan=true}},time)==null,
      "ignore uninserted edits");
var routeState = new FlightState(new(),clock);
var link = new AvionicsLink(0, routeState, new Airports(new(Demo:true)));
var original = reference with { Origin="VHHH", Destination="RJAA" };
routeState.SetPlan(original,true);
routeState.Publish(ground with {Avionics=observed});
Check(routeState.Read().Report==null,"EFB never fills native-only route endpoint");
string? correlation = null;
bool Capture(byte[] bytes)
{
    using var doc = JsonDocument.Parse(bytes.AsMemory(0,bytes.Length-1));
    correlation = doc.RootElement.GetProperty("token").GetString();
    return true;
}
byte[] CommBusPacket(ReadOnlySpan<byte> payload, uint part=0, uint count=1)
{
    var packet = new byte[33+payload.Length];
    var words = MemoryMarshal.Cast<byte,uint>(packet.AsSpan(0,32));
    words[0]=(uint)packet.Length; words[2]=43; words[5]=part; words[6]=count; words[7]=CommBusMessage.EventId;
    payload.CopyTo(packet.AsSpan(32));
    return packet;
}
var response = new {origin="VHHH", destination="RJAA", dep="7C", arr="34L", cruise=35000,
    legs=new[]{new {ident="TEGUB",lat=22.4,lon=114.1},new {ident="CUST",lat=23.0,lon=114.8}}};
byte[] Reply(string? token,object data) => JsonSerializer.SerializeToUtf8Bytes(new {token,state="reply",route=data});
link.Tick(observed,true,100,Capture);
Check(correlation==null,"no request while JS paused");
link.Tick(observed,false,101,Capture);
Check(correlation?.Length==32,"issued independent route query");
link.Receive(CommBusPacket(Reply("stale",response)),observed,130);
Check(routeState.Read().Plan==original && link.Status=="waiting","ignore old reply");
void ReceiveRoute(long now)
{
    var bytes=Reply(correlation,response);
    link.Receive(CommBusPacket(bytes.AsSpan(0,60),0,2),observed,now);
    link.Receive(CommBusPacket(bytes.AsSpan(60),1,2),observed,now+1);
    link.Tick(observed,false,now+2,Capture);
}
ReceiveRoute(155);
Check(routeState.Read().Report is {Origin:"VHHH",Destination:"RJAA",Legs:[{Ident:"TEGUB"},{Ident:"CUST"}]},
    "native-only report retains original legs");
Check(routeState.Read().Plan is { Source:"MSFS AVIONICS", DepartureRunway:"07C", Cruise:"35000",
    ReportedLegs:["TEGUB","CUST"], Waypoints.Length:4 },"fragmented avionics reply takes priority");
long routeRevision=routeState.Read().Status.PlanRevision;
routeState.SetPlan(original with {Sid="EFBCHG"},true);
link.Tick(observed,false,7200,Capture);
ReceiveRoute(7250);
Check(routeState.Read().Status.PlanRevision==routeRevision,"EFB updates and duplicate replies do not reset aircraft route");
link.Tick(observed,false,14300,Capture);
link.Receive(CommBusPacket(Reply(correlation,response with {destination="ZBAA"})),observed,14310);
Check(link.Status=="mismatch" && routeState.Read().Plan?.Sid=="EFBCHG","reject wrong aircraft route and restore labelled EFB");
Check(routeState.Read().Report==null,"discard raw report on mismatch");
link.Reset();
link.Tick(observed,false,16000,Capture);
link.Receive(CommBusPacket(JsonSerializer.SerializeToUtf8Bytes(new {token=correlation,state="requested"})),observed,16100);
link.Tick(observed,false,22001,Capture);
Check(link.Status=="noReply","distinguish aircraft not answering from missing plugin");
link.Tick(observed,false,38000,Capture);
link.Tick(observed,false,44001,Capture);
Check(link.Status=="noPlugin","plugin timeout");
// A330-300 RR at VHHH, without an assigned destination. The last entry repeats PORPA's position.
var openRoute = new {origin="VHHH",destination="",legs=new[]{
    new {ident="HH852",kind="?",lat=22.343833409249783,lon=114.00021404027939},
    new {ident="PORPA",kind="?",lat=22.335861213505268,lon=114.02119427919388},
    new {ident="DISCONTI",kind="?",lat=22.335861213505268,lon=114.02119427919388}
}};
link.Reset();
link.Tick(managed,false,45000,Capture);
link.Receive(CommBusPacket(Reply(correlation,openRoute)),managed,45001);
link.Tick(managed,false,45002,Capture);
Check(link.Status=="received" && routeState.Read().Plan is {Origin:"VHHH", Destination:"", TrailingDiscontinuity:true,
    Waypoints:[{Ident:"VHHH"},{Ident:"HH852",BreakBefore:false},{Ident:"PORPA",BreakBefore:false}],
    ReportedLegs:["HH852","PORPA"],Unresolved.Length:0},"open-ended A330 route retains reported coordinates and gap");
Check(routeState.Read().Report is {Destination:"",TrailingDiscontinuity:true,Legs:[{Ident:"HH852"},{Ident:"PORPA"}]},
    "open-ended raw report never treats discontinuity as a waypoint");
var continued = AvionicsRoute.Decode(JsonSerializer.SerializeToElement(openRoute with {
    legs=[..openRoute.legs,new {ident="EXTRA",kind="?",lat=23d,lon=115d}]
}))!;
Check(new RouteFacilities(0).Build(continued,new(22,114),null) is {TrailingDiscontinuity:false,
    Waypoints:[_,_,_,{Ident:"EXTRA",BreakBefore:true}]},"preserve break when inserting after a discontinuity");
var withArrival=AvionicsRoute.Decode(JsonSerializer.SerializeToElement(openRoute with {destination="RJAA"}))!;
Check(new RouteFacilities(0).Build(withArrival,new(22,114),new(35,140)) is
    {TrailingDiscontinuity:false,Waypoints:[_,_,_,{Ident:"RJAA",BreakBefore:true}]},"do not connect airport across gap");
Check(AvionicsRoute.Decode(JsonSerializer.SerializeToElement(openRoute with {legs=[]}))==null,"ignore empty origin-only answers");
link.Reset();
link.Tick(observed,false,50000,Capture);
ReceiveRoute(50001);
link.Tick(observed,false,69000,Capture);
Check(routeState.Read().Plan?.Source==original.Source,"expired native plan cannot persist");
var details = AvionicsRoute.Decode(JsonSerializer.SerializeToElement(new {
    origin="VHHH", destination="RJAA",sid="ADLA1T",star="RUTASE",approach="ILS",runway="34L",via="ELGAR",
    legs=new[]{new {ident="TEGUB",kind="W",region="VH"},new {ident="PPOS",kind="?",region=""}}
}));
Check(details is { Procedures.Sid:"ADLA1T", Procedures.Star:"RUTASE", Procedures.ApproachTransition:"ELGAR",
    Procedures.ApproachRunway:"34L", Legs:[{Kind:'W',Region:"VH"},{Kind:'?'}] },"aircraft procedure and facility identifiers");
var assembler = new CommBusMessage();
Check(assembler.Append(CommBusPacket("late"u8,1,2))==null &&
      assembler.Append(CommBusPacket("lost"u8,0,3))==null &&
      assembler.Append(CommBusPacket("last"u8,2,3))==null,"discard out of order fragments");
if (args is ["--replay",var snapshotPath, ..])
{
    var saved = JsonSerializer.Deserialize<FlightPlan>(File.ReadAllText(snapshotPath), JsonSerializerOptions.Web)!;
    var replay = ground with {Position=new(22+18/60d+39.7344/3600,113+53/60d+53.5995/3600,0,0,0),
        Avionics=managed with { RnavFirst=45,RnavLast=46,RestrictionIndex=39,RestrictionDistanceNm=1733.288 } };
    Check(new A330Tracker().Update(saved,replay,time) is {Ident:"TEGUB",Method:"DIR EST",DistanceNm: >11.6 and <11.7},
          "recorded VHHH–RJAA DIR TO TEGUB");
    if (args.Length == 3)
    {
        var snapshot=File.ReadLines(args[2]).Where(line=>line.StartsWith("INI_") || line.StartsWith("FMGS_"))
            .Select(line=>line.Split('=',2)).Where(parts=>parts.Length==2)
            .ToDictionary(parts=>parts[0],parts=>parts[1]);
        var raw=IniA330.Variables.Select(name=>name=="AUTOPILOT HEADING LOCK DIR" ? 0d :
            double.Parse(snapshot[name],System.Globalization.CultureInfo.InvariantCulture)).ToArray();
        var actual=IniA330.Decode(airbus,MemoryMarshal.AsBytes(raw.AsSpan()));
        Check(actual is { DepartureIcao:"VHHH", ArrivalIcao:"RJAA", AlternateIcao:null,TemporaryPlan:false,
            HoldActive:false, TopOfDescentIndex:34,DecelerationIndex:44 },"recorded FMGS data without EFB");
        Check(new A330Tracker().Update(saved,replay with {Avionics=actual},time) is {Ident:"TEGUB",Method:"DIR EST"},
              "recorded post-DIR local variables");
    }
}
var fixture = new FlightState(new(), clock);
var session = new SimSession(0, fixture, new Airports(new()));
var packet = new byte[40 + bytes.Length];
bytes.CopyTo(packet.AsSpan(40));
var header = MemoryMarshal.Cast<byte, uint>(packet.AsSpan(0, 40));
header[3] = header[5] = 1;
header[9] = (uint)vars.Length;
var identityPacket = new byte[40 + 224];
var identityHeader = MemoryMarshal.Cast<byte, uint>(identityPacket.AsSpan(0, 40));
identityHeader[3] = identityHeader[5] = 2;
identityHeader[9] = 4;
"Test aircraft"u8.CopyTo(identityPacket.AsSpan(40));
" CPA "u8.CopyTo(identityPacket.AsSpan(40 + 128));
" 012A "u8.CopyTo(identityPacket.AsSpan(40 + 160));
session.Dispatch(8, identityPacket);
session.Dispatch(8, packet);
Check(fixture.Read().Telemetry == null, "no data in simulator menus");
void SimEvent(uint id, uint value) =>
    session.Dispatch(4, MemoryMarshal.AsBytes(new uint[] { 24, 0, 4, 0, id, value }.AsSpan()));
SimEvent(11, 1);
SimEvent(10, 4);
session.Dispatch(8, packet);
Check(fixture.Read().Telemetry is { Paused: true, Position.Lat: 22, Speed.GsKt: 498,
    Aircraft: { Title: "Test aircraft", Callsign: "CPA012A" } }, "packed frame, active pause and flight callsign");
var noFlightNumber = new SimSession(0, fixture, new Airports(new()));
identityPacket.AsSpan(40 + 160, 32).Clear();
noFlightNumber.Dispatch(8, identityPacket);
noFlightNumber.Dispatch(4, MemoryMarshal.AsBytes(new uint[] { 24, 0, 4, 0, 11, 1 }.AsSpan()));
noFlightNumber.Dispatch(8, packet);
Check(fixture.Read().Telemetry?.Aircraft.Callsign == "", "no callsign without a flight number");
var menuSession = new SimSession(0, fixture, new Airports(new()));
menuSession.Dispatch(4, MemoryMarshal.AsBytes(new uint[] { 24, 0, 4, 0, 11, 1 }.AsSpan()));
BitConverter.TryWriteBytes(packet.AsSpan(packet.Length-8), 32d);
menuSession.Dispatch(8, packet);
Check(fixture.Read() is { Telemetry: null, Status.State: "menu", Status.Connected: true }, "2024 world map despite Sim=1");
SimEvent(11, 0);
Check(fixture.Read() is { Telemetry: null, Status.State: "menu" }, "sim stop");
try { session.Dispatch(3, new byte[12]); Check(false, "quit must break poll"); }
catch (IOException) { Check(true, "quit triggers reconnect"); }
vars[6] = double.NaN;
Check(SimSession.Decode(bytes, false, frame.Aircraft, null) == null, "NaN dropped");

var layout = new LayoutBuilder("TEST");
void Facility(int kind, int index, Action<BinaryWriter> fill, int length)
{
    using var record = new MemoryStream(new byte[40 + length]);
    using var writer = new BinaryWriter(record);
    record.Position = 24;
    writer.Write(kind);
    writer.Write(1u);
    writer.Write(index);
    writer.Write(2);
    fill(writer);
    layout.Add(record.ToArray());
}
Facility(0, 0, w => { w.Write(22.0); w.Write(114.0); }, 80);
Facility(14, 0, w => { w.Write(0f); w.Write(0f); }, 8);
Facility(14, 1, w => { w.Write(1852f); w.Write(0f); }, 8);
Facility(15, 0, w => { w.Write(10f); w.Write(0f); w.Write(1); w.Write(30); w.Write(29); }, 20);
Facility(16, 0, w => { w.Write(1); w.Write(0); w.Write(1); w.Write(0); w.Write(20f); }, 20);
Facility(17, 0, w => w.Write((byte)'B'), 32);
Facility(3, 0, w => w.Write(121600000), 68);
var airport = layout.Build()!;
Check(airport.Frequencies.Single().Mhz == 121.6, "facility frequency");
var features = JsonSerializer.SerializeToElement(airport.Features, JsonSerializerOptions.Web);
Check(features[0].GetProperty("properties").GetProperty("name").GetString() == "S1R", "parking suffix");
var feature = features[1];
var coords = feature.GetProperty("geometry").GetProperty("coordinates");
Check(coords[0][0].GetDouble() == 114 && coords[1][0].GetDouble() > 114.017 &&
      feature.GetProperty("properties").GetProperty("name").GetString() == "B", "taxi index and GeoJSON order");
// A330 ZLXY-ZHCC reports NOPIN, WJC9X and NOP8V without either runway.
var procedures = new ProcedureData();
void ProcedureRecord(int id, int parent, int type, Action<BinaryWriter> payload)
{
    using var bytes = new MemoryStream();
    using var writer = new BinaryWriter(bytes);
    bytes.Position = 16;
    writer.Write(id);
    writer.Write(parent);
    bytes.Position = 40;
    payload(writer);
    procedures.Add(type, bytes.ToArray());
}
void ProcedureFix(int id, int parent, int type, string name, double lat) =>
    ProcedureRecord(id,parent,type,w => {
        w.Write(7);
        w.Write(Encoding.ASCII.GetBytes(name.PadRight(8)));
        w.Write(lat);
        w.Write(113.84);
    });
ProcedureRecord(830,2,10,w => w.Write(Encoding.ASCII.GetBytes("WJC9X   ")));
ProcedureRecord(831,830,12,w => { w.Write(23); w.Write(2); });
ProcedureFix(839,831,7,"WJC",35.78);
ProcedureRecord(1132,856,11,w => w.Write(Encoding.ASCII.GetBytes("NOP8V   ")));
ProcedureRecord(1133,1132,12,w => { w.Write(30); w.Write(1); });
ProcedureFix(1134,1133,7,"NOPIN",35.45);
ProcedureFix(1135,1133,7,"CC315",35.09);
var depRunway = procedures.UniqueRunway(10,"WJC9X");
var arrRunway = procedures.UniqueRunway(11,"NOP8V");
Check(depRunway == "23R" && procedures.Procedure(10,"WJC9X",depRunway,null)?.Single()?.Ident == "WJC",
    "recover single SID branch without a reported runway");
Check(arrRunway == "30L" && procedures.Procedure(11,"NOP8V",arrRunway,null)?.Last()?.Ident == "CC315",
    "recover single STAR branch without a reported runway");
ProcedureRecord(1141,1132,12,w => { w.Write(30); w.Write(2); });
Check(procedures.UniqueRunway(11,"NOP8V") == null && procedures.UniqueRunway(10,"NOP8V") == null,
    "never guess a parallel runway or cross procedure types");
ProcedureFix(1347,1335,8,"RW30L",34.51938);
ProcedureFix(1376,1348,8,"RW30L",34.51938);
Check(procedures.Threshold("30L")?.Ident == "RW30L", "shared runway threshold");
ProcedureFix(1400,1398,8,"RW30L",34.55);
Check(procedures.Threshold("30L") == null, "conflicting threshold coordinates");
Console.WriteLine($"{checks} checks passed");

sealed class ManualClock : TimeProvider
{
    long ticks;
    public override long GetTimestamp() => ticks;
    public void Advance(int seconds) => ticks += seconds * TimestampFrequency;
}
