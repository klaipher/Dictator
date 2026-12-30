public import Foundation
import Darwin
import struct Synchronization.Mutex

public enum AIAssistantCallAudio {
    static let folderName = "assistant-call-audio"
    private static let baseSetting = LocalAgentSetting<URL>(FileManager.default.temporaryDirectory)
    static var base: URL {
        get { return baseSetting.value }
        set { baseSetting.value = newValue }
    }
    private static let legacyAgeSetting = LocalAgentSetting<TimeInterval>(600)
    static var legacyAge: TimeInterval {
        get { return legacyAgeSetting.value }
        set { legacyAgeSetting.value = newValue }
    }
    private static let lock = Mutex(())
    private static let sessionBox = LocalAgentGuarded<URL?>(nil) // guarded by `lock`
    private static var session: URL? {
        _read { yield sessionBox.value }
        _modify { yield &sessionBox.value }
    }
    private static let inUseBox = LocalAgentGuarded<Set<String>>(Set<String>()) // guarded by `lock`
    private static var inUse: Set<String> {
        _read { yield inUseBox.value }
        _modify { yield &inUseBox.value }
    }
    private static let observerBox = LocalAgentGuarded<any NSObjectProtocol?>(nil) // guarded by `lock`
    private static var observer: any NSObjectProtocol? {
        _read { yield observerBox.value }
        _modify { yield &observerBox.value }
    }
    private static let sweepQueue = DispatchQueue(label: "telegram.assistant.call-audio-sweep", qos: .utility)

    static var root: URL {
        return base.appendingPathComponent(folderName)
    }

    public static func prepare() {
        lock.withLock { _ in
            guard observer == nil else { return }
            scheduleSweep(base: base)
            observer = NotificationCenter.default.addObserver(forName: Notification.Name("NSApplicationWillTerminateNotification"), object: nil, queue: nil) { _ in
                removeSession()
            }
        }
    }

    static func scheduleSweep(base: URL) {
        sweepQueue.async {
            sweep(base: base)
        }
    }

    static func waitForSweeps() {
        sweepQueue.sync {}
    }

    static func holdSweeps() -> () -> Void {
        let entered = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        sweepQueue.async {
            entered.signal()
            gate.wait()
        }
        entered.wait()
        return { gate.signal() }
    }

    static func sweep() {
        sweep(base: base)
    }

    static func sweep(base: URL) {
        let manager = FileManager.default
        let root = base.appendingPathComponent(folderName)
        if let names = try? manager.contentsOfDirectory(atPath: root.path) {
            for name in names {
                guard let prefix = name.split(separator: "-").first, let pid = Int32(prefix, radix: 10), pid > 0, pid != getpid() else { continue }
                if kill(pid, 0) != 0, errno == ESRCH { manager.removeIfPresent(at: root.appendingPathComponent(name)) }
            }
        }
        guard let names = try? manager.contentsOfDirectory(atPath: base.path) else {
            return
        }
        for name in names where name.hasPrefix("ai-assistant-call-") || name.hasPrefix("ai-assistant-live-") {
            let path = base.appendingPathComponent(name).path
            let modified = (try? manager.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? .distantPast
            if Date().timeIntervalSince(modified) > legacyAge { manager.removeIfPresent(atPath: path) }
        }
    }

    public static func makeDirectory() throws -> URL {
        return try lock.withLock { _ in
            let manager = FileManager.default
            try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            let current: URL
            if let session, manager.fileExists(atPath: session.path) {
                current = session
            } else {
                current = root.appendingPathComponent("\(getpid())-" + UUID().uuidString)
                try manager.createDirectory(at: current, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                session = current
            }
            let call = current.appendingPathComponent("call-" + UUID().uuidString)
            try manager.createDirectory(at: call, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            inUse.insert(call.lastPathComponent)
            return call
        }
    }

    public static func release(_ directory: URL) {
        lock.withLock { _ in
            inUse.remove(directory.lastPathComponent)
            FileManager.default.removeIfPresent(at: directory)
        }
    }

    public static func removeUnused() {
        lock.withLock { _ in
            guard let session, let entries = try? FileManager.default.contentsOfDirectory(at: session, includingPropertiesForKeys: nil) else { return }
            for entry in entries where !inUse.contains(entry.lastPathComponent) {
                FileManager.default.removeIfPresent(at: entry)
            }
        }
    }

    static func removeSession() {
        lock.withLock { _ in
            if let session {
                FileManager.default.removeIfPresent(at: session)
            }
            session = nil
            inUse.removeAll()
        }
    }
}
