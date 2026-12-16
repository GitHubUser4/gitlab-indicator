// Unit tests use Swift Testing: the build Mac has CommandLineTools only,
// which ships Testing.framework but no XCTest.framework (verified 2026-12-16).
import Testing
@testable import GitLabIndicatorCore

private func pipeline(_ status: String, id: Int = 1) -> Pipeline {
    Pipeline(id: id, status: status, webUrl: "https://example.com/pipelines/\(id)")
}

struct StateMappingTests {
    @Test func successIsSuccess() {
        let result = StateMapper.assess(pipelines: [pipeline("success")])
        #expect(result.state == .success)
        #expect(result.detail == nil)
    }

    @Test func buildingStatusesAreBuilding() {
        for status in ["created", "waiting_for_resource", "preparing", "pending", "running", "scheduled"] {
            let result = StateMapper.assess(pipelines: [pipeline(status)])
            #expect(result.state == .building, "status \(status) must be building")
        }
    }

    @Test func failedIsFailedWithDetail() {
        let result = StateMapper.assess(pipelines: [pipeline("failed")])
        #expect(result.state == .failed)
        #expect(result.detail == "прошлый билд упал, залит последний успешный")
    }

    @Test func canceledIsAttention() {
        let result = StateMapper.assess(pipelines: [pipeline("canceled")])
        #expect(result.state == .attention)
        #expect(result.detail == "сборка отменена")
    }

    @Test func manualIsAttention() {
        let result = StateMapper.assess(pipelines: [pipeline("manual")])
        #expect(result.state == .attention)
        #expect(result.detail == "ждёт ручного этапа")
    }

    @Test func noPipelinesIsUnavailable() {
        let result = StateMapper.assess(pipelines: [])
        #expect(result.state == .unavailable)
        #expect(result.detail == "нет пайплайнов main")
    }

    @Test func connectionFailureIsUnavailable() {
        let result = StateMapper.connectionFailure(detail: "нет связи с GitLab")
        #expect(result.state == .unavailable)
    }

    @Test func skippedFallsBackToFirstNonSkipped() {
        let result = StateMapper.assess(pipelines: [pipeline("skipped", id: 3), pipeline("success", id: 2)])
        #expect(result.state == .success)
        #expect(result.pipeline?.id == 2)
    }

    @Test func skippedFallsBackToFailed() {
        let result = StateMapper.assess(pipelines: [pipeline("skipped", id: 3), pipeline("failed", id: 2)])
        #expect(result.state == .failed)
        #expect(result.pipeline?.id == 2)
    }

    @Test func allSkippedIsAttention() {
        let result = StateMapper.assess(pipelines: [pipeline("skipped", id: 2), pipeline("skipped", id: 1)])
        #expect(result.state == .attention)
        #expect(result.detail == "все последние пайплайны пропущены")
    }

    @Test func priorityWorstWins() {
        // failed > building > unavailable > attention > success
        #expect(StateMapper.projectState(repoStates: [.success, .attention]) == .attention)
        #expect(StateMapper.projectState(repoStates: [.attention, .unavailable]) == .unavailable)
        #expect(StateMapper.projectState(repoStates: [.unavailable, .building]) == .building)
        #expect(StateMapper.projectState(repoStates: [.building, .failed]) == .failed)
        #expect(StateMapper.projectState(repoStates: [.success, .success]) == .success)
        #expect(StateMapper.projectState(repoStates: [.success, .failed, .building, .attention, .unavailable]) == .failed)
        #expect(StateMapper.projectState(repoStates: []) == nil)
    }

    @Test func dateParsing() {
        #expect(Pipeline.parseDate("2026-12-16T10:00:00.123Z") != nil)
        #expect(Pipeline.parseDate("2026-12-16T10:00:00Z") != nil)
        #expect(Pipeline.parseDate(nil) == nil)
        #expect(Pipeline.parseDate("not a date") == nil)
    }

    @Test func pipelineDecoding() throws {
        let json = """
        [{"id": 42, "status": "running", "sha": "abc", "web_url": "https://example.com/p/42", "created_at": "2026-12-16T10:00:00.000Z", "updated_at": "2026-12-16T10:01:00.000Z"}]
        """
        let decoded = try Pipeline.decodeList(fromJSON: json)
        #expect(decoded.count == 1)
        #expect(decoded[0].id == 42)
        #expect(decoded[0].status == "running")
        #expect(decoded[0].webUrl == "https://example.com/p/42")
        #expect(decoded[0].updatedAt != nil)
    }
}

struct IdentifierParsingTests {
    @Test func numericID() {
        let parsed = IdentifierParser.parse("12345")
        #expect(parsed?.idOrPath == "12345")
        #expect(parsed?.apiEncoded == "12345")
    }

    @Test func plainPath() {
        let parsed = IdentifierParser.parse("group/project")
        #expect(parsed?.idOrPath == "group/project")
        #expect(parsed?.suggestedName == "project")
        #expect(parsed?.apiEncoded == "group%2Fproject")
    }

    @Test func httpsURL() {
        let parsed = IdentifierParser.parse("https://gitlab.example.com/group/project")
        #expect(parsed?.idOrPath == "group/project")
        #expect(parsed?.suggestedName == "project")
    }

    @Test func gitURL() {
        let parsed = IdentifierParser.parse("https://gitlab.example.com/group/project.git")
        #expect(parsed?.idOrPath == "group/project")
        #expect(parsed?.suggestedName == "project")
    }

    @Test func sshURL() {
        let parsed = IdentifierParser.parse("git@gitlab.example.com:group/project.git")
        #expect(parsed?.idOrPath == "group/project")
        #expect(parsed?.suggestedName == "project")
    }

    @Test func webPipelineURL() {
        let parsed = IdentifierParser.parse("https://gitlab.example.com/group/project/-/pipelines/77")
        #expect(parsed?.idOrPath == "group/project")
    }

    @Test func nestedPath() {
        let parsed = IdentifierParser.parse("group/sub/project")
        #expect(parsed?.idOrPath == "group/sub/project")
        #expect(parsed?.apiEncoded == "group%2Fsub%2Fproject")
        #expect(parsed?.suggestedName == "project")
    }

    @Test func emptyAndWhitespace() {
        #expect(IdentifierParser.parse("") == nil)
        #expect(IdentifierParser.parse("   ") == nil)
        #expect(IdentifierParser.parse("  group/project  ")?.idOrPath == "group/project")
    }

    @Test func leadingSlashPathMatchesPlainPath() {
        // Relative paths resolve against the configured base URL; a
        // leading slash must not change the API encoding.
        let plain = IdentifierParser.parse("group/project")
        let slashed = IdentifierParser.parse("/group/project")
        #expect(slashed?.idOrPath == "group/project")
        #expect(slashed?.apiEncoded == plain?.apiEncoded)
        #expect(slashed?.apiEncoded == "group%2Fproject")
    }

    @Test func fullURLHostIsIgnored() {
        // Only the path matters; the host always comes from settings.
        let parsed = IdentifierParser.parse("https://other.example.com/group/project")
        #expect(parsed?.idOrPath == "group/project")
        #expect(parsed?.apiEncoded == "group%2Fproject")
    }
}

struct ProjectStatusLineTests {
    @Test func namesWorstRepository() {
        let line = StateMapper.projectStatusLine(entries: [
            (name: "frontend", assessment: RepoAssessment(state: .success)),
            (name: "backend", assessment: RepoAssessment(state: .unavailable, detail: "нет связи с GitLab: репозиторий не найден, проверь путь вида group/project"))
        ])
        #expect(line == "backend: нет связи с GitLab: репозиторий не найден, проверь путь вида group/project")
    }

    @Test func failedBeatsUnavailableInLine() {
        let line = StateMapper.projectStatusLine(entries: [
            (name: "frontend", assessment: RepoAssessment(state: .unavailable, detail: "нет связи с GitLab")),
            (name: "backend", assessment: RepoAssessment(state: .failed, detail: "прошлый билд упал, залит последний успешный"))
        ])
        #expect(line == "backend: прошлый билд упал, залит последний успешный")
    }

    @Test func buildingNamesBuildingRepository() {
        let line = StateMapper.projectStatusLine(entries: [
            (name: "frontend", assessment: RepoAssessment(state: .success)),
            (name: "backend", assessment: RepoAssessment(state: .building))
        ])
        #expect(line == "backend: идёт сборка")
    }

    @Test func allSuccessOrUnassessedIsNil() {
        #expect(StateMapper.projectStatusLine(entries: [
            (name: "backend", assessment: RepoAssessment(state: .success))
        ]) == nil)
        #expect(StateMapper.projectStatusLine(entries: [
            (name: "backend", assessment: nil)
        ]) == nil)
        #expect(StateMapper.projectStatusLine(entries: []) == nil)
    }
}

struct ConfigCompatibilityTests {
    // Literal 0.1.2-shaped config: no circleSize key. Decoding must
    // keep every field.
    @Test func decodes012Config() throws {
        let json = """
        {
          "baseURLString": "https://gitlab.example.com",
          "pollIntervalSeconds": 45,
          "blinkEnabled": false,
          "projects": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Alpha",
              "repositories": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "identifier": "group/backend",
                  "displayName": "backend"
                },
                {
                  "id": "33333333-3333-3333-3333-333333333333",
                  "identifier": "https://gitlab.example.com/group/frontend",
                  "displayName": "frontend"
                }
              ]
            },
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "name": "Beta",
              "repositories": []
            }
          ]
        }
        """
        let config = try AppConfig.decode(fromJSON: json)
        #expect(config.baseURLString == "https://gitlab.example.com")
        #expect(config.pollIntervalSeconds == 45)
        #expect(config.blinkEnabled == false)
        #expect(config.projects.count == 2)
        #expect(config.projects[0].name == "Alpha")
        #expect(config.projects[0].repositories.count == 2)
        #expect(config.projects[0].repositories[0].identifier == "group/backend")
        #expect(config.projects[0].repositories[1].displayName == "frontend")
        #expect(config.projects[1].name == "Beta")
    }

    // 0.2.0-0.3.0 configs carry circleSize; 0.4.0 removed the setting
    // (circles are always maximum, 18 pt). The key must be ignored,
    // whatever its value, without failing the load.
    @Test func legacyCircleSizeKeyIsIgnored() throws {
        let json = """
        {"baseURLString": "", "pollIntervalSeconds": 30, "blinkEnabled": true, "circleSize": "huge", "projects": []}
        """
        let config = try AppConfig.decode(fromJSON: json)
        #expect(config.projects.isEmpty)
        #expect(TrayCircle.diameter == 18)
    }

    // Literal 0.2.2-shaped config: circleSize present, no
    // stateSymbolsEnabled key. Decoding must keep every field and
    // default the symbols to on (0.4.0 GitLab icon set).
    @Test func decodes022ConfigWithoutStateSymbols() throws {
        let json = """
        {
          "baseURLString": "https://gitlab.example.com",
          "pollIntervalSeconds": 30,
          "blinkEnabled": true,
          "circleSize": "maximum",
          "projects": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Alpha",
              "repositories": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "identifier": "group/backend",
                  "displayName": "backend"
                }
              ]
            }
          ]
        }
        """
        let config = try AppConfig.decode(fromJSON: json)
        #expect(config.stateSymbolsEnabled == true)
        #expect(config.baseURLString == "https://gitlab.example.com")
        #expect(config.blinkEnabled == true)
        #expect(config.projects.count == 1)
        #expect(config.projects[0].repositories[0].identifier == "group/backend")
    }

    @Test func stateSymbolsDefaultOnAndRoundTrip() throws {
        #expect(AppConfig.default.stateSymbolsEnabled == true)
        var config = AppConfig.default
        config.stateSymbolsEnabled = false
        let decoded = try AppConfig.decode(fromJSON: config.encodedJSON())
        #expect(decoded.stateSymbolsEnabled == false)
        #expect(decoded == config)
    }
}

struct StateSymbolTests {
    @Test func symbolMappingByState() {
        #expect(RepoState.success.symbolKind == .checkmark)
        #expect(RepoState.building.symbolKind == .arc)
        #expect(RepoState.failed.symbolKind == .cross)
        #expect(RepoState.attention.symbolKind == .warning)
        #expect(RepoState.unavailable.symbolKind == .slash)
    }

    @Test func symbolGlyphs() {
        #expect(StateSymbolKind.checkmark.glyph == "✓")
        #expect(StateSymbolKind.arc.glyph == "↻")
        #expect(StateSymbolKind.cross.glyph == "×")
        #expect(StateSymbolKind.warning.glyph == "!")
        #expect(StateSymbolKind.slash.glyph == "⊘")
    }

    @Test func onlyAttentionSymbolIsDark() {
        #expect(RepoState.attention.symbolUsesDarkForeground == true)
        #expect(RepoState.failed.symbolUsesDarkForeground == false)
        #expect(RepoState.building.symbolUsesDarkForeground == false)
        #expect(RepoState.success.symbolUsesDarkForeground == false)
        #expect(RepoState.unavailable.symbolUsesDarkForeground == false)
    }
}

struct ConfigEditingTests {
    // Built through JSON decoding so the tests need no Foundation import
    // (Foundation + Testing together break this toolchain's overlay).
    private func sampleConfig() throws -> AppConfig {
        try AppConfig.decode(fromJSON: """
        {
          "baseURLString": "https://gitlab.example.com",
          "pollIntervalSeconds": 30,
          "blinkEnabled": true,
          "projects": [
            {
              "id": "11111111-1111-1111-1111-111111111111",
              "name": "Alpha",
              "repositories": [
                {
                  "id": "22222222-2222-2222-2222-222222222222",
                  "identifier": "group/backend",
                  "displayName": "backend"
                }
              ]
            },
            {
              "id": "44444444-4444-4444-4444-444444444444",
              "name": "Beta",
              "repositories": []
            }
          ]
        }
        """)
    }

    @Test func renameProjectKeepsIdAndRepos() throws {
        var config = try sampleConfig()
        let projectId = config.projects[0].id
        let ok = ConfigEditor.renameProject(in: &config, projectId: projectId, newName: "  Alpha Two  ")
        #expect(ok)
        #expect(config.projects[0].name == "Alpha Two")
        #expect(config.projects[0].id == projectId)
        #expect(config.projects[0].repositories.count == 1)
        #expect(config.projects[1].name == "Beta")
    }

    @Test func renameProjectRejectsEmptyAndUnknown() throws {
        var config = try sampleConfig()
        #expect(!ConfigEditor.renameProject(in: &config, projectId: config.projects[0].id, newName: "   "))
        // Beta's id used against a rename is valid, so use a repo id as a
        // guaranteed-unknown project id.
        #expect(!ConfigEditor.renameProject(in: &config, projectId: config.projects[0].repositories[0].id, newName: "X"))
        #expect(config.projects[0].name == "Alpha")
    }

    @Test func updateRepositoryKeepsRepoId() throws {
        var config = try sampleConfig()
        let repoId = config.projects[0].repositories[0].id
        let ok = ConfigEditor.updateRepository(
            in: &config,
            projectId: config.projects[0].id,
            repositoryId: repoId,
            identifier: "https://gitlab.example.com/other/api",
            displayName: "API"
        )
        #expect(ok)
        let repo = config.projects[0].repositories[0]
        #expect(repo.id == repoId)
        #expect(repo.identifier == "https://gitlab.example.com/other/api")
        #expect(repo.displayName == "API")
    }

    @Test func updateRepositoryEmptyNameFallsBackToSuggested() throws {
        var config = try sampleConfig()
        let ok = ConfigEditor.updateRepository(
            in: &config,
            projectId: config.projects[0].id,
            repositoryId: config.projects[0].repositories[0].id,
            identifier: "group/web",
            displayName: ""
        )
        #expect(ok)
        #expect(config.projects[0].repositories[0].displayName == "web")
    }

    @Test func updateRepositoryRejectsBadIdentifierAndUnknownIds() throws {
        var config = try sampleConfig()
        let projectId = config.projects[0].id
        let repoId = config.projects[0].repositories[0].id
        #expect(!ConfigEditor.updateRepository(in: &config, projectId: projectId, repositoryId: repoId, identifier: "   ", displayName: "x"))
        // Unknown project id: a repository id never matches a project.
        #expect(!ConfigEditor.updateRepository(in: &config, projectId: repoId, repositoryId: repoId, identifier: "group/web", displayName: "x"))
        // Unknown repository id: a project id never matches a repository.
        #expect(!ConfigEditor.updateRepository(in: &config, projectId: projectId, repositoryId: projectId, identifier: "group/web", displayName: "x"))
        #expect(config.projects[0].repositories[0].identifier == "group/backend")
    }
}
