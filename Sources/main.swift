import Cocoa
import Carbon
import ServiceManagement

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var autoMenuItem: NSMenuItem!
    private var visibilityMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!

    private let overlayController = OverlayWindowController()
    private let translator = ComicTranslator()
    private var watcher: KindleScreenWatcher!
    private var settingsController: SettingsWindowController?
    private var currentTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupMenuBar()
        setupHotKeys()

        // Listen for duplicate launch activation signal -> open Settings instead of spawning a 2nd icon
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleDuplicateLaunchActivation),
            name: SingleInstanceGuard.activateNotification,
            object: nil
        )

        watcher = KindleScreenWatcher { [weak self] event in
            Task { @MainActor in
                self?.handleWatchEvent(event)
            }
        }

        Task {
            await watcher.setPaused(!ConfigStore.shared.config.autoTranslate)
            await watcher.start()
        }

        // Open settings automatically on first launch if missing permission or API key
        let cfg = ConfigStore.shared.config
        let isLocal = cfg.apiBaseURL.contains("localhost") || cfg.apiBaseURL.contains("127.0.0.1")
        let needsPerm = !CGPreflightScreenCaptureAccess()
        if needsPerm || (cfg.effectiveAPIKey.isEmpty && !isLocal) {
            openSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        SingleInstanceGuard.shared.release()
    }

    @objc private func handleDuplicateLaunchActivation() {
        openSettings()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 Kindle 漫画翻译", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "character.bubble.fill", accessibilityDescription: "Kindle 漫画翻译")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()

        statusMenuItem = NSMenuItem(title: "状态：等待检测 Kindle 窗口...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        autoMenuItem = NSMenuItem(
            title: ConfigStore.shared.config.autoTranslate ? "暂停自动翻译 (⌥P)" : "恢复自动翻译 (⌥P)",
            action: #selector(toggleAutoTranslate),
            keyEquivalent: ""
        )
        autoMenuItem.target = self
        menu.addItem(autoMenuItem)

        visibilityMenuItem = NSMenuItem(
            title: "隐藏中文译文 / 看原图 (⌥H)",
            action: #selector(toggleOverlayVisibility),
            keyEquivalent: ""
        )
        visibilityMenuItem.target = self
        menu.addItem(visibilityMenuItem)

        let forceItem = NSMenuItem(title: "立即重新翻译当前格 (⌥R)", action: #selector(forceRetranslate), keyEquivalent: "")
        forceItem.target = self
        menu.addItem(forceItem)

        let clearCtxItem = NSMenuItem(title: "清空上下文记忆（切换新漫画时）", action: #selector(clearContextMemory), keyEquivalent: "")
        clearCtxItem.target = self
        menu.addItem(clearCtxItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "设置 API 与权限...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        launchAtLoginMenuItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLoginFromMenu), keyEquivalent: "")
        launchAtLoginMenuItem.target = self
        launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(launchAtLoginMenuItem)

        let relaunchItem = NSMenuItem(title: "重启应用（授权后刷新权限）", action: #selector(relaunchApp), keyEquivalent: "")
        relaunchItem.target = self
        menu.addItem(relaunchItem)

        let configFolderItem = NSMenuItem(title: "打开配置文件目录", action: #selector(openConfigFolder), keyEquivalent: "")
        configFolderItem.target = self
        menu.addItem(configFolderItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Kindle 漫画翻译", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func setupHotKeys() {
        HotKeyManager.shared.install()
        HotKeyManager.shared.register(id: 1, keyCode: UInt32(kVK_ANSI_H), modifiers: UInt32(optionKey)) { [weak self] in
            self?.toggleOverlayVisibility()
        }
        HotKeyManager.shared.register(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(optionKey)) { [weak self] in
            self?.forceRetranslate()
        }
        HotKeyManager.shared.register(id: 3, keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(optionKey)) { [weak self] in
            self?.toggleAutoTranslate()
        }
    }

    private func handleWatchEvent(_ event: KindleScreenWatcher.WatchEvent) {
        switch event {
        case .kindleNotFound:
            statusMenuItem.title = "状态：未检测到当前屏幕可见的 Kindle"
            overlayController.hideWindow()

        case .windowFrameUpdated(let frame):
            overlayController.syncToKindleFrame(frame)
            if ConfigStore.shared.config.autoTranslate {
                statusMenuItem.title = "状态：已连接 Kindle · 自动监听中"
            }

        case .pageTransitionStarted(let frame):
            currentTask?.cancel()
            overlayController.syncToKindleFrame(frame)
            overlayController.clearBubbles()

        case .pageSettled(let snapshot):
            overlayController.syncToKindleFrame(snapshot.frame)
            processSnapshot(snapshot)

        case .permissionDenied(let msg):
            statusMenuItem.title = "状态：需授予录屏权限（请在设置中完成）"
            overlayController.showTransientStatus(msg, duration: 5.0)
        }
    }

    private func processSnapshot(_ snapshot: KindleWindowSnapshot) {
        currentTask?.cancel()
        let config = ConfigStore.shared.config

        currentTask = Task { [weak self] in
            guard let self = self else { return }
            let totalStart = CFAbsoluteTimeGetCurrent()

            let bubbles = await Task.detached(priority: .userInitiated) {
                VisionBubbleDetector.detectBubbles(in: snapshot.image)
            }.value

            if Task.isCancelled { return }
            logDebug("OCR detected \(bubbles.count) bubbles: \(bubbles.map { $0.englishText }.joined(separator: " | "))")

            guard !bubbles.isEmpty else {
                await MainActor.run {
                    self.overlayController.clearBubbles()
                    self.statusMenuItem.title = "状态：当前画面无对话气泡"
                }
                return
            }

            await MainActor.run {
                self.overlayController.showTransientStatus("翻译中 (\(bubbles.count) 处)...")
                self.statusMenuItem.title = "状态：正在翻译 \(bubbles.count) 个气泡..."
            }

            do {
                let translated = try await self.translator.translate(bubbles: bubbles, config: config)
                if Task.isCancelled { return }
                let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - totalStart) * 1000)
                logDebug("Translated \(translated.count) bubbles in \(elapsedMs)ms")
                await MainActor.run {
                    self.overlayController.showBubbles(translated)
                    self.statusMenuItem.title = "状态：已翻译 \(translated.count) 处 (\(elapsedMs) ms)"
                    self.overlayController.showTransientStatus("已译 \(translated.count) 处 · \(elapsedMs)ms", duration: 1.5)
                }
            } catch {
                if Task.isCancelled { return }
                logDebug("Translation error: \(error.localizedDescription)")
                await MainActor.run {
                    self.statusMenuItem.title = "状态：翻译失败"
                    self.overlayController.showTransientStatus("⚠️ \(error.localizedDescription)", duration: 4.5)
                }
            }
        }
    }

    @objc private func toggleAutoTranslate() {
        var cfg = ConfigStore.shared.config
        cfg.autoTranslate.toggle()
        ConfigStore.shared.config = cfg
        ConfigStore.shared.save()

        autoMenuItem.title = cfg.autoTranslate ? "暂停自动翻译 (⌥P)" : "恢复自动翻译 (⌥P)"
        statusMenuItem.title = cfg.autoTranslate ? "状态：自动监听中" : "状态：已暂停自动翻译"
        overlayController.showTransientStatus(cfg.autoTranslate ? "已恢复自动翻译 (⌥P)" : "已暂停自动翻译 (⌥P)", duration: 1.6)

        Task {
            await watcher.setPaused(!cfg.autoTranslate)
        }
    }

    @objc private func toggleOverlayVisibility() {
        let visible = overlayController.toggleVisibility()
        visibilityMenuItem.title = visible ? "隐藏中文译文 / 看原图 (⌥H)" : "显示中文译文 (⌥H)"
    }

    @objc private func forceRetranslate() {
        overlayController.showTransientStatus("正在重新识别...")
        Task {
            await translator.clearContext()
            await watcher.triggerForceCapture()
        }
    }

    @objc private func clearContextMemory() {
        Task {
            await translator.clearContext()
        }
        overlayController.showTransientStatus("已清空上下文记忆", duration: 1.6)
    }

    @objc private func toggleLaunchAtLoginFromMenu() {
        let currentlyEnabled = (SMAppService.mainApp.status == .enabled)
        do {
            if currentlyEnabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        } catch {
            openSettings()
        }
    }

    @objc private func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        SingleInstanceGuard.shared.release()

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        let escaped = bundleURL.path.replacingOccurrences(of: "'", with: "'\\''")
        task.arguments = ["-c", "sleep 0.4; open -n '\(escaped)'"]
        try? task.run()

        NSApp.terminate(nil)
    }

    @objc private func openSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(
                onTestConnection: { [weak self] cfg in
                    guard let self = self else { return .failure(TranslatorError.missingAPIKey) }
                    return await self.translator.testConnection(config: cfg)
                },
                onConfigSaved: { [weak self] in
                    self?.launchAtLoginMenuItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
                    self?.overlayController.overlayView.needsDisplay = true
                    Task {
                        await self?.watcher.triggerForceCapture()
                    }
                },
                onRelaunch: { [weak self] in
                    self?.relaunchApp()
                }
            )
        }
        settingsController?.loadFromStore()
        NSApp.activate(ignoringOtherApps: true)
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
    }

    @objc private func openConfigFolder() {
        NSWorkspace.shared.open(ConfigStore.shared.configDir)
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

@main
struct KindleComicTranslatorMain {
    static func main() {
        // Enforce single instance BEFORE initializing menu bar icon
        guard SingleInstanceGuard.shared.acquireOrNotifyExisting() else {
            exit(0)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
