import SwiftUI
import AppKit
import GitLabIndicatorCore

/// Panel circle. Rendered through the same AppKit drawing as the
/// menu-bar image, so gradient, border and symbol match the tray.
struct StateCircle: View {
    var state: RepoState?
    var blinkEnabled: Bool
    var blinkPhaseOn: Bool
    var showSymbol: Bool = false
    var size: CGFloat = 12
    var rotation: CGFloat = 0

    var body: some View {
        Image(nsImage: StateCircleDrawing.image(
            diameter: size,
            state: state,
            showSymbol: showSymbol,
            alpha: alpha,
            rotation: rotation
        ))
        .frame(width: size, height: size)
    }

    private var alpha: CGFloat {
        guard state == .building, blinkEnabled else { return 1.0 }
        return blinkPhaseOn ? 1.0 : 0.25
    }
}

struct PanelView: View {
    @ObservedObject var model: AppModel
    @State private var didAutoExpand = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            projectList
            Divider()
            footer
        }
        .frame(width: 380)
        .onAppear {
            autoExpandOnce()
        }
        .onDisappear {
            didAutoExpand = false
        }
    }

    /// On panel open, every project unfolds so per-repository statuses
    /// are visible at once. Statuses live in the panel, separate from
    /// settings. Runs once per open; manual collapse afterwards is
    /// not overridden.
    private func autoExpandOnce() {
        guard !didAutoExpand else { return }
        didAutoExpand = true
        model.expandAllProjects()
    }

    @ViewBuilder
    private var projectList: some View {
        if model.config.projects.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Проекты не настроены")
                    .font(.headline)
                Text("Открой настройки: адрес GitLab, токен и проекты.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Открыть настройки") {
                    model.openSettings()
                }
            }
            .padding(12)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.config.projects) { project in
                        ProjectRow(model: model, project: project)
                    }
                }
                .padding(8)
            }
            .frame(maxHeight: 520)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Версия 0.5.3")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if model.isStale {
                Text("данные устарели, обновляю")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                model.refresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Обновить сейчас")
            .disabled(model.isPolling)

            Button {
                model.openSettings()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Настройки")

            Button("Выход") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct ProjectRow: View {
    @ObservedObject var model: AppModel
    var project: ProjectConfig

    private var isExpanded: Bool {
        model.expandedProjectIds.contains(project.id)
    }

    /// Hover tooltip for the project row. It carries only what the
    /// repository rows do not already show: the stand verdict, the
    /// state counts across repositories, and the latest change.
    /// Per-repository details live on the repository rows (0.5.3).
    private var projectTooltip: String {
        var lines: [String] = []
        switch model.projectState(project) {
        case .success: lines.append("\(project.name): стенд на последнем коде")
        case .building: lines.append("\(project.name): идёт сборка, стенд занят")
        case .failed: lines.append("\(project.name): стенд на последнем успешном билде")
        case .attention: lines.append("\(project.name): нужно внимание")
        case .unavailable: lines.append("\(project.name): нет связи с GitLab")
        case nil: lines.append("\(project.name): статус ещё не получен")
        }

        let states = project.repositories.compactMap { model.assessments[$0.id]?.state }
        if !states.isEmpty {
            var parts = ["Репозиториев: \(project.repositories.count)"]
            let labels: [(RepoState, String)] = [
                (.success, "успешно"),
                (.building, "сборка"),
                (.failed, "упало"),
                (.attention, "внимание"),
                (.unavailable, "нет связи")
            ]
            for (state, label) in labels {
                let count = states.filter { $0 == state }.count
                if count > 0 {
                    parts.append("\(label) \(count)")
                }
            }
            lines.append(parts.joined(separator: " · "))
        }

        let latest = project.repositories
            .compactMap { repo in model.assessments[repo.id]?.pipeline?.updatedAt.map { (repo.displayName, $0) } }
            .max { $0.1 < $1.1 }
        if let latest {
            lines.append("Последнее изменение: \(latest.0), \(relativeTime(latest.1))")
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                model.toggleProjectExpanded(id: project.id)
            } label: {
                HStack(spacing: 8) {
                    StateCircle(
                        state: model.projectState(project),
                        blinkEnabled: model.config.blinkEnabled,
                        blinkPhaseOn: model.blinkPhaseOn,
                        showSymbol: model.config.stateSymbolsEnabled,
                        size: 26,
                        rotation: CGFloat(model.arcRotation)
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(project.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        if let line = model.projectStatusLine(project) {
                            Text(line)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text(relativeTime(model.projectLastUpdate(project)))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .help(projectTooltip)

            if isExpanded {
                ForEach(project.repositories) { repo in
                    RepositoryRow(model: model, repo: repo)
                }
                if project.repositories.isEmpty {
                    Text("Репозиториев нет. Добавь в настройках.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 24)
                        .padding(.vertical, 2)
                }
            }
        }
    }
}

struct RepositoryRow: View {
    @ObservedObject var model: AppModel
    var repo: RepositoryConfig
    @State private var isHovering = false

    private var assessment: RepoAssessment? {
        model.assessments[repo.id]
    }

    var body: some View {
        Button {
            model.openPipeline(for: repo)
        } label: {
            HStack(spacing: 10) {
                StateCircle(
                    state: assessment?.state,
                    blinkEnabled: model.config.blinkEnabled,
                    blinkPhaseOn: model.blinkPhaseOn,
                    showSymbol: model.config.stateSymbolsEnabled,
                    size: 30,
                    rotation: CGFloat(model.arcRotation)
                )
                .help(repositoryTooltip)
                VStack(alignment: .leading, spacing: 1) {
                    Text(repo.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                    // Status in words is always visible next to the
                    // repository name, not only on hover.
                    Text(stateText(assessment))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(relativeTime(assessment?.pipeline?.updatedAt))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        // Hover highlight plus the pointing-hand cursor mark the row
        // as clickable; no tooltip text explains it (0.5.3).
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.primary.opacity(isHovering ? 0.08 : 0))
        )
        .onHover { hovering in
            isHovering = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .help(repositoryTooltip)
    }

    /// Hover tooltip for the repository status icon: state in words,
    /// the reason when there is one, and the pipeline it came from.
    private var repositoryTooltip: String {
        var lines = ["\(repo.displayName): \(stateText(assessment))"]
        if let pipeline = assessment?.pipeline {
            lines.append("Пайплайн #\(pipeline.id), ветка main, обновлён \(relativeTime(pipeline.updatedAt))")
        }
        return lines.joined(separator: "\n")
    }
}

/// State in words for tooltips: color alone is never the only signal.
func stateText(_ assessment: RepoAssessment?) -> String {
    guard let assessment else { return "статус ещё не получен" }
    switch assessment.state {
    case .success:
        return "пайплайн main успешный"
    case .building:
        return assessment.detail ?? "идёт сборка"
    case .failed:
        return assessment.detail ?? "прошлый билд упал, залит последний успешный"
    case .attention:
        return assessment.detail ?? "нужно внимание"
    case .unavailable:
        return assessment.detail ?? "нет связи с GitLab"
    }
}

/// Time since the pipeline last changed, in words: "только что",
/// "11 мин назад", "1 ч назад", "2 дн назад". No minus sign.
func relativeTime(_ date: Date?) -> String {
    guard let date else { return "—" }
    let seconds = Int(Date().timeIntervalSince(date))
    if seconds < 60 { return "только что" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) мин назад" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours) ч назад" }
    let days = hours / 24
    return "\(days) дн назад"
}
