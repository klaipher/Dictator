import XCTest
@testable import HarnessCore

final class BackgroundPluginTests: XCTestCase {
    private var _root: URL?
    private var root: URL { get throws { try XCTUnwrap(_root) } }
    private var _harness: Harness?
    private var harness: Harness { get throws { try XCTUnwrap(_harness) } }
    override func setUpWithError() throws {
        _root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("harness-background-\(UUID().uuidString)")
        _harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: "org.telegram.agent-harness.tests.\(getpid())"))
        try harness.handlesSignals = false
        try FileManager.default.createDirectory(at: harness.paths.vm, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: try harness.paths.baseDisk.path, contents: Data(count: 4096))
        try JSONSerialization.data(withJSONObject: ["version": GuestScripts.imageVersion]).write(to: harness.paths.imageInfo)
    }

    override func tearDownWithError() throws {
        _harness = nil
        FileManager.default.removeIfPresent(at: try root)
    }

    private func parses(_ script: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let process = Process()
        let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-n"]
        process.standardInput = input
        try process.run()
        input.fileHandleForWriting.write(Data(script.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, file: file, line: line)
    }

    func testAnAppUpdateWaitsUntilSetupAndTheBackgroundInstallsFinish() throws {
        for phase in [HarnessPhase.provisioning, .installingPlugin, .starting] {
            XCTAssertTrue(Harness.holdsAppUpdate(phase: phase, backgroundInstalling: false), "\(phase): a restart now would cut the agent's computer off in the middle of its setup")
        }
        for phase in [HarnessPhase.notProvisioned, .stopped, .ready, .failed] {
            XCTAssertFalse(Harness.holdsAppUpdate(phase: phase, backgroundInstalling: false), "\(phase)")
            XCTAssertTrue(Harness.holdsAppUpdate(phase: phase, backgroundInstalling: true), "\(phase): Toolbox and Deep Memory still install on the agent's disk")
        }
        XCTAssertFalse(try harness.holdsAppUpdate)
        let plugins = HarnessPlugins.defaults.compactMap(HarnessPlugins.plugin(id:))
        try harness.beginBackgroundInstalls(plugins)
        XCTAssertTrue(try harness.holdsAppUpdate)
        try harness.stopBackgroundInstalls()
        XCTAssertFalse(try harness.holdsAppUpdate, "an install the VM stop interrupted continues at the next start, so it no longer holds the update")
    }

    func testTheAgentStartsWithoutWaitingForTheDefaultPluginsWhenTheVMHasInternet() {
        var config = HarnessConfig.default
        XCTAssertTrue(Harness.installsDefaultsInBackground(config))
        config.internet = false
        XCTAssertFalse(Harness.installsDefaultsInBackground(config), "without a network device the VM can't download them while the agent runs, so they install before it starts as before")
    }

    func testBackgroundStepsLeaveTheCountdownAndOutliveTheSetup() {
        let start = Date(timeIntervalSince1970: 1000)
        var setup = SetupProgress(at: start, plugins: [], background: HarnessPlugins.defaults)
        XCTAssertEqual(setup.remaining(at: start), SetupProgress(at: start, plugins: []).remaining(at: start), "the countdown is the agent's own path, as if there were no plugins")
        XCTAssertEqual(setup.installingInBackground.map(\.step), [.toolbox, .memory])
        XCTAssertEqual(setup[.memory].state, .pending)
        setup.apply(guestLine: GuestScripts.provisionSucceeded, at: start)
        XCTAssertEqual(setup[.memory].state, .pending, "the clean snapshot doesn't wait for them")
        setup.begin(.toolbox, at: start)
        setup.begin(.memory, at: start)
        XCTAssertEqual(setup.left(.memory, at: start), 0)
        setup.complete(at: start.addingTimeInterval(200))
        XCTAssertTrue(setup.isFinished)
        XCTAssertEqual(setup.fraction(at: start), 1)
        XCTAssertEqual(setup[.toolbox].state, .active, "the agent is ready while they still install")
        XCTAssertTrue(setup.apply(guestLine: "plugin toolbox: installed"))
        XCTAssertTrue(setup.apply(guestLine: "plugin memory: failed: Hindsight did not start"))
        XCTAssertEqual(setup[.toolbox].state, .done)
        XCTAssertEqual(setup[.memory].state, .failed)
        XCTAssertTrue(setup.installingInBackground.isEmpty)
        XCTAssertEqual(SetupProgress.typicalMinutes, Int((SetupProgress(background: HarnessPlugins.defaults).remaining() / 60).rounded()), "the time promised up front is the agent's own critical path")
    }

    func testBackgroundInstallsAreRecordedAsOnlyOnTheAgentsDisk() throws {
        let toolbox = try XCTUnwrap(harness.resolvedPlugin(id: HarnessPlugins.toolboxId))
        let memory = try XCTUnwrap(harness.resolvedPlugin(id: HarnessPlugins.memoryId))
        XCTAssertEqual(try harness.backgroundDefaultPlugins().map(\.id), [HarnessPlugins.toolboxId, HarnessPlugins.memoryId])
        try harness.startSetup(plugins: [], background: HarnessPlugins.defaults)
        try harness.beginBackgroundInstalls([toolbox, memory])
        XCTAssertEqual(try harness.backgroundInstalls.map(\.id), [HarnessPlugins.toolboxId, HarnessPlugins.memoryId])
        XCTAssertEqual(try harness.setupProgress?[.toolbox].state, .active)
        try harness.handleBackgroundInstall("plugin toolbox: installing system packages", plugins: [toolbox, memory])
        XCTAssertEqual(try harness.backgroundInstalls.first?.detail, "Installing system packages")
        try harness.setPhase(.ready)
        XCTAssertEqual(try harness.setupProgress?.isFinished, true)
        try harness.handleBackgroundInstall("plugin toolbox: installed", plugins: [toolbox, memory])
        XCTAssertEqual(try harness.setupProgress?[.toolbox].state, .done, "the finished setup still follows the background installs")
        let record = try XCTUnwrap(harness.plugins.installed[HarnessPlugins.toolboxId])
        XCTAssertEqual(record.diskOnly, true)
        XCTAssertEqual(record.signature, HarnessPlugins.signature(toolbox))
        XCTAssertFalse(try harness.pendingDefaultPlugins().contains { $0.id == HarnessPlugins.toolboxId }, "an installed plugin never blocks a start")
        XCTAssertTrue(try harness.backgroundDefaultPlugins().contains { $0.id == HarnessPlugins.toolboxId }, "every boot checks that the disk still has it")
        try harness.handleBackgroundInstall("plugin memory: failed: Hindsight did not start", plugins: [toolbox, memory])
        XCTAssertEqual(try harness.backgroundInstalls.map(\.failure), ["Hindsight did not start"], "a failure stays on Home with its reason instead of a step that never ends")
        XCTAssertNil(try harness.plugins.installed[HarnessPlugins.memoryId])
        XCTAssertFalse(try harness.backgroundDefaultPlugins().contains { $0.id == HarnessPlugins.memoryId }, "a failed install waits before it is tried again")
        try harness.forgetDiskOnlyPlugins()
        XCTAssertNil(try harness.plugins.installed[HarnessPlugins.toolboxId], "a disk made from the clean snapshot doesn't have it")
    }

    func testAPluginAlreadyOnTheDiskIsRecordedWithoutAnInstall() throws {
        let toolbox = try XCTUnwrap(harness.resolvedPlugin(id: HarnessPlugins.toolboxId))
        try harness.beginBackgroundInstalls([toolbox])
        try harness.handleBackgroundInstall("plugin toolbox: present", plugins: [toolbox])
        XCTAssertEqual(try harness.plugins.installed[HarnessPlugins.toolboxId]?.diskOnly, true)
        XCTAssertTrue(try harness.backgroundInstalls.isEmpty)
        try harness.beginBackgroundInstalls([toolbox])
        try harness.handleBackgroundInstall(Harness.backgroundStartFailure, plugins: [toolbox])
        XCTAssertEqual(try harness.backgroundInstalls.first?.failure, Harness.backgroundStartReason, "a launcher that couldn't start ends the wait")
    }

    func testPluginsInTheCleanSnapshotAreLeftAlone() throws {
        let toolbox = try XCTUnwrap(harness.resolvedPlugin(id: HarnessPlugins.toolboxId))
        var store = PluginStore()
        store.installed[HarnessPlugins.toolboxId] = PluginStore.Record(version: toolbox.version, installedAt: Date(), signature: HarnessPlugins.signature(toolbox))
        try store.save(to: harness.paths.plugins)
        XCTAssertEqual(try harness.backgroundDefaultPlugins().map(\.id), [HarnessPlugins.memoryId])
        try harness.forgetDiskOnlyPlugins()
        XCTAssertNotNil(try harness.plugins.installed[HarnessPlugins.toolboxId])
        let legacy = Data(#"{"toolbox":{"version":1,"installedAt":"2026-11-01T10:00:00Z","signature":"abc"}}"#.utf8)
        let url = try root.appendingPathComponent("legacy-plugins.json")
        try legacy.write(to: url)
        XCTAssertNil(PluginStore.load(from: url).installed[HarnessPlugins.toolboxId]?.diskOnly, "records written before background installs are in the snapshot")
    }

    func testTheBackgroundScriptChecksTheDiskThenInstallsWhatIsMissing() throws {
        let plugins = try HarnessPlugins.defaults.compactMap { try harness.resolvedPlugin(id: $0) }
        let script = HarnessPlugins.backgroundScript(plugins)
        try parses(script)
        for plugin in plugins {
            XCTAssertTrue(script.contains("\(HarnessPlugins.defaultMarkers)/\(plugin.id) 2>/dev/null)\" = \(HarnessPlugins.signature(plugin)) ]; then report \"plugin \(plugin.id): present\""), plugin.id)
            XCTAssertTrue(script.contains("report \"plugin \(plugin.id): installed\""), plugin.id)
        }
        XCTAssertTrue(script.contains("tail -n 30 /var/log/harness-hindsight/hindsight.log"), "a memory failure shows Hindsight's own log")
        let started = try XCTUnwrap(script.range(of: "systemctl start harness-hindsight.service harness-hindsight-listener.service"), "deep memory starts without a restart")
        XCTAssertLessThan(started.lowerBound, try XCTUnwrap(script.range(of: "report \"plugin memory: installed\"")).lowerBound, "it runs before Dictator starts using it")
        let launcher = HarnessPlugins.backgroundLauncher(plugins)
        try parses("#!/bin/bash\n" + launcher)
        XCTAssertTrue(launcher.contains("systemd-run --unit=harness-background"), "the install leaves the boot task, so the gateway starts at once")
        XCTAssertTrue(launcher.contains(Harness.backgroundStartFailure))
        XCTAssertEqual(HarnessPlugins.backgroundLauncher([]), "")
        let boot = try XCTUnwrap(HarnessPlugins.bootScript(internet: true, whisper: false)) + launcher
        try parses(boot)
    }

    func testGoldenBaseStartsWithThreePendingPacksAndKeepsCustomToolboxRecipe() throws {
        try JSONSerialization.data(withJSONObject: ["version": GuestScripts.imageVersion, "goldenBase": "1234567890abcdef"]).write(to: harness.paths.imageInfo)
        let addons = try harness.backgroundDefaultPlugins()
        XCTAssertEqual(addons.map(\.id), ["toolbox", "memory", "opencode"])
        XCTAssertTrue(try harness.offlineDefaults().isEmpty)
        let mark = try harness.offlineInstallMarker(GoldenPacks.opencode, base: "1234567890abcdef")
        try Data().write(to: mark)
        XCTAssertEqual(try harness.offlineDefaults().map(\.id), ["opencode"])
        let packs = addons.filter(GoldenPacks.supported)
        XCTAssertEqual(packs.count, 3)
        let script = HarnessPlugins.backgroundScript(addons, packs: packs)
        try parses(script)
        let ready = try XCTUnwrap(script.range(of: "/health >/dev/null"))
        let offline = try XCTUnwrap(script.range(of: "try_pack()"))
        let online = try XCTUnwrap(script.range(of: "apt-get update"))
        XCTAssertLessThan(ready.lowerBound, offline.lowerBound)
        XCTAssertLessThan(offline.lowerBound, online.lowerBound)
        XCTAssertTrue(script.contains("bash install.sh\n  fi\n  bash check.sh"))
        var extras = ToolboxExtras()
        extras.apt = ["cowsay"]
        XCTAssertFalse(GoldenPacks.supported(HarnessPlugins.toolbox(extras: extras)))
        try harness.beginBackgroundInstalls(addons)
        try harness.packProgress("memory", bytes: 1024, total: 2048)
        let progress = try harness.backgroundInstalls.first { $0.id == "memory" }
        XCTAssertEqual(progress?.bytes, 1024)
        XCTAssertEqual(progress?.total, 2048)
        XCTAssertTrue(try harness.plugins.installed.isEmpty)
    }

    func testMissingOpencodePackUsesTheSameVerifiedRelease() throws {
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repository.appendingPathComponent("scripts/golden/opencode-pack/release.json"))
        let pin = try JSONDecoder().decode([String: String].self, from: data)
        for field in ["url", "sha256", "version"] {
            XCTAssertTrue(GoldenPacks.opencode.installScript.contains(try XCTUnwrap(pin[field])), field)
        }
        XCTAssertTrue(GoldenPacks.opencode.installScript.contains("sha256sum -c -"))
    }

    func testDeepMemoryKeepsTheOpenAIClientHindsightWasBuiltFor() {
        let memory = HarnessPlugins.memory
        XCTAssertEqual(memory.installScript.components(separatedBy: "flashrank 'openai<3'").count, 3, "both the uv and the pip install keep openai 2, whose httpx Hindsight 1.1 passes its timeout to")
        XCTAssertTrue(HarnessPlugins.isCurrent(memory, installed: "898c4f3308bd5d41"), "a Deep Memory that installed before the pin keeps working and isn't reinstalled")
    }

    func testTheProvisionScriptStartsTheAgentInstallerBeforeTheCompiler() throws {
        let script = GuestScripts.userData(config: .default)
        XCTAssertFalse(script.contains("\npackages:"), "cloud-init no longer installs every package before the provision script")
        XCTAssertFalse(script.contains("package_update"))
        let first = try XCTUnwrap(script.range(of: "aptget install -y \(GuestScripts.firstPackages.joined(separator: " "))"))
        let later = try XCTUnwrap(script.range(of: "aptget install -y \(GuestScripts.laterPackages.joined(separator: " "))"))
        let agent = try XCTUnwrap(script.range(of: "su - hermes -c \"bash $installer/hermes-install.sh"))
        let wait = try XCTUnwrap(script.range(of: "if ! waitlater; then"))
        XCTAssertLessThan(first.lowerBound, later.lowerBound)
        XCTAssertLessThan(later.lowerBound, agent.lowerBound)
        XCTAssertLessThan(agent.lowerBound, wait.lowerBound, "the snapshot still waits for every package")
        XCTAssertTrue(GuestScripts.firstPackages.contains("libatomic1"), "the agent installer's Node needs it before the compiler arrives")
        XCTAssertTrue(GuestScripts.firstPackages.contains("socat") && GuestScripts.firstPackages.contains("git"))
        XCTAssertTrue(script.contains("DPkg::Lock::Timeout"), "installs that overlap wait for each other")
        XCTAssertTrue(script.contains("install -m 0755 -o root -g root \"$uv\" /usr/local/bin/uv"), "root's plugin installs use a uv copied before the agent ever ran")
    }
}
