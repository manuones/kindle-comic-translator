import Cocoa

final class OverlayView: NSView {
    var bubbles: [TranslatedBubble] = [] {
        didSet { needsDisplay = true }
    }
    var statusText: String? = nil {
        didSet { needsDisplay = true }
    }
    var isOverlayVisible: Bool = true {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        let cfg = ConfigStore.shared.config

        if isOverlayVisible {
            for item in bubbles {
                drawBubble(item, config: cfg)
            }
        }

        if cfg.showStatusBadge, let status = statusText, !status.isEmpty {
            drawStatusBadge(status)
        }
    }

    private func drawBubble(_ item: TranslatedBubble, config: AppConfig) {
        let nr = item.bubble.normalizedRect
        let rawRect = CGRect(
            x: nr.minX * bounds.width,
            y: nr.minY * bounds.height,
            width: nr.width * bounds.width,
            height: nr.height * bounds.height
        )

        // Expand slightly to fully cover original English lettering tails/ascenders
        let padX = max(8.0, min(18.0, rawRect.width * 0.08))
        let padY = max(6.0, min(14.0, rawRect.height * 0.10))
        let boxRect = rawRect
            .insetBy(dx: -padX, dy: -padY)
            .intersection(bounds.insetBy(dx: 4, dy: 4))

        guard boxRect.width > 12, boxRect.height > 12 else { return }

        // Fill rounded rectangle with sampled bubble background color
        let bg = item.bubble.backgroundColor
        let fillColor = bg.nsColor.withAlphaComponent(CGFloat(config.overlayOpacity))
        let cornerRadius = min(12.0, min(boxRect.width, boxRect.height) * 0.22)
        let path = NSBezierPath(roundedRect: boxRect, xRadius: cornerRadius, yRadius: cornerRadius)
        fillColor.setFill()
        path.fill()

        // Draw auto-fitted Simplified Chinese text centered inside boxRect
        let textInsetX = max(5.0, padX * 0.45)
        let textInsetY = max(4.0, padY * 0.35)
        let textRect = boxRect.insetBy(dx: textInsetX, dy: textInsetY)
        guard textRect.width > 8, textRect.height > 8 else { return }

        let textColor: NSColor = bg.isDark
            ? NSColor(calibratedWhite: 0.96, alpha: 1.0)
            : NSColor(calibratedWhite: 0.08, alpha: 1.0)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineHeightMultiple = 1.12

        let text = item.chineseText
        let bestFont = fitFont(
            text: text,
            in: textRect.size,
            paragraph: paragraph,
            scale: CGFloat(config.fontSizeScale)
        )

        let attrs: [NSAttributedString.Key: Any] = [
            .font: bestFont,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph
        ]

        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let measured = attrStr.boundingRect(
            with: CGSize(width: textRect.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )

        let drawY = textRect.minY + max(0, (textRect.height - measured.height) / 2.0)
        let finalRect = CGRect(
            x: textRect.minX,
            y: drawY,
            width: textRect.width,
            height: min(textRect.height, ceil(measured.height) + 4)
        )
        attrStr.draw(with: finalRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func fitFont(
        text: String,
        in size: CGSize,
        paragraph: NSParagraphStyle,
        scale: CGFloat
    ) -> NSFont {
        let minPt: CGFloat = 10.0
        let maxPt: CGFloat = max(14.0, min(32.0, size.height * 0.65)) * scale

        var lo = minPt
        var hi = maxPt
        var best = minPt

        for _ in 0..<10 {
            let mid = (lo + hi) / 2.0
            let font = comicFont(size: mid)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: paragraph
            ]
            let rect = (text as NSString).boundingRect(
                with: CGSize(width: size.width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            if rect.height <= size.height && rect.width <= size.width + 2 {
                best = mid
                lo = mid
            } else {
                hi = mid
            }
        }
        return comicFont(size: best)
    }

    private func comicFont(size: CGFloat) -> NSFont {
        if let f = NSFont(name: "PingFangSC-Medium", size: size) {
            return f
        }
        return NSFont.systemFont(ofSize: size, weight: .medium)
    }

    private func drawStatusBadge(_ status: String) {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.95)
        ]
        let str = NSAttributedString(string: status, attributes: attrs)
        let sz = str.size()
        let padX: CGFloat = 10
        let padY: CGFloat = 5
        let w = sz.width + padX * 2
        let h = sz.height + padY * 2
        let badgeRect = CGRect(
            x: bounds.width - w - 18,
            y: bounds.height - h - 18,
            width: w,
            height: h
        )
        let path = NSBezierPath(roundedRect: badgeRect, xRadius: h / 2, yRadius: h / 2)
        NSColor.black.withAlphaComponent(0.68).setFill()
        path.fill()

        str.draw(at: CGPoint(x: badgeRect.minX + padX, y: badgeRect.minY + padY))
    }
}

@MainActor
final class OverlayWindowController {
    let window: NSWindow
    let overlayView: OverlayView
    private var statusFadeWorkItem: DispatchWorkItem?

    init() {
        let initialRect = CGRect(x: 100, y: 100, width: 800, height: 600)
        let win = NSWindow(
            contentRect: initialRect,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.backgroundColor = .clear
        win.isOpaque = false
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        win.isReleasedWhenClosed = false

        let view = OverlayView(frame: CGRect(origin: .zero, size: initialRect.size))
        view.autoresizingMask = [.width, .height]
        win.contentView = view

        self.window = win
        self.overlayView = view
    }

    /// Converts CGWindow top-left global coordinates to AppKit bottom-left global coordinates
    func syncToKindleFrame(_ cgFrame: CGRect) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080
        let appKitY = primaryHeight - cgFrame.origin.y - cgFrame.height
        let appKitFrame = CGRect(
            x: cgFrame.origin.x,
            y: appKitY,
            width: cgFrame.width,
            height: cgFrame.height
        )
        if window.frame != appKitFrame {
            window.setFrame(appKitFrame, display: true)
        }
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    func hideWindow() {
        overlayView.bubbles = []
        overlayView.statusText = nil
        window.orderOut(nil)
    }

    func clearBubbles() {
        overlayView.bubbles = []
    }

    func showBubbles(_ bubbles: [TranslatedBubble]) {
        overlayView.bubbles = bubbles
        if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    func toggleVisibility() -> Bool {
        overlayView.isOverlayVisible.toggle()
        showTransientStatus(overlayView.isOverlayVisible ? "已显示中文译文 (⌥H)" : "已隐藏译文·显示原图 (⌥H)", duration: 1.4)
        return overlayView.isOverlayVisible
    }

    func showTransientStatus(_ text: String, duration: TimeInterval? = nil) {
        statusFadeWorkItem?.cancel()
        overlayView.statusText = text
        if let duration = duration {
            let item = DispatchWorkItem { [weak self] in
                self?.overlayView.statusText = nil
            }
            statusFadeWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
        }
    }
}
