import Foundation

struct AppConfig: Codable {
    var apiBaseURL: String
    var apiKey: String
    var model: String
    var autoTranslate: Bool
    var pollIntervalMs: Int
    var settleFrames: Int
    var fontSizeScale: Double
    var overlayOpacity: Double
    var contextWindowSize: Int
    var showStatusBadge: Bool

    static let `default` = AppConfig(
        apiBaseURL: "https://api.deepseek.com/v1",
        apiKey: "",
        model: "deepseek-chat",
        autoTranslate: true,
        pollIntervalMs: 180,
        settleFrames: 2,
        fontSizeScale: 1.0,
        overlayOpacity: 0.98,
        contextWindowSize: 8,
        showStatusBadge: true
    )

    var effectiveAPIKey: String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let env = ProcessInfo.processInfo.environment
        if let k = env["DEEPSEEK_API_KEY"], !k.isEmpty { return k }
        if let k = env["OPENAI_API_KEY"], !k.isEmpty { return k }
        return ""
    }
}

final class ConfigStore {
    static let shared = ConfigStore()

    let configDir: URL
    let configFile: URL
    var config: AppConfig

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.configDir = home.appendingPathComponent(".config/kindle-comic-translator", isDirectory: true)
        self.configFile = configDir.appendingPathComponent("config.json")
        self.config = .default
        load()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: configFile.path) else {
            save()
            return
        }
        do {
            let data = try Data(contentsOf: configFile)
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
            self.config = decoded
        } catch {
            print("[ConfigStore] Failed to load config: \(error)")
        }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(config)
            try data.write(to: configFile, options: .atomic)
        } catch {
            print("[ConfigStore] Failed to save config: \(error)")
        }
    }
}
