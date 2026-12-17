using Gas.Login;

namespace Gas.Tests;

public class LaunchAtLoginTests
{
    private const string Exe = @"C:\Users\someone\AppData\Local\Programs\gas\Gas.exe";

    private sealed class FakeStore : ILoginItemStore
    {
        public string? Value;
        public int Writes;
        public int Removes;

        public string? Read() => Value;

        public void Write(string command)
        {
            Value = command;
            Writes++;
        }

        public void Remove()
        {
            Value = null;
            Removes++;
        }
    }

    [Fact]
    public void OnByDefaultAndTurnedOffStaysOff()
    {
        Assert.True(LaunchAtLogin.Enabled(null));
        Assert.True(LaunchAtLogin.Enabled(new Dictionary<string, System.Text.Json.JsonElement>()));
        var off = new Dictionary<string, System.Text.Json.JsonElement> { ["launchAtLogin"] = System.Text.Json.JsonSerializer.SerializeToElement(false) };
        Assert.False(LaunchAtLogin.Enabled(off));
        var engine = (Gas.Protocol.StateMessage)Gas.Protocol.MessageDecoder.TryDecode(Fixtures.Line("state-healthy.json"))!;
        Assert.True(LaunchAtLogin.Enabled(engine.Settings));
    }

    [Fact]
    public void OnAndMissingWritesTheQuotedPath()
    {
        var store = new FakeStore();
        Assert.Equal(LoginItemChange.Write, LaunchAtLogin.Apply(true, Exe, store));
        Assert.Equal($"\"{Exe}\"", store.Value);
    }

    [Fact]
    public void OnAndWrongIsRewritten()
    {
        var store = new FakeStore { Value = @"""C:\old\Gas.exe""" };
        Assert.Equal(LoginItemChange.Write, LaunchAtLogin.Apply(true, Exe, store));
        Assert.Equal($"\"{Exe}\"", store.Value);
    }

    [Fact]
    public void OnAndRightIsLeftAlone()
    {
        var store = new FakeStore { Value = $"\"{Exe}\"" };
        Assert.Equal(LoginItemChange.None, LaunchAtLogin.Apply(true, Exe, store));
        Assert.Equal(0, store.Writes);
    }

    [Fact]
    public void OffAndPresentIsRemoved()
    {
        var store = new FakeStore { Value = $"\"{Exe}\"" };
        Assert.Equal(LoginItemChange.Remove, LaunchAtLogin.Apply(false, Exe, store));
        Assert.Null(store.Value);
    }

    [Fact]
    public void OffAndMissingDoesNothing()
    {
        var store = new FakeStore();
        Assert.Equal(LoginItemChange.None, LaunchAtLogin.Apply(false, Exe, store));
        Assert.Equal(0, store.Writes + store.Removes);
    }

    [Fact]
    public void DevAndTestRunsNeverTouchTheRegistry()
    {
        string? None(string _) => null;
        string? StateDir(string name) => name == "GAS_STATE_DIR" ? @"C:\gas-build\tmp\x" : null;
        string? Demo(string name) => name == "GAS_DEBUG_DEMO" ? "1" : null;

        Assert.True(LaunchAtLogin.UsesRealRegistry(None, debugBuild: false));
        Assert.False(LaunchAtLogin.UsesRealRegistry(StateDir, debugBuild: false));
        Assert.False(LaunchAtLogin.UsesRealRegistry(Demo, debugBuild: false));
        Assert.False(LaunchAtLogin.UsesRealRegistry(None, debugBuild: true));
        Assert.IsType<DryRunLoginItemStore>(LaunchAtLogin.CreateStore(StateDir, debugBuild: false, _ => { }));
        Assert.IsType<RegistryLoginItemStore>(LaunchAtLogin.CreateStore(None, debugBuild: false, _ => { }));
    }

    [Fact]
    public void TheDryRunOnlyLogs()
    {
        var log = new List<string>();
        var store = new DryRunLoginItemStore(log.Add);
        LaunchAtLogin.Apply(true, Exe, store);
        LaunchAtLogin.Apply(false, Exe, store);
        Assert.Equal(2, log.Count);
        Assert.Contains("would set", log[0]);
        Assert.Contains("would remove", log[1]);
    }
}
