import XCTest
import CommonCrypto
@testable import LocalAgent

final class AIAssistantKeyRotationTests: LocalAgentTestCase {
    private var _directory: URL?
    private var directory: URL { get throws { try XCTUnwrap(_directory) } }
    private var _builder: URL?
    private var builder: URL { get throws { try XCTUnwrap(_builder) } }
    private var _checker: URL?
    private var checker: URL { get throws { try XCTUnwrap(_checker) } }
    private let previous = Data(repeating: 0x41, count: 32)
    private let current = Data(repeating: 0x42, count: 32)
    private let unrelated = Data(repeating: 0x43, count: 32)
    private let stamp = Date(timeIntervalSince1970: 1_700_000_000)
    private var heldMigrations: (() -> Void)?

    override func setUpWithError() throws {
        AIAssistantStorageLog.setSink { _ in }
        AIAssistantEncryptedStorage.rotationHook = nil
        let temporary = FileManager.default.temporaryDirectory
        _directory = temporary.appendingPathComponent("assistant-rotation-\(UUID().uuidString)").resolvingSymlinksInPath()
        _builder = temporary.appendingPathComponent("assistant-rotation-builder-\(UUID().uuidString)").resolvingSymlinksInPath()
        _checker = temporary.appendingPathComponent("assistant-rotation-checker-\(UUID().uuidString)").resolvingSymlinksInPath()
        for folder in [try XCTUnwrap(directory), try XCTUnwrap(builder), try XCTUnwrap(checker)] {
            attempt("create a folder") { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        }
        AIAssistantEncryptedStorage.setLocked(false)
        AIAssistantEncryptedStorage.configure(rootDirectory: try builder, key: previous, legacyPreferences: nil)
        AIAssistantEncryptedStorage.configure(rootDirectory: try checker, key: current, legacyPreferences: nil)
        try configure(previous)
    }

    override func tearDownWithError() throws {
        releaseMigrations()
        AIAssistantEncryptedStorage.rotationHook = nil
        AIAssistantEncryptedStorage.setLocked(false)
        AIAssistantHistory.flushAll()
        try configure(current)
        AIAssistantEncryptedStorage.waitForMigrations()
        for folder in [try XCTUnwrap(directory), try XCTUnwrap(builder), try XCTUnwrap(checker)] {
            makeWritable(folder)
            FileManager.default.removeIfPresent(at: folder)
        }
    }

    private func configure(_ key: Data, previous: Data? = nil) throws {
        AIAssistantEncryptedStorage.configure(rootDirectory: try directory, key: key, previousKey: previous, legacyPreferences: nil)
    }

    private func rotate() throws {
        try configure(current, previous: previous)
    }

    private func holdMigrations() {
        releaseMigrations()
        heldMigrations = AIAssistantEncryptedStorage.holdMigrations()
    }

    private func releaseMigrations() {
        heldMigrations?()
        heldMigrations = nil
    }

    private var isComplete: Bool {
        get throws {
            return AIAssistantEncryptedStorage.isPreviousKeyMigrationComplete(rootDirectory: try directory)
        }
    }

    private func makeWritable(_ folder: URL) {
        guard let entries = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
        attempt("set file attributes") { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        for case let entry as URL in entries {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: entry.path, isDirectory: &isDirectory), isDirectory.boolValue {
                attempt("set file attributes") { try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: entry.path) }
            }
        }
    }

    private func waitForCompletion(file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date().addingTimeInterval(10)
        while try !isComplete, Date() < deadline {
            AIAssistantEncryptedStorage.waitForMigrations()
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(try isComplete, "the rotation pass did not finish", file: file, line: line)
    }

    private func store(_ text: String, at relative: String, stamped: Bool = true) throws -> URL {
        let file = try directory.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AIAssistantEncryptedStorage.write(Data(text.utf8), to: file)
        if stamped {
            try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        }
        return file
    }

    private func previousBytes(_ text: String, at relative: String) throws -> Data {
        let file = try builder.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AIAssistantEncryptedStorage.write(Data(text.utf8), to: file)
        return try Data(contentsOf: file)
    }

    private func readWithCurrentOnly(_ file: URL) throws -> String {
        let copy = try checker.appendingPathComponent(String(file.path.dropFirst(try directory.path.count + 1)))
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contentsOf: file).write(to: copy)
        return String(decoding: try AIAssistantEncryptedStorage.read(from: copy), as: UTF8.self)
    }

    private func hmac(_ data: Data, key: Data) -> Data {
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { output in
            key.withUnsafeBytes { secret in
                data.withUnsafeBytes { input in
                    CCHmac(CCHmacAlgorithm(kCCHmacAlgSHA256), secret.baseAddress, key.count, input.baseAddress, data.count, output.baseAddress)
                }
            }
        }
        return result
    }

    private func formatOneSealed(_ plain: Data, namespace: String, key: Data) -> Data {
        let fileKey = hmac(Data(("telegram-assistant-storage-v1" + namespace).utf8), key: key)
        let encryptionKey = hmac(Data("encryption".utf8), key: fileKey)
        let iv = Data(repeating: 0x05, count: kCCBlockSizeAES128)
        var output = Data(count: plain.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        _ = output.withUnsafeMutableBytes { out in
            plain.withUnsafeBytes { input in
                encryptionKey.withUnsafeBytes { secret in
                    iv.withUnsafeBytes { vector in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), secret.baseAddress, encryptionKey.count, vector.baseAddress, input.baseAddress, plain.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        output.count = written
        let payload = Data("TGASSISTENC000001".utf8) + iv + output
        return payload + hmac(payload, key: hmac(Data("authentication".utf8), key: fileKey))
    }

    private func isFormatTwo(_ file: URL) throws -> Bool {
        return try Data(contentsOf: file).starts(with: Data("TGASSISTENC000002".utf8))
    }

    private func modified(_ file: URL) throws -> Date? {
        return try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
    }

    func testReadingWithThePreviousKeyNeverRewritesAFileAndOnlyThePassReseals() throws {
        let records = [AIAssistantRecord(id: 1, outgoing: true, text: "sealed before rotation", date: 1)]
        let encoded = try JSONEncoder().encode(records)
        let file = try directory.appendingPathComponent("account-1/ai-assistant/chat-1/history.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AIAssistantEncryptedStorage.write(encoded, to: file)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: file.path)
        let legacy = try directory.appendingPathComponent("account-1/ai-assistant/chat-1/notes.txt")
        try formatOneSealed(Data("format one before rotation".utf8), namespace: "/account-1/ai-assistant/chat-1", key: previous).write(to: legacy)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: legacy.path)
        AIAssistantEncryptedStorage.waitForMigrations()
        let before = try Data(contentsOf: file)
        let legacyBefore = try Data(contentsOf: legacy)
        try configure(current)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: legacy))
        holdMigrations()
        try rotate()
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), encoded)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: legacy), Data("format one before rotation".utf8))
        let history = AIAssistantHistory(directory: file.deletingLastPathComponent())
        XCTAssertTrue(history.isStorageAvailable)
        XCTAssertEqual(history.records, records)
        XCTAssertTrue(AIAssistantDamagedFile.copies(of: file).isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try Data(contentsOf: legacy), legacyBefore)
        XCTAssertFalse(try isComplete)
        releaseMigrations()
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(file), String(decoding: encoded, as: UTF8.self))
        XCTAssertEqual(try readWithCurrentOnly(legacy), "format one before rotation")
        XCTAssertTrue(try isFormatTwo(legacy))
        XCTAssertEqual(try modified(file), stamp)
        XCTAssertEqual(try modified(legacy), stamp)
    }

    func testWritesAfterRotationUseTheCurrentKey() throws {
        let file = try store("old", at: "account-1/ai-assistant/history.json")
        holdMigrations()
        try rotate()
        try AIAssistantEncryptedStorage.write(Data("new".utf8), to: file)
        let created = try directory.appendingPathComponent("account-1/ai-assistant/chat-2/history.json")
        try AIAssistantEncryptedStorage.write(Data("fresh".utf8), to: created)
        XCTAssertEqual(try readWithCurrentOnly(file), "new")
        XCTAssertEqual(try readWithCurrentOnly(created), "fresh")
        releaseMigrations()
        AIAssistantEncryptedStorage.waitForMigrations()
        try configure(previous)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: file))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: created))
    }

    func testTheBackgroundPassResealsAMixedKeyProfileKeepingContentAndModificationTimes() throws {
        let history = try store("chat history", at: "account-1/ai-assistant/chat-2/history.json")
        let conversations = try store("conversation list", at: "account-1/ai-assistant/conversations.json")
        let attachment = try store("private attachment", at: "account-1/ai-assistant/chat-2/file-a.txt")
        let damagedCopy = try store("kept aside", at: "account-1/ai-assistant/chat-2/history.damaged-1700000000.json")
        let hooks = try store("hook outbox", at: "account-1/agent-hook-events.json")
        let archive = try store("legacy prompts", at: "assistant-legacy-prompts.json")
        let formatOne = try directory.appendingPathComponent("account-1/ai-assistant/chat-2/failed-prompt.txt")
        try formatOneSealed(Data("format one".utf8), namespace: "/account-1/ai-assistant/chat-2", key: previous).write(to: formatOne)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: formatOne.path)
        let unrelatedFile = try directory.appendingPathComponent("account-1/other.json")
        try Data("not assistant storage".utf8).write(to: unrelatedFile)
        try configure(current)
        let fresh = try store("already current", at: "account-1/ai-assistant/chat-3/history.json")
        let freshBytes = try Data(contentsOf: fresh)
        AIAssistantEncryptedStorage.waitForMigrations()
        holdMigrations()
        try rotate()
        XCTAssertFalse(try isComplete, "nothing is complete before a pass of this process checked the files")
        releaseMigrations()
        try waitForCompletion()
        let expected: [(URL, String)] = [(history, "chat history"), (conversations, "conversation list"), (attachment, "private attachment"), (damagedCopy, "kept aside"), (hooks, "hook outbox"), (archive, "legacy prompts"), (formatOne, "format one"), (fresh, "already current")]
        for (file, text) in expected {
            XCTAssertEqual(try readWithCurrentOnly(file), text, file.lastPathComponent)
            XCTAssertTrue(try isFormatTwo(file), file.lastPathComponent)
            XCTAssertEqual(try modified(file), stamp, file.lastPathComponent)
        }
        XCTAssertEqual(try Data(contentsOf: fresh), freshBytes)
        XCTAssertEqual(try String(contentsOf: unrelatedFile, encoding: .utf8), "not assistant storage")
    }

    func testAPassInterruptedByACrashLeavesNoStagingFilesAndFinishesLater() throws {
        let pending = try store("still on the previous key", at: "account-1/ai-assistant/chat-1/history.json")
        let hooks = try store("hook outbox", at: "account-1/agent-hook-events.json")
        try configure(current)
        let resealed = try store("already resealed", at: "account-1/ai-assistant/chat-2/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        let resealing = try directory.appendingPathComponent(AIAssistantEncryptedStorage.resealingDirectoryName)
        try FileManager.default.createDirectory(at: resealing, withIntermediateDirectories: true)
        var leftovers = [resealing.appendingPathComponent(UUID().uuidString)]
        for folder in ["account-1", ""] {
            leftovers.append(try directory.appendingPathComponent(folder).appendingPathComponent(".encrypted-" + UUID().uuidString))
        }
        for leftover in leftovers {
            try FileManager.default.copyItem(at: resealed, to: leftover)
        }
        let inFolder = try directory.appendingPathComponent("account-1/ai-assistant/chat-1/.encrypted-" + UUID().uuidString)
        try Data("partial".utf8).write(to: inFolder)
        let foreign = try directory.appendingPathComponent(".encrypted-not-a-staging-file")
        try Data("unrelated".utf8).write(to: foreign)
        try rotate()
        try waitForCompletion()
        for leftover in leftovers {
            XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), leftover.path)
        }
        XCTAssertEqual(try String(contentsOf: foreign, encoding: .utf8), "unrelated")
        XCTAssertEqual(try readWithCurrentOnly(pending), "still on the previous key")
        XCTAssertEqual(try readWithCurrentOnly(hooks), "hook outbox")
        XCTAssertEqual(try readWithCurrentOnly(resealed), "already resealed")
        XCTAssertEqual(try modified(pending), stamp)
    }

    func testCompletionNeedsAPassForTheKeyPairIsNeverReportedWhileLockedAndRestoresRevokeIt() throws {
        _ = try store("first account", at: "account-1/ai-assistant/history.json")
        try rotate()
        try waitForCompletion()
        AIAssistantEncryptedStorage.setLocked(true)
        XCTAssertFalse(try isComplete, "never complete while locked")
        AIAssistantEncryptedStorage.setLocked(false)
        try waitForCompletion()
        try configure(current, previous: unrelated)
        XCTAssertFalse(try isComplete, "the result belongs to one key pair")
        AIAssistantEncryptedStorage.waitForMigrations()
        try rotate()
        try waitForCompletion()

        let restoredBytes = try previousBytes("restored from a backup", at: "account-2/ai-assistant/chat-4/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        holdMigrations()
        let restored = try directory.appendingPathComponent("account-2/ai-assistant/chat-4/history.json")
        try FileManager.default.createDirectory(at: restored.deletingLastPathComponent(), withIntermediateDirectories: true)
        try restoredBytes.write(to: restored)
        XCTAssertFalse(try isComplete, "a restored folder revokes completion at once")
        releaseMigrations()
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(restored), "restored from a backup")

        let replaced = try directory.appendingPathComponent("account-1/ai-assistant/history.json")
        let singleBytes = try previousBytes("single restored file", at: "account-1/ai-assistant/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        holdMigrations()
        try singleBytes.write(to: replaced)
        XCTAssertFalse(try isComplete, "a single file restored in place revokes completion at once")
        releaseMigrations()
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(replaced), "single restored file")
    }

    func testReadingAFileThatStillNeedsThePreviousKeyRevokesCompletion() throws {
        _ = try store("resealed", at: "account-1/ai-assistant/history.json")
        let outside = try store("outside the assistant folders", at: "chat-9/history.json")
        try rotate()
        try waitForCompletion()
        AIAssistantEncryptedStorage.waitForMigrations()
        holdMigrations()
        XCTAssertTrue(try isComplete)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: outside), Data("outside the assistant folders".utf8))
        XCTAssertFalse(try isComplete)
    }

    func testAFileThatCannotBeResealedKeepsCompletionFalseUntilItIs() throws {
        let file = try store("locked folder", at: "account-1/ai-assistant/chat-5/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: file.deletingLastPathComponent().path)
        let finished = expectation(forNotification: AIAssistantEncryptedStorage.previousKeyMigrationDidFinish, object: nil) { [directory = try directory] notification in
            return notification.userInfo?["root"] as? String == directory.path && notification.userInfo?["complete"] as? Bool == false
        }
        try rotate()
        wait(for: [finished], timeout: 10)
        AIAssistantEncryptedStorage.waitForMigrations()
        XCTAssertFalse(try isComplete)
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: file), Data("locked folder".utf8))
        XCTAssertThrowsError(try readWithCurrentOnly(file))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.deletingLastPathComponent().path)
        AIAssistantEncryptedStorage.setLocked(true)
        AIAssistantEncryptedStorage.setLocked(false)
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(file), "locked folder")
        XCTAssertEqual(try modified(file), stamp)
    }

    func testWithoutThePreviousKeyAFileThatNeedsItIsKeptUnreadableAndUntouched() throws {
        let folder = try directory.appendingPathComponent("account-1/ai-assistant")
        let conversations = AIAssistantConversations(directory: folder)
        let chat = conversations.create(title: "Before rotation")
        let historyFolder = conversations.historyDirectory(chat.id)
        AIAssistantHistory(directory: historyFolder).append(outgoing: true, text: "must survive")
        AIAssistantHistory.flushAll()
        let file = historyFolder.appendingPathComponent("history.json")
        let before = try Data(contentsOf: file)
        let listBefore = try Data(contentsOf: folder.appendingPathComponent("conversations.json"))
        try configure(current)
        AIAssistantEncryptedStorage.waitForMigrations()
        AIAssistantEncryptedStorage.migrateRoot(try directory.path)
        let unreadable = AIAssistantHistory(directory: historyFolder)
        XCTAssertFalse(unreadable.isBlank)
        unreadable.append(outgoing: true, text: "must not replace the history")
        unreadable.clear()
        AIAssistantHistory.flushAll()
        let list = AIAssistantConversations(directory: folder)
        XCTAssertNil(list.createUnselected(title: "must not replace the list", agent: 1))
        XCTAssertFalse(list.delete(chat.id))
        XCTAssertFalse(try isComplete)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("conversations.json")), listBefore)
        XCTAssertTrue(AIAssistantDamagedFile.copies(of: file).isEmpty)
        try rotate()
        XCTAssertTrue(unreadable.reloadIfUnavailable())
        XCTAssertEqual(unreadable.records.map(\.text), ["must survive"])
        XCTAssertTrue(list.reloadIfUnavailable())
        XCTAssertEqual(list.conversation(chat.id)?.title, "Before rotation")
        try waitForCompletion()
        XCTAssertTrue(try readWithCurrentOnly(file).contains("must survive"))
    }

    func testAFileNeitherKeyOpensStaysAsItIsAndDoesNotHoldBackCompletion() throws {
        let good = try store("readable", at: "account-1/ai-assistant/history.json")
        let broken = try store("broken", at: "account-1/ai-assistant/chat-6/history.json")
        var bytes = try Data(contentsOf: broken)
        bytes[bytes.count - 3] ^= 0x10
        try bytes.write(to: broken)
        try configure(unrelated)
        let foreign = try store("other profile", at: "account-1/ai-assistant/chat-7/history.json")
        let foreignBytes = try Data(contentsOf: foreign)
        try configure(previous)
        AIAssistantEncryptedStorage.waitForMigrations()
        try rotate()
        try waitForCompletion()
        XCTAssertEqual(try Data(contentsOf: broken), bytes)
        XCTAssertEqual(try Data(contentsOf: foreign), foreignBytes)
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: broken))
        XCTAssertThrowsError(try AIAssistantEncryptedStorage.read(from: foreign))
        XCTAssertNil(AIAssistantHistory(directory: broken.deletingLastPathComponent()).records.first)
        XCTAssertEqual(try Data(contentsOf: broken), bytes)
        XCTAssertEqual(try readWithCurrentOnly(good), "readable")
    }

    func testWritesDuringThePassAreNeverLostAndEveryFileEndsOnTheCurrentKey() throws {
        var files: [URL] = []
        for index in 0 ..< 60 {
            files.append(try store("v0-\(index)", at: "account-1/ai-assistant/chat-\(index % 6)/f\(index).json", stamped: false))
        }
        files.append(try store("v0-\(files.count)", at: "account-1/agent-hook-events.json", stamped: false))
        AIAssistantEncryptedStorage.waitForMigrations()
        var latest: [Int: String] = [:]
        let latestLock = NSLock()
        try rotate()
        let group = DispatchGroup()
        for worker in 0 ..< 4 {
            DispatchQueue.global().async(group: group) {
                for step in 0 ..< 60 {
                    let index = (step * 4 + worker) % files.count
                    let text = "w\(worker)-s\(step)"
                    latestLock.lock()
                    if (try? AIAssistantEncryptedStorage.write(Data(text.utf8), to: files[index])) != nil { latest[index] = text }
                    latestLock.unlock()
                }
            }
        }
        group.wait()
        try waitForCompletion()
        for (index, file) in files.enumerated() {
            XCTAssertEqual(try readWithCurrentOnly(file), latest[index] ?? "v0-\(index)", file.lastPathComponent)
        }
    }

    func testACopyKeptAsideWhileThePassRunsEndsOnTheCurrentKey() throws {
        let history = try store("kept", at: "account-1/ai-assistant/chat-2/history.json")
        _ = try store("other", at: "account-1/ai-assistant/chat-3/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        let copy = LocalAgentSetting<URL?>(nil)
        AIAssistantEncryptedStorage.rotationHook = { stage in
            guard stage == "listed", copy.value == nil else { return }
            copy.value = AIAssistantDamagedFile.setAside(history, keepingOriginal: true)
        }
        try rotate()
        try waitForCompletion()
        let kept = try XCTUnwrap(copy.value)
        XCTAssertEqual(try readWithCurrentOnly(kept), "kept")
        XCTAssertEqual(try readWithCurrentOnly(history), "kept")
    }

    func testKeepingACopyAsideAfterThePassCheckedEverythingRevokesThatPass() throws {
        let history = try store("kept", at: "account-1/ai-assistant/chat-3/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        let copy = LocalAgentSetting<URL?>(nil)
        AIAssistantEncryptedStorage.rotationHook = { stage in
            guard stage == "verified", copy.value == nil else { return }
            copy.value = AIAssistantDamagedFile.setAside(history, keepingOriginal: true)
        }
        let revoked = expectation(forNotification: AIAssistantEncryptedStorage.previousKeyMigrationDidFinish, object: nil) { [directory = try directory] notification in
            return notification.userInfo?["root"] as? String == directory.path && notification.userInfo?["complete"] as? Bool == false
        }
        try rotate()
        wait(for: [revoked], timeout: 10)
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(try XCTUnwrap(copy.value)), "kept")
    }

    func testAPreviousKeyFileAppearingAfterThePassCheckedEverythingIsNotReportedComplete() throws {
        _ = try store("first", at: "account-1/ai-assistant/history.json")
        let late = try directory.appendingPathComponent("account-1/ai-assistant/chat-8/history.json")
        let lateBytes = try previousBytes("arrived late", at: "account-1/ai-assistant/chat-8/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        let fired = LocalAgentSetting<Bool>(false)
        AIAssistantEncryptedStorage.rotationHook = { stage in
            guard stage == "verified", !fired.value else { return }
            fired.value = true
            attempt("create a folder") { try FileManager.default.createDirectory(at: late.deletingLastPathComponent(), withIntermediateDirectories: true) }
            attempt("write a file") { try lateBytes.write(to: late) }
        }
        try rotate()
        AIAssistantEncryptedStorage.waitForMigrations()
        holdMigrations()
        XCTAssertTrue(fired.value)
        XCTAssertFalse(try isComplete)
        releaseMigrations()
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(late), "arrived late")
    }

    func testResealingABigFileKeepsOtherStorageCallsFast() throws {
        let file = try directory.appendingPathComponent("account-1/ai-assistant/file-big.bin")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AIAssistantEncryptedStorage.write(Data(count: 96 << 20), to: file)
        let probe = try directory.appendingPathComponent("account-1/ai-assistant/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        try rotate()
        var worst: TimeInterval = 0
        var samples = 0
        let start = Date()
        var finished = false
        while !finished, Date().timeIntervalSince(start) < 30 {
            let began = Date()
            _ = AIAssistantEncryptedStorage.isAvailable(for: probe)
            finished = try isComplete
            worst = max(worst, Date().timeIntervalSince(began))
            samples += 1
            usleep(500)
        }
        XCTAssertTrue(finished)
        XCTAssertGreaterThan(samples, 20)
        XCTAssertLessThan(worst, 0.25)
        XCTAssertTrue(try isFormatTwo(file))
    }

    func testAFileOutsideTheAssistantFoldersThatNeededThePreviousKeyIsResealedBeforeCompletion() throws {
        _ = try store("inside", at: "account-1/ai-assistant/history.json")
        let outside = try store("outside", at: "account-1/other-store/data.json")
        let removed = try store("removed later", at: "account-1/other-store/old.json")
        try rotate()
        try waitForCompletion()
        XCTAssertThrowsError(try readWithCurrentOnly(outside))
        holdMigrations()
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: outside), Data("outside".utf8))
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: removed), Data("removed later".utf8))
        try FileManager.default.removeItem(at: removed)
        XCTAssertFalse(try isComplete)
        releaseMigrations()
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(outside), "outside")
        AIAssistantEncryptedStorage.setLocked(true)
        AIAssistantEncryptedStorage.setLocked(false)
        try waitForCompletion()
        XCTAssertEqual(try readWithCurrentOnly(outside), "outside")
    }

    func testOneFileThatCannotBeResealedDoesNotHoldBackTheOthers() throws {
        let stuck = try store("stuck", at: "account-1/ai-assistant/chat-1/history.json")
        let movable = try store("movable", at: "account-1/ai-assistant/chat-2/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: stuck.deletingLastPathComponent().path)
        let finished = expectation(forNotification: AIAssistantEncryptedStorage.previousKeyMigrationDidFinish, object: nil) { [directory = try directory] notification in
            return notification.userInfo?["root"] as? String == directory.path && notification.userInfo?["complete"] as? Bool == false
        }
        try rotate()
        wait(for: [finished], timeout: 10)
        AIAssistantEncryptedStorage.waitForMigrations()
        XCTAssertFalse(try isComplete)
        XCTAssertEqual(try readWithCurrentOnly(movable), "movable")
        XCTAssertThrowsError(try readWithCurrentOnly(stuck))
        XCTAssertEqual(try AIAssistantEncryptedStorage.read(from: stuck), Data("stuck".utf8))
    }

    func testStorageDeletionsWaitWhileAResealedFileIsMovedIntoPlace() throws {
        _ = try store("resealed", at: "account-1/ai-assistant/chat-1/history.json")
        let victim = try directory.appendingPathComponent("account-1/ai-assistant/chat-1/web-1.snapshot")
        try Data("snapshot".utf8).write(to: victim)
        AIAssistantEncryptedStorage.waitForMigrations()
        let waited = LocalAgentSetting<Bool?>(nil)
        let done = DispatchSemaphore(value: 0)
        AIAssistantEncryptedStorage.rotationHook = { stage in
            guard stage == "renaming", waited.value == nil else { return }
            DispatchQueue.global().async {
                AIAssistantEncryptedStorage.removeItem(at: victim)
                done.signal()
            }
            waited.value = done.wait(timeout: .now() + 0.3) == .timedOut && FileManager.default.fileExists(atPath: victim.path)
        }
        try rotate()
        try waitForCompletion()
        XCTAssertEqual(waited.value, true)
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(FileManager.default.fileExists(atPath: victim.path))
    }

    func testAFileOrFolderDeletedWhileItIsResealedIsNotBroughtBack() throws {
        let page = try store("delete me", at: "account-1/ai-assistant/chat-4/web-1.html")
        let history = try store("folder", at: "account-1/ai-assistant/chat-5/history.json")
        AIAssistantEncryptedStorage.waitForMigrations()
        let fired = LocalAgentSetting<Bool>(false)
        AIAssistantEncryptedStorage.rotationHook = { stage in
            guard stage == "staged", !fired.value else { return }
            fired.value = true
            AIAssistantEncryptedStorage.remove(page)
            AIAssistantHistory.removeDirectory(history.deletingLastPathComponent())
        }
        try rotate()
        try waitForCompletion()
        XCTAssertTrue(fired.value)
        XCTAssertFalse(FileManager.default.fileExists(atPath: page.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.deletingLastPathComponent().path))
        AIAssistantEncryptedStorage.waitForMigrations()
        XCTAssertFalse(FileManager.default.fileExists(atPath: try directory.appendingPathComponent(AIAssistantEncryptedStorage.resealingDirectoryName).path))
    }
}
