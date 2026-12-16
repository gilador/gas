using System.Reflection;
using System.Text.Json.Nodes;

namespace Gas.Tests;

internal static class Fixtures
{
    public static string Directory { get; } = typeof(Fixtures).Assembly
        .GetCustomAttributes<AssemblyMetadataAttribute>()
        .Single(attribute => attribute.Key == "ProtocolFixtures")
        .Value!;

    public static string Read(string name) => File.ReadAllText(Path.Combine(Directory, name));

    public static string Line(string name) => JsonNode.Parse(Read(name))!.ToJsonString();

    public static IEnumerable<string> Outbound() => System.IO.Directory
        .GetFiles(Directory, "*.json")
        .Select(Path.GetFileName)
        .OfType<string>();

    public static IEnumerable<string> Inbound() => System.IO.Directory
        .GetFiles(Path.Combine(Directory, "inbound"), "*.json")
        .Select(path => Path.Combine("inbound", Path.GetFileName(path)));
}
