public import Foundation
import Carbon
import struct Synchronization.Mutex

public enum LocalAgentLanguages {
    private static let aliases: [String: String] = ["nb": "no", "iw": "he", "fil": "tl", "jv": "jw"]

    public static func whisperCode(_ identifier: String) -> String? {
        let base = identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { String($0).lowercased() } ?? ""
        guard (2 ... 3).contains(base.count), base.allSatisfy({ $0.isLetter && $0.isASCII }) else {
            return nil
        }
        return aliases[base] ?? base
    }

    public static func candidates(preferred: [String] = Locale.preferredLanguages, keyboards: [String] = keyboardLanguages()) -> [String] {
        var result: [String] = []
        for identifier in preferred + keyboards {
            if let code = whisperCode(identifier), !result.contains(code) {
                result.append(code)
            }
        }
        return result
    }

    private static let cacheLock = Mutex(())
    private static let cachedKeyboardsBox = LocalAgentGuarded<[String]>([]) // guarded by `cacheLock`
    private static var cachedKeyboards: [String] {
        _read { yield cachedKeyboardsBox.value }
        _modify { yield &cachedKeyboardsBox.value }
    }

    public static func keyboardLanguages() -> [String] {
        guard Thread.isMainThread else {
            return cacheLock.withLock { _ in cachedKeyboards }
        }
        let result = readKeyboardLanguages()
        cacheLock.withLock { _ in cachedKeyboards = result }
        return result
    }

    private static func readKeyboardLanguages() -> [String] {
        guard let list = unsafe TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        var result: [String] = []
        for source in list {
            guard let category = property(source, kTISPropertyInputSourceCategory) as? String, category == (kTISCategoryKeyboardInputSource as String) else {
                continue
            }
            if let languages = property(source, kTISPropertyInputSourceLanguages) as? [String], let first = languages.first {
                result.append(first)
            }
        }
        return result
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let pointer = unsafe TISGetInputSourceProperty(source, key) else {
            return nil
        }
        return unsafe Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue()
    }
}
