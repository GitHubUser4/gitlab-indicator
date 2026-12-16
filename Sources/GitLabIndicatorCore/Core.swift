import Foundation

// MARK: - States

/// Repository state, GitLab semantics (decision 16.12.2026, variant A):
/// colors and symbols follow GitLab's own status icons, rendered with
/// the window-button gradient.
public enum RepoState: String, Equatable, Sendable {
    case failed
    case building
    case unavailable
    case attention
    case success

    /// Worst-to-best priority for the project aggregate:
    /// failed > building > unavailable > attention > success.
    /// Building outranks unavailable: the stand is definitely busy.
    public var priority: Int {
        switch self {
        case .failed: return 4
        case .building: return 3
        case .unavailable: return 2
        case .attention: return 1
        case .success: return 0
        }
    }

    public static func worst(of states: [RepoState]) -> RepoState? {
        states.max(by: { $0.priority < $1.priority })
    }

    /// GitLab status symbol for the state, drawn when symbols are
    /// enabled: a second state cue next to color.
    public var symbolKind: StateSymbolKind {
        switch self {
        case .failed: return .cross
        case .building: return .arc
        case .unavailable: return .slash
        case .attention: return .warning
        case .success: return .checkmark
        }
    }

    /// The attention fill is light orange, so its symbol is dark;
    /// the other fills take a white symbol.
    public var symbolUsesDarkForeground: Bool {
        self == .attention
    }
}

/// Symbol drawn inside a state circle when symbols are enabled,
/// following GitLab's status icon set. The empty-configuration
/// (gray) circle never carries a symbol.
public enum StateSymbolKind: Equatable, Sendable {
    case checkmark
    case arc
    case cross
    case warning
    case slash

    /// Text form of the symbol, for logs and tests. Drawing uses
    /// vector shapes, not this glyph.
    public var glyph: String {
        switch self {
        case .checkmark: return "✓"
        case .arc: return "↻"
        case .cross: return "×"
        case .warning: return "!"
        case .slash: return "⊘"
        }
    }
}

public struct RepoAssessment: Equatable, Sendable {
    public var state: RepoState
    public var detail: String?
    public var pipeline: Pipeline?

    public init(state: RepoState, detail: String? = nil, pipeline: Pipeline? = nil) {
        self.state = state
        self.detail = detail
        self.pipeline = pipeline
    }
}

// MARK: - Pipeline model

public struct Pipeline: Decodable, Equatable, Sendable {
    public var id: Int
    public var status: String
    public var sha: String?
    public var webUrl: String?
    public var createdAtRaw: String?
    public var updatedAtRaw: String?

    enum CodingKeys: String, CodingKey {
        case id
        case status
        case sha
        case webUrl = "web_url"
        case createdAtRaw = "created_at"
        case updatedAtRaw = "updated_at"
    }

    public init(id: Int, status: String, sha: String? = nil, webUrl: String? = nil, createdAtRaw: String? = nil, updatedAtRaw: String? = nil) {
        self.id = id
        self.status = status
        self.sha = sha
        self.webUrl = webUrl
        self.createdAtRaw = createdAtRaw
        self.updatedAtRaw = updatedAtRaw
    }

    public var updatedAt: Date? {
        Pipeline.parseDate(updatedAtRaw) ?? Pipeline.parseDate(createdAtRaw)
    }

    /// Decode a GitLab pipelines list response. Kept in Core so callers
    /// (and tests) do not need their own JSON plumbing.
    public static func decodeList(from data: Data) throws -> [Pipeline] {
        try JSONDecoder().decode([Pipeline].self, from: data)
    }

    public static func decodeList(fromJSON json: String) throws -> [Pipeline] {
        try decodeList(from: Data(json.utf8))
    }

    public static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

// MARK: - State mapping

public enum StateMapper {
    public static let buildingStatuses: Set<String> = [
        "created", "waiting_for_resource", "preparing", "pending", "running", "scheduled"
    ]

    /// Map a single (non-skipped) pipeline status to an assessment.
    public static func assess(pipeline: Pipeline) -> RepoAssessment {
        let status = pipeline.status.lowercased()
        if buildingStatuses.contains(status) {
            return RepoAssessment(state: .building, detail: "идёт сборка", pipeline: pipeline)
        }
        switch status {
        case "success":
            return RepoAssessment(state: .success, detail: nil, pipeline: pipeline)
        case "failed":
            return RepoAssessment(state: .failed, detail: "прошлый билд упал, залит последний успешный", pipeline: pipeline)
        case "canceled":
            return RepoAssessment(state: .attention, detail: "сборка отменена", pipeline: pipeline)
        case "manual":
            return RepoAssessment(state: .attention, detail: "ждёт ручного этапа", pipeline: pipeline)
        default:
            // Unknown status: treat as not deployed latest.
            return RepoAssessment(state: .attention, detail: "неизвестный статус пайплайна: \(status)", pipeline: pipeline)
        }
    }

    /// Assess a fetched pipeline list (newest first). Skipped pipelines are
    /// passed over: the first non-skipped pipeline decides.
    public static func assess(pipelines: [Pipeline]) -> RepoAssessment {
        if pipelines.isEmpty {
            return RepoAssessment(state: .unavailable, detail: "нет пайплайнов main", pipeline: nil)
        }
        for pipeline in pipelines where pipeline.status.lowercased() != "skipped" {
            return assess(pipeline: pipeline)
        }
        return RepoAssessment(state: .attention, detail: "все последние пайплайны пропущены", pipeline: pipelines.first)
    }

    public static func connectionFailure(detail: String) -> RepoAssessment {
        RepoAssessment(state: .unavailable, detail: detail, pipeline: nil)
    }

    /// Project circle = worst repository state.
    public static func projectState(repoStates: [RepoState]) -> RepoState? {
        RepoState.worst(of: repoStates)
    }

    /// One-line project status naming the worst repository, e.g.
    /// "backend: нет связи с GitLab: HTTP 404". Nil when every assessed
    /// repository is green or nothing is assessed yet.
    public static func projectStatusLine(entries: [(name: String, assessment: RepoAssessment?)]) -> String? {
        let assessed = entries.compactMap { entry in
            entry.assessment.map { (name: entry.name, assessment: $0) }
        }
        guard let worst = RepoState.worst(of: assessed.map { $0.assessment.state }),
              worst != .success else {
            return nil
        }
        guard let offender = assessed.first(where: { $0.assessment.state == worst }) else {
            return nil
        }
        let detail = offender.assessment.detail ?? (worst == .building ? "идёт сборка" : nil)
        guard let detail else { return nil }
        return "\(offender.name): \(detail)"
    }
}

// MARK: - Identifier parsing

public struct ParsedIdentifier: Equatable, Sendable {
    /// Raw project id or full path, e.g. "123" or "group/project".
    public var idOrPath: String
    /// Suggested display name (last path component, or the id itself).
    public var suggestedName: String

    public init(idOrPath: String, suggestedName: String) {
        self.idOrPath = idOrPath
        self.suggestedName = suggestedName
    }

    /// Value ready for the GitLab API URL path segment.
    public var apiEncoded: String {
        IdentifierParser.encode(idOrPath)
    }
}

public enum IdentifierParser {
    public static func parse(_ rawInput: String) -> ParsedIdentifier? {
        var input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        // Numeric project ID.
        if input.allSatisfy({ $0.isNumber }) {
            return ParsedIdentifier(idOrPath: input, suggestedName: input)
        }

        // SSH form: git@host:group/project.git
        if let colonRange = input.range(of: ":"), input.contains("@"), !input.contains("://") {
            input = String(input[colonRange.upperBound...])
        }

        // URL form: https://host/group/project(.git)(/-/...)
        if input.contains("://"), let url = URL(string: input) {
            input = url.path
        }

        // Drop GitLab web suffixes: /-/pipelines/123 etc.
        if let dashRange = input.range(of: "/-/") {
            input = String(input[..<dashRange.lowerBound])
        }

        input = input.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if input.hasSuffix(".git") {
            input = String(input.dropLast(4))
        }
        input = input.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !input.isEmpty else { return nil }

        let name = input.split(separator: "/").last.map(String.init) ?? input
        return ParsedIdentifier(idOrPath: input, suggestedName: name)
    }

    public static func encode(_ idOrPath: String) -> String {
        if !idOrPath.isEmpty, idOrPath.allSatisfy({ $0.isNumber }) {
            return idOrPath
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return idOrPath.addingPercentEncoding(withAllowedCharacters: allowed) ?? idOrPath
    }
}

// MARK: - Config models

public struct RepositoryConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// Raw user input: numeric ID, URL, .git URL or path.
    public var identifier: String
    public var displayName: String

    public init(id: UUID = UUID(), identifier: String, displayName: String) {
        self.id = id
        self.identifier = identifier
        self.displayName = displayName
    }
}

public struct ProjectConfig: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var repositories: [RepositoryConfig]

    public init(id: UUID = UUID(), name: String, repositories: [RepositoryConfig] = []) {
        self.id = id
        self.name = name
        self.repositories = repositories
    }
}

/// Tray circles are always maximum size (decision 16.12.2026):
/// 18 pt diameter in the 22 pt menu-bar working area. The former
/// circleSize setting was removed in 0.4.0; old config files that
/// still carry the key decode fine, the key is ignored.
public enum TrayCircle {
    public static let diameter: Double = 18
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var baseURLString: String
    public var pollIntervalSeconds: Int
    public var blinkEnabled: Bool
    /// Draw GitLab state symbols (✓, ↻, ×, !, ⊘) inside the circles.
    /// Added in 0.3.0; on by default since 0.4.0 (GitLab icon set).
    public var stateSymbolsEnabled: Bool
    public var projects: [ProjectConfig]

    public init(baseURLString: String = "", pollIntervalSeconds: Int = 30, blinkEnabled: Bool = true, stateSymbolsEnabled: Bool = true, projects: [ProjectConfig] = []) {
        self.baseURLString = baseURLString
        self.pollIntervalSeconds = pollIntervalSeconds
        self.blinkEnabled = blinkEnabled
        self.stateSymbolsEnabled = stateSymbolsEnabled
        self.projects = projects
    }

    public static let `default` = AppConfig()

    enum CodingKeys: String, CodingKey {
        case baseURLString
        case pollIntervalSeconds
        case blinkEnabled
        case stateSymbolsEnabled
        case projects
    }

    // Backward compatible with older configs: stateSymbolsEnabled did
    // not exist before 0.3.0 (a missing key decodes as true since
    // 0.4.0). The removed circleSize key (0.2.0-0.3.0) is ignored.
    // Every other field survives untouched.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseURLString = try container.decode(String.self, forKey: .baseURLString)
        pollIntervalSeconds = try container.decode(Int.self, forKey: .pollIntervalSeconds)
        blinkEnabled = try container.decode(Bool.self, forKey: .blinkEnabled)
        stateSymbolsEnabled = try container.decodeIfPresent(Bool.self, forKey: .stateSymbolsEnabled) ?? true
        projects = try container.decode([ProjectConfig].self, forKey: .projects)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(baseURLString, forKey: .baseURLString)
        try container.encode(pollIntervalSeconds, forKey: .pollIntervalSeconds)
        try container.encode(blinkEnabled, forKey: .blinkEnabled)
        try container.encode(stateSymbolsEnabled, forKey: .stateSymbolsEnabled)
        try container.encode(projects, forKey: .projects)
    }

    /// Decode a config from its JSON text form (config.json contents).
    public static func decode(fromJSON json: String) throws -> AppConfig {
        try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
    }

    /// Encode to JSON text (the config.json form).
    public func encodedJSON() throws -> String {
        let data = try JSONEncoder().encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - Config editing (iteration 2)

/// Pure edit operations on AppConfig. Kept in Core so the identity
/// preservation rules are unit-testable without the UI.
public enum ConfigEditor {
    /// Rename a project in place. Returns false when the id is unknown
    /// or the new name is empty after trimming.
    @discardableResult
    public static func renameProject(in config: inout AppConfig, projectId: UUID, newName: String) -> Bool {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = config.projects.firstIndex(where: { $0.id == projectId }) else {
            return false
        }
        config.projects[index].name = trimmed
        return true
    }

    /// Update a repository's identifier and display name in place.
    /// The repository keeps its UUID, so state association survives.
    /// An empty display name falls back to the parsed suggested name.
    /// Returns false when ids are unknown or the identifier does not parse.
    @discardableResult
    public static func updateRepository(in config: inout AppConfig, projectId: UUID, repositoryId: UUID, identifier: String, displayName: String) -> Bool {
        let trimmedIdentifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = IdentifierParser.parse(trimmedIdentifier),
              let projectIndex = config.projects.firstIndex(where: { $0.id == projectId }),
              let repoIndex = config.projects[projectIndex].repositories.firstIndex(where: { $0.id == repositoryId }) else {
            return false
        }
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        config.projects[projectIndex].repositories[repoIndex].identifier = trimmedIdentifier
        config.projects[projectIndex].repositories[repoIndex].displayName = trimmedName.isEmpty ? parsed.suggestedName : trimmedName
        return true
    }
}
