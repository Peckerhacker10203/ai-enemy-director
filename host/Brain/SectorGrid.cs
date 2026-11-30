using System.Buffers.Binary;
using System.IO.Compression;
using System.Text;
using System.Text.Json;

namespace EnemyDirector.Brain;

// A six-color palette conveys only cells supplied by the game's observer.
static class SectorGrid
{
    const string Symbols = "?.#TG!";
    public const string Legend = "? gray unknown, . cream observed open, # brown barrier, T yellow target, G blue own group, ! red observed threat; the text gives observed weapon classes and counts";
    static readonly byte[] Palette = [70,76,84, 222,220,203, 110,81,61, 246,199,68, 68,144,212, 212,77,69];
    public static string[] Read(JsonElement packet)
    {
        if (!packet.TryGetProperty("grid", out var grid) || grid.ValueKind != JsonValueKind.Array || grid.GetArrayLength() is 0 or > 16) return [];
        var rows = new List<string>();
        foreach (var item in grid.EnumerateArray())
        {
            if (item.ValueKind != JsonValueKind.String) return [];
            string row = item.GetString()!;
            if (row.Length is 0 or > 16 || (rows.Count != 0 && row.Length != rows[0].Length) || row.Any(c => !Symbols.Contains(c))) return [];
            rows.Add(row);
        }
        return rows.ToArray();
    }
    public static string DataUrl(string[] rows)
    {
        const int scale = 6;
        using var png = new MemoryStream();
        png.Write([137,80,78,71,13,10,26,10]);
        byte[] header = new byte[13];
        BinaryPrimitives.WriteInt32BigEndian(header, rows[0].Length * scale);
        BinaryPrimitives.WriteInt32BigEndian(header.AsSpan(4), rows.Length * scale);
        header[8] = 8;
        header[9] = 3; // indexed color
        WriteChunk(png, "IHDR", header);
        WriteChunk(png, "PLTE", Palette);
        using var compressed = new MemoryStream();
        using (var z = new ZLibStream(compressed, CompressionLevel.Fastest, leaveOpen:true))
        {
            foreach (string row in rows)
            {
                byte[] scan = new byte[row.Length * scale + 1]; // first byte is PNG filter type 0
                for (int x = 0; x < row.Length; x++)
                    Array.Fill(scan, (byte)Symbols.IndexOf(row[x]), 1 + x * scale, scale);
                for (int y = 0; y < scale; y++) z.Write(scan);
            }
        }
        WriteChunk(png, "IDAT", compressed.ToArray());
        WriteChunk(png, "IEND", []);
        return "data:image/png;base64," + Convert.ToBase64String(png.ToArray());
    }
    static void WriteChunk(Stream stream, string name, byte[] data)
    {
        Span<byte> word = stackalloc byte[4];
        BinaryPrimitives.WriteInt32BigEndian(word, data.Length);
        stream.Write(word);
        byte[] type = Encoding.ASCII.GetBytes(name);
        stream.Write(type);
        stream.Write(data);
        uint crc = uint.MaxValue;
        foreach (byte b in type.Concat(data))
        {
            crc ^= b;
            for (int bit = 0; bit < 8; bit++)
                crc = (crc >> 1) ^ ((crc & 1) != 0 ? 0xEDB88320u : 0u);
        }
        BinaryPrimitives.WriteUInt32BigEndian(word, ~crc);
        stream.Write(word);
    }
}
