using System.Drawing;

namespace GitLabIndicatorWin;

// Tray host: NotifyIcon, polling timer, blink/rotation tick.
// Mirrors the macOS AppModel behavior.
public sealed class TrayApp : ApplicationContext
{
    public string Version => "0.1.5";
    public AppConfig Config { get; private set; }
    public Dictionary<Guid, RepoAssessment> Assessments { get; } = new();
    public HashSet<Guid> ExpandedProjects { get; } = new();
    public float ArcRotation { get; private set; }

    // One tray icon per project: a Windows tray icon is a small
    // square, and several circles inside one icon shrink to dots.
    // With no projects a single placeholder icon stays.
    private readonly Dictionary<Guid, NotifyIcon> _projectIcons = new();
    private readonly Dictionary<Guid, Icon> _projectIconImages = new();
    private NotifyIcon? _placeholderIcon;
    private Icon? _placeholderImage;
    private readonly ContextMenuStrip _menu = new();
    private readonly PanelForm _panel;
    private SettingsForm? _settingsForm;
    private readonly GitLabClient _client = new();
    private readonly System.Windows.Forms.Timer _pollTimer = new();
    private readonly System.Windows.Forms.Timer _promoteTimer = new() { Interval = 3000 };
    private readonly System.Windows.Forms.Timer _tickTimer = new() { Interval = 250 };
    private bool _blinkPhaseOn = true;
    private int _tickCount;
    private bool _pollInFlight;

    public TrayApp()
    {
        Config = ConfigStore.Load();
        _panel = new PanelForm(this);
        _menu.Items.Add("Обновить сейчас", null, (_, _) => _ = RefreshNowAsync());
        _menu.Items.Add("Настройки", null, (_, _) => OpenSettings());
        _menu.Items.Add("Выход", null, (_, _) => ExitApp());

        _pollTimer.Tick += (_, _) => _ = RefreshNowAsync();
        _tickTimer.Tick += OnTick;
        _tickTimer.Start();
        RestartPollTimer();
        UpdateTrayIcon();
        // Windows creates the NotifyIconSettings entries after the
        // icons first appear; promote with a short delay, and again
        // after config changes add new project icons.
        _promoteTimer.Tick += (_, _) =>
        {
            _promoteTimer.Stop();
            TrayPromoter.PromoteOwnIcons();
        };
        SchedulePromote();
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
        // The click that deactivated the panel arrives after the
        // panel already hid itself: that click means "close".
        if (_panel.JustHiddenByDeactivate) return;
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

    private void SchedulePromote()
    {
        _promoteTimer.Stop();
        _promoteTimer.Start();
    }

    public void SaveConfig()
    {
        ConfigStore.Save(Config);
        RestartPollTimer();
        UpdateTrayIcon();
        SchedulePromote();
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
        // Settings shows live statuses too: refresh its tree texts
        // in place, without losing the selection.
        if (_settingsForm is { IsDisposed: false })
            _settingsForm.RefreshStatuses();
    }

    private NotifyIcon CreateTrayIcon()
    {
        var icon = new NotifyIcon { Visible = true, ContextMenuStrip = _menu };
        icon.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) TogglePanel();
        };
        return icon;
    }

    private void SyncTrayIcons()
    {
        var wanted = Config.Projects.Select(p => p.Id).ToHashSet();
        foreach (var id in _projectIcons.Keys.Where(id => !wanted.Contains(id)).ToList())
        {
            _projectIcons[id].Visible = false;
            _projectIcons[id].Dispose();
            _projectIcons.Remove(id);
            if (_projectIconImages.Remove(id, out var image)) image.Dispose();
        }
        foreach (var project in Config.Projects)
        {
            if (!_projectIcons.ContainsKey(project.Id))
                _projectIcons[project.Id] = CreateTrayIcon();
        }
        if (Config.Projects.Count == 0)
        {
            _placeholderIcon ??= CreateTrayIcon();
            _placeholderIcon.Visible = true;
        }
        else if (_placeholderIcon is not null)
        {
            _placeholderIcon.Visible = false;
            _placeholderIcon.Dispose();
            _placeholderIcon = null;
            _placeholderImage?.Dispose();
            _placeholderImage = null;
        }
    }

    private void UpdateTrayIcon()
    {
        SyncTrayIcons();
        var blinkDimmed = Config.BlinkEnabled && !_blinkPhaseOn;
        foreach (var project in Config.Projects)
        {
            var state = ProjectState(project);
            var icon = IconDrawing.BuildProjectIcon(state, Config.StateSymbolsEnabled, ArcRotation, blinkDimmed);
            _projectIcons[project.Id].Icon = icon;
            if (_projectIconImages.TryGetValue(project.Id, out var old)) old.Dispose();
            _projectIconImages[project.Id] = icon;
            var text = $"{project.Name}: {StateMapper.ProjectVerdictLine(state) ?? "все пайплайны успешные"}";
            _projectIcons[project.Id].Text = text.Length > 63 ? text[..63] : text;
        }
        if (_placeholderIcon is not null)
        {
            var icon = IconDrawing.BuildProjectIcon(null, false, 0, false);
            _placeholderIcon.Icon = icon;
            _placeholderImage?.Dispose();
            _placeholderImage = icon;
            _placeholderIcon.Text = "GitLab Indicator: проектов нет, открой настройки";
        }
    }

    public void ExitApp()
    {
        foreach (var icon in _projectIcons.Values)
        {
            icon.Visible = false;
            icon.Dispose();
        }
        if (_placeholderIcon is not null)
        {
            _placeholderIcon.Visible = false;
            _placeholderIcon.Dispose();
        }
        Application.Exit();
    }
}
