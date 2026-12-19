import AppKit
import CryptoKit
import Foundation
import Security

// Interface language: Russian if macOS is in Russian, otherwise English
private let isRussian = Locale.preferredLanguages.first?.hasPrefix("ru") ?? false
private func L(_ ru: String, _ en: String) -> String { isRussian ? ru : en }

@_silgen_name("AuthorizationExecuteWithPrivileges")
private func executeWithPrivileges(
    _ authorization: AuthorizationRef,
    _ path: UnsafePointer<CChar>,
    _ flags: AuthorizationFlags,
    _ arguments: UnsafeMutablePointer<UnsafeMutablePointer<CChar>>,
    _ pipe: UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>
) -> OSStatus

struct Strategy {
    let id: String
    let name: String
}

struct GitHubRelease: Decodable {
    let tagName: String
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}

struct GitHubReleaseAsset: Decodable {
    let name: String
    let downloadURL: URL
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case name
        case downloadURL = "browser_download_url"
        case digest
    }
}

private func symbol(_ id:String, _ size:CGFloat, template:Bool = false) -> NSImage {
    let asset = id == "app" ? "AppIcon.icns" : "Symbols/\(id).svg"
    let url = Bundle.main.resourceURL!.appendingPathComponent(asset)
    let icon = NSImage(contentsOf:url) ?? NSImage(systemSymbolName:"bolt.circle",accessibilityDescription:nil)!
    icon.size = NSSize(width:size,height:size)
    icon.isTemplate = template
    return icon
}

@main
struct Zapret2MacMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let fileManager = FileManager.default
    private let menu = NSMenu()
    private var statusItem: NSStatusItem!
    private var startStopItem = NSMenuItem()
    private var statusLine = NSMenuItem()
    private var versionItem = NSMenuItem()
    private var strategyItems: [NSMenuItem] = []
    private var testItem = NSMenuItem()
    private var testing = false
    private let cancellationLock = NSLock()
    private var cancelledFlag = false
    private var cancelTest: Bool {
        get { cancellationLock.withLock {cancelledFlag} }
        set { cancellationLock.withLock {cancelledFlag = newValue} }
    }
    private var automatic = UserDefaults.standard.bool(forKey:"autoMode") {
        didSet {UserDefaults.standard.set(automatic,forKey:"autoMode")}
    }
    private let autoItem = NSMenuItem(title:"Авто",action:#selector(selectAuto),keyEquivalent:"")
    private var finishing = false
    private var pendingScan = false
    private var pendingDeadline: Date?
    private func legacyLoaded() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath:"/bin/launchctl")
        p.arguments = ["print","system/io.github.flowseal.zapretmac"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {try p.run();p.waitUntilExit();return p.terminationStatus == 0}
        catch {return false}
    }
    private func queueScan() {
        pendingScan = true
        pendingDeadline = Date().addingTimeInterval(30)
        refreshMenu()
    }
    private func continueScan(running:Bool, paused:Bool) {
        guard pendingScan, !busy, !testing else {return}
        if paused {
            pendingDeadline = Date().addingTimeInterval(30)
            return
        }
        if running {
            pendingScan = false
            beginScan()
        } else if let end = pendingDeadline, Date() > end {
            pendingScan = false
            showError("Служба не подтвердила запуск. В меню Zapret 2 откройте журнал.")
        }
    }
    private var testProgress = ""
    private var ipsetItems: [NSMenuItem] = []
    private var strategies: [Strategy] = []
    private var timer: Timer?
    private var updateTimer: Timer?
    private var busy = false
    private var checkingForUpdate = false
    private var lastUpdateCheck = Date.distantPast
    private var updating = false
    private var autoInstallTried = false
    private var availableRelease: GitHubRelease?
    private var authorization: AuthorizationRef?

    // GitHub repo with automatic builds, set at build time in Info.plist (key Zapret2MacRepo, "owner/name")
    private var releaseURL: URL? {
        guard let repo = Bundle.main.object(forInfoDictionaryKey: "Zapret2MacRepo") as? String,
              repo.contains("/") else { return nil }
        return URL(string: "https://api.github.com/repos/\(repo)/releases")
    }
    private let releaseAssetName = "Zapret2Universal-macOS.zip"
    private let serviceRoot = "/Library/Zapret2Mac"

    private var dataRoot: URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Zapret2Mac", isDirectory: true)
    }

    private var payloadURL: URL {
        Bundle.main.resourceURL!.appendingPathComponent("Payload", isDirectory: true)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try initializeUserData()
            strategies = try loadStrategies()
        } catch {
            showError(error.localizedDescription)
            NSApp.terminate(nil)
            return
        }
        buildMenu()
        if !(UserDefaults.standard.bool(forKey:"startHidden") && launchedAtLogin()) { showPanel() }
        refreshMenu()
        showPendingUpdateError()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.refreshMenu()
        }
        checkForUpdate()
        updateTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            self?.checkForUpdate()
        }
    }

    private let dashboard = DashboardState()
    private func launchedAtLogin() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == AEEventID(kAEOpenApplication) &&
            event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
    private var panel: NSWindow?
    @objc private func showPanel() {
        if panel == nil {
            let view = Dashboard(status:dashboard, profiles:strategies, select:{ [weak self] i in
                guard let self, !self.busy else {return}
                self.selectStrategy(self.strategyItems[i])
            }, toggle:{ [weak self] in self?.toggleService() }, lists:{ [weak self] in self?.openLists() },
               ipChange:{ [weak self] index in
                   guard let self, !self.busy else {return}
                   self.selectIPSet(self.ipsetItems[index])
               }, test:{ [weak self] in self?.testStrategies() }, auto:{ [weak self] in self?.selectAuto() },
               checkUpdate:{ [weak self] in self?.checkForUpdate() }, installUpdate:{ [weak self] in self?.installUpdate() },
               openLog:{ [weak self] in self?.openLog() })
            let w = NSWindow(contentViewController:NSHostingController(rootView:view))
            w.title = "Zapret2Universal"
            w.styleMask = [.titled,.closable,.miniaturizable,.resizable]
            w.setContentSize(NSSize(width:802,height:604))
            w.setFrameAutosaveName("ZapretDashboardV2")
            w.appearance = NSAppearance(named:.darkAqua)
            w.isReleasedWhenClosed = false
            w.center()
            panel = w
        }
        NSApp.activate(ignoringOtherApps:true)
        panel?.deminiaturize(nil)
        panel?.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication, hasVisibleWindows flag:Bool) -> Bool {
        showPanel()
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if Date().timeIntervalSince(lastUpdateCheck) > 300 { checkForUpdate() }
        refreshMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let authorization {
            AuthorizationFree(authorization, [.destroyRights])
        }
    }

    private func initializeUserData() throws {
        let lists = dataRoot.appendingPathComponent("lists", isDirectory: true)
        try fileManager.createDirectory(at: lists, withIntermediateDirectories: true)
        let defaults = payloadURL.appendingPathComponent("default-lists", isDirectory: true)
        for name in try fileManager.contentsOfDirectory(atPath: defaults.path) {
            let target = lists.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: target.path) {
                try fileManager.copyItem(at: defaults.appendingPathComponent(name), to: target)
            }
        }
        let strategyFile = dataRoot.appendingPathComponent("selected-strategy")
        if !fileManager.fileExists(atPath: strategyFile.path) {
            let previous = dataRoot.deletingLastPathComponent().appendingPathComponent("ZapretMac/selected-strategy")
            let old = readState(from: previous)
            let known = try loadStrategies().contains { $0.id == old }
            try writeState(known ? old : "general", to: strategyFile)
            if let stars = UserDefaults.standard.persistentDomain(forName:"io.github.flowseal.zapretmac.app")?["dashboardStars"] as? String {
                UserDefaults.standard.set(stars,forKey:"dashboardStars")
            }
        }
        let ipsetFile = dataRoot.appendingPathComponent("ipset-mode")
        if !fileManager.fileExists(atPath: ipsetFile.path) {
            try writeState("none", to: ipsetFile)
        }
    }

    private func loadStrategies() throws -> [Strategy] {
        let text = try String(contentsOf: payloadURL.appendingPathComponent("strategies.tsv"), encoding: .utf8)
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return fields.count >= 2 ? Strategy(id: fields[0], name: fields[1]) : nil
        }
    }

    private func buildMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false
        let show = NSMenuItem(title:"Открыть Zapret 2 Universal",action:#selector(showPanel),keyEquivalent:"")
        show.image = symbol("app",20)
        show.target = self
        menu.addItem(show)

        statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        startStopItem = NSMenuItem(title: L("Запустить", "Start"), action: #selector(toggleService), keyEquivalent: "")
        startStopItem.target = self
        menu.addItem(startStopItem)

        let strategyRoot = NSMenuItem(title: L("Выбор стратегии", "Choose strategy"), action: nil, keyEquivalent: "")
        let strategyMenu = NSMenu()
        strategyMenu.autoenablesItems = false
        autoItem.target = self
        autoItem.image = symbol("auto",18)
        strategyMenu.addItem(autoItem)
        strategyMenu.addItem(.separator())
        for strategy in strategies {
            let item = NSMenuItem(title: strategy.name, action: #selector(selectStrategy(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = strategy.id
            item.image = symbol(strategy.id,18)
            strategyMenu.addItem(item)
            strategyItems.append(item)
        }
        strategyRoot.submenu = strategyMenu
        menu.addItem(strategyRoot)

        let ipsetRoot = NSMenuItem(title: L("Переключить IPSet", "Switch IPSet"), action: nil, keyEquivalent: "")
        let ipsetMenu = NSMenu()
        for mode in ["none", "loaded", "any"] {
            let item = NSMenuItem(title: mode, action: #selector(selectIPSet(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode
            ipsetMenu.addItem(item)
            ipsetItems.append(item)
        }
        ipsetRoot.submenu = ipsetMenu
        menu.addItem(ipsetRoot)

        menu.addItem(.separator())
        testItem = NSMenuItem(title: L("Тест стратегий", "Strategy test"), action: #selector(testStrategies), keyEquivalent: "")
        testItem.target = self
        menu.addItem(testItem)
        let engineItem = NSMenuItem(title: engineTitle, action: nil, keyEquivalent: "")
        engineItem.isEnabled = false
        menu.addItem(engineItem)
        let openLists = NSMenuItem(title: L("Открыть списки", "Open lists"), action: #selector(openLists), keyEquivalent: "")
        openLists.target = self
        menu.addItem(openLists)
        let openLog = NSMenuItem(title: L("Открыть журнал", "Open log"), action: #selector(openLog), keyEquivalent: "")
        openLog.target = self
        menu.addItem(openLog)
        menu.addItem(.separator())
        versionItem = NSMenuItem(title: versionTitle, action: #selector(installUpdate), keyEquivalent: "")
        versionItem.target = self
        menu.addItem(versionItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("Выход", "Quit"), action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private func refreshMenu() {
        guard statusItem != nil else { return }
        let running = isRunning()
        let paused = !running && serviceState() == "paused"
        let legacy = !running && !paused && !busy && !testing && legacyLoaded()
        if dashboard.legacy != legacy {dashboard.legacy = legacy}
        dashboard.queued = pendingScan
        startStopItem.title = (running || paused) ? L("Остановить", "Stop") : L("Запустить", "Start")
        statusLine.title = running ? L("● Работает", "● Working") : paused ? L("◐ Пауза: включён VPN, вернётся сама", "◐ Paused: VPN is on, will resume by itself") : L("○ Выключено", "○ Off")
        statusItem.button?.image = statusIcon(running: running)
        statusItem.button?.toolTip = testing ? "Zapret 2 · " + testProgress : "Zapret 2 · " + statusLine.title
        autoItem.state = automatic ? .on : .off
        autoItem.isEnabled = !busy && !testing && !paused
        dashboard.automatic = automatic
        if automatic && !running && !paused { startStopItem.title = "Подобрать и запустить" }
        if legacy {startStopItem.title = "Перейти на Zapret 2…";statusLine.title = "Активна служба ZapretMac 1"}
        if paused {startStopItem.title = "Остановить ожидание"}
        let selectedStrategy = readState(from: dataRoot.appendingPathComponent("selected-strategy"))
        for item in strategyItems {
            item.state = !automatic && item.representedObject as? String == selectedStrategy ? .on : .off
            item.isEnabled = !busy
        }
        let selectedIPSet = readState(from: dataRoot.appendingPathComponent("ipset-mode"))
        for item in ipsetItems {
            item.state = item.representedObject as? String == selectedIPSet ? .on : .off
            item.isEnabled = !busy
        }
        startStopItem.isEnabled = !busy && !testing
        testItem.title = testing ? (cancelTest ? L("Остановка теста…", "Stopping test…") : L("Остановить тест — \(testProgress)", "Stop test — \(testProgress)")) : L("Тест стратегий", "Strategy test")
        if pendingScan {testItem.title = "Отменить автоподбор"}
        testItem.isEnabled = !busy && !finishing && !(testing && cancelTest)
        for item in strategyItems { item.isEnabled = item.isEnabled && !testing }
        dashboard.selected = selectedStrategy
        dashboard.busy = busy || testing
        dashboard.running = running || paused
        dashboard.paused = paused
        dashboard.ipset = selectedIPSet
        dashboard.testEnabled = testItem.isEnabled
        dashboard.testTitle = (testing || pendingScan) ? testItem.title : ""
        for item in ipsetItems { item.isEnabled = !busy && !testing }
        if updating {
            versionItem.title = L("Установка обновления..", "Installing update…")
        } else if let release = availableRelease {
            versionItem.title = L("Версия \(currentVersion) — обновить до \(displayVersion(release.tagName))", "Version \(currentVersion) — update to \(displayVersion(release.tagName))")
        } else {
            versionItem.title = versionTitle
        }
        versionItem.isEnabled = availableRelease != nil && !busy && !updating
        dashboard.version = currentVersion
        dashboard.engine = engineTitle
        dashboard.updating = updating
        dashboard.updateTitle = availableRelease.map { L("Обновить до \(displayVersion($0.tagName))", "Update to \(displayVersion($0.tagName))") } ?? ""
        if availableRelease != nil && UserDefaults.standard.bool(forKey:"autoInstallUpdates") && !autoInstallTried && !busy && !testing && !updating && !pendingScan && !finishing {
            autoInstallTried = true   // one attempt per launch: a failed install must not loop
            installUpdate()
        }
        continueScan(running:running,paused:paused)
    }

    private func statusIcon(running: Bool) -> NSImage {
        symbol(testing ? "scan" : running ? "active" : "idle",19,template:true)
    }

    private func serviceState() -> String {
        readState(from: URL(fileURLWithPath: serviceRoot + "/state"))
    }

    private func isRunning() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "nfqws2"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0 && serviceState() == "running"
        } catch {
            return false
        }
    }

    private func readState(from url: URL) -> String {
        guard let value = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func writeState(_ value: String, to url: URL) throws {
        try (value + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @objc private func selectAuto() {
        guard !testing, !busy else {return}
        if serviceState() == "paused" { showInformation("Подбор недоступен во время паузы VPN."); return }
        if isRunning() {
            if confirmScan() { automatic = true; beginScan() }
        } else {
            automatic = true
            refreshMenu()
        }
    }

    private func confirmScan() -> Bool {
        let prompt = NSAlert()
        prompt.messageText = "Подобрать стратегию автоматически?"
        prompt.informativeText = "Служба по очереди проверит \(strategies.count) стратегии на \(loadTargets().count) адресах. Это займёт несколько минут. Возможны краткие разрывы соединения. В конце останется включён лучший вариант."
        prompt.addButton(withTitle:"Начать подбор")
        prompt.addButton(withTitle:"Отмена")
        return prompt.runModal() == .alertFirstButtonReturn
    }

    @objc private func toggleService() {
        guard !busy, !testing else {return}
        if isRunning() || serviceState() == "paused" || pendingScan {
            pendingScan = false
            runPrivileged(script: "stop.sh", arguments: [])
        } else {
            let migrate = legacyLoaded()
            if migrate {
                NSApp.activate(ignoringOtherApps:true)
                let prompt = NSAlert()
                prompt.messageText = "Перейти с ZapretMac 1 на Zapret 2?"
                prompt.informativeText = "Старая служба будет остановлена, а её автозапуск отключён. Приложение и списки сохранятся. Zapret 2 установит свою службу с автозапуском и сетевыми правилами. Потребуется пароль администратора." + (automatic ? "\n\nАвто проверит все стратегии и применит лучшую. При активном VPN подбор дождётся прямого соединения. Во время проверок возможны краткие разрывы связи." : "")
                prompt.addButton(withTitle:"Остановить старую и запустить Zapret 2")
                prompt.addButton(withTitle:"Отмена")
                guard prompt.runModal() == .alertFirstButtonReturn else {return}
            } else if automatic && !confirmScan() {return}
            runPrivileged(script:"install.sh", arguments:[dataRoot.path,migrate ? "replace-legacy" : "keep"]) { [weak self] error in
                guard let self, error == nil, self.automatic else {return}
                self.queueScan()
            }
        }
    }

    private func confirmRestart(_ name: String) -> Bool {
        guard !busy, !testing else {return false}
        guard isRunning() else { return true }
        let alert = NSAlert()
        alert.messageText = "Применить «\(name)»?"
        alert.informativeText = "Служба перезапустится. Соединение может ненадолго прерваться."
        alert.addButton(withTitle:"Применить")
        alert.addButton(withTitle:"Отмена")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func selectStrategy(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, confirmRestart(sender.title) else { return }
        do {
            try writeState(id, to: dataRoot.appendingPathComponent("selected-strategy"))
            pendingScan = false
            automatic = false
            refreshMenu()
            applyIfRunning()
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc private func selectIPSet(_ sender: NSMenuItem) {
        guard let mode = sender.representedObject as? String, confirmRestart("IPSet · " + mode) else { return }
        do {
            try writeState(mode, to: dataRoot.appendingPathComponent("ipset-mode"))
            refreshMenu()
            applyIfRunning()
        } catch {
            showError(error.localizedDescription)
        }
    }

    private func applyIfRunning() {
        // the running service notices the new choice by itself within ~2 seconds
    }

    @objc private func openMoreApps() {
        if let url = URL(string: "https://github.com/ProxedService") { NSWorkspace.shared.open(url) }
    }

    @objc private func openLists() {
        NSWorkspace.shared.open(dataRoot.appendingPathComponent("lists", isDirectory: true))
    }

    @objc private func openLog() {
        let log = URL(fileURLWithPath: serviceRoot + "/zapret.log")
        if fileManager.fileExists(atPath: log.path) {
            NSWorkspace.shared.open(log)
        } else {
            showInformation(L("Журнала пока нет: служба ещё не запускалась.", "No log yet: the service has not been started."))
        }
    }

    private var engineTitle: String {
        let file = payloadURL.appendingPathComponent("zapret2-version.txt")
        let version = (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
        return L("Движок zapret2: \(version)", "zapret2 engine: \(version)")
    }

    private var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var versionTitle: String {
        L("Версия \(currentVersion)", "Version \(currentVersion)")
    }

    private func displayVersion(_ version: String) -> String {
        version.first == "v" || version.first == "V" ? String(version.dropFirst()) : version
    }

    private func bundledVersion(_ releaseVersion: String) -> String {
        displayVersion(releaseVersion).split(separator: "-", maxSplits: 1).first.map(String.init) ?? displayVersion(releaseVersion)
    }

    private func checkForUpdate() {
        if checkingForUpdate || updating { return }
        guard let releaseURL else { return }
        checkingForUpdate = true
        lastUpdateCheck = Date()
        let url = URL(string: releaseURL.absoluteString + "?t=\(Int(Date().timeIntervalSince1970 * 1000))&per_page=1")!
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("zapret2-mac", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, response, _ in
            guard let self else { return }
            var release: GitHubRelease?
            var completed = false
            if let response = response as? HTTPURLResponse,
               response.statusCode == 200,
               let data,
               let decoded = try? JSONDecoder().decode([GitHubRelease].self, from: data),
               let latest = decoded.first {
                completed = true
                if latest.assets.contains(where: { $0.name == self.releaseAssetName }),
                   self.isNewer(latest.tagName, than: self.currentVersion) {
                    release = latest
                }
            }
            DispatchQueue.main.async {
                self.checkingForUpdate = false
                if completed {
                    self.availableRelease = release
                }
                self.refreshMenu()
            }
        }.resume()
    }

    private func isNewer(_ candidate: String, than installed: String) -> Bool {
        bundledVersion(candidate).compare(displayVersion(installed), options: [.numeric, .caseInsensitive]) == .orderedDescending
    }

    @objc private func installUpdate() {
        guard let release = availableRelease,
              let asset = release.assets.first(where: { $0.name == releaseAssetName }),
              !updating else { return }
        let target = Bundle.main.bundleURL.standardizedFileURL
        guard target.pathExtension == "app",
              !target.path.contains("/AppTranslocation/") else {
            showError(L("Переместите Zapret2Universal.app из защищённой папки (например, в папку Applications) и запустите снова", "Move Zapret2Universal.app out of the protected folder (for example, to Applications) and launch it again"))
            return
        }
        updating = true
        refreshMenu()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let source = self.fileManager.temporaryDirectory.appendingPathComponent("Zapret2Mac-\(UUID().uuidString).zip")
            do {
                let arguments = ["-fL", "--connect-timeout", "10", "-A", "zapret2-mac", "-o", source.path, asset.downloadURL.absoluteString]
                do {
                    try self.runProcess("/usr/bin/curl", arguments: ["--max-time", "120"] + arguments)
                }
                try self.prepareAndLaunchUpdate(source: source, release: release, asset: asset, target: target)
                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                }
            } catch {
                try? self.fileManager.removeItem(at: source)
                DispatchQueue.main.async {
                    self.updating = false
                    self.refreshMenu()
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func prepareAndLaunchUpdate(source: URL, release: GitHubRelease, asset: GitHubReleaseAsset, target: URL) throws {
        let workRoot = fileManager.temporaryDirectory.appendingPathComponent("Zapret2Mac-Update-\(UUID().uuidString)", isDirectory: true)
        let archive = workRoot.appendingPathComponent(releaseAssetName)
        let extracted = workRoot.appendingPathComponent("extracted", isDirectory: true)
        do {
            try fileManager.createDirectory(at: extracted, withIntermediateDirectories: true)
            try fileManager.moveItem(at: source, to: archive)
            try verifyDigest(of: archive, expected: asset.digest)
            try runProcess("/usr/bin/ditto", arguments: ["-x", "-k", archive.path, extracted.path])
            let app = extracted.appendingPathComponent("Zapret2Universal.app", isDirectory: true)
            try verifyUpdate(app, version: release.tagName)
            let updater = payloadURL.appendingPathComponent("update-app.sh")
            let updaterCopy = workRoot.appendingPathComponent("update-app.sh")
            try fileManager.copyItem(at: updater, to: updaterCopy)
            let log = dataRoot.appendingPathComponent("update.log")
            let command = ([
                "/usr/bin/nohup", "/bin/sh", updaterCopy.path, app.path, target.path,
                String(ProcessInfo.processInfo.processIdentifier), workRoot.path,
                (isRunning() || serviceState() == "paused") ? "1" : "0", dataRoot.path, String(getuid()), String(getgid())
            ].map(shellQuote).joined(separator: " ")) + " >\(shellQuote(log.path)) 2>&1 </dev/null &"
            let result = try executePrivileged(command: command)
            guard result.status == 0 else {
                throw NSError(domain: "Zapret2Mac.Update", code: 2, userInfo: [NSLocalizedDescriptionKey: result.output.isEmpty ? L("Не удалось запустить установку обновления", "Could not start installing the update") : result.output])
            }
        } catch {
            try? fileManager.removeItem(at: workRoot)
            throw error
        }
    }

    private func verifyDigest(of archive: URL, expected: String?) throws {
        guard let expected, expected.hasPrefix("sha256:") else { return }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard actual.caseInsensitiveCompare(String(expected.dropFirst(7))) == .orderedSame else {
            throw NSError(domain: "Zapret2Mac.Update", code: 3, userInfo: [NSLocalizedDescriptionKey: L("Контрольная сумма обновления не совпала", "Update checksum does not match")])
        }
    }

    private func verifyUpdate(_ app: URL, version: String) throws {
        guard fileManager.fileExists(atPath: app.path),
              let bundle = Bundle(url: app),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              let bundledVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              displayVersion(bundledVersion) == self.bundledVersion(version) else {
            throw NSError(domain: "Zapret2Mac.Update", code: 4, userInfo: [NSLocalizedDescriptionKey: L("Архив релиза содержит неподходящую версию приложения", "The release archive contains a wrong app version")])
        }
        try runProcess("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", app.path])
        // `lipo -verify_arch` is broken on macOS 27, so read the list of CPU types instead
        let executable = app.appendingPathComponent("Contents/MacOS/Zapret2Mac")
        let archs = try processOutput("/usr/bin/lipo", arguments: ["-archs", executable.path]).split(separator: " ").map(String.init)
        guard archs.contains("x86_64"), archs.contains("arm64") else {
            throw NSError(domain: "Zapret2Mac.Update", code: 5, userInfo: [NSLocalizedDescriptionKey: L("Обновление собрано не для всех типов Mac", "The update is not built for all Mac types")])
        }
    }

    private func processOutput(_ path: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runProcess(_ path: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        let errorPipe = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "Zapret2Mac.Update", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: message?.isEmpty == false ? message! : L("Проверка обновления не пройдена", "Update verification failed")])
        }
    }

    private func showPendingUpdateError() {
        let file = dataRoot.appendingPathComponent("update-error")
        guard let message = try? String(contentsOf: file, encoding: .utf8), !message.isEmpty else { return }
        try? fileManager.removeItem(at: file)
        showError(message)
    }

    // MARK: strategy test
    // The running service picks up a new selected-strategy by itself, so the test needs no password:
    // switch strategy -> wait until the service restarts with it -> open the test sites -> score.

    private struct TestResult { let id: String; let name: String; let ok: Int; let total: Int; let time: Double; let failed: [String] }

    private static func preferred(_ a:TestResult,_ b:TestResult) -> Bool {
        if a.ok != b.ok {return a.ok > b.ok}
        if a.time != b.time {return a.time < b.time}
        return a.id < b.id
    }
    private static func winner(_ results:[TestResult],cancelled:Bool,failed:Bool) -> TestResult? {
        guard !cancelled, !failed else {return nil}
        return results.filter {$0.ok > 0}.min(by:preferred)
    }

    private func loadTargets() -> [(String, String)] {
        guard let text = try? String(contentsOf: payloadURL.appendingPathComponent("targets.txt"), encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { return nil }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            return value.hasPrefix("https://") || value.hasPrefix("http://") ? (key, value) : nil
        }
    }

    // Support installed versions that only report activation through the log.
    private func active(_ id:String) -> Bool {
        guard serviceState() == "running" else {return false}
        let marker = URL(fileURLWithPath:serviceRoot + "/active-strategy")
        if fileManager.fileExists(atPath:marker.path) { return readState(from:marker) == id }
        let log = readState(from:URL(fileURLWithPath:serviceRoot + "/zapret.log"))
        let events = log.split(separator:"\n")
        guard let start = events.lastIndex(where:{$0.contains("start: strategy=")}),
              events[start].contains("strategy=\(id) ") else { return false }
        return events[start...].contains {$0.contains(" running (")}
    }

    private func apply(_ id:String, to file:URL, cancellable:Bool) throws -> Bool {
        if readState(from:file) != id {try writeState(id,to:file)}
        for _ in 0..<48 {
            if cancellable && cancelTest {return false}
            if serviceState() == "paused" {return false}
            if active(id) && isRunning() {return true}
            Thread.sleep(forTimeInterval:0.5)
        }
        return false
    }

    private func probe(_ url: String) -> (Bool, Double) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        process.arguments = ["-q", "-4", "-s", "-o", "/dev/null", "-m", "6", "--connect-timeout", "4", "-w", "%{http_code} %{time_total}", url]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (false, 6) }
        process.waitUntilExit()
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let parts = out.split(separator: " ")
        let code = parts.first.map(String.init) ?? "000"
        let time = parts.count > 1 ? Double(parts[1]) ?? 6 : 6
        let ok = process.terminationStatus == 0 && (200..<400).contains(Int(code) ?? 0)
        return (ok, ok ? time : 6)
    }

    @objc private func testStrategies() {
        if pendingScan {
            pendingScan = false
            refreshMenu()
            return
        }
        if testing {
            cancelTest = true
            refreshMenu()
            return
        }
        guard !busy else {return}
        guard isRunning() else {showInformation("Для теста запустите службу или выберите «Авто».");return}
        if confirmScan() {beginScan()}
    }

    private func beginScan() {
        let targets = loadTargets()
        guard !targets.isEmpty else {showError("Нет адресов для проверки.");return}
        if serviceState() == "paused" {queueScan();return}
        let selectedFile = dataRoot.appendingPathComponent("selected-strategy")
        let original = readState(from: selectedFile)
        let list = strategies
        dashboard.summary = ""
        testing = true
        cancelTest = false
        testProgress = "0/\(list.count)"
        refreshMenu()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var results: [TestResult] = []
            var problem: String?
            for (index, strategy) in list.enumerated() {
                if self.cancelTest { break }
                DispatchQueue.main.async {
                    self.testProgress = "\(index + 1)/\(list.count)"
                    self.refreshMenu()
                }
                do {
                    if try !self.apply(strategy.id,to:selectedFile,cancellable:true) {
                        if !self.cancelTest {problem = "Служба не подтвердила запуск " + strategy.name}
                        break
                    }
                } catch { problem = error.localizedDescription; break }
                var checks = [(Bool, Double)](repeating: (false, 6), count: targets.count)
                checks.withUnsafeMutableBufferPointer { buffer in
                    DispatchQueue.concurrentPerform(iterations: targets.count) { i in
                        buffer[i] = self.probe(targets[i].1)
                    }
                }
                guard self.active(strategy.id) else {problem = "Служба сменила состояние во время проверки.";break}
                let failed = zip(targets, checks).filter { !$0.1.0 }.map { $0.0.0 }
                results.append(TestResult(id: strategy.id, name: strategy.name,
                                          ok: checks.filter { $0.0 }.count, total: targets.count,
                                          time: checks.reduce(0) { $0 + $1.1 }, failed: failed))
            }

            let ranked = results.sorted(by:Self.preferred)
            DispatchQueue.main.sync {self.finishing = true; self.refreshMenu()}
            let cancelled = self.cancelTest
            var best = Self.winner(ranked, cancelled:cancelled, failed:problem != nil)
            if !cancelled && problem == nil && best == nil {problem = "Ни один адрес не ответил успешно."}
            if let choice = best {
                do {
                    if try !self.apply(choice.id,to:selectedFile,cancellable:false) {
                        best = nil
                        problem = "Служба не подтвердила выбранную стратегию."
                    }
                } catch {best = nil; problem = error.localizedDescription}
            }
            if best == nil {
                do {
                    if try !self.apply(original.isEmpty ? "general" : original,to:selectedFile,cancellable:false) {
                        problem = (problem ?? "") + " Прежняя стратегия записана, но её запуск не подтверждён."
                    }
                } catch {problem = error.localizedDescription}
            }
            let outcome = best
            let failure = problem
            var report = L("Тест стратегий Zapret2Universal — \(Date())\n", "Zapret2Universal strategy test — \(Date())\n")
            if let best { report += L("Лучшая: \(best.name) — открылось \(best.ok) из \(best.total)\n", "Best: \(best.name) — opened \(best.ok) of \(best.total)\n") }
            if cancelled && problem == nil { report += L("Тест остановлен, возвращена прежняя стратегия.\n", "Test stopped, previous strategy restored.\n") }
            if let problem { report += problem + "\n" }
            report += L("\nМесто  Стратегия                       Открылось  Время   Не открылось\n", "\nRank   Strategy                        Opened     Time    Failed\n")
            for (i, r) in ranked.enumerated() {
                let name = r.name.padding(toLength: 30, withPad: " ", startingAt: 0)
                report += String(format: "%4d.  %@  %2d/%-2d    %5.1fs  ", i + 1, name, r.ok, r.total, r.time) + r.failed.joined(separator: ", ") + "\n"
            }
            let reportURL = self.dataRoot.appendingPathComponent("strategy-test.txt")
            try? report.write(to: reportURL, atomically: true, encoding: .utf8)

            DispatchQueue.main.async {
                self.finishing = false
                self.testing = false
                self.cancelTest = false
                self.refreshMenu()
                if let best = outcome {
                    if self.automatic {
                        self.dashboard.summary = "\(best.ok) из \(best.total) адресов · " + best.name
                        return
                    }
                    NSWorkspace.shared.open(reportURL)
                    self.showInformation(L("Лучшая стратегия: \(best.name)\nОткрылось \(best.ok) из \(best.total) сайтов. Она уже включена.", "Best strategy: \(best.name)\nOpened \(best.ok) of \(best.total) sites. It is already on."))
                } else if let failure {
                    self.showError(failure)
                } else if cancelled {
                    self.showInformation(L("Тест остановлен. Возвращена прежняя стратегия.", "Test stopped. Previous strategy restored."))
                }
            }
        }
    }

    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        if testing {
            cancelTest = true
            refreshMenu()
            showInformation("Дождитесь завершения подбора или восстановления стратегии перед выходом.")
            return .terminateCancel
        }
        return .terminateNow
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func runPrivileged(script: String, arguments: [String], completion: ((String?) -> Void)? = nil) {
        if busy { return }
        busy = true
        refreshMenu()
        let payload = payloadURL
        let dataArguments = arguments
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var failure: String?
            let stagingRoot = self.fileManager.temporaryDirectory.appendingPathComponent("Zapret2Mac-\(UUID().uuidString)", isDirectory: true)
            let stagedPayload = stagingRoot.appendingPathComponent("Payload", isDirectory: true)
            do {
                try self.fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                try self.fileManager.copyItem(at: payload, to: stagedPayload)
                var commandArguments = [stagedPayload.path]
                if script == "install.sh" {
                    commandArguments = [stagedPayload.path] + dataArguments
                } else {
                    commandArguments = dataArguments
                }
                let command = (["/bin/sh", stagedPayload.appendingPathComponent(script).path] + commandArguments)
                    .map(self.shellQuote)
                    .joined(separator: " ")
                let result = try self.executePrivileged(command: command + " 2>&1")
                if result.status != 0 {
                    failure = result.output.isEmpty ? L("Операция не выполнена", "Operation failed") : result.output
                    let diagnostics = self.serviceDiagnostics()
                    if !diagnostics.isEmpty {
                        failure = (failure ?? L("Операция не выполнена", "Operation failed")) + "\n\n" + diagnostics
                    }
                }
            } catch {
                failure = error.localizedDescription
            }
            try? self.fileManager.removeItem(at: stagingRoot)
            DispatchQueue.main.async {
                self.busy = false
                self.refreshMenu()
                if let failure { self.showError(failure) }
                completion?(failure)
            }
        }
    }

    private func executePrivileged(command: String) throws -> (status: Int32, output: String) {
        var auth = authorization
        if auth == nil {
            let status = kAuthorizationRightExecute.withCString { name in
                var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
                return withUnsafeMutablePointer(to: &item) { item in
                    var rights = AuthorizationRights(count: 1, items: item)
                    return AuthorizationCreate(&rights, nil, [.interactionAllowed, .extendRights], &auth)
                }
            }
            guard status == errAuthorizationSuccess, let auth else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
            }
            authorization = auth
        }
        guard let auth else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAuthorizationInvalidRef)) }
        let arguments = calloc(3, MemoryLayout<UnsafeMutablePointer<CChar>>.stride)!
            .bindMemory(to: UnsafeMutablePointer<CChar>.self, capacity: 3)
        arguments[0] = strdup("-c")!
        let marker = "ZAPRET2_EXIT_STATUS="
        let wrappedCommand = command + "\nresult=$?\nprintf '\\n" + marker + "%d\\n' \"$result\""
        arguments[1] = strdup(wrappedCommand)!
        defer {
            free(arguments[0])
            free(arguments[1])
            free(arguments)
        }
        var pipe: UnsafeMutablePointer<FILE>?
        let executeStatus = "/bin/sh".withCString {
            executeWithPrivileges(auth, $0, [], arguments, &pipe)
        }
        guard executeStatus == errAuthorizationSuccess, let pipe else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(executeStatus))
        }
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = fread(&buffer, 1, buffer.count, pipe)
            if count == 0 { break }
            output.append(buffer, count: count)
        }
        fclose(pipe)
        var text = String(data: output, encoding: .utf8) ?? ""
        guard let range = text.range(of: marker, options: .backwards) else { return (1, text) }
        let statusText = text[range.upperBound...].prefix { $0.isNumber }
        let exitStatus = Int32(statusText) ?? 1
        text.removeSubrange(range.lowerBound...)
        return (exitStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func serviceDiagnostics() -> String {
        let root = URL(fileURLWithPath: serviceRoot, isDirectory: true)
        for name in ["engine.log", "zapret.log"] {
            let url = root.appendingPathComponent(name)
            if let text = try? String(contentsOf: url, encoding: .utf8) {
                let lines = text.split(whereSeparator: \.isNewline).suffix(18)
                if !lines.isEmpty { return lines.joined(separator: "\n") }
            }
        }
        return ""
    }

    private func showError(_ message: String) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Zapret2Universal"
            alert.informativeText = message
            alert.runModal()
        }
    }

    private func showInformation(_ message: String) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "Zapret2Universal"
            alert.informativeText = message
            alert.runModal()
        }
    }
}

import SwiftUI
import ServiceManagement
final class DashboardState: ObservableObject {
    @Published var automatic = false
    @Published var legacy = false
    @Published var queued = false
    @Published var summary = ""
    @Published var selected = ""
    @Published var paused = false
    @Published var running = false
    @Published var busy = false
    @Published var ipset = ""
    @Published var testTitle = ""
    @Published var testEnabled = false
    @Published var tab = 0
    @Published var version = ""
    @Published var engine = ""
    @Published var updateTitle = ""
    @Published var updating = false
}
struct Dashboard: View {
    @ObservedObject var status: DashboardState
    let profiles: [Strategy]
    let select: (Int) -> Void
    let toggle: () -> Void
    let lists: () -> Void
    let ipChange: (Int) -> Void
    let test: () -> Void
    let auto: () -> Void
    let checkUpdate: () -> Void
    let installUpdate: () -> Void
    let openLog: () -> Void
    @State private var search = ""
    @State private var onlyStars = false
    @AppStorage("dashboardStars") private var saved = ""
    @AppStorage("startHidden") private var startHidden = false
    @AppStorage("autoInstallUpdates") private var autoInstall = false
    @State private var loginItem = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @FocusState private var searching: Bool
    @State private var hover = ""
    @State private var reveal = 0
    private let accent = Color(red:0.36,green:0.89,blue:0.74)
    private let muted = Color(red:0.68,green:0.73,blue:0.81)
    private let modes = ["none","loaded","any"]
    private let labels = ["Выкл.","Из списка","Все IP"]
    private var stars: Set<String> { Set(saved.split(separator:",").map(String.init)) }
    private var chosen: String { profiles.first {$0.id == status.selected}?.name ?? "Выберите стратегию" }
    private var rows: [Int] {
        let q = search.trimmingCharacters(in:.whitespacesAndNewlines)
        return profiles.indices.filter { i in
            (!onlyStars || stars.contains(profiles[i].id)) &&
            (q.isEmpty || profiles[i].name.localizedCaseInsensitiveContains(q))
        }
    }
    private func revealCurrent() {
        search = ""
        onlyStars = false
        searching = false
        reveal += 1
    }
    private func row(_ i:Int) -> some View {
        let item = profiles[i]
        let active = !status.automatic && status.selected == item.id
        let favorite = stars.contains(item.id)
        return HStack(spacing:0) {
            Button { if !active {select(i)} } label: {
                HStack(spacing:8) {
                    Image(nsImage:symbol(item.id,21)).accessibilityHidden(true)
                    Text(item.name).font(.system(size:12.5,weight:active ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength:0)
                }.foregroundStyle(active ? accent : Color.white.opacity(0.92))
                 .padding(.leading,10).frame(height:35).contentShape(Rectangle())
            }.disabled(status.busy).help(item.name)
            Button {
                var updated = stars
                if favorite {updated.remove(item.id)} else {updated.insert(item.id)}
                saved = updated.sorted().joined(separator:",")
            } label: {
                Image(systemName:favorite ? "star.fill" : "star")
                    .foregroundStyle(favorite ? Color.yellow : muted.opacity(hover == item.id ? 1 : 0.45))
                    .frame(width:32,height:35).contentShape(Rectangle())
            }.help(favorite ? "Убрать из избранного" : "В избранное")
             .accessibilityLabel((favorite ? "Убрать из избранного " : "В избранное ") + item.name)
        }.buttonStyle(.plain)
         .background(active ? accent.opacity(0.14) : Color.white.opacity(hover == item.id ? 0.055 : 0),in:RoundedRectangle(cornerRadius:8))
         .onHover {inside in if inside {hover = item.id} else if hover == item.id {hover = ""} }
    }
    private var sidebar: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Text("Стратегии").font(.system(size:20,weight:.bold))
                Spacer()
                Text("\(rows.count) из \(profiles.count)").foregroundStyle(muted).font(.callout)
            }
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(muted)
                TextField("Поиск стратегий",text:$search).textFieldStyle(.plain).focused($searching)
                if !search.isEmpty {
                    Button {search = ""} label:{ Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).help("Очистить поиск")
                }
            }.padding(9).background(.black.opacity(0.24),in:RoundedRectangle(cornerRadius:9))
            Picker("Показать",selection:$onlyStars) {
                Text("Все").tag(false)
                Text("Избранное · \(stars.count)").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            Button(action:auto) {
                HStack(spacing:9) {
                    Image(nsImage:symbol("auto",25))
                    VStack(alignment:.leading,spacing:2) {
                        Text("Авто").font(.headline)
                        Text("Подобрать лучшую стратегию").font(.caption).foregroundStyle(muted)
                    }
                    Spacer()
                    if status.automatic { Image(systemName:"checkmark.circle.fill").foregroundStyle(accent) }
                }.padding(9).background(accent.opacity(status.automatic ? 0.19 : 0.07),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(status.busy || status.paused)
            if rows.isEmpty {
                VStack(spacing:12) {
                    Image(systemName:search.isEmpty ? "star" : "magnifyingglass").font(.title)
                    Text(search.isEmpty ? "Нажмите звезду рядом со стратегией, чтобы добавить её сюда." : "Совпадений нет").multilineTextAlignment(.center).foregroundStyle(muted)
                    Button("Показать все",action:revealCurrent)
                }.padding().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing:2) {
                            ForEach(rows,id:\.self) { i in row(i).id(profiles[i].id) }
                        }.padding(.trailing,10)
                    }.onAppear {reader.scrollTo(status.selected,anchor:.center)}
                     .onChange(of:reveal) { _,_ in withAnimation {reader.scrollTo(status.selected,anchor:.center)} }
                     .onChange(of:search) {_,_ in if let first = rows.first {reader.scrollTo(profiles[first].id,anchor:.top)} }
                }
            }
        }.padding(18).frame(width:324).background(.white.opacity(0.035))
    }
    private var statusTitle:String {
        if status.paused {return "Ожидание сети без VPN"}
        if status.queued {return "Ожидание запуска"}
        if !status.testTitle.isEmpty {return "Идёт тестирование"}
        if status.busy {return "Подождите…"}
        if status.legacy {return "Активна служба ZapretMac 1"}
        return status.running ? "Служба работает" : "Служба остановлена"
    }
    private var actionTitle:String {
        if status.queued || status.paused {return "Остановить ожидание"}
        if status.running {return "Остановить"}
        if status.legacy {return "Перейти на Zapret 2…"}
        return status.automatic ? "Подобрать и запустить" : "Запустить"
    }
    private var hint:String {
        if status.paused || status.queued {
            return status.queued ? "Подбор начнётся автоматически, когда служба получит прямой доступ к сети. Панель можно скрыть в меню." : "Служба ждёт прямого подключения к сети. При активном VPN обработка приостановлена."
        }
        if status.legacy {return "Две версии не могут работать вместе. При переходе можно отключить старую службу без удаления приложения и списков."}
        if status.automatic && status.running && !status.summary.isEmpty {return "Авто · " + status.summary}
        return status.running ? "Закрытие окна не остановит службу. Для отключения нажмите «Остановить»." : "При запуске macOS запросит права администратора для установки службы и настройки сетевых правил."
    }
    private var serviceCard: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                ZStack {
                    Circle().fill(accent.opacity(0.12)).frame(width:45,height:45)
                    if status.busy {ProgressView().controlSize(.small)}
                    else {Image(systemName:status.running ? "waveform.path.ecg" : "power").font(.title).foregroundStyle(accent)}
                }
                VStack(alignment:.leading,spacing:4) {
                    Text(statusTitle).font(.system(size:18,weight:.semibold))
                    Text("nfqws2  ·  utun + BPF").font(.system(size:12,design:.monospaced)).foregroundStyle(muted)
                }
            }
            Divider()
            Button(action:revealCurrent) {
                HStack {
                    VStack(alignment:.leading,spacing:5) {
                        Text(status.automatic ? (status.running ? "Авто · текущая стратегия" : "Авто · подбор при запуске") : "Выбранная стратегия").font(.callout).foregroundStyle(muted)
                        Text(status.automatic && !status.running && !status.busy ? "Проверить все стратегии" : chosen).font(.system(size:16,weight:.semibold)).foregroundStyle(accent)
                    }
                    Spacer()
                    Image(systemName:"scope").font(.title3).foregroundStyle(muted)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Показать выбранную стратегию в списке")
            Button(action:toggle) {
                Label(actionTitle,systemImage:status.running ? "stop.fill" : "play.fill")
                    .font(.system(size:15,weight:.semibold)).frame(maxWidth:.infinity).padding(.vertical,13)
                    .background(status.running ? Color.orange : accent,in:RoundedRectangle(cornerRadius:11)).foregroundStyle(.black)
            }.buttonStyle(.plain).disabled(status.busy)
        }.padding(20).background(LinearGradient(colors:[accent.opacity(0.12),.white.opacity(0.05)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:17))
    }
    private var ipCard: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("IPSet",systemImage:"network").font(.headline)
                Spacer()
                Button(action:lists) {Label("Открыть списки",systemImage:"folder")}.buttonStyle(.plain).foregroundStyle(accent)
            }
            HStack(spacing:4) {
                ForEach(modes.indices,id:\.self) { i in
                    let current = modes[i] == status.ipset
                    Button {if !current {ipChange(i)}} label:{
                        Text(labels[i]).fontWeight(.medium).frame(maxWidth:.infinity).padding(.vertical,7)
                            .foregroundStyle(current ? accent : muted)
                            .background(current ? accent.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(status.busy).help(modes[i])
                }
            }.padding(3).background(.black.opacity(0.2),in:RoundedRectangle(cornerRadius:9))
            Text(status.ipset == "any" ? "Все IPv4-адреса, кроме исключений." : status.ipset == "loaded" ? "Адреса из файла ipset-all.txt." : "Дополнительные правила по IP выключены.").foregroundStyle(muted).font(.callout)
        }.padding(16).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:14))
    }
    private func section(_ title:String,_ icon:String,@ViewBuilder _ content:() -> some View) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Label(title,systemImage:icon).font(.headline)
            content()
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:14))
    }
    private func option(_ title:String,_ detail:String,_ value:Binding<Bool>) -> some View {
        Toggle(isOn:value) {
            VStack(alignment:.leading,spacing:2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(muted)
            }
        }.toggleStyle(.switch).tint(accent)
    }
    private var loginBinding: Binding<Bool> {
        Binding(get:{loginItem},set:{ on in
            do {
                if on {try SMAppService.mainApp.register()} else {try SMAppService.mainApp.unregister()}
                loginError = SMAppService.mainApp.status == .requiresApproval ? "Разрешите приложение в «Системные настройки → Основные → Объекты входа»." : ""
            } catch {
                loginError = error.localizedDescription
            }
            loginItem = SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval
        })
    }
    private var settingsTab: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                section("Система","gearshape") {
                    option("Автозапуск","Открывать Zapret 2 Universal при входе в macOS",loginBinding)
                    if !loginError.isEmpty {Text(loginError).font(.caption).foregroundStyle(.orange)}
                    option("Запускать скрытым","При автозапуске оставаться в меню, не открывая окно",$startHidden)
                    Text("Служба защиты запускается вместе с Mac и без панели, пока вы не нажали «Остановить».").font(.caption).foregroundStyle(muted)
                }
                section("Сеть","network") {
                    HStack(spacing:4) {
                        ForEach(modes.indices,id:\.self) { i in
                            let current = modes[i] == status.ipset
                            Button {if !current {ipChange(i)}} label:{
                                Text("IPSet · "+labels[i]).fontWeight(.medium).frame(maxWidth:.infinity).padding(.vertical,7)
                                    .foregroundStyle(current ? accent : muted)
                                    .background(current ? accent.opacity(0.15) : Color.clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(status.busy)
                        }
                    }.padding(3).background(.black.opacity(0.2),in:RoundedRectangle(cornerRadius:9))
                    Text(status.ipset == "any" ? "Все IPv4-адреса, кроме исключений." : status.ipset == "loaded" ? "Адреса из файла ipset-all.txt." : "Дополнительные правила по IP выключены.").foregroundStyle(muted).font(.callout)
                    HStack(spacing:18) {
                        Button(action:lists) {Label("Редактор списков",systemImage:"folder")}
                        Button(action:openLog) {Label("Журнал службы",systemImage:"doc.text")}
                    }.buttonStyle(.plain).foregroundStyle(accent)
                }
                section("Обновления","arrow.triangle.2.circlepath") {
                    HStack {
                        VStack(alignment:.leading,spacing:2) {
                            Text("Версия \(status.version)").fontWeight(.medium)
                            Text(status.engine).font(.caption).foregroundStyle(muted)
                        }
                        Spacer()
                        if !status.updateTitle.isEmpty {
                            Button(status.updating ? "Установка…" : status.updateTitle,action:installUpdate).disabled(status.updating || status.busy)
                        } else {
                            Button("Проверить",action:checkUpdate)
                        }
                    }
                    option("Устанавливать автоматически","Скачать, проверить и установить новую версию, когда служба не занята",$autoInstall)
                }
            }.padding(.trailing,6)
        }
    }
    private var homeTab: some View {
        VStack(alignment:.leading,spacing:15) {
            serviceCard
            Button(action:test) {
                HStack {
                    Image(systemName:"speedometer").foregroundStyle(accent)
                    Text(status.testTitle.isEmpty ? (status.automatic && status.running ? "Повторить подбор" : "Тест стратегий") : status.testTitle).fontWeight(.medium)
                    Spacer()
                    Image(systemName:status.testTitle.isEmpty ? "chevron.right" : "stop.circle")
                }.padding(13).background(.white.opacity(0.055),in:RoundedRectangle(cornerRadius:11)).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!status.testEnabled)
            Text(hint)
                .font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }
    }
    var body: some View {
        HStack(spacing:0) {
            sidebar
            Divider()
            VStack(alignment:.leading,spacing:15) {
                HStack {
                    Image(nsImage:symbol("app",38))
                    Text("Zapret 2 Universal").font(.system(size:25,weight:.bold,design:.rounded))
                    Spacer()
                    Button { NSApp.keyWindow?.orderOut(nil) } label: { Label("Скрыть в меню",systemImage:"menubar.rectangle") }.buttonStyle(.plain).foregroundStyle(muted)
                }
                Picker("Раздел",selection:$status.tab) {
                    Text("Главная").tag(0)
                    Text(status.updateTitle.isEmpty ? "Настройки" : "Настройки ●").tag(1)
                }.pickerStyle(.segmented).labelsHidden()
                if status.tab == 0 {homeTab} else {settingsTab}
            }.padding(22).frame(minWidth:425,maxWidth:.infinity,maxHeight:.infinity)
        }.frame(minWidth:750,maxWidth:.infinity,minHeight:590,maxHeight:.infinity).background(Color(red:0.065,green:0.085,blue:0.12)).preferredColorScheme(.dark)
    }
}
