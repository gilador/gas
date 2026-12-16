namespace Gas.Core;

public static class UiLog
{
    public static void Write(string line)
    {
        System.Diagnostics.Debug.WriteLine($"gas: {line}");
        var path = Environment.GetEnvironmentVariable("GAS_UI_LOG");
        if (string.IsNullOrWhiteSpace(path)) return;
        try
        {
            File.AppendAllText(path, $"{DateTimeOffset.UtcNow:O} {line}\n");
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
