import Cocoa
import ServiceManagement
import CoreGraphics

@MainActor
final class SettingsWindowController: NSWindowController {
    private let permBannerBox = NSBox()
    private let permLabel = NSTextField(labelWithString: "")
    private let openPermBtn = NSButton(title: "打开系统设置", target: nil, action: nil)
    private let relaunchBtn = NSButton(title: "授权后点此重启生效", target: nil, action: nil)

    private let baseURLField = NSTextField()
    private let apiKeyField = NSSecureTextField()
    private let modelField = NSTextField()
    private let fontScaleSlider = NSSlider(value: 1.0, minValue: 0.75, maxValue: 1.4, target: nil, action: nil)
    private let fontScaleLabel = NSTextField(labelWithString: "1.00x")
    private let statusBadgeCheck = NSButton(checkboxWithTitle: "在 Kindle 右下角显示轻量状态提示", target: nil, action: nil)
    private let launchAtLoginCheck = NSButton(checkboxWithTitle: "开机自动启动 Kindle 漫画翻译", target: nil, action: nil)
    private let testResultLabel = NSTextField(wrappingLabelWithString: "")

    private let onTestConnection: (AppConfig) async -> Result<String, Error>
    private let onConfigSaved: () -> Void
    private let onRelaunch: () -> Void

    init(
        onTestConnection: @escaping (AppConfig) async -> Result<String, Error>,
        onConfigSaved: @escaping () -> Void,
        onRelaunch: @escaping () -> Void
    ) {
        self.onTestConnection = onTestConnection
        self.onConfigSaved = onConfigSaved
        self.onRelaunch = onRelaunch

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Kindle 漫画翻译 · 设置"
        win.center()
        win.isReleasedWhenClosed = false
        super.init(window: win)
        setupUI()
        loadFromStore()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        // 1. Permission Onboarding Banner
        permBannerBox.boxType = .custom
        permBannerBox.cornerRadius = 8
        permBannerBox.borderWidth = 1
        permBannerBox.contentViewMargins = NSSize(width: 12, height: 8)
        permBannerBox.widthAnchor.constraint(equalToConstant: 500).isActive = true

        permLabel.font = .systemFont(ofSize: 12, weight: .medium)
        openPermBtn.target = self
        openPermBtn.action = #selector(openScreenRecordingSettings)
        openPermBtn.bezelStyle = .rounded
        openPermBtn.controlSize = .small

        relaunchBtn.target = self
        relaunchBtn.action = #selector(relaunchClicked)
        relaunchBtn.bezelStyle = .rounded
        relaunchBtn.controlSize = .small

        let permSpacer = NSView()
        permSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let permRow = NSStackView(views: [permLabel, permSpacer, openPermBtn, relaunchBtn])
        permRow.orientation = .horizontal
        permRow.alignment = .centerY
        permRow.spacing = 6
        permBannerBox.contentView = permRow
        root.addArrangedSubview(permBannerBox)

        // 2. Quick preset row
        let presetLabel = NSTextField(labelWithString: "快捷预设:")
        presetLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let btnDeepSeek = NSButton(title: "DeepSeek", target: self, action: #selector(presetDeepSeek))
        let btnOpenAI = NSButton(title: "OpenAI", target: self, action: #selector(presetOpenAI))
        let btnGemini = NSButton(title: "Gemini (OpenAI兼容)", target: self, action: #selector(presetGemini))
        let btnOllama = NSButton(title: "Ollama 本地", target: self, action: #selector(presetOllama))
        for b in [btnDeepSeek, btnOpenAI, btnGemini, btnOllama] {
            b.bezelStyle = .rounded
            b.controlSize = .small
        }
        let presetRow = NSStackView(views: [presetLabel, btnDeepSeek, btnOpenAI, btnGemini, btnOllama])
        presetRow.orientation = .horizontal
        presetRow.spacing = 6
        root.addArrangedSubview(presetRow)

        root.addArrangedSubview(makeFieldRow(label: "API Base URL:", field: baseURLField, placeholder: "https://api.deepseek.com/v1"))
        root.addArrangedSubview(makeFieldRow(label: "API Key:", field: apiKeyField, placeholder: "sk-... (Ollama 本地可留空)"))
        root.addArrangedSubview(makeFieldRow(label: "模型名称:", field: modelField, placeholder: "deepseek-chat / gpt-4o-mini / gemini-2.5-flash"))

        // 3. Font scale row
        let fsLabel = NSTextField(labelWithString: "译文字号缩放:")
        fsLabel.alignment = .right
        fsLabel.widthAnchor.constraint(equalToConstant: 96).isActive = true
        fontScaleSlider.target = self
        fontScaleSlider.action = #selector(sliderChanged)
        fontScaleSlider.widthAnchor.constraint(equalToConstant: 270).isActive = true
        fontScaleLabel.widthAnchor.constraint(equalToConstant: 50).isActive = true
        let fsRow = NSStackView(views: [fsLabel, fontScaleSlider, fontScaleLabel])
        fsRow.orientation = .horizontal
        fsRow.spacing = 10
        root.addArrangedSubview(fsRow)

        // 4. Checkboxes
        launchAtLoginCheck.target = self
        launchAtLoginCheck.action = #selector(launchAtLoginToggled)
        let checkRow = NSStackView(views: [statusBadgeCheck, launchAtLoginCheck])
        checkRow.orientation = .horizontal
        checkRow.spacing = 18
        root.addArrangedSubview(checkRow)

        // 5. Shortcuts hint
        let hint = NSTextField(wrappingLabelWithString: "全局快捷键：⌥H 一键显隐中文对照原图  |  ⌥R 强制重翻当前格  |  ⌥P 暂停/恢复自动翻译")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        root.addArrangedSubview(hint)

        // 6. Test result area
        testResultLabel.font = .systemFont(ofSize: 12)
        testResultLabel.textColor = .secondaryLabelColor
        testResultLabel.maximumNumberOfLines = 4
        testResultLabel.preferredMaxLayoutWidth = 490
        root.addArrangedSubview(testResultLabel)

        // 7. Action buttons
        let btnTest = NSButton(title: "测试连接与翻译", target: self, action: #selector(testClicked))
        btnTest.bezelStyle = .rounded
        let btnSave = NSButton(title: "保存并应用", target: self, action: #selector(saveClicked))
        btnSave.bezelStyle = .rounded
        btnSave.keyEquivalent = "\r"

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let btnRow = NSStackView(views: [btnTest, spacer, btnSave])
        btnRow.orientation = .horizontal
        btnRow.widthAnchor.constraint(equalToConstant: 500).isActive = true
        root.addArrangedSubview(btnRow)
    }

    private func makeFieldRow(label: String, field: NSTextField, placeholder: String) -> NSView {
        let lbl = NSTextField(labelWithString: label)
        lbl.alignment = .right
        lbl.widthAnchor.constraint(equalToConstant: 96).isActive = true
        field.placeholderString = placeholder
        field.widthAnchor.constraint(equalToConstant: 394).isActive = true
        let row = NSStackView(views: [lbl, field])
        row.orientation = .horizontal
        row.spacing = 10
        return row
    }

    func refreshPermissionBanner() {
        let hasPerm = CGPreflightScreenCaptureAccess()
        if hasPerm {
            permLabel.stringValue = "✅ 录屏权限已就绪"
            permLabel.textColor = .systemGreen
            permBannerBox.fillColor = NSColor.systemGreen.withAlphaComponent(0.08)
            permBannerBox.borderColor = NSColor.systemGreen.withAlphaComponent(0.30)
            openPermBtn.isHidden = true
            relaunchBtn.isHidden = true
        } else {
            permLabel.stringValue = "⚠️ 需授予「录屏与系统录音」权限"
            permLabel.textColor = .systemOrange
            permBannerBox.fillColor = NSColor.systemOrange.withAlphaComponent(0.10)
            permBannerBox.borderColor = NSColor.systemOrange.withAlphaComponent(0.35)
            openPermBtn.isHidden = false
            relaunchBtn.isHidden = false
        }
    }

    func loadFromStore() {
        refreshPermissionBanner()
        let cfg = ConfigStore.shared.config
        baseURLField.stringValue = cfg.apiBaseURL
        apiKeyField.stringValue = cfg.apiKey
        modelField.stringValue = cfg.model
        fontScaleSlider.doubleValue = cfg.fontSizeScale
        fontScaleLabel.stringValue = String(format: "%.2fx", cfg.fontSizeScale)
        statusBadgeCheck.state = cfg.showStatusBadge ? .on : .off
        launchAtLoginCheck.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        testResultLabel.stringValue = ""
    }

    private func buildCurrentConfig() -> AppConfig {
        var cfg = ConfigStore.shared.config
        cfg.apiBaseURL = baseURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.apiKey = apiKeyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.fontSizeScale = fontScaleSlider.doubleValue
        cfg.showStatusBadge = (statusBadgeCheck.state == .on)
        return cfg
    }

    @objc private func openScreenRecordingSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func relaunchClicked() {
        onRelaunch()
    }

    @objc private func launchAtLoginToggled() {
        let enable = (launchAtLoginCheck.state == .on)
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            testResultLabel.textColor = .systemOrange
            testResultLabel.stringValue = "开机自启动设置失败（请先将应用拖入「应用程序」文件夹后再开启）：\(error.localizedDescription)"
            launchAtLoginCheck.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }

    @objc private func sliderChanged() {
        fontScaleLabel.stringValue = String(format: "%.2fx", fontScaleSlider.doubleValue)
    }

    @objc private func presetDeepSeek() {
        baseURLField.stringValue = "https://api.deepseek.com/v1"
        modelField.stringValue = "deepseek-chat"
    }

    @objc private func presetOpenAI() {
        baseURLField.stringValue = "https://api.openai.com/v1"
        modelField.stringValue = "gpt-4o-mini"
    }

    @objc private func presetGemini() {
        baseURLField.stringValue = "https://generativelanguage.googleapis.com/v1beta/openai"
        modelField.stringValue = "gemini-2.5-flash"
    }

    @objc private func presetOllama() {
        baseURLField.stringValue = "http://127.0.0.1:11434/v1"
        modelField.stringValue = "qwen2.5:7b"
    }

    @objc private func testClicked() {
        let cfg = buildCurrentConfig()
        testResultLabel.textColor = .secondaryLabelColor
        testResultLabel.stringValue = "正在测试 API 连接..."
        Task {
            let result = await onTestConnection(cfg)
            switch result {
            case .success(let msg):
                testResultLabel.textColor = .systemGreen
                testResultLabel.stringValue = msg
            case .failure(let err):
                testResultLabel.textColor = .systemRed
                testResultLabel.stringValue = err.localizedDescription
            }
        }
    }

    @objc private func saveClicked() {
        ConfigStore.shared.config = buildCurrentConfig()
        ConfigStore.shared.save()
        onConfigSaved()
        window?.close()
    }
}
