using Gas.Core;
using Gas.Engine;
using Gas.Protocol;

namespace Gas.Tests;

public class EngineClientTests
{
    private static EngineClient Client(List<EngineMessage> received)
    {
        var client = new EngineClient(new EngineLaunch(@"C:\nowhere\gas-engine.exe", []), action => action());
        client.MessageReceived += received.Add;
        return client;
    }

    [Fact]
    public void MalformedLinesDoNotThrowOrArrive()
    {
        var received = new List<EngineMessage>();
        var client = Client(received);
        client.HandleLine(Fixtures.Line("hello.json"));
        foreach (var line in new[] { "garbage", "{", "{\"type\":\"state\",\"providers\":5}", "", null, "\u0000\u0001" })
        {
            var error = Record.Exception(() => client.HandleLine(line));
            Assert.Null(error);
        }
        Assert.Single(received);
        client.HandleLine(Fixtures.Line("state-healthy.json"));
        Assert.IsType<StateMessage>(received[^1]);
    }

    [Fact]
    public void MessagesBeforeHelloAreIgnored()
    {
        var received = new List<EngineMessage>();
        var client = Client(received);
        client.HandleLine(Fixtures.Line("state-healthy.json"));
        Assert.Empty(received);
        client.HandleLine(Fixtures.Line("hello.json"));
        Assert.Equal(EngineStatusKind.Running, client.Status.Kind);
        client.HandleLine(Fixtures.Line("notify.json"));
        Assert.IsType<NotifyMessage>(received[^1]);
    }

    [Fact]
    public void AnotherProtocolVersionIsRefused()
    {
        var received = new List<EngineMessage>();
        var client = Client(received);
        client.HandleLine("""{"type":"hello","protocol":2,"engineVersion":"9","platform":"windows"}""");
        Assert.Equal(EngineStatusKind.Incompatible, client.Status.Kind);
        client.HandleLine(Fixtures.Line("state-healthy.json"));
        Assert.DoesNotContain(received, message => message is StateMessage);
        Assert.False(client.Send(new RefreshCommand()));
    }

    [Fact]
    public void MissingEngineIsReported()
    {
        var client = Client([]);
        client.Start();
        Assert.Equal(EngineStatusKind.Missing, client.Status.Kind);
        client.Stop(TimeSpan.Zero);
    }

    [Fact]
    public void SessionKeepsTheLastStateAndMarksItStale()
    {
        var now = DateTimeOffset.Parse("2026-12-16T12:00:00Z");
        var client = Client([]);
        var session = new GasSession(client, () => now);
        client.HandleLine(Fixtures.Line("hello.json"));
        client.HandleLine(Fixtures.Line("state-healthy.json"));
        Assert.NotNull(session.State);
        Assert.False(session.IsStale(now));
        Assert.True(session.IsStale(now + GasSession.SilentEngineLimit + TimeSpan.FromSeconds(1)));
        client.HandleLine("""{"type":"hello","protocol":2}""");
        Assert.NotNull(session.State);
        Assert.True(session.IsStale(now));
    }

    [Fact]
    public void LaunchUsesTheAppFolderUnlessOverridden()
    {
        var env = new Dictionary<string, string?>();
        var launch = EngineLaunch.Resolve(@"C:\Program Files\gas", "1.0.37", name => env.GetValueOrDefault(name));
        Assert.Equal(@"C:\Program Files\gas\gas-engine.exe", launch.ExecutablePath);
        Assert.Equal(["--app-version", "1.0.37"], launch.Arguments);

        env["GAS_ENGINE_PATH"] = @"C:\dev\gas-engine.exe";
        env["GAS_STATE_DIR"] = @"C:\tmp\state dir";
        launch = EngineLaunch.Resolve(@"C:\Program Files\gas", "1.0.37", name => env.GetValueOrDefault(name));
        Assert.Equal(@"C:\dev\gas-engine.exe", launch.ExecutablePath);
        Assert.Equal(["--app-version", "1.0.37", "--state-dir", @"C:\tmp\state dir"], launch.Arguments);
    }
}

public class RestartBackoffTests
{
    [Fact]
    public void WaitGrowsToAMinute()
    {
        var backoff = new RestartBackoff();
        var quick = TimeSpan.FromSeconds(3);
        var waits = Enumerable.Range(0, 7).Select(_ => backoff.NextDelay(quick).TotalSeconds).ToList();
        Assert.Equal([1, 2, 5, 15, 60, 60, 60], waits);
    }

    [Fact]
    public void AHealthyMinuteResetsTheWait()
    {
        var backoff = new RestartBackoff();
        backoff.NextDelay(TimeSpan.Zero);
        backoff.NextDelay(TimeSpan.Zero);
        Assert.Equal(TimeSpan.FromSeconds(5), backoff.NextDelay(TimeSpan.FromSeconds(59)));
        Assert.Equal(TimeSpan.FromSeconds(1), backoff.NextDelay(RestartBackoff.HealthyRun));
        Assert.Equal(TimeSpan.FromSeconds(2), backoff.NextDelay(TimeSpan.Zero));
    }
}
