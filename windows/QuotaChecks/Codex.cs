using System.Diagnostics;
using System.Text.Json;
using NotchBase.AIQuota;

internal static partial class Program
{
    private static ProcessStartInfo Cli(string line)
    {
        var start = new ProcessStartInfo(Environment.ProcessPath!);
        if (Path.GetFileNameWithoutExtension(start.FileName) == "dotnet")
            start.ArgumentList.Add(typeof(Program).Assembly.Location);
        start.ArgumentList.Add("--fixture");
        start.Environment["NOTCHBASE_SYNTHETIC_REPLY"] = line;
        return start;
    }

    private static async Task ServeCodex()
    {
        static void Expect(string method, int? id)
        {
            using var message = JsonDocument.Parse(Console.ReadLine()!);
            var root = message.RootElement;
            Check(root.GetProperty("method").GetString() == method &&
                  (id != null ? root.GetProperty("id").GetInt32() == id : !root.TryGetProperty("id", out _)),
                  "The local client accepts the read-only handshake");
        }
        Expect("initialize", 1);
        Console.WriteLine("""{"id":1,"result":{"userAgent":"test"}}""");
        Expect("initialized", null);
        Expect("account/rateLimits/read", 2);
        Console.WriteLine("""{"method":"account/rateLimits/updated","params":{}}""");
        Console.WriteLine("""{"id":7,"result":{}}""");
        var payload = Environment.GetEnvironmentVariable("NOTCHBASE_SYNTHETIC_REPLY");
        if (payload == "wait") await Task.Delay(TimeSpan.FromSeconds(5));
        if (payload == "oversized")
            payload = new string(' ', 270000) + """{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":10}}}}""";
        Console.WriteLine(payload);
    }
}
