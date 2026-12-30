using System.Text.Json;
using static AeroEFB.FlightPlans;

namespace AeroEFB;

// MSFS FlightPlanRoute is a route interchange format. It does not describe all FMGS legs.
static class AvionicsRoute
{
    public const string Source = "MSFS AVIONICS";

    static string? Field(JsonElement e, string name, int limit = 16)
    {
        if (!e.TryGetProperty(name, out var field) || field.ValueKind == JsonValueKind.Null) return null;
        var value = field.GetString()?.Trim().ToUpperInvariant();
        if (string.IsNullOrEmpty(value)) return null;
        if (value.Length > limit || value.Any(char.IsControl)) throw new InvalidDataException("Invalid route field");
        return value;
    }

    static string? Runway(string? value)
    {
        if (value == null) return null;
        var suffix = "LRCWAB".Contains(value[^1]) ? value[^1].ToString() : "";
        var number = value[..(value.Length - suffix.Length)];
        if (number.Length is < 1 or > 2 || !number.All(char.IsAsciiDigit) ||
            !int.TryParse(number,out int n) || n is < 1 or > 36)
            throw new InvalidDataException("Invalid runway");
        return $"{n:00}{suffix}";
    }

    public static PlnData? Decode(JsonElement route)
    {
        string? origin = Field(route,"origin",4);
        if (origin == null) return null;
        string destination = Field(route,"destination",4) ?? "";
        if (origin.Length != 4 || destination.Length is not (0 or 4) ||
            !origin.All(char.IsAsciiLetterOrDigit) || !destination.All(char.IsAsciiLetterOrDigit))
            throw new InvalidDataException("Invalid airport pair");
        if (!route.TryGetProperty("legs",out var legs) || legs.GetArrayLength() > 998)
            throw new InvalidDataException("Invalid enroute count");

        List<Leg> result = [];
        bool gap = false;
        foreach (var item in legs.EnumerateArray())
        {
            string ident = Field(item,"ident",64) ?? "?";
            // iniBuilds emits a pseudo-fix at the preceding fix's coordinates.
            if (ident is "DISCONTI" or "DISCONTINUITY")
            {
                gap = true;
                continue;
            }
            string? type = Field(item,"kind",1);
            char kind = type is "W" or "A" or "V" or "N" ? type[0] : '?';
            Point? location = null;
            if (item.TryGetProperty("lat",out var latitude) && latitude.ValueKind == JsonValueKind.Number &&
                item.TryGetProperty("lon",out var longitude) && longitude.ValueKind == JsonValueKind.Number)
            {
                location = new(latitude.GetDouble(),longitude.GetDouble());
                if (!location.Valid) throw new InvalidDataException("Invalid fix position");
            }
            result.Add(new(ident,kind,Field(item,"region",2) ?? "",location,Field(item,"via"),gap));
            gap = false;
        }
        if (destination.Length == 0 && result.Count == 0 && Field(route,"sid") == null) return null;
        string? cruise = route.TryGetProperty("cruise",out var alt) && alt.ValueKind == JsonValueKind.Number &&
            alt.TryGetInt32(out int feet) && feet is > 0 and < 100000 ? feet.ToString() : null;
        string? app = Field(route,"approach") switch {
            "LOC" => "LOCALIZER", "BLOC" => "LOCALIZER_BACK_COURSE", var name => name
        };
        var runway = Runway(Field(route,"runway"));
        return new(origin,destination,[],cruise,gap,Runway(Field(route,"dep")),Runway(Field(route,"arr")) ?? runway)
        {
            Source = Source, Legs = [..result],
            Procedures = new(Field(route,"sid"),Field(route,"sidTransition"),Field(route,"star"),
                Field(route,"starTransition"),app,runway,Field(route,"via"),Field(route,"suffix",1))
        };
    }
}

// SDK 1.8.3: SIMCONNECT_RECV_LIST_TEMPLATE + uEventID + a variable-size UTF-8 string.
// Accumulate bytes, not decoded strings, because a fragment may split a UTF-8 sequence.
sealed class CommBusMessage
{
    public const uint EventId = 14;
    readonly MemoryStream buffer = new();
    uint next, total;

    public byte[]? Append(ReadOnlySpan<byte> data)
    {
        if (data.Length <= 32 || BitConverter.ToUInt32(data[28..]) != EventId) return null;
        uint index = BitConverter.ToUInt32(data[20..]), count = BitConverter.ToUInt32(data[24..]);
        if (index == 0)
        {
            next = 0;
            total = count;
            buffer.SetLength(0);
        }
        var fragment = data[32..];
        int end = fragment.IndexOf((byte)0);
        if (end >= 0) fragment = fragment[..end];
        if (count is 0 or > 1024 || count != total || index != next || buffer.Length + fragment.Length > 524288)
        {
            total = 0;
            return null;
        }
        buffer.Write(fragment);
        if (++next != count) return null;
        total = 0;
        return buffer.ToArray();
    }
}
