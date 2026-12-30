public import Foundation
import struct Synchronization.Mutex

public struct AIAgentAccess: Codable, Equatable {
    public enum Level: String, Codable, CaseIterable {
        case full
        case ask
        case readOnly
    }

    public var level: Level
    public var folders: [Int32]

    public init(level: Level = .full, folders: [Int32] = []) {
        self.level = level
        self.folders = folders
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.level = (try? container.decodeIfPresent(Level.self, forKey: .level)) ?? .full
        self.folders = (try? container.decodeIfPresent([Int32].self, forKey: .folders)) ?? []
    }

    public var writeCap: LocalAgentRule? {
        switch level {
        case .full:
            return nil
        case .ask:
            return .confirm
        case .readOnly:
            return .deny
        }
    }

    public static func key(agent: Int?) -> String {
        return agent.map { "agent-\($0)" } ?? "general"
    }
}

// `lock` guards `cached`.
public final class AIAgentAccessStore: @unchecked Sendable {
    public static let fileName = "agent-access.json"
    public static let shared = AIAgentAccessStore()

    private let lock = Mutex(())
    private let url: URL
    private var cached: [String: AIAgentAccess]?

    public init(url: URL = LocalAgentPermissions.defaultURL.deletingLastPathComponent().appendingPathComponent(AIAgentAccessStore.fileName)) {
        self.url = url
    }

    public func access(for key: String) -> AIAgentAccess {
        return lock.withLock { _ in loadLocked()[key] ?? AIAgentAccess() }
    }

    public func set(_ access: AIAgentAccess, for key: String) {
        lock.withLock { _ in
            var all = loadLocked()
            if access == AIAgentAccess() {
                all.removeValue(forKey: key)
            } else {
                all[key] = access
            }
            cached = all
            if let data = try? JSONEncoder().encode(all) {
                attempt("create a folder") { try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true) }
                attempt("write a file") { try data.write(to: url, options: .atomic) }
            }
        }
    }

    private func loadLocked() -> [String: AIAgentAccess] {
        if let cached {
            return cached
        }
        let loaded = (try? Data(contentsOf: url)).flatMap { return try? JSONDecoder().decode([String: AIAgentAccess].self, from: $0) } ?? [:]
        cached = loaded
        return loaded
    }
}

extension LocalAgentPermissions {
    public static let interactiveActions: Set<String> = ["widget_click", "widget_keys", "widget_script", "mini_app_click", "mini_app_button", "close_mini_app", "player_control", "call_control", "voice_chat_control", "download_control", "start_download", "app_icon", "set_app_appearance", "create_app_theme"]

    public static let shortcutWrites: Set<String> = ["save_shortcut", "pin_shortcut"]

    public static func isWrite(_ action: String) -> Bool {
        return LocalAgentPermissions.defaultActions[action] == .confirm || interactiveActions.contains(action) || shortcutWrites.contains(action)
    }

    public func limited(by access: AIAgentAccess, allowedChats: Set<String>?) -> LocalAgentPermissions {
        var result = self
        result.writeCap = access.writeCap
        result.allowedChats = allowedChats
        return result
    }
}
