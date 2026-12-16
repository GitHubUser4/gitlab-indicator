using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace GitLabIndicatorWin;

// Token storage in Windows Credential Manager (generic credential).
// Single slot: saving overwrites, same as the macOS Keychain behavior.
public static class CredentialStore
{
    private const string TargetName = "GitLabIndicator:gitlab-token";
    private const int CredTypeGeneric = 1;
    private const int CredPersistLocalMachine = 2;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Credential
    {
        public int Flags;
        public int Type;
        public string TargetName;
        public string? Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public int CredentialBlobSize;
        public IntPtr CredentialBlob;
        public int Persist;
        public int AttributeCount;
        public IntPtr Attributes;
        public string? TargetAlias;
        public string? UserName;
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredWrite(ref Credential credential, int flags);

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredRead(string targetName, int type, int flags, out IntPtr credentialPtr);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern void CredFree(IntPtr buffer);

    public static bool HasToken => Read() is not null;

    public static string? Read()
    {
        if (!CredRead(TargetName, CredTypeGeneric, 0, out var ptr)) return null;
        try
        {
            var credential = Marshal.PtrToStructure<Credential>(ptr);
            if (credential.CredentialBlobSize <= 0) return null;
            var bytes = new byte[credential.CredentialBlobSize];
            Marshal.Copy(credential.CredentialBlob, bytes, 0, bytes.Length);
            return Encoding.Unicode.GetString(bytes);
        }
        finally
        {
            CredFree(ptr);
        }
    }

    public static bool Save(string token)
    {
        var bytes = Encoding.Unicode.GetBytes(token);
        var blob = Marshal.AllocHGlobal(bytes.Length);
        try
        {
            Marshal.Copy(bytes, 0, blob, bytes.Length);
            var credential = new Credential
            {
                Type = CredTypeGeneric,
                TargetName = TargetName,
                CredentialBlobSize = bytes.Length,
                CredentialBlob = blob,
                Persist = CredPersistLocalMachine,
                UserName = "gitlab-token"
            };
            return CredWrite(ref credential, 0);
        }
        finally
        {
            Marshal.FreeHGlobal(blob);
        }
    }
}

public sealed class GitLabClient
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };

    public async Task<RepoAssessment> FetchAssessmentAsync(string baseUrl, string? token, RepositoryConfig repo)
    {
        var parsed = IdentifierParser.Parse(repo.Identifier);
        if (parsed is null)
            return StateMapper.Unavailable("непонятный идентификатор репозитория, нужен путь вида group/project");
        if (string.IsNullOrWhiteSpace(baseUrl))
            return StateMapper.Unavailable("адрес GitLab не задан в настройках");
        if (string.IsNullOrWhiteSpace(token))
            return StateMapper.Unavailable("токен не сохранён в настройках");

        var url = $"{baseUrl.TrimEnd('/')}/api/v4/projects/{parsed.ApiEncoded}/pipelines?ref=main&per_page=5&order_by=id&sort=desc";
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.Add("PRIVATE-TOKEN", token);
            using var response = await Http.SendAsync(request);
            if (response.StatusCode == HttpStatusCode.NotFound)
                return StateMapper.Unavailable("нет связи с GitLab: репозиторий не найден, проверь путь вида group/project");
            if (response.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden)
                return StateMapper.Unavailable("нет связи с GitLab: токен отклонён");
            if (!response.IsSuccessStatusCode)
                return StateMapper.Unavailable($"нет связи с GitLab: HTTP {(int)response.StatusCode}");

            var json = await response.Content.ReadAsStringAsync();
            var pipelines = ParsePipelines(json);
            return StateMapper.Assess(pipelines);
        }
        catch (TaskCanceledException)
        {
            return StateMapper.Unavailable("нет связи с GitLab: таймаут");
        }
        catch (Exception ex)
        {
            return StateMapper.Unavailable($"нет связи с GitLab: {ex.Message}");
        }
    }

    private static List<PipelineInfo> ParsePipelines(string json)
    {
        var result = new List<PipelineInfo>();
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.ValueKind != JsonValueKind.Array) return result;
        foreach (var item in doc.RootElement.EnumerateArray())
        {
            var pipeline = new PipelineInfo
            {
                Id = item.TryGetProperty("id", out var id) ? id.GetInt32() : 0,
                Status = item.TryGetProperty("status", out var status) ? status.GetString() ?? "" : "",
                WebUrl = item.TryGetProperty("web_url", out var webUrl) ? webUrl.GetString() : null
            };
            if (item.TryGetProperty("updated_at", out var updated) && updated.GetString() is { } updatedText
                && DateTimeOffset.TryParse(updatedText, out var parsedDate))
            {
                pipeline.UpdatedAt = parsedDate;
            }
            result.Add(pipeline);
        }
        return result;
    }
}
