import Foundation

private func statPath(_ path: String, _ info: UnsafeMutablePointer<stat>) -> Int32 {
    return unsafe stat(path, info)
}

// Mutable state is used on `queue` only.
final class LocalAgentSocketWatcher: @unchecked Sendable {
    static let retryDelay: TimeInterval = 5
    static let maxRearms = 16

    @safe struct FileSystem: Sendable {
        var stat: @Sendable (String, UnsafeMutablePointer<stat>) -> Int32
        var open: @Sendable (String) -> Int32

        static let live = unsafe FileSystem(stat: statPath, open: { unsafe Darwin.open($0, O_EVTONLY) })
    }

    private enum Arming {
        case unchanged
        case moved
        case failed
        case denied
    }

    private enum Lookup {
        case found(path: String, device: dev_t, inode: ino_t)
        case missing
        case denied
    }

    let path: String
    private let fileSystem: FileSystem
    private let retryDelay: TimeInterval
    private let queue: DispatchQueue
    private let changed: () -> Void
    private var source: any DispatchSourceFileSystemObject?
    private var watched: (path: String, device: dev_t, inode: ino_t)?
    private var cancelled = false
    private var denied = false
    private let enabled: () -> Bool

    init(path: String, queue: DispatchQueue = DispatchQueue(label: "LocalAgentSocketWatcher", qos: .utility), fileSystem: FileSystem = .live, retryDelay: TimeInterval = LocalAgentSocketWatcher.retryDelay, enabled: @escaping () -> Bool = { LocalAgentClient.isEnabled }, changed: @escaping () -> Void) {
        self.path = path
        self.fileSystem = fileSystem
        self.retryDelay = retryDelay
        self.enabled = enabled
        self.queue = queue
        self.changed = changed
    }

    deinit {
        source?.cancel()
    }

    func start() {
        guard enabled() else {
            return
        }
        queue.async { [weak self] in
            self?.denied = false
            self?.update()
        }
    }

    func cancel() {
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.cancelled = true
            self.source?.cancel()
            self.source = nil
            self.watched = nil
        }
    }

    var watchedDirectory: String? {
        return queue.sync { watched?.path }
    }

    static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return unsafe stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    static func nearestDirectory(of path: String) -> (path: String, device: dev_t, inode: ino_t)? {
        if case let .found(path, device, inode) = lookup(path, fileSystem: .live) {
            return (path, device, inode)
        }
        return nil
    }

    private static func isDenied(_ code: Int32) -> Bool {
        return code == EPERM || code == EACCES
    }

    private static func lookup(_ path: String, fileSystem: FileSystem) -> Lookup {
        var directory = (path as NSString).deletingLastPathComponent
        while !directory.isEmpty {
            var info = stat()
            if unsafe fileSystem.stat(directory, &info) == 0 {
                if (info.st_mode & S_IFMT) == S_IFDIR {
                    return .found(path: directory, device: info.st_dev, inode: info.st_ino)
                }
            } else if errno == EPERM {
                return .denied
            }
            let parent = (directory as NSString).deletingLastPathComponent
            if parent == directory {
                break
            }
            directory = parent
        }
        return .missing
    }

    private func update() {
        guard !cancelled, !denied else {
            return
        }
        var arming = rearm()
        var attempts = 1
        while arming == .moved && attempts < LocalAgentSocketWatcher.maxRearms {
            arming = rearm()
            attempts += 1
        }
        if arming == .denied {
            denied = true
            NSLog("LocalAgentSocketWatcher: access to %@ is denied, not watching it", path)
        } else if arming != .unchanged {
            queue.asyncAfter(deadline: .now() + retryDelay) { [weak self] in
                self?.update()
            }
        }
        changed()
    }

    private func rearm() -> Arming {
        let directory: (path: String, device: dev_t, inode: ino_t)
        switch LocalAgentSocketWatcher.lookup(path, fileSystem: fileSystem) {
        case let .found(path, device, inode):
            directory = (path, device, inode)
        case .missing:
            source?.cancel()
            source = nil
            watched = nil
            return .failed
        case .denied:
            source?.cancel()
            source = nil
            watched = nil
            return .denied
        }
        if let watched, source != nil, watched.path == directory.path, watched.device == directory.device, watched.inode == directory.inode {
            return .unchanged
        }
        let descriptor = fileSystem.open(directory.path)
        guard descriptor >= 0 else {
            let code = errno
            source?.cancel()
            source = nil
            watched = nil
            return LocalAgentSocketWatcher.isDenied(code) ? .denied : .failed
        }
        let next = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: queue)
        next.setEventHandler { [weak self] in
            self?.update()
        }
        next.setCancelHandler {
            close(descriptor)
        }
        next.resume()
        source?.cancel()
        source = next
        watched = directory
        return .moved
    }
}
