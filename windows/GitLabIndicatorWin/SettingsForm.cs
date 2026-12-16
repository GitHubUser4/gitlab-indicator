using System.Drawing;
using Microsoft.Win32;

namespace GitLabIndicatorWin;

// Settings window: connection, token, projects/repositories CRUD.
// Changes apply when the window closes; the token saves by its button.
public sealed class SettingsForm : Form
{
    private readonly TrayApp _app;
    private readonly TextBox _baseUrlBox = new();
    private readonly TextBox _tokenBox = new();
    private readonly Button _tokenButton = new();
    private readonly NumericUpDown _intervalBox = new();
    private readonly CheckBox _blinkCheck = new();
    private readonly CheckBox _symbolsCheck = new();
    private readonly CheckBox _autostartCheck = new();
    private readonly TreeView _tree = new();

    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValueName = "GitLabIndicator";

    public SettingsForm(TrayApp app)
    {
        _app = app;
        Text = "GitLab Indicator — настройки";
        Width = 460;
        Height = 640;
        MinimumSize = new Size(440, 480);
        StartPosition = FormStartPosition.CenterScreen;

        var y = 12;
        AddLabel("Адрес GitLab", ref y);
        _baseUrlBox.SetBounds(12, y, 420, 24);
        _baseUrlBox.PlaceholderText = "https://gitlab.example.com";
        _baseUrlBox.Text = _app.Config.BaseUrl;
        // Same save logic as macOS: fields apply on focus loss and
        // Enter, toggles apply on switch, closing applies the rest.
        _baseUrlBox.Leave += (_, _) => ApplyConnectionSettings();
        _baseUrlBox.KeyDown += (_, e) =>
        {
            if (e.KeyCode == Keys.Enter) ApplyConnectionSettings();
        };
        Controls.Add(_baseUrlBox);
        y += 34;

        AddLabel("Личный токен (scope read_api)", ref y);
        _tokenBox.SetBounds(12, y, 280, 24);
        _tokenBox.UseSystemPasswordChar = true;
        _tokenBox.PlaceholderText = CredentialStore.HasToken ? "токен сохранён" : "вставь токен";
        Controls.Add(_tokenBox);
        _tokenButton.SetBounds(300, y, 132, 24);
        _tokenButton.Text = CredentialStore.HasToken ? "Обновить токен" : "Сохранить токен";
        _tokenButton.Click += OnSaveToken;
        Controls.Add(_tokenButton);
        y += 34;

        AddLabel("Интервал опроса, секунд", ref y);
        _intervalBox.SetBounds(12, y, 120, 24);
        _intervalBox.Minimum = 5;
        _intervalBox.Maximum = 3600;
        _intervalBox.Value = Math.Clamp(_app.Config.PollIntervalSeconds, 5, 3600);
        _intervalBox.Leave += (_, _) => ApplyConnectionSettings();
        Controls.Add(_intervalBox);
        y += 34;

        _blinkCheck.SetBounds(12, y, 300, 22);
        _blinkCheck.Text = "Мигание при сборке";
        _blinkCheck.Checked = _app.Config.BlinkEnabled;
        _blinkCheck.CheckedChanged += (_, _) => ApplyConnectionSettings();
        Controls.Add(_blinkCheck);
        y += 26;

        _symbolsCheck.SetBounds(12, y, 300, 22);
        _symbolsCheck.Text = "Знаки состояния на кружках";
        _symbolsCheck.Checked = _app.Config.StateSymbolsEnabled;
        _symbolsCheck.CheckedChanged += (_, _) => ApplyConnectionSettings();
        Controls.Add(_symbolsCheck);
        y += 26;

        _autostartCheck.SetBounds(12, y, 300, 22);
        _autostartCheck.Text = "Запускать при входе в Windows";
        _autostartCheck.Checked = IsAutostartEnabled();
        // Toggles apply on switch, like the other checkboxes.
        _autostartCheck.CheckedChanged += (_, _) => SetAutostart(_autostartCheck.Checked);
        Controls.Add(_autostartCheck);
        y += 32;

        AddLabel("Проекты и репозитории", ref y);
        _tree.SetBounds(12, y, 420, 180);
        _tree.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right | AnchorStyles.Bottom;
        Controls.Add(_tree);
        y += 188;

        var addProject = MakeButton("＋ Проект", 12, y, 100);
        addProject.Click += OnAddProject;
        var addRepo = MakeButton("＋ Репозиторий", 118, y, 130);
        addRepo.Click += OnAddRepository;
        var edit = MakeButton("✎ Изменить", 254, y, 100);
        edit.Click += OnEditSelected;
        var delete = MakeButton("✕ Удалить", 360, y, 80);
        delete.Click += OnDeleteSelected;
        Controls.AddRange(new Control[] { addProject, addRepo, edit, delete });

        RebuildTree();
        FormClosing += OnClosing;
    }

    private void AddLabel(string text, ref int y)
    {
        var label = new Label { Text = text, AutoSize = true };
        label.SetBounds(12, y, 300, 18);
        Controls.Add(label);
        y += 20;
    }

    private static Button MakeButton(string text, int x, int y, int width)
    {
        var button = new Button { Text = text };
        button.SetBounds(x, y, width, 26);
        button.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        return button;
    }

    private void OnSaveToken(object? sender, EventArgs e)
    {
        var token = _tokenBox.Text.Trim();
        if (token.Length == 0) return;
        if (CredentialStore.Save(token))
        {
            _tokenBox.Text = "";
            _tokenBox.PlaceholderText = "токен сохранён";
            _tokenButton.Text = "Обновить токен";
            _ = _app.RefreshNowAsync();
        }
        else
        {
            MessageBox.Show(this, "Не удалось сохранить токен в Credential Manager.", "GitLab Indicator");
        }
    }

    private void RebuildTree()
    {
        _tree.Nodes.Clear();
        foreach (var project in _app.Config.Projects)
        {
            var node = new TreeNode(project.Name) { Tag = project };
            foreach (var repo in project.Repositories)
            {
                var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
                node.Nodes.Add(new TreeNode($"{repo.DisplayName} — {StateMapper.StateText(assessment)}") { Tag = repo });
            }
            node.Expand();
            _tree.Nodes.Add(node);
        }
    }

    /// Update repository status texts after a poll, in place, so
    /// the selection and expansion survive. Without this the tree
    /// keeps showing "статус ещё не получен" after adding a repo.
    public void RefreshStatuses()
    {
        foreach (TreeNode projectNode in _tree.Nodes)
        {
            foreach (TreeNode repoNode in projectNode.Nodes)
            {
                if (repoNode.Tag is RepositoryConfig repo)
                {
                    var assessment = _app.Assessments.GetValueOrDefault(repo.Id);
                    repoNode.Text = $"{repo.DisplayName} — {StateMapper.StateText(assessment)}";
                }
            }
        }
    }

    private ProjectConfig? SelectedProject() => _tree.SelectedNode?.Tag switch
    {
        ProjectConfig project => project,
        RepositoryConfig repo => _app.Config.Projects.FirstOrDefault(p => p.Repositories.Contains(repo)),
        _ => null
    };

    private void OnAddProject(object? sender, EventArgs e)
    {
        var name = Prompt("Название проекта", "");
        if (name is null) return;
        _app.Config.Projects.Add(new ProjectConfig { Name = name });
        AfterConfigChange();
    }

    private void OnAddRepository(object? sender, EventArgs e)
    {
        var project = SelectedProject() ?? _app.Config.Projects.FirstOrDefault();
        if (project is null)
        {
            MessageBox.Show(this, "Сначала добавь проект.", "GitLab Indicator");
            return;
        }
        var identifier = Prompt("Репозиторий: путь вида group/project, ID или ссылка", "");
        if (identifier is null) return;
        if (IdentifierParser.Parse(identifier) is null)
        {
            MessageBox.Show(this, "Нужен путь вида group/project, числовой ID или полная ссылка.", "GitLab Indicator");
            return;
        }
        project.Repositories.Add(new RepositoryConfig
        {
            Identifier = identifier,
            DisplayName = IdentifierParser.DisplayName(identifier)
        });
        AfterConfigChange();
    }

    private void OnEditSelected(object? sender, EventArgs e)
    {
        switch (_tree.SelectedNode?.Tag)
        {
            case ProjectConfig project:
            {
                var name = Prompt("Название проекта", project.Name);
                if (name is null) return;
                project.Name = name;
                AfterConfigChange();
                break;
            }
            case RepositoryConfig repo:
            {
                var identifier = Prompt("Репозиторий: путь вида group/project, ID или ссылка", repo.Identifier);
                if (identifier is null) return;
                if (IdentifierParser.Parse(identifier) is null)
                {
                    MessageBox.Show(this, "Нужен путь вида group/project, числовой ID или полная ссылка.", "GitLab Indicator");
                    return;
                }
                repo.Identifier = identifier;
                repo.DisplayName = IdentifierParser.DisplayName(identifier);
                AfterConfigChange();
                break;
            }
        }
    }

    private void OnDeleteSelected(object? sender, EventArgs e)
    {
        switch (_tree.SelectedNode?.Tag)
        {
            case ProjectConfig project:
                if (MessageBox.Show(this, $"Убрать проект «{project.Name}» из наблюдения?", "GitLab Indicator", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                _app.Config.Projects.Remove(project);
                AfterConfigChange();
                break;
            case RepositoryConfig repo:
                if (MessageBox.Show(this, $"Убрать репозиторий «{repo.DisplayName}» из наблюдения?", "GitLab Indicator", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
                SelectedProject()?.Repositories.Remove(repo);
                AfterConfigChange();
                break;
        }
    }

    private void AfterConfigChange()
    {
        _app.SaveConfig();
        RebuildTree();
        _ = _app.RefreshNowAsync();
    }

    private void ApplyConnectionSettings()
    {
        var changed =
            _app.Config.BaseUrl != _baseUrlBox.Text.Trim() ||
            _app.Config.PollIntervalSeconds != (int)_intervalBox.Value ||
            _app.Config.BlinkEnabled != _blinkCheck.Checked ||
            _app.Config.StateSymbolsEnabled != _symbolsCheck.Checked;
        if (!changed) return;
        _app.Config.BaseUrl = _baseUrlBox.Text.Trim();
        _app.Config.PollIntervalSeconds = (int)_intervalBox.Value;
        _app.Config.BlinkEnabled = _blinkCheck.Checked;
        _app.Config.StateSymbolsEnabled = _symbolsCheck.Checked;
        _app.SaveConfig();
        _ = _app.RefreshNowAsync();
    }

    private void OnClosing(object? sender, FormClosingEventArgs e)
    {
        ApplyConnectionSettings();
        SetAutostart(_autostartCheck.Checked);
    }

    private static bool IsAutostartEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath);
        return key?.GetValue(RunValueName) is not null;
    }

    private static void SetAutostart(bool enabled)
    {
        using var key = Registry.CurrentUser.CreateSubKey(RunKeyPath);
        if (enabled) key.SetValue(RunValueName, $"\"{Application.ExecutablePath}\"");
        else key.DeleteValue(RunValueName, false);
    }

    private string? Prompt(string title, string initial)
    {
        using var dialog = new Form
        {
            Text = title,
            Width = 420,
            Height = 140,
            FormBorderStyle = FormBorderStyle.FixedDialog,
            StartPosition = FormStartPosition.CenterParent,
            MaximizeBox = false,
            MinimizeBox = false
        };
        var box = new TextBox { Text = initial };
        box.SetBounds(12, 14, 380, 24);
        var ok = new Button { Text = "ОК", DialogResult = DialogResult.OK };
        ok.SetBounds(222, 52, 80, 26);
        var cancel = new Button { Text = "Отмена", DialogResult = DialogResult.Cancel };
        cancel.SetBounds(310, 52, 80, 26);
        dialog.Controls.AddRange(new Control[] { box, ok, cancel });
        dialog.AcceptButton = ok;
        dialog.CancelButton = cancel;
        return dialog.ShowDialog(this) == DialogResult.OK && box.Text.Trim().Length > 0 ? box.Text.Trim() : null;
    }
}
