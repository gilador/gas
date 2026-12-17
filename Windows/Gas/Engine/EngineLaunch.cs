namespace Gas.Engine;

public sealed record EngineLaunch(string ExecutablePath, IReadOnlyList<string> Arguments)
{
    public const string ExecutableName = "gas-engine.exe";

    public static EngineLaunch Resolve(string appDirectory, string appVersion, Func<string, string?> environment)
    {
        var overridePath = environment("GAS_ENGINE_PATH");
        var path = string.IsNullOrWhiteSpace(overridePath)
            ? Path.Combine(appDirectory, ExecutableName)
            : overridePath;
        var arguments = new List<string> { "--app-version", appVersion };
        var stateDir = environment("GAS_STATE_DIR");
        if (!string.IsNullOrWhiteSpace(stateDir))
        {
            arguments.Add("--state-dir");
            arguments.Add(stateDir);
        }
        return new EngineLaunch(path, arguments);
    }
}
