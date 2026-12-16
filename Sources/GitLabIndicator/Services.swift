import Foundation
import Security
import GitLabIndicatorCore

// MARK: - Keychain

enum KeychainStore {
    private static let service = "com.sergey.gitlabindicator"
    private static let account = "gitlab-token"

    static func save(token: String) -> Bool {
        guard let data = token.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Config persistence

enum ConfigStore {
    static var configURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base.appendingPathComponent("GitLabIndicator", isDirectory: true)
            .appendingPathComponent("config.json")
    }

    static func load() -> AppConfig {
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return .default
        }
        return config
    }

    static func save(_ config: AppConfig) {
        let url = configURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}

// MARK: - GitLab API

enum GitLabAPIError: Error {
    case invalidBaseURL
    case invalidIdentifier
    case http(Int)
    case network
    case decoding
}

struct GitLabClient {
    var baseURLString: String
    var token: String?

    func fetchPipelines(identifier rawIdentifier: String) async throws -> [Pipeline] {
        let base = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let baseURL = URL(string: base), baseURL.scheme != nil, baseURL.host != nil else {
            throw GitLabAPIError.invalidBaseURL
        }
        guard let parsed = IdentifierParser.parse(rawIdentifier) else {
            throw GitLabAPIError.invalidIdentifier
        }
        let urlString = "\(base)/api/v4/projects/\(parsed.apiEncoded)/pipelines?ref=main&per_page=5&order_by=id&sort=desc"
        guard let url = URL(string: urlString) else {
            throw GitLabAPIError.invalidBaseURL
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        if let token, !token.isEmpty {
            request.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw GitLabAPIError.network
        }
        guard let http = response as? HTTPURLResponse else {
            throw GitLabAPIError.network
        }
        guard http.statusCode == 200 else {
            throw GitLabAPIError.http(http.statusCode)
        }
        do {
            return try Pipeline.decodeList(from: data)
        } catch {
            throw GitLabAPIError.decoding
        }
    }

    static func detail(for error: GitLabAPIError) -> String {
        switch error {
        case .invalidBaseURL:
            return "нет связи с GitLab: проверь адрес API"
        case .invalidIdentifier:
            return "нет связи с GitLab: неверный идентификатор репозитория"
        case .http(401), .http(403):
            return "нет связи с GitLab: токен отклонён"
        case .http(404):
            return "нет связи с GitLab: репозиторий не найден, проверь путь вида group/project"
        case .http(let code):
            return "нет связи с GitLab: HTTP \(code)"
        case .network:
            return "нет связи с GitLab"
        case .decoding:
            return "нет связи с GitLab: непонятный ответ API"
        }
    }
}
