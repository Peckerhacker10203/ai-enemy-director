using System.Net;
using System.Net.Http.Headers;
using System.Security.Cryptography;

namespace EnemyDirector.Setup;

public sealed class ArtifactCache(string directory, HttpClient client, TimeSpan? bodyIdleTimeout = null)
{
    public static async Task<string> HashAsync(string path, CancellationToken token)
    {
        await using var stream = File.OpenRead(path);
        return Convert.ToHexStringLower(await SHA256.HashDataAsync(stream, token));
    }

    public static async Task<bool> ValidAsync(string path, Asset asset, CancellationToken token) =>
        File.Exists(path) && new FileInfo(path).Length == asset.Size && await HashAsync(path, token) == asset.Sha256;

    // installed are places where the installation itself may still have the file. It is linked from there.
    public async Task<string> EnsureAsync(Asset asset, string? import, bool offline, IProgress<string>? progress, CancellationToken token,
        IEnumerable<string>? installed = null)
    {
        Directory.CreateDirectory(directory);
        var final = Path.Combine(directory, asset.Sha256);
        var part = final + ".part";
        var tagPath = part + ".etag";
        if (await ValidAsync(final, asset, token)) return final;
        foreach (var kept in installed ?? [])
        {
            if (!await ValidAsync(kept, asset, token)) continue;
            File.Delete(final);
            if (!NativeFiles.TryLink(final, kept)) File.Copy(kept, final);
            return final;
        }
        if (import != null)
        {
            var provided = Path.Combine(import, asset.Name);
            if (await ValidAsync(provided, asset, token))
            {
                progress?.Report("Importing local file " + asset.Name);
                File.Delete(final + ".import");
                File.Copy(provided, final + ".import");
                if (!await ValidAsync(final + ".import", asset, token))
                    throw new IOException("The source file changed during import.");
                File.Move(final + ".import", final, true);
                return final;
            }
        }
        for (int attempt = 0; attempt < 3; attempt++)
        {
            if (await ValidAsync(part, asset, token))
            {
                File.Move(part, final, true);
                File.Delete(tagPath);
                return final;
            }
            if (offline) throw new IOException("Offline mode needs a verified copy of " + asset.Name);
            long offset = File.Exists(part) ? new FileInfo(part).Length : 0;
            var saved = File.Exists(tagPath) ? await File.ReadAllTextAsync(tagPath, token) : null;
            bool resume = offset > 0 && offset < asset.Size && EntityTagHeaderValue.TryParse(saved, out var etag) && !etag.IsWeak;
            using var req = new HttpRequestMessage(HttpMethod.Get, asset.Url);
            if (resume)
            {
                req.Headers.Range = new RangeHeaderValue(offset, null);
                req.Headers.IfRange = new RangeConditionHeaderValue(EntityTagHeaderValue.Parse(saved!));
            }
            using var res = await client.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, token);
            var returned = res.Headers.ETag;
            bool append = res.StatusCode == HttpStatusCode.PartialContent;
            var range = res.Content.Headers.ContentRange;
            if (res.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable || (append &&
                (!resume || returned?.ToString() != saved || range?.Unit != "bytes" || range.From != offset ||
                 range.Length != asset.Size || range.To != asset.Size - 1)))
            {
                File.Delete(part);
                File.Delete(tagPath);
                continue;
            }
            if (!append && res.StatusCode != HttpStatusCode.OK)
                throw new HttpRequestException($"HTTP {(int)res.StatusCode} while downloading {asset.Name}");
            var start = append ? offset : 0;
            if (res.Content.Headers.ContentLength is long length && length != asset.Size - start)
                throw new InvalidDataException("Unexpected transfer length for " + asset.Name);

            // Truncate old bytes before persisting a different validator, including after an interruption.
            await using (var output = new FileStream(part, append ? FileMode.Append : FileMode.Create, FileAccess.Write, FileShare.None))
            {
                File.Delete(tagPath);
                if (returned is { IsWeak:false }) await File.WriteAllTextAsync(tagPath, returned.ToString(), token);
                await using var input = await res.Content.ReadAsStreamAsync(token);
                var buffer = new byte[128 * 1024];
                long received = start, nextNotice = start;
                using var readDeadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                while (true)
                {
                    int read;
                    readDeadline.CancelAfter(bodyIdleTimeout ?? TimeSpan.FromSeconds(45));
                    try { read = await input.ReadAsync(buffer, readDeadline.Token); }
                    catch (OperationCanceledException) when (!token.IsCancellationRequested && readDeadline.IsCancellationRequested)
                    { throw new TimeoutException("Download stalled for " + asset.Name + ". Run setup again to resume."); }
                    finally { readDeadline.CancelAfter(Timeout.InfiniteTimeSpan); }
                    if (read == 0) break;
                    received += read;
                    if (received > asset.Size) throw new InvalidDataException("Download exceeded the expected package size.");
                    await output.WriteAsync(buffer.AsMemory(0, read), token);
                    if (received >= nextNotice)
                    {
                        progress?.Report($"{asset.Name}   {100 * received / asset.Size} %");
                        nextNotice = received + 16L * 1024 * 1024;
                    }
                }
                if (received != asset.Size) throw new EndOfStreamException("Transfer interrupted for " + asset.Name);
                output.Flush(true);
            }
            if (!await ValidAsync(part, asset, token))
            {
                File.Delete(part); File.Delete(tagPath);
                throw new InvalidDataException("SHA-256 mismatch for " + asset.Name);
            }
            File.Move(part, final, true); File.Delete(tagPath);
            return final;
        }
        throw new IOException("The server returned inconsistent data for " + asset.Name);
    }
}
