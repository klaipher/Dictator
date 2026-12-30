public import Foundation
import AVFoundation
import Speech
import struct Synchronization.Mutex

public enum AIAssistantNativeTranscriber {
    private static let lock = Mutex(())
    private static let installingBox = LocalAgentGuarded<Set<String>>(Set<String>()) // guarded by `lock`
    private static var installing: Set<String> {
        _read { yield installingBox.value }
        _modify { yield &installingBox.value }
    }
    private static let unsupportedBox = LocalAgentGuarded<Set<String>>(Set<String>()) // guarded by `lock`
    private static var unsupported: Set<String> {
        _read { yield unsupportedBox.value }
        _modify { yield &unsupportedBox.value }
    }

    public static var isSupported: Bool {
        if #available(macOS 26, *) {
            return SpeechTranscriber.isAvailable
        }
        return false
    }

    public static func transcribe(url: URL, language: String, timeout: TimeInterval = 20) -> String? {
        guard #available(macOS 26, *), isSupported, !isUnsupported(language) else {
            return nil
        }
        let semaphore = DispatchSemaphore(value: 0)
        let box = Box()
        Task.detached {
            let value = await run(url: url, language: language)
            box.value.withLock { $0 = value }
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeout) == .success else {
            return nil
        }
        return box.value.withLock { $0 }
    }

    private final class Box: Sendable {
        let value = Mutex<String?>(nil)
    }

    private static func isUnsupported(_ language: String) -> Bool {
        return lock.withLock { _ in unsupported.contains(language) }
    }

    private static func mark(_ language: String, unsupported value: Bool) {
        lock.withLock { _ in
            if value {
                unsupported.insert(language)
            }
        }
    }

    @available(macOS 26, *)
    @concurrent private static func run(url: URL, language: String) async -> String? {
        let requested = Locale(identifier: language)
        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
            guard await ready(transcriber, language: language, key: "speech-" + locale.identifier) else {
                return nil
            }
            return await analyze(url: url, module: transcriber, results: transcriber.results.map { ($0.isFinal, String($0.text.characters)) })
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let transcriber = DictationTranscriber(locale: locale, preset: .longDictation)
            guard await ready(transcriber, language: language, key: "dictation-" + locale.identifier) else {
                return nil
            }
            return await analyze(url: url, module: transcriber, results: transcriber.results.map { ($0.isFinal, String($0.text.characters)) })
        }
        mark(language, unsupported: true)
        return nil
    }

    @available(macOS 26, *)
    @concurrent private static func ready(_ module: any SpeechModule, language: String, key: String) async -> Bool {
        switch await AssetInventory.status(forModules: [module]) {
        case .installed:
            return true
        case .unsupported:
            mark(language, unsupported: true)
            return false
        case .supported, .downloading:
            install(module, key: key)
            return false
        @unknown default:
            return false
        }
    }

    @available(macOS 26, *)
    @concurrent private static func analyze<Results: AsyncSequence>(url: URL, module: any SpeechModule, results: Results) async -> String? where Results.Element == (Bool, String), Results: Sendable {
        do {
            let file = try AVAudioFile(forReading: url)
            let analyzer = SpeechAnalyzer(modules: [module])
            async let collected = results.reduce(into: "") { text, result in
                if result.0 {
                    text += result.1
                }
            }
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
            return try await collected.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private static func finishInstall(_ key: String) {
        _ = lock.withLock { _ in installing.remove(key) }
    }

    @available(macOS 26, *)
    private static func install(_ module: any SpeechModule, key: String) {
        let started = lock.withLock { _ in installing.insert(key).inserted }
        guard started else {
            return
        }
        Task.detached {
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                    try await request.downloadAndInstall()
                }
            } catch {
                logFailure("install the speech model", error)
            }
            finishInstall(key)
        }
    }
}
