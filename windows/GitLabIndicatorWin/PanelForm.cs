using System.Diagnostics;
using System.Drawing;

namespace GitLabIndicatorWin;

// Popup panel shown from the tray icon: projects with verdict lines,
// repositories with status in words, hover highlight + hand cursor
// mark repository rows as clickable (same behavior as macOS 0.5.3).
public sealed class PanelForm : Form
{
    private readonly TrayApp _app;
    private readonly ToolTip _toolTip = new();
    private readonly List<Row> _rows = new();
    private readonly List<int> _rowHeights = new();
    private int _hoverRow = -1;

    // All layout below is in logical units; the form scales itself
    // by the monitor DPI so text and circles stay crisp at 125-200%.
    private float ScaleFactor => DeviceDpi / 96f;
    private int LogicalHeight => (int)Math.Round(Height / ScaleFactor);
    private Point Logical(Point point) => new((int)(point.X / ScaleFactor), (int)(point.Y / ScaleFactor));
    private int _scrollOffset;
    private DateTime _hiddenByDeactivateAt = DateTime.MinValue;
    private const int PanelWidth = 380;
    private const int ProjectRowHeight = 44;
    private const int RepoRowHeight = 46;
    private const int FooterHeight = 40;
    private const int MaxPanelHeight = 560;
    private const int RowsTop = 8;

    private abstract record Row;
    private sealed record ProjectRow(ProjectConfig Project) : Row;
    private sealed record RepoRow(ProjectConfig Project, RepositoryConfig Repo) : Row;

    public PanelForm(TrayApp app)
    {
        _app = app;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        // Without Manual, the default WindowsDefaultLocation makes
        // the first Show() ignore our Location and drop the panel
        // mid-screen; later shows keep the set position.
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        Width = PanelWidth;
        BackColor = Theme.Background;
        DoubleBuffered = true;
        MouseMove += OnMouseMove;
        MouseLeave += (_, _) => SetHover(-1);
        MouseClick += OnMouseClick;
        MouseWheel += OnMouseWheel;
        Deactivate += (_, _) =>
        {
            // Clicking the tray icon deactivates the panel before the
            // tray MouseClick fires; remember when, so the click that
            // follows closes the panel instead of reopening it.
            _hiddenByDeactivateAt = DateTime.UtcNow;
            Hide();
        };
    }

    /// True when the panel was hidden by deactivation a moment ago:
    /// the tray click arriving right after means "close", not "open".
    public bool JustHiddenByDeactivate =>
        (DateTime.UtcNow - _hiddenByDeactivateAt).TotalMilliseconds < 300;

    private const int EmptyContentHeight = 132;
    private Rectangle EmptyButtonRect => new(PanelWidth / 2 - 90, RowsTop + 88, 180, 30);

    private int ContentHeight => _app.Config.Projects.Count == 0
        ? EmptyContentHeight
        : _rowHeights.Sum();
    private int ViewportHeight => LogicalHeight - FooterHeight - RowsTop - 8;
    private int MaxScrollOffset => Math.Max(0, ContentHeight - ViewportHeight);

    public void ShowNearTray()
    {
        RebuildRows();
        _scrollOffset = 0;
        // The tray may live on a secondary monitor: anchor the panel
        // to the screen under the cursor, not always the primary one.
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        BackColor = Theme.Background;
        Width = (int)Math.Round(PanelWidth * ScaleFactor);
        Height = (int)Math.Round(Math.Min(MaxPanelHeight, ContentHeight + FooterHeight + 16) * ScaleFactor);
        Location = new Point(area.Right - Width - 12, area.Bottom - Height - 12);
        Show();
        // After the first Show the handle exists and DeviceDpi is
        // real; re-anchor once so a scaled first placement cannot
        // drift away from the tray corner.
        Width = (int)Math.Round(PanelWidth * ScaleFactor);
        Height = (int)Math.Round(Math.Min(MaxPanelHeight, ContentHeight + FooterHeight + 16) * ScaleFactor);
        Location = new Point(area.Right - Width - 12, area.Bottom - Height - 12);
        Activate();
        Invalidate();
    }

    public void RefreshPanel()
    {
        if (!Visible) return;
        RebuildRows();
        ResizeToContent();
        Invalidate();
    }

    // Expanding/collapsing a project changes the row count: keep the
    // panel height matched to the content, bottom edge anchored.
    private void ResizeToContent()
    {
        var desired = (int)Math.Round(Math.Min(MaxPanelHeight, ContentHeight + FooterHeight + 16) * ScaleFactor);
        if (desired == Height) return;
        var bottom = Bottom;
        Height = desired;
        Top = bottom - Height;
        _scrollOffset = Math.Clamp(_scrollOffset, 0, MaxScrollOffset);
    }

    private void OnMouseWheel(object? sender, MouseEventArgs e)
    {
        if (MaxScrollOffset == 0) return;
        _scrollOffset = Math.Clamp(_scrollOffset - Math.Sign(e.Delta) * 40, 0, MaxScrollOffset);
        SetHover(RowIndexAt(Logical(e.Location).Y));
        Invalidate();
    }

    private int RowHeight(int index) => _rowHeights[index];

    private void RebuildRows()
    {
        _rows.Clear();
        _rowHeights.Clear();
        using var statusFont = new Font("Segoe UI", 9.5f);
        foreach (var project in _app.Config.Projects)
        {
            _rows.Add(new ProjectRow(project));
            _rowHeights.Add(ProjectRowHeight);
            if (_app.ExpandedProjects.Contains(project.Id))
            {
                foreach (var repo in project.Repositories)
                {
                    _rows.Add(new RepoRow(project, repo));
                    _rowHeights.Add(MeasureRepoRowHeight(repo, statusFont));
                }
            }
        }
    }

    // Long status texts wrap to a second line instead of being
    // ellipsized into "залит последни...".
    private int MeasureRepoRowHeight(RepositoryConfig repo, Font statusFont)
    {
        var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
        var time = StateMapper.RelativeTime(assessment?.Pipeline?.UpdatedAt);
        var timeWidth = time.Length > 0
            ? TextRenderer.MeasureText(time, statusFont).Width
            : 0;
        var available = PanelWidth - 64 - 14 - timeWidth - 8;
        var statusWidth = TextRenderer.MeasureText(StateMapper.StateText(assessment), statusFont).Width;
        return statusWidth > available ? RepoRowHeight + 18 : RepoRowHeight;
    }

    private int RowIndexAt(int y)
    {
        if (y >= LogicalHeight - FooterHeight) return -1;
        var top = RowsTop - _scrollOffset;
        for (var i = 0; i < _rows.Count; i++)
        {
            var height = RowHeight(i);
            if (y >= top && y < top + height) return i;
            top += height;
        }
        return -1;
    }

    private void SetHover(int index)
    {
        if (_hoverRow == index) return;
        _hoverRow = index;
        Cursor = index >= 0 && _rows[index] is RepoRow ? Cursors.Hand : Cursors.Default;
        if (index >= 0)
        {
            var tip = _rows[index] switch
            {
                RepoRow repo => RepoTooltip(repo.Repo),
                ProjectRow project => ProjectTooltip(project.Project),
                _ => ""
            };
            if (tip.Length > 0) _toolTip.Show(tip, this, PointToClient(Cursor.Position), 4000);
            else _toolTip.Hide(this);
        }
        else
        {
            _toolTip.Hide(this);
        }
        Invalidate();
    }

    private void OnMouseMove(object? sender, MouseEventArgs e)
    {
        var point = Logical(e.Location);
        if (_app.Config.Projects.Count == 0)
        {
            Cursor = EmptyButtonRect.Contains(point) ? Cursors.Hand : Cursors.Default;
            return;
        }
        SetHover(RowIndexAt(point.Y));
    }

    private void OnMouseClick(object? sender, MouseEventArgs e)
    {
        var point = Logical(e.Location);
        // Footer buttons.
        if (point.Y >= LogicalHeight - FooterHeight)
        {
            if (point.X > PanelWidth - 90) { _app.ExitApp(); return; }
            if (point.X > PanelWidth - 180) { Hide(); _app.OpenSettings(); return; }
            if (point.X > PanelWidth - 270) { _ = _app.RefreshNowAsync(); return; }
            return;
        }
        if (_app.Config.Projects.Count == 0 && EmptyButtonRect.Contains(point))
        {
            Hide();
            _app.OpenSettings();
            return;
        }
        var index = RowIndexAt(point.Y);
        if (index < 0) return;
        switch (_rows[index])
        {
            case ProjectRow project:
                _app.ToggleProject(project.Project.Id);
                RebuildRows();
                ResizeToContent();
                Invalidate();
                break;
            case RepoRow repo:
                var url = _app.Assessments.GetValueOrDefault(repo.Repo.Id)?.Pipeline?.WebUrl;
                if (url is not null)
                {
                    Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
                    Hide();
                }
                break;
        }
    }

    private string RepoTooltip(RepositoryConfig repo)
    {
        var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
        var lines = new List<string> { $"{repo.DisplayName}: {StateMapper.StateText(assessment)}" };
        if (assessment?.Pipeline is { } pipeline)
            lines.Add($"Пайплайн #{pipeline.Id}, ветка main, обновлён {StateMapper.RelativeTime(pipeline.UpdatedAt)}");
        return string.Join("\n", lines);
    }

    private string ProjectTooltip(ProjectConfig project)
    {
        var lines = new List<string>();
        var state = _app.ProjectState(project);
        lines.Add(state switch
        {
            RepoState.Success => $"{project.Name}: стенд на последнем коде",
            RepoState.Building => $"{project.Name}: идёт сборка, стенд занят",
            RepoState.Failed => $"{project.Name}: стенд на последнем успешном билде",
            RepoState.Attention => $"{project.Name}: нужно внимание",
            RepoState.Unavailable => $"{project.Name}: нет связи с GitLab",
            _ => $"{project.Name}: статус ещё не получен"
        });
        var states = project.Repositories
            .Select(r => _app.Assessments.GetValueOrDefault(r.Id)?.State)
            .Where(s => s is not null)
            .Select(s => s!.Value)
            .ToList();
        if (states.Count > 0)
        {
            var parts = new List<string> { $"Репозиториев: {project.Repositories.Count}" };
            foreach (var (s, label) in new[] { (RepoState.Success, "успешно"), (RepoState.Building, "сборка"), (RepoState.Failed, "упало"), (RepoState.Attention, "внимание"), (RepoState.Unavailable, "нет связи") })
            {
                var count = states.Count(x => x == s);
                if (count > 0) parts.Add($"{label} {count}");
            }
            lines.Add(string.Join(" · ", parts));
        }
        var latest = project.Repositories
            .Select(r => (Repo: r, Updated: _app.Assessments.GetValueOrDefault(r.Id)?.Pipeline?.UpdatedAt))
            .Where(x => x.Updated is not null)
            .OrderByDescending(x => x.Updated)
            .FirstOrDefault();
        if (latest.Repo is not null)
            lines.Add($"Последнее изменение: {latest.Repo.DisplayName}, {StateMapper.RelativeTime(latest.Updated)}");
        return string.Join("\n", lines);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        var g = e.Graphics;
        g.ScaleTransform(ScaleFactor, ScaleFactor);
        g.Clear(Theme.Background);
        using var borderPen = new Pen(Theme.Border);
        g.DrawRectangle(borderPen, 0, 0, PanelWidth - 1, LogicalHeight - 1);

        using var projectFont = new Font("Segoe UI", 11f, FontStyle.Bold);
        using var repoFont = new Font("Segoe UI", 10.5f, FontStyle.Bold);
        using var statusFont = new Font("Segoe UI", 9.5f);
        using var primaryBrush = new SolidBrush(Theme.PrimaryText);
        using var secondaryBrush = new SolidBrush(Theme.SecondaryText);
        using var hoverBrush = new SolidBrush(Theme.Hover);

        // Rows scroll inside the viewport above the footer; long
        // texts wrap or ellipsize so they never run under the time.
        var footerY = LogicalHeight - FooterHeight;
        g.SetClip(new Rectangle(0, RowsTop, PanelWidth, footerY - RowsTop));
        var y = RowsTop - _scrollOffset;
        for (var i = 0; i < _rows.Count; i++)
        {
            var height = RowHeight(i);
            if (i == _hoverRow && _rows[i] is RepoRow)
                g.FillRectangle(hoverBrush, 6, y + 2, PanelWidth - 12, height - 4);

            switch (_rows[i])
            {
                case ProjectRow projectRow:
                {
                    var project = projectRow.Project;
                    IconDrawing.DrawStateCircle(g, new RectangleF(12, y + 8, 26, 26),
                        _app.ProjectState(project), _app.Config.StateSymbolsEnabled, _app.ArcRotation);
                    var time = StateMapper.RelativeTime(_app.ProjectLastUpdate(project));
                    var timeWidth = time.Length > 0 ? g.MeasureString(time, statusFont).Width : 0;
                    g.DrawString(Truncate(g, project.Name, projectFont, PanelWidth - 46 - 34 - timeWidth - 8),
                        projectFont, primaryBrush, 46, y + 4);
                    var verdict = StateMapper.ProjectVerdictLine(_app.ProjectState(project));
                    if (verdict is not null)
                        g.DrawString(Truncate(g, verdict, statusFont, PanelWidth - 46 - 14),
                            statusFont, secondaryBrush, 46, y + 24);
                    if (time.Length > 0)
                        g.DrawString(time, statusFont, secondaryBrush, PanelWidth - timeWidth - 34, y + 8);
                    var chevron = _app.ExpandedProjects.Contains(project.Id) ? "⌄" : "›";
                    g.DrawString(chevron, projectFont, secondaryBrush, PanelWidth - 26, y + 8);
                    break;
                }
                case RepoRow repoRow:
                {
                    var repo = repoRow.Repo;
                    var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
                    IconDrawing.DrawStateCircle(g, new RectangleF(26, y + 7, 30, 30),
                        assessment?.State, _app.Config.StateSymbolsEnabled, _app.ArcRotation);
                    var time = StateMapper.RelativeTime(assessment?.Pipeline?.UpdatedAt);
                    var timeWidth = time.Length > 0 ? g.MeasureString(time, statusFont).Width : 0;
                    var textWidth = PanelWidth - 64 - 14 - timeWidth - 8;
                    g.DrawString(Truncate(g, repo.DisplayName, repoFont, textWidth),
                        repoFont, primaryBrush, 64, y + 5);
                    var statusFormat = new StringFormat { Trimming = StringTrimming.EllipsisCharacter };
                    g.DrawString(StateMapper.StateText(assessment), statusFont, secondaryBrush,
                        new RectangleF(64, y + 25, textWidth, height - 25), statusFormat);
                    if (time.Length > 0)
                        g.DrawString(time, statusFont, secondaryBrush, PanelWidth - timeWidth - 14, y + 14);
                    break;
                }
            }
            y += height;
        }

        if (_app.Config.Projects.Count == 0)
        {
            // Empty state: hollow circle, two centered lines and a
            // real button into settings, instead of one line of text
            // colliding with the footer.
            IconDrawing.DrawStateCircle(g, new RectangleF(PanelWidth / 2 - 15, RowsTop + 8, 30, 30),
                null, false, 0);
            var centered = new StringFormat { Alignment = StringAlignment.Center };
            g.DrawString("Проектов пока нет", projectFont, primaryBrush,
                new RectangleF(0, RowsTop + 44, PanelWidth, 22), centered);
            g.DrawString("Добавь первый проект в настройках", statusFont, secondaryBrush,
                new RectangleF(0, RowsTop + 66, PanelWidth, 20), centered);
            using var buttonBrush = new SolidBrush(Color.FromArgb(0x1F, 0x75, 0xCB));
            g.FillRectangle(buttonBrush, EmptyButtonRect);
            using var buttonTextBrush = new SolidBrush(Color.White);
            var buttonFormat = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
            g.DrawString("Открыть настройки", statusFont, buttonTextBrush, EmptyButtonRect, buttonFormat);
        }
        g.ResetClip();

        // Scrollbar thumb when the rows overflow the viewport.
        if (MaxScrollOffset > 0)
        {
            var trackHeight = footerY - RowsTop - 8;
            var thumbHeight = Math.Max(24, trackHeight * ViewportHeight / Math.Max(1, ContentHeight));
            var thumbY = RowsTop + 4 + (trackHeight - thumbHeight) * _scrollOffset / MaxScrollOffset;
            using var thumbBrush = new SolidBrush(Color.FromArgb(0xB8, 0xB8, 0xB8));
            g.FillRectangle(thumbBrush, PanelWidth - 7, thumbY, 4, thumbHeight);
        }

        // Footer: text labels instead of glyphs, so nothing depends
        // on symbol-font fallback. Click zones match the labels.
        g.DrawLine(borderPen, 0, footerY, PanelWidth, footerY);
        g.DrawString($"Версия {_app.Version}", statusFont, secondaryBrush, 12, footerY + 11);
        g.DrawString("Обновить", statusFont, secondaryBrush, PanelWidth - 262, footerY + 11);
        g.DrawString("Настройки", statusFont, secondaryBrush, PanelWidth - 172, footerY + 11);
        g.DrawString("Выход", statusFont, primaryBrush, PanelWidth - 74, footerY + 11);
    }

    private static string Truncate(Graphics g, string text, Font font, float maxWidth)
    {
        if (maxWidth <= 0 || g.MeasureString(text, font).Width <= maxWidth) return text;
        var trimmed = text;
        while (trimmed.Length > 0 && g.MeasureString(trimmed + "…", font).Width > maxWidth)
            trimmed = trimmed[..^1];
        return trimmed + "…";
    }
}
