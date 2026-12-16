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
    private int _hoverRow = -1;
    private const int PanelWidth = 380;
    private const int ProjectRowHeight = 44;
    private const int RepoRowHeight = 46;
    private const int FooterHeight = 40;

    private abstract record Row;
    private sealed record ProjectRow(ProjectConfig Project) : Row;
    private sealed record RepoRow(ProjectConfig Project, RepositoryConfig Repo) : Row;

    public PanelForm(TrayApp app)
    {
        _app = app;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        Width = PanelWidth;
        BackColor = Color.White;
        DoubleBuffered = true;
        MouseMove += OnMouseMove;
        MouseLeave += (_, _) => SetHover(-1);
        MouseClick += OnMouseClick;
        Deactivate += (_, _) => Hide();
    }

    public void ShowNearTray()
    {
        RebuildRows();
        var area = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1920, 1080);
        var height = Math.Min(560, _rows.Sum(RowHeight) + FooterHeight + 16);
        Height = height;
        Location = new Point(area.Right - Width - 12, area.Bottom - Height - 12);
        Show();
        Activate();
        Invalidate();
    }

    public void RefreshPanel()
    {
        if (!Visible) return;
        RebuildRows();
        Invalidate();
    }

    private int RowHeight(Row row) => row is ProjectRow ? ProjectRowHeight : RepoRowHeight;

    private void RebuildRows()
    {
        _rows.Clear();
        foreach (var project in _app.Config.Projects)
        {
            _rows.Add(new ProjectRow(project));
            if (_app.ExpandedProjects.Contains(project.Id))
            {
                foreach (var repo in project.Repositories)
                    _rows.Add(new RepoRow(project, repo));
            }
        }
    }

    private int RowIndexAt(int y)
    {
        var top = 8;
        for (var i = 0; i < _rows.Count; i++)
        {
            var height = RowHeight(_rows[i]);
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

    private void OnMouseMove(object? sender, MouseEventArgs e) => SetHover(RowIndexAt(e.Y));

    private void OnMouseClick(object? sender, MouseEventArgs e)
    {
        // Footer buttons.
        if (e.Y >= Height - FooterHeight)
        {
            if (e.X > Width - 90) { _app.ExitApp(); return; }
            if (e.X > Width - 180) { Hide(); _app.OpenSettings(); return; }
            if (e.X > Width - 270) { _ = _app.RefreshNowAsync(); return; }
            return;
        }
        var index = RowIndexAt(e.Y);
        if (index < 0) return;
        switch (_rows[index])
        {
            case ProjectRow project:
                _app.ToggleProject(project.Project.Id);
                RebuildRows();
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
        g.Clear(Color.White);
        using var borderPen = new Pen(Color.FromArgb(0xD0, 0xD0, 0xD0));
        g.DrawRectangle(borderPen, 0, 0, Width - 1, Height - 1);

        using var projectFont = new Font("Segoe UI", 11f, FontStyle.Bold);
        using var repoFont = new Font("Segoe UI", 10.5f, FontStyle.Bold);
        using var statusFont = new Font("Segoe UI", 9.5f);
        using var primaryBrush = new SolidBrush(Color.FromArgb(0x1A, 0x1A, 0x1A));
        using var secondaryBrush = new SolidBrush(Color.FromArgb(0x66, 0x66, 0x66));
        using var hoverBrush = new SolidBrush(Color.FromArgb(0x14, 0x00, 0x00, 0x00));

        var y = 8;
        for (var i = 0; i < _rows.Count; i++)
        {
            var height = RowHeight(_rows[i]);
            if (i == _hoverRow && _rows[i] is RepoRow)
                g.FillRectangle(hoverBrush, 6, y + 2, Width - 12, height - 4);

            switch (_rows[i])
            {
                case ProjectRow projectRow:
                {
                    var project = projectRow.Project;
                    IconDrawing.DrawStateCircle(g, new RectangleF(12, y + 8, 26, 26),
                        _app.ProjectState(project), _app.Config.StateSymbolsEnabled, _app.ArcRotation);
                    g.DrawString(project.Name, projectFont, primaryBrush, 46, y + 4);
                    var verdict = StateMapper.ProjectVerdictLine(_app.ProjectState(project));
                    if (verdict is not null)
                        g.DrawString(verdict, statusFont, secondaryBrush, 46, y + 24);
                    var time = StateMapper.RelativeTime(_app.ProjectLastUpdate(project));
                    if (time.Length > 0)
                    {
                        var size = g.MeasureString(time, statusFont);
                        g.DrawString(time, statusFont, secondaryBrush, Width - size.Width - 34, y + 8);
                    }
                    var chevron = _app.ExpandedProjects.Contains(project.Id) ? "⌄" : "›";
                    g.DrawString(chevron, projectFont, secondaryBrush, Width - 26, y + 8);
                    break;
                }
                case RepoRow repoRow:
                {
                    var repo = repoRow.Repo;
                    var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
                    IconDrawing.DrawStateCircle(g, new RectangleF(26, y + 7, 30, 30),
                        assessment?.State, _app.Config.StateSymbolsEnabled, _app.ArcRotation);
                    g.DrawString(repo.DisplayName, repoFont, primaryBrush, 64, y + 5);
                    g.DrawString(StateMapper.StateText(assessment), statusFont, secondaryBrush, 64, y + 25);
                    var time = StateMapper.RelativeTime(assessment?.Pipeline?.UpdatedAt);
                    if (time.Length > 0)
                    {
                        var size = g.MeasureString(time, statusFont);
                        g.DrawString(time, statusFont, secondaryBrush, Width - size.Width - 14, y + 14);
                    }
                    break;
                }
            }
            y += height;
        }

        if (_app.Config.Projects.Count == 0)
        {
            g.DrawString("Проектов пока нет. Открой настройки и добавь проект.", statusFont, secondaryBrush, 14, 16);
        }

        // Footer.
        var footerY = Height - FooterHeight;
        g.DrawLine(borderPen, 0, footerY, Width, footerY);
        g.DrawString($"Версия {_app.Version}", statusFont, secondaryBrush, 12, footerY + 11);
        g.DrawString("⟳", projectFont, secondaryBrush, Width - 262, footerY + 8);
        g.DrawString("⚙", projectFont, secondaryBrush, Width - 172, footerY + 8);
        g.DrawString("Выход", statusFont, primaryBrush, Width - 74, footerY + 11);
    }
}
