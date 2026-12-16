using System.Text.Json;
using System.Text.Json.Serialization;

namespace GitLabIndicatorWin;

// Port of the macOS core logic (GitLabIndicatorCore): same states,
// same priority, same wording. Behavior parity is the contract.

public enum RepoState
{
    Success,
    Building,
    Failed,
    Attention,
    Unavailable
}

public static class RepoStatePriority
{
    // Worst to best: failed > building > unavailable > attention > success.
    // Building outranks unavailable because the stand is definitely busy.
    public static int Rank(RepoState state) => state switch
    {
        RepoState.Failed => 4,
        RepoState.Building => 3,
        RepoState.Unavailable => 2,
        RepoState.Attention => 1,
        RepoState.Success => 0,
        _ => 0
    };

    public static RepoState? Worst(IEnumerable<RepoState> states)
    {
        RepoState? worst = null;
        foreach (var state in states)
        {
            if (worst is null || Rank(state) > Rank(worst.Value)) worst = state;
        }
        return worst;
    }
}

public sealed class PipelineInfo
{
    public int Id { get; set; }
    public string Status { get; set; } = "";
    public string? WebUrl { get; set; }
    public DateTimeOffset? UpdatedAt { get; set; }
}

public sealed class RepoAssessment
{
    public RepoState State { get; set; }
    public string? Detail { get; set; }
    public PipelineInfo? Pipeline { get; set; }
}

public static class StateMapper
{
    public static RepoAssessment Assess(List<PipelineInfo> pipelines)
    {
        // First non-skipped pipeline decides; all-skipped means attention.
        var decisive = pipelines.FirstOrDefault(p => p.Status != "skipped");
        if (decisive is null)
        {
            if (pipelines.Count == 0)
                return new RepoAssessment { State = RepoState.Unavailable, Detail = "нет пайплайнов main" };
            return new RepoAssessment { State = RepoState.Attention, Detail = "все пайплайны main пропущены", Pipeline = pipelines[0] };
        }

        return decisive.Status switch
        {
            "success" => new RepoAssessment { State = RepoState.Success, Pipeline = decisive },
            "failed" => new RepoAssessment { State = RepoState.Failed, Detail = "прошлый билд упал, залит последний успешный", Pipeline = decisive },
            "created" or "waiting_for_resource" or "preparing" or "pending" or "running" or "scheduled"
                => new RepoAssessment { State = RepoState.Building, Detail = "идёт сборка", Pipeline = decisive },
            "canceled" => new RepoAssessment { State = RepoState.Attention, Detail = "пайплайн отменён", Pipeline = decisive },
            "manual" => new RepoAssessment { State = RepoState.Attention, Detail = "пайплайн ждёт ручного запуска", Pipeline = decisive },
            _ => new RepoAssessment { State = RepoState.Attention, Detail = $"неизвестный статус пайплайна: {decisive.Status}", Pipeline = decisive }
        };
    }

    public static RepoAssessment Unavailable(string detail) =>
        new() { State = RepoState.Unavailable, Detail = detail };

    /// Stand verdict for the line under the project name. Nil for green.
    public static string? ProjectVerdictLine(RepoState? state) => state switch
    {
        RepoState.Success => null,
        RepoState.Building => "идёт сборка, стенд занят",
        RepoState.Failed => "стенд на последнем успешном билде",
        RepoState.Attention => "нужно внимание",
        RepoState.Unavailable => "нет связи с GitLab",
        null => "статус ещё не получен",
        _ => null
    };

    public static string StateText(RepoAssessment? assessment)
    {
        if (assessment is null) return "статус ещё не получен";
        return assessment.State switch
        {
            RepoState.Success => "пайплайн main успешный",
            RepoState.Building => assessment.Detail ?? "идёт сборка",
            RepoState.Failed => assessment.Detail ?? "прошлый билд упал, залит последний успешный",
            RepoState.Attention => assessment.Detail ?? "нужно внимание",
            RepoState.Unavailable => assessment.Detail ?? "нет связи с GitLab",
            _ => "статус ещё не получен"
        };
    }

    public static string RelativeTime(DateTimeOffset? date)
    {
        if (date is null) return "";
        var seconds = (DateTimeOffset.Now - date.Value).TotalSeconds;
        if (seconds < 60) return "только что";
        if (seconds < 3600) return $"{(int)(seconds / 60)} мин назад";
        if (seconds < 86400) return $"{(int)(seconds / 3600)} ч назад";
        return $"{(int)(seconds / 86400)} дн назад";
    }
}

// MARK: - Identifier parsing (same rules as macOS)

public sealed class ParsedIdentifier
{
    public string IdOrPath { get; set; } = "";
    public string ApiEncoded => Uri.EscapeDataString(IdOrPath);
}

public static class IdentifierParser
{
    public static ParsedIdentifier? Parse(string raw)
    {
        var trimmed = raw.Trim();
        if (trimmed.Length == 0) return null;

        if (int.TryParse(trimmed, out _))
            return new ParsedIdentifier { IdOrPath = trimmed };

        var path = trimmed;
        if (Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) && (uri.Scheme == "http" || uri.Scheme == "https"))
        {
            path = uri.AbsolutePath;
        }
        path = path.Trim('/');
        if (path.EndsWith(".git", StringComparison.OrdinalIgnoreCase))
            path = path[..^4];
        if (path.Length == 0 || !path.Contains('/')) return null;
        return new ParsedIdentifier { IdOrPath = path };
    }

    public static string DisplayName(string raw)
    {
        var parsed = Parse(raw);
        if (parsed is null) return raw.Trim();
        var parts = parsed.IdOrPath.Split('/');
        return parts[^1];
    }
}

// MARK: - Configuration

public sealed class RepositoryConfig
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Identifier { get; set; } = "";
    public string DisplayName { get; set; } = "";
}

public sealed class ProjectConfig
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public List<RepositoryConfig> Repositories { get; set; } = new();
}

public sealed class AppConfig
{
    public string BaseUrl { get; set; } = "";
    public int PollIntervalSeconds { get; set; } = 30;
    public bool BlinkEnabled { get; set; } = true;
    public bool StateSymbolsEnabled { get; set; } = true;
    public List<ProjectConfig> Projects { get; set; } = new();

    [JsonIgnore]
    public string NormalizedBaseUrl => BaseUrl.Trim().TrimEnd('/');
}

public static class ConfigStore
{
    public static string DirectoryPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "GitLabIndicator");

    public static string FilePath => Path.Combine(DirectoryPath, "config.json");

    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public static AppConfig Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var json = File.ReadAllText(FilePath);
                return JsonSerializer.Deserialize<AppConfig>(json, Options) ?? new AppConfig();
            }
        }
        catch
        {
            // Broken config must not kill the app; start empty.
        }
        return new AppConfig();
    }

    public static void Save(AppConfig config)
    {
        Directory.CreateDirectory(DirectoryPath);
        // Write via a temp file so a crash mid-write cannot leave
        // a truncated config behind.
        var tempPath = FilePath + ".tmp";
        File.WriteAllText(tempPath, JsonSerializer.Serialize(config, Options));
        File.Move(tempPath, FilePath, overwrite: true);
    }
}
