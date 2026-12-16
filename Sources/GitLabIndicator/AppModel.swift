import Foundation
import AppKit
import GitLabIndicatorCore

@MainActor
final class AppModel: ObservableObject {
    @Published var config: AppConfig
    @Published var assessments: [UUID: RepoAssessment] = [:]
    @Published var expandedProjectIds: Set<UUID> = []
    @Published var isPolling: Bool = false
    @Published var isStale: Bool = false
    @Published var blinkPhaseOn: Bool = true
    /// Rotation of the building arc in degrees, advanced by the
    /// animation tick so the arc spins like GitLab's running icon.
    @Published var arcRotation: Double = 0
    @Published var hasToken: Bool = false

    /// Set by AppDelegate; opens the settings window. The panel's
    /// gear button calls this instead of SwiftUI's openWindow, which
    /// is unavailable inside the AppKit popover.
    var openSettingsHandler: (() -> Void)?

    func openSettings() {
        openSettingsHandler?()
    }

    private var pollTask: Task<Void, Never>?
    private var blinkTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?

    init() {
        self.config = ConfigStore.load()
        self.hasToken = KeychainStore.load() != nil
        startBlinkLoop()
        startPollLoop()
        registerWakeObserver()
        Task { await pollNow() }
    }

    deinit {
        pollTask?.cancel()
        blinkTask?.cancel()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    // MARK: - Derived state

    func projectState(_ project: ProjectConfig) -> RepoState? {
        let states = project.repositories.compactMap { assessments[$0.id]?.state }
        return StateMapper.projectState(repoStates: states)
    }

    func projectLastUpdate(_ project: ProjectConfig) -> Date? {
        project.repositories
            .compactMap { assessments[$0.id]?.pipeline?.updatedAt }
            .max()
    }

    func projectStatusLine(_ project: ProjectConfig) -> String? {
        // The line under the project name is the stand verdict: what
        // the aggregate state means for using the stand. It never
        // repeats per-repository details, which the rows below show
        // (0.5.3). Green projects keep no line: the icon says it all.
        if isStale, projectState(project) != .success { return "данные устарели, обновляю" }
        return StateMapper.projectVerdictLine(state: projectState(project))
    }

    /// Expand every project so per-repository statuses are visible
    /// the moment the panel opens, without extra clicks and without
    /// opening settings. Called once per panel open; manual collapse
    /// afterwards sticks until the next open.
    func expandAllProjects() {
        for project in config.projects {
            expandedProjectIds.insert(project.id)
        }
    }

    // MARK: - Polling

    private func startPollLoop() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let interval = max(5, self.config.pollIntervalSeconds)
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                if Task.isCancelled { return }
                await self.pollNow()
            }
        }
    }

    private func startBlinkLoop() {
        blinkTask?.cancel()
        blinkTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled else { return }
                tick += 1
                self.arcRotation = (self.arcRotation + 30).truncatingRemainder(dividingBy: 360)
                if tick % 4 == 0 {
                    self.blinkPhaseOn.toggle()
                }
            }
        }
    }

    private func registerWakeObserver() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isStale = true
                await self.pollNow()
            }
        }
    }

    func pollNow() async {
        if isPolling { return }
        isPolling = true
        defer {
            isPolling = false
            isStale = false
        }
        let client = GitLabClient(baseURLString: config.baseURLString, token: KeychainStore.load())
        var newAssessments: [UUID: RepoAssessment] = [:]
        for project in config.projects {
            for repo in project.repositories {
                do {
                    let pipelines = try await client.fetchPipelines(identifier: repo.identifier)
                    newAssessments[repo.id] = StateMapper.assess(pipelines: pipelines)
                } catch let error as GitLabAPIError {
                    newAssessments[repo.id] = StateMapper.connectionFailure(detail: GitLabClient.detail(for: error))
                } catch {
                    newAssessments[repo.id] = StateMapper.connectionFailure(detail: "нет связи с GitLab")
                }
            }
        }
        assessments = newAssessments
    }

    func refresh() {
        Task { await pollNow() }
    }

    // MARK: - Config mutations (iteration 1: add + delete, settings fields)

    func saveConfig(restartLoop: Bool = false) {
        ConfigStore.save(config)
        if restartLoop { startPollLoop() }
    }

    func applySettings(baseURLString: String, pollIntervalSeconds: Int, blinkEnabled: Bool, stateSymbolsEnabled: Bool) {
        config.baseURLString = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        config.pollIntervalSeconds = max(5, pollIntervalSeconds)
        config.blinkEnabled = blinkEnabled
        config.stateSymbolsEnabled = stateSymbolsEnabled
        saveConfig(restartLoop: true)
        refresh()
    }

    func setStateSymbolsEnabled(_ enabled: Bool) {
        config.stateSymbolsEnabled = enabled
        saveConfig()
    }

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if KeychainStore.save(token: trimmed) {
            hasToken = true
            refresh()
        }
    }

    func clearToken() {
        KeychainStore.delete()
        hasToken = false
        refresh()
    }

    func addProject(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        config.projects.append(ProjectConfig(name: trimmed))
        saveConfig()
    }

    func deleteProject(id: UUID) {
        config.projects.removeAll { $0.id == id }
        expandedProjectIds.remove(id)
        saveConfig()
        refresh()
    }

    func addRepository(projectId: UUID, identifier: String, displayName: String) {
        guard let parsed = IdentifierParser.parse(identifier) else { return }
        guard let index = config.projects.firstIndex(where: { $0.id == projectId }) else { return }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = RepositoryConfig(
            identifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
            displayName: name.isEmpty ? parsed.suggestedName : name
        )
        config.projects[index].repositories.append(repo)
        saveConfig()
        refresh()
    }

    func deleteRepository(projectId: UUID, repositoryId: UUID) {
        guard let index = config.projects.firstIndex(where: { $0.id == projectId }) else { return }
        config.projects[index].repositories.removeAll { $0.id == repositoryId }
        saveConfig()
        refresh()
    }

    // MARK: - Editing (iteration 2)

    func renameProject(id: UUID, name: String) {
        guard ConfigEditor.renameProject(in: &config, projectId: id, newName: name) else { return }
        saveConfig()
        refresh()
    }

    func updateRepository(projectId: UUID, repositoryId: UUID, identifier: String, displayName: String) {
        guard ConfigEditor.updateRepository(
            in: &config,
            projectId: projectId,
            repositoryId: repositoryId,
            identifier: identifier,
            displayName: displayName
        ) else { return }
        saveConfig()
        refresh()
    }

    func toggleProjectExpanded(id: UUID) {
        if expandedProjectIds.contains(id) {
            expandedProjectIds.remove(id)
        } else {
            expandedProjectIds.insert(id)
        }
    }

    func openPipeline(for repo: RepositoryConfig) {
        guard let urlString = assessments[repo.id]?.pipeline?.webUrl,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
