import SwiftUI
import AppKit
import GitLabIndicatorCore

struct SettingsView: View {
    @ObservedObject var model: AppModel

    @State private var baseURLString: String = ""
    @State private var pollIntervalText: String = "30"
    @State private var blinkEnabled: Bool = true
    @State private var stateSymbolsEnabled: Bool = false
    @State private var tokenText: String = ""
    @State private var newProjectName: String = ""

    @State private var editingProject: ProjectConfig?
    @State private var editingRepository: RepositoryEditTarget?

    /// Connection fields apply on focus loss and on toggle changes;
    /// there is no Apply button (decision 16.12.2026).
    private enum Field: Hashable {
        case baseURL
        case interval
    }
    @FocusState private var focusedField: Field?
    @State private var lastFocusedField: Field?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                connectionSection
                Divider()
                tokenSection
                Divider()
                projectsSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 440, minHeight: 480)
        .onChange(of: focusedField) { newValue in
            if lastFocusedField != nil, lastFocusedField != newValue {
                applyConnection()
            }
            lastFocusedField = newValue
        }
        .onDisappear {
            applyConnection()
        }
        .onAppear {
            baseURLString = model.config.baseURLString
            pollIntervalText = String(model.config.pollIntervalSeconds)
            blinkEnabled = model.config.blinkEnabled
            stateSymbolsEnabled = model.config.stateSymbolsEnabled
            NSApp.activate(ignoringOtherApps: true)
        }
        .sheet(item: $editingProject) { project in
            EditProjectView(model: model, project: project)
        }
        .sheet(item: $editingRepository) { target in
            EditRepositoryView(model: model, target: target)
        }
    }

    private var connectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("GitLab")
                .font(.headline)
            TextField("Адрес GitLab, например https://gitlab.example.com", text: $baseURLString)
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: .baseURL)
                .onSubmit { applyConnection() }
            HStack {
                Text("Интервал опроса, секунд")
                Spacer()
                TextField("30", text: $pollIntervalText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 70)
                    .focused($focusedField, equals: .interval)
                    .onSubmit { applyConnection() }
            }
            Toggle("Мигание при сборке", isOn: $blinkEnabled)
                .onChange(of: blinkEnabled) { _ in applyConnection() }
            Toggle("Знаки состояния на кружках", isOn: $stateSymbolsEnabled)
                .onChange(of: stateSymbolsEnabled) { newValue in
                    model.setStateSymbolsEnabled(newValue)
                }
        }
    }

    private var tokenSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Токен")
                .font(.headline)
            HStack(spacing: 6) {
                Circle()
                    .fill(model.hasToken ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(model.hasToken ? "Токен сохранён в Keychain" : "Токен не сохранён")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            SecureField("Личный токен, scope read_api", text: $tokenText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button(model.hasToken ? "Обновить токен" : "Сохранить токен") {
                    model.saveToken(tokenText)
                    tokenText = ""
                }
                .disabled(tokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if model.hasToken {
                    Button("Удалить токен", role: .destructive) {
                        model.clearToken()
                    }
                }
            }
        }
    }

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Проекты")
                .font(.headline)

            ForEach(model.config.projects) { project in
                ProjectSettingsRow(
                    model: model,
                    project: project,
                    onEditProject: { editingProject = project },
                    onEditRepository: { repo in
                        editingRepository = RepositoryEditTarget(projectId: project.id, repository: repo)
                    }
                )
                Divider()
            }

            HStack {
                TextField("Название нового проекта", text: $newProjectName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addProject() }
                Button("Добавить") { addProject() }
                    .disabled(newProjectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func applyConnection() {
        let interval = Int(pollIntervalText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 30
        pollIntervalText = String(max(5, interval))
        model.applySettings(
            baseURLString: baseURLString,
            pollIntervalSeconds: interval,
            blinkEnabled: blinkEnabled,
            stateSymbolsEnabled: stateSymbolsEnabled
        )
    }

    private func addProject() {
        model.addProject(name: newProjectName)
        newProjectName = ""
    }
}

struct RepositoryEditTarget: Identifiable {
    var projectId: UUID
    var repository: RepositoryConfig

    var id: UUID { repository.id }
}

struct EditProjectView: View {
    @ObservedObject var model: AppModel
    var project: ProjectConfig
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Проект")
                .font(.headline)
            TextField("Название проекта", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Сохранить") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear { name = project.name }
    }

    private func save() {
        model.renameProject(id: project.id, name: name)
        dismiss()
    }
}

struct EditRepositoryView: View {
    @ObservedObject var model: AppModel
    var target: RepositoryEditTarget
    @Environment(\.dismiss) private var dismiss

    @State private var identifier: String = ""
    @State private var displayName: String = ""

    private var identifierIsValid: Bool {
        IdentifierParser.parse(identifier) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Репозиторий")
                .font(.headline)
            TextField("ID, ссылка или путь group/project", text: $identifier)
                .textFieldStyle(.roundedBorder)
            TextField("Название, необязательно", text: $displayName)
                .textFieldStyle(.roundedBorder)
            if !identifierIsValid {
                Text("Идентификатор не распознаётся")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                Button("Сохранить") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!identifierIsValid)
            }
        }
        .padding(16)
        .frame(width: 400)
        .onAppear {
            identifier = target.repository.identifier
            displayName = target.repository.displayName
        }
    }

    private func save() {
        model.updateRepository(
            projectId: target.projectId,
            repositoryId: target.repository.id,
            identifier: identifier,
            displayName: displayName
        )
        dismiss()
    }
}

struct ProjectSettingsRow: View {
    @ObservedObject var model: AppModel
    var project: ProjectConfig
    var onEditProject: () -> Void
    var onEditRepository: (RepositoryConfig) -> Void

    @State private var newRepoIdentifier: String = ""
    @State private var newRepoName: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(project.name)
                    .font(.body).bold()
                Spacer()
                Button {
                    onEditProject()
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help("Переименовать проект")
                Button(role: .destructive) {
                    model.deleteProject(id: project.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Удалить проект из списка наблюдения")
            }

            ForEach(project.repositories) { repo in
                HStack(spacing: 6) {
                    StateCircle(
                        state: model.assessments[repo.id]?.state,
                        blinkEnabled: model.config.blinkEnabled,
                        blinkPhaseOn: model.blinkPhaseOn,
                        showSymbol: model.config.stateSymbolsEnabled,
                        size: 14,
                        rotation: CGFloat(model.arcRotation)
                    )
                    .help(stateText(model.assessments[repo.id]))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(repo.displayName)
                            .font(.subheadline)
                        Text(stateText(model.assessments[repo.id]))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        onEditRepository(repo)
                    } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .help("Изменить ссылку и название репозитория")
                    Button(role: .destructive) {
                        model.deleteRepository(projectId: project.id, repositoryId: repo.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help("Удалить репозиторий из списка наблюдения")
                }
                .padding(.leading, 12)
            }

            VStack(alignment: .leading, spacing: 4) {
                TextField("Репозиторий: ID, ссылка или путь group/project", text: $newRepoIdentifier)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    TextField("Название, необязательно", text: $newRepoName)
                        .textFieldStyle(.roundedBorder)
                    Button("Добавить") { addRepo() }
                        .disabled(newRepoIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(.leading, 12)
        }
    }

    private func addRepo() {
        model.addRepository(projectId: project.id, identifier: newRepoIdentifier, displayName: newRepoName)
        newRepoIdentifier = ""
        newRepoName = ""
    }
}
