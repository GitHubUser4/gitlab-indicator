using System.Drawing;

namespace GitLabIndicatorWin;

// Tray host: NotifyIcon, polling timer, blink/rotation tick.
// Mirrors the macOS AppModel behavior.
public sealed class TrayApp : ApplicationContext
{
    public string Version => "0.1.1";
    public AppConfig Config { get; private set; }
    public Dictionary<Guid, RepoAssessment> Assessments { get; } = new();
    public HashSet<Guid> ExpandedProjects { get; } = new();
    public float ArcRotation { get; private set; }

    private readonly NotifyIcon _trayIcon;
    private readonly PanelForm _panel;
    private SettingsForm? _settingsForm;
    private readonly GitLabClient _client = new();
    private readonly System.Windows.Forms.Timer _pollTimer = new();
    private readonly System.Windows.Forms.Timer _tickTimer = new() { Interval = 250 };
    private bool _blinkPhaseOn = true;
    private int _tickCount;
    private Icon? _currentIcon;
    private bool _pollInFlight;

    public TrayApp()
    {
        Config = ConfigStore.Load();
        _panel = new PanelForm(this);
        _trayIcon = new NotifyIcon
        {
            Visible = true,
            Text = "GitLab Indicator"
        };
        _trayIcon.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) TogglePanel();
        };
        var menu = new ContextMenuStrip();
        menu.Items.Add("Обновить сейчас", null, (_, _) => _ = RefreshNowAsync());
        menu.Items.Add("Настройки", null, (_, _) => OpenSettings());
        menu.Items.Add("Выход", null, (_, _) => ExitApp());
        _trayIcon.ContextMenuStrip = menu;

        _pollTimer.Tick += (_, _) => _ = RefreshNowAsync();
        _tickTimer.Tick += OnTick;
        _tickTimer.Start();
        RestartPollTimer();
        UpdateTrayIcon();
        _ = RefreshNowAsync();
    }

    private void RestartPollTimer()
    {
        _pollTimer.Stop();
        _pollTimer.Interval = Math.Clamp(Config.PollIntervalSeconds, 5, 3600) * 1000;
        _pollTimer.Start();
    }

    private void OnTick(object? sender, EventArgs e)
    {
        _tickCount++;
        ArcRotation = (ArcRotation + 30f) % 360f;
        if (_tickCount % 4 == 0) _blinkPhaseOn = !_blinkPhaseOn;
        UpdateTrayIcon();
        _panel.RefreshPanel();
    }

    public RepoState? ProjectState(ProjectConfig project)
    {
        var states = project.Repositories
            .Select(r => Assessments.GetValueOrDefault(r.Id)?.State)
            .Where(s => s is not null)
            .Select(s => s!.Value);
        return RepoStatePriority.Worst(states);
    }

    public DateTimeOffset? ProjectLastUpdate(ProjectConfig project)
    {
        return project.Repositories
            .Select(r => Assessments.GetValueOrDefault(r.Id)?.Pipeline?.UpdatedAt)
            .Where(d => d is not null)
            .Max();
    }

    public void ToggleProject(Guid id)
    {
        if (!ExpandedProjects.Remove(id)) ExpandedProjects.Add(id);
    }

    private void TogglePanel()
    {
        if (_panel.Visible)
        {
            _panel.Hide();
            return;
        }
        ExpandedProjects.Clear();
        foreach (var project in Config.Projects) ExpandedProjects.Add(project.Id);
        _panel.ShowNearTray();
    }

    public void OpenSettings()
    {
        if (_settingsForm is { IsDisposed: false })
        {
            _settingsForm.Activate();
            return;
        }
        _settingsForm = new SettingsForm(this);
        _settingsForm.Show();
    }

    public void SaveConfig()
    {
        ConfigStore.Save(Config);
        RestartPollTimer();
        UpdateTrayIcon();
    }

    public async Task RefreshNowAsync()
    {
        if (_pollInFlight) return;
        _pollInFlight = true;
        try
        {
            var token = CredentialStore.Read();
            var repos = Config.Projects.SelectMany(p => p.Repositories).ToList();
            var results = await Task.WhenAll(repos.Select(async repo =>
                (repo.Id, Assessment: await _client.FetchAssessmentAsync(Config.NormalizedBaseUrl, token, repo))));
            foreach (var (id, assessment) in results)
                Assessments[id] = assessment;
        }
        finally
        {
            _pollInFlight = false;
        }
        UpdateTrayIcon();
        _panel.RefreshPanel();
    }

    private void UpdateTrayIcon()
    {
        var states = Config.Projects.Select(ProjectState).ToList();
        var blinkDimmed = Config.BlinkEnabled && !_blinkPhaseOn;
        var icon = IconDrawing.BuildTrayIcon(states, Config.StateSymbolsEnabled, ArcRotation, blinkDimmed);
        _trayIcon.Icon = icon;
        _currentIcon?.Dispose();
        _currentIcon = icon;

        var worst = RepoStatePriority.Worst(states.Where(s => s is not null).Select(s => s!.Value));
        var text = Config.Projects.Count == 0
            ? "GitLab Indicator: проектов нет, открой настройки"
            : $"GitLab Indicator: {StateMapper.ProjectVerdictLine(worst) ?? "все пайплайны успешные"}";
        _trayIcon.Text = text.Length > 63 ? text[..63] : text;
    }

    public void ExitApp()
    {
        _trayIcon.Visible = false;
        _trayIcon.Dispose();
        Application.Exit();
    }
}
