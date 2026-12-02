using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text.Json;
using CabyCore.Models;

namespace CabyCore.Persistence;

public interface ISecretStore
{
    string? GetKey(Guid profileId);
    void SetKey(Guid profileId, string? key);
}

public sealed partial class SecretStore : ISecretStore
{
    private const uint UiForbidden = 0x1;
    private readonly object gate = new();
    private readonly string path;

    public SecretStore(string? directory = null)
    {
        directory = Path.GetFullPath(directory ?? DataStore.ApplicationDirectory());
        Directory.CreateDirectory(directory);
        path = Path.Combine(directory, OperatingSystem.IsWindows() ? "secrets.dpapi" : "secrets.json");
    }

    public string? GetKey(Guid profileId)
    {
        lock (gate)
            return Load().GetValueOrDefault(profileId.ToString("D"));
    }

    public void SetKey(Guid profileId, string? key)
    {
        lock (gate)
        {
            var keys = Load();
            var id = profileId.ToString("D");
            if (key is null)
            {
                if (!keys.Remove(id))
                    return;
            }
            else
            {
                keys[id] = key;
            }

            var json = JsonSerializer.SerializeToUtf8Bytes(keys, CabyJsonContext.Default.StringDictionary);
            try
            {
                if (OperatingSystem.IsWindows())
                    DataStore.WriteAtomic(path, Transform(json, protect: true));
                else
                    DataStore.WriteAtomic(path, json, privateFile: true);
            }
            finally
            {
                Array.Clear(json);
            }
        }
    }

    private Dictionary<string, string> Load()
    {
        byte[] bytes;
        try
        {
            bytes = File.ReadAllBytes(path);
        }
        catch (FileNotFoundException)
        {
            return new();
        }

        var json = OperatingSystem.IsWindows() ? Transform(bytes, protect: false) : bytes;
        try
        {
            return JsonSerializer.Deserialize(json, CabyJsonContext.Default.StringDictionary)
                ?? throw new DataStoreException("凭据文件格式无效。");
        }
        catch (JsonException)
        {
            throw new DataStoreException("凭据文件格式无效。");
        }
        finally
        {
            Array.Clear(json);
        }
    }

    private static unsafe byte[] Transform(byte[] bytes, bool protect)
    {
        fixed (byte* data = bytes)
        {
            var input = new DataBlob { Size = (uint)bytes.Length, Data = data };
            var succeeded = protect
                ? CryptProtectData(in input, 0, 0, 0, 0, UiForbidden, out var output)
                : CryptUnprotectData(in input, 0, 0, 0, 0, UiForbidden, out output);
            if (succeeded == 0)
                throw new DataStoreException("Windows DPAPI 无法处理凭据。", new Win32Exception(Marshal.GetLastPInvokeError()));

            var result = new Span<byte>(output.Data, checked((int)output.Size));
            try
            {
                return result.ToArray();
            }
            finally
            {
                if (!protect)
                    result.Clear();
                LocalFree((nint)output.Data);
            }
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private unsafe struct DataBlob
    {
        public uint Size;
        public byte* Data;
    }

    [LibraryImport("crypt32.dll", SetLastError = true)]
    private static partial int CryptProtectData(
        in DataBlob input, nint description, nint entropy, nint reserved, nint prompt, uint flags, out DataBlob output);

    [LibraryImport("crypt32.dll", SetLastError = true)]
    private static partial int CryptUnprotectData(
        in DataBlob input, nint description, nint entropy, nint reserved, nint prompt, uint flags, out DataBlob output);

    [LibraryImport("kernel32.dll")]
    private static partial nint LocalFree(nint memory);
}
