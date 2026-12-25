using System.Security.Cryptography;
using NotchBase.AIQuota;

internal static partial class Program
{
    private sealed class Deferred : HttpMessageHandler
    {
        public TaskCompletionSource<HttpResponseMessage> Pending = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public CancellationToken Cancellation;
        public int Count;

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Count++;
            Cancellation = token;
            return Pending.Task;
        }
    }

    private sealed class Host : IQuotaVault
    {
        public DateTimeOffset Now = new(2026, 10, 10, 12, 0, 0, TimeSpan.Zero);
        public Dictionary<string, string> Data = new();
        private readonly Dictionary<(string Cipher, string Target), string> secrets = new();
        public string Seal(string key, string target)
        {
            string id = Guid.NewGuid().ToString("N");
            secrets[(id, target)] = key;
            return id;
        }

        public string Open(string cipher, string target) =>
            secrets.TryGetValue((cipher, target), out var key) ? key : throw new CryptographicException();

        public QuotaSession Connect(HttpMessageHandler handler) =>
            new(key => Data.GetValueOrDefault(key), Write, this, () => new QuotaClient(handler), () => Now);

        private bool Write(string key, string? value)
        {
            if (value == null) Data.Remove(key);
            else Data[key] = value;
            return true;
        }
    }
}
