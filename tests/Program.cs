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
double[] readings = [0,3,1796.719,0,1,1,75,0,0,1,10930,1,0,0,1,67.371,321.553,0,0,0,4,9,5,6,3,12,8000];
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
var transcription = Path.GetTempFileName();
try
{
    var reader = new McduReader(transcription);
    Thread.Sleep(25);
    File.WriteAllText(transcription,"@MAP VHHH TEGUB ? ELGAR RJAA");
    Check(reader.Read() is ["VHHH","TEGUB","?","ELGAR","RJAA"] && reader.Map,"independent F-PLN identifiers");
    reader.Reset();
    Check(reader.Read()==null,"no prior flight transcription");
    reader.Reset();
    File.WriteAllText(transcription,"TEGUB <script>");
    Check(reader.Read()==null,"reject non-ident text");
}
finally { File.Delete(transcription); }

var mcduData = McduReader.Route(["VHHH","TEGUB","?","ELGAR","RJAA"])!;
Check(mcduData.Legs.Select(l=>l.Kind).SequenceEqual("AW?WA") && McduReader.Route(["VHHH","TEGUB"])==null,
    "MCDU route needs airports and explicit gaps");
var located = mcduData with { Legs=mcduData.Legs.Select((l,i)=>l.Kind=='?' ? l : l with { Location=new(22+i,114+i) }).ToArray() };
var ocrPlan = new RouteFacilities(0).Build(located,null,null);
Check(ocrPlan.Waypoints is [{Ident:"VHHH"},{Ident:"TEGUB"},{Ident:"ELGAR",BreakBefore:true},{Ident:"RJAA"}],
      "never connect across unknown OCR rows");
var independent = new FlightState(new(),clock);
independent.SetMcduPlan(ocrPlan);
Check(independent.Read().Plan == ocrPlan,"show independent route without EFB");
independent.SetPlan(reference,true);
Check(independent.Read().Plan == reference,"never replace complete EFB plan with OCR");
independent.SetPlan(ocrPlan with {EndpointsOnly=true, Source="MSFS PLN"},true);
Check(independent.Read().Plan == ocrPlan,"matching airport-only plan accepts MCDU route");
independent.Invalidate("disconnected");
Check(independent.Read().Plan == null,"clear MCDU plan on disconnect");

if (args is ["--replay",var snapshotPath])
{
    var saved = JsonSerializer.Deserialize<FlightPlan>(File.ReadAllText(snapshotPath), JsonSerializerOptions.Web)!;
    var replay = ground with {Position=new(22+18/60d+39.7344/3600,113+53/60d+53.5995/3600,0,0,0),
        Avionics=managed with { RnavFirst=45,RnavLast=46,RestrictionIndex=39,RestrictionDistanceNm=1733.288 } };
    Check(new A330Tracker().Update(saved,replay,time) is {Ident:"TEGUB",Method:"DIR EST",DistanceNm: >11.6 and <11.7},
          "recorded VHHH–RJAA DIR TO TEGUB");
}
var fixture = new FlightState(new(), clock);
var session = new SimSession(0, fixture, new Airports(new()));
var packet = new byte[40 + bytes.Length];
bytes.CopyTo(packet.AsSpan(40));
var header = MemoryMarshal.Cast<byte, uint>(packet.AsSpan(0, 40));
header[3] = header[5] = 1;
header[9] = (uint)vars.Length;
session.Dispatch(8, packet);
Check(fixture.Read().Telemetry == null, "no data in simulator menus");
void SimEvent(uint id, uint value) =>
    session.Dispatch(4, MemoryMarshal.AsBytes(new uint[] { 24, 0, 4, 0, id, value }.AsSpan()));
SimEvent(11, 1);
SimEvent(10, 4);
session.Dispatch(8, packet);
Check(fixture.Read().Telemetry is { Paused: true, Position.Lat: 22, Speed.GsKt: 498 }, "packed frame and active pause");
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
Console.WriteLine($"{checks} checks passed");

sealed class ManualClock : TimeProvider
{
    long ticks;
    public override long GetTimestamp() => ticks;
    public void Advance(int seconds) => ticks += seconds * TimestampFrequency;
}
