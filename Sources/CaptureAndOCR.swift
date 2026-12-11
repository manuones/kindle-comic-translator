import Foundation
import AppKit
import ScreenCaptureKit
import Vision
import CoreGraphics

func logDebug(_ msg: String) {
    let ts = ISO8601DateFormatter().string(from: Date())
    let line = "[\(ts)] \(msg)\n"
    let path = "/tmp/kindle-comic-translator.log"
    if let data = line.data(using: .utf8) {
        if FileManager.default.fileExists(atPath: path),
           let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}

struct RGBColor {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    var luminance: CGFloat {
        0.299 * r + 0.587 * g + 0.114 * b
    }

    var nsColor: NSColor {
        NSColor(calibratedRed: r, green: g, blue: b, alpha: 1.0)
    }

    var isDark: Bool {
        luminance < 0.45
    }
}

struct DetectedBubble {
    let id: Int
    /// Normalized rect in top-left origin coordinates (0...1)
    let normalizedRect: CGRect
    let englishText: String
    let backgroundColor: RGBColor
    let lineCount: Int
}

struct OCRLine {
    let text: String
    /// Top-left origin normalized rect (0...1)
    let rect: CGRect
    let confidence: Float
}

final class VisionBubbleDetector {
    static func detectBubbles(in image: CGImage) -> [DetectedBubble] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.012

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            print("[Vision] OCR error: \(error)")
            return []
        }

        guard let observations = request.results, !observations.isEmpty else {
            return []
        }

        // Convert Vision bottom-left normalized rects to top-left normalized rects
        var lines: [OCRLine] = []
        for obs in observations {
            guard let candidate = obs.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            // Filter out non-alphanumeric single-char artifacts
            let hasLetter = text.unicodeScalars.contains { CharacterSet.letters.contains($0) }
            if !hasLetter && text.count <= 2 { continue }

            let b = obs.boundingBox
            let topLeftRect = CGRect(
                x: b.minX,
                y: 1.0 - b.maxY,
                width: b.width,
                height: b.height
            )

            // Exclude Kindle window titlebar / bottom progress bar UI
            if topLeftRect.minY < 0.045 || topLeftRect.maxY > 0.965 {
                continue
            }
            // Exclude lone page-turn chevron artifacts on far left/right edges
            if (topLeftRect.maxX < 0.06 || topLeftRect.minX > 0.94) && text.count <= 3 {
                continue
            }

            lines.append(OCRLine(text: text, rect: topLeftRect, confidence: candidate.confidence))
        }

        if lines.isEmpty { return [] }

        // Union-Find clustering of lines into speech bubbles / caption boxes
        let n = lines.count
        var parent = Array(0..<n)

        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { r = parent[r] }
            var cur = x
            while parent[cur] != r {
                let next = parent[cur]
                parent[cur] = r
                cur = next
            }
            return r
        }

        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[ra] = rb }
        }

        for i in 0..<n {
            for j in (i + 1)..<n {
                if shouldMerge(lines[i].rect, lines[j].rect) {
                    union(i, j)
                }
            }
        }

        var groups: [Int: [OCRLine]] = [:]
        for i in 0..<n {
            groups[find(i), default: []].append(lines[i])
        }

        // Build clustered bubbles
        var rawBubbles: [(rect: CGRect, text: String, lineCount: Int)] = []
        for (_, groupLines) in groups {
            // Sort lines top-to-bottom, then left-to-right
            let sorted = groupLines.sorted { a, b in
                let rowTol = min(a.rect.height, b.rect.height) * 0.55
                if abs(a.rect.midY - b.rect.midY) > rowTol {
                    return a.rect.midY < b.rect.midY
                }
                return a.rect.minX < b.rect.minX
            }

            var unionRect = sorted[0].rect
            for line in sorted.dropFirst() {
                unionRect = unionRect.union(line.rect)
            }

            // Join lines naturally, preserving em-dash breaks cleanly
            var joined = ""
            for (idx, line) in sorted.enumerated() {
                let t = line.text
                if idx == 0 {
                    joined = t
                } else if joined.hasSuffix("-") && !joined.hasSuffix("--") && !joined.hasSuffix(" -") {
                    // Comic hyphenation or abrupt dash: keep dash, add space only if it's a clause dash
                    joined += " " + t
                } else {
                    joined += " " + t
                }
            }

            // Skip single giant decorative SFX if it's huge and 1 short word (e.g. "BAM!")
            if sorted.count == 1 && unionRect.height > 0.14 && joined.count <= 8 {
                continue
            }

            rawBubbles.append((rect: unionRect, text: joined, lineCount: sorted.count))
        }

        // Sort bubbles in Western comic reading order (top-to-bottom bands, left-to-right)
        rawBubbles.sort { a, b in
            let yDiff = a.rect.minY - b.rect.minY
            if abs(yDiff) > 0.08 {
                return a.rect.minY < b.rect.minY
            }
            return a.rect.minX < b.rect.minX
        }

        // Sample background color for each bubble
        let pixelSampler = ImagePixelSampler(image: image)
        return rawBubbles.enumerated().map { idx, item in
            let bg = pixelSampler?.sampleBubbleBackground(normalizedRect: item.rect)
                ?? RGBColor(r: 0.99, g: 0.99, b: 0.99)
            return DetectedBubble(
                id: idx + 1,
                normalizedRect: item.rect,
                englishText: item.text,
                backgroundColor: bg,
                lineCount: item.lineCount
            )
        }
    }

    private static func shouldMerge(_ a: CGRect, _ b: CGRect) -> Bool {
        let maxH = max(a.height, b.height)
        let minH = min(a.height, b.height)
        // Height ratio guard (don't merge huge SFX with normal speech)
        if minH / max(maxH, 0.0001) < 0.42 {
            return false
        }

        // Vertical gap between lines
        let vGap: CGFloat
        if a.maxY < b.minY {
            vGap = b.minY - a.maxY
        } else if b.maxY < a.minY {
            vGap = a.minY - b.maxY
        } else {
            vGap = 0
        }

        // Horizontal gap / overlap
        let hGap: CGFloat
        if a.maxX < b.minX {
            hGap = b.minX - a.maxX
        } else if b.maxX < a.minX {
            hGap = a.minX - b.maxX
        } else {
            hGap = 0
        }

        // Case 1: Vertically stacked lines in the same bubble/caption
        if vGap <= maxH * 0.95 {
            // Require horizontal overlap or small horizontal gap
            let overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
            if overlapX > -maxH * 0.6 {
                return true
            }
        }

        // Case 2: Same horizontal line split into two fragments
        let sameRow = abs(a.midY - b.midY) <= maxH * 0.5
        if sameRow && hGap <= maxH * 1.4 {
            return true
        }

        return false
    }
}

final class ImagePixelSampler {
    private let width: Int
    private let height: Int
    private let pixels: [UInt8]

    init?(image: CGImage) {
        // Downsample to max 600px wide for fast sampling
        let scale = min(1.0, 600.0 / Double(max(image.width, 1)))
        let w = max(1, Int(Double(image.width) * scale))
        let h = max(1, Int(Double(image.height) * scale))
        var buf = [UInt8](repeating: 255, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        self.width = w
        self.height = h
        self.pixels = buf
    }

    /// Samples pixels inside and slightly around the text bounding box and picks
    /// the representative background color (75th-percentile luminance cluster or mode)
    /// so black ink letters don't darken the bubble background.
    func sampleBubbleBackground(normalizedRect rect: CGRect) -> RGBColor {
        let padX = min(0.012, rect.width * 0.08)
        let padY = min(0.012, rect.height * 0.12)
        let x0 = max(0, Int((rect.minX - padX) * CGFloat(width)))
        let x1 = min(width - 1, Int((rect.maxX + padX) * CGFloat(width)))
        let y0 = max(0, Int((rect.minY - padY) * CGFloat(height)))
        let y1 = min(height - 1, Int((rect.maxY + padY) * CGFloat(height)))

        guard x1 > x0, y1 > y0 else {
            return RGBColor(r: 0.99, g: 0.99, b: 0.99)
        }

        // Sample border ring + sparse interior points
        var samples: [(luma: Double, r: Double, g: Double, b: Double)] = []
        let stepX = max(1, (x1 - x0) / 14)
        let stepY = max(1, (y1 - y0) / 10)

        var y = y0
        while y <= y1 {
            var x = x0
            while x <= x1 {
                let idx = (y * width + x) * 4
                let r = Double(pixels[idx]) / 255.0
                let g = Double(pixels[idx + 1]) / 255.0
                let b = Double(pixels[idx + 2]) / 255.0
                let luma = 0.299 * r + 0.587 * g + 0.114 * b
                samples.append((luma, r, g, b))
                x += stepX
            }
            y += stepY
        }

        guard !samples.isEmpty else {
            return RGBColor(r: 0.99, g: 0.99, b: 0.99)
        }

        samples.sort { $0.luma < $1.luma }

        // If median is dark (< 0.35), it's a dark narration box with light text -> pick 25th percentile
        // Otherwise it's a light bubble with dark ink -> pick 80th percentile
        let median = samples[samples.count / 2].luma
        let pickIdx = median < 0.35
            ? Int(Double(samples.count - 1) * 0.22)
            : Int(Double(samples.count - 1) * 0.80)
        let picked = samples[pickIdx]
        return RGBColor(r: CGFloat(picked.r), g: CGFloat(picked.g), b: CGFloat(picked.b))
    }
}

/// Computes a fast 24x24 grayscale fingerprint of the central comic area
/// (ignoring top titlebar and left/right Kindle hover arrows) for change detection.
struct FrameFingerprint: Equatable {
    let bytes: [UInt8]

    static func compute(from image: CGImage) -> FrameFingerprint? {
        let w = 24
        let h = 24
        let cropX = Int(Double(image.width) * 0.07)
        let cropY = Int(Double(image.height) * 0.06)
        let cropW = max(1, Int(Double(image.width) * 0.86))
        let cropH = max(1, Int(Double(image.height) * 0.88))

        guard let cropped = image.cropping(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH)) else {
            return nil
        }

        var gray = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
        return FrameFingerprint(bytes: gray)
    }

    /// Mean absolute pixel difference (0...255)
    func meanDiff(from other: FrameFingerprint) -> Double {
        guard bytes.count == other.bytes.count, !bytes.isEmpty else { return 255.0 }
        var sum = 0
        for i in 0..<bytes.count {
            sum += abs(Int(bytes[i]) - Int(other.bytes[i]))
        }
        return Double(sum) / Double(bytes.count)
    }
}

struct KindleWindowSnapshot {
    let windowID: CGWindowID
    let frame: CGRect
    let image: CGImage
    let fingerprint: FrameFingerprint
}

actor KindleScreenWatcher {
    enum WatchEvent {
        case kindleNotFound
        case windowFrameUpdated(CGRect)
        case pageTransitionStarted(CGRect)
        case pageSettled(KindleWindowSnapshot)
        case permissionDenied(String)
    }

    private var isRunning = false
    private var isPaused = false
    private var permissionRequestedOnce = false
    private var lastFrame: CGRect = .zero
    private var lastCapturedFingerprint: FrameFingerprint?
    private var lastSettledFingerprint: FrameFingerprint?
    private var stableCount = 0
    private var needsTranslation = true
    private var forceNext = false

    private let onEvent: @Sendable (WatchEvent) -> Void

    init(onEvent: @escaping @Sendable (WatchEvent) -> Void) {
        self.onEvent = onEvent
    }

    func setPaused(_ paused: Bool) {
        self.isPaused = paused
    }

    func triggerForceCapture() {
        self.forceNext = true
        self.needsTranslation = true
        self.stableCount = 999
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        Task {
            await loop()
        }
    }

    func stop() {
        isRunning = false
    }

    private func loop() async {
        while isRunning {
            let intervalMs = max(100, ConfigStore.shared.config.pollIntervalMs)
            let settleTarget = max(1, ConfigStore.shared.config.settleFrames)

            if !isPaused || forceNext {
                await tick(settleTarget: settleTarget)
            }

            try? await Task.sleep(nanoseconds: UInt64(intervalMs) * 1_000_000)
        }
    }

    private func tick(settleTarget: Int) async {
        // Non-prompting preflight check so macOS NEVER spams the TCC dialog
        if !CGPreflightScreenCaptureAccess() {
            logDebug("CGPreflightScreenCaptureAccess() == false (requestedOnce=\(permissionRequestedOnce))")
            if !permissionRequestedOnce {
                permissionRequestedOnce = true
                _ = CGRequestScreenCaptureAccess()
            }
            onEvent(.permissionDenied("缺少录屏权限：请到系统设置勾选后重启本应用"))
            isPaused = true
            return
        }

        do {
            let myPID = ProcessInfo.processInfo.processIdentifier
            let myBundleID = Bundle.main.bundleIdentifier ?? "com.local.kindle-comic-translator"
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let kindleWindows = content.windows.filter { win in
                guard let app = win.owningApplication else { return false }
                // CRITICAL: never match our own app (KindleComicTranslator) or its overlay/settings windows!
                if app.processID == myPID || app.bundleIdentifier == myBundleID {
                    return false
                }
                let appName = app.applicationName
                let bundleId = app.bundleIdentifier
                let isKindle = appName == "Kindle" ||
                               appName == "Amazon Kindle" ||
                               bundleId.localizedCaseInsensitiveContains("amazon.Lassen") ||
                               bundleId.localizedCaseInsensitiveContains("amazon.Kindle")
                return isKindle && win.frame.width >= 300 && win.frame.height >= 300
            }

            guard let target = kindleWindows.max(by: { ($0.frame.width * $0.frame.height) < ($1.frame.width * $1.frame.height) }) else {
                if lastFrame != .zero {
                    lastFrame = .zero
                    logDebug("Kindle window not found on current screen")
                    onEvent(.kindleNotFound)
                }
                return
            }

            // Skip capturing while window is mid-swipe across macOS Spaces (prevents transient -3811 errors)
            let onPrimaryScreen = target.frame.maxX > 100 && target.frame.minX < 3800
            if !onPrimaryScreen {
                return
            }

            if target.frame != lastFrame {
                lastFrame = target.frame
                logDebug("Matched Kindle window: id=\(target.windowID) app='\(target.owningApplication?.applicationName ?? "")' bundle='\(target.owningApplication?.bundleIdentifier ?? "")' frame=\(target.frame)")
                onEvent(.windowFrameUpdated(target.frame))
            }

            // Capture at ~1.25x window size for crisp comic OCR + fast latency (~90-140ms)
            let filter = SCContentFilter(desktopIndependentWindow: target)
            let config = SCStreamConfiguration()
            let capScale: CGFloat = target.frame.width > 1600 ? 1.0 : 1.35
            config.width = max(1, Int(target.frame.width * capScale))
            config.height = max(1, Int(target.frame.height * capScale))
            config.scalesToFit = true
            config.showsCursor = false

            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let fp = FrameFingerprint.compute(from: image) else { return }

            if forceNext {
                forceNext = false
                lastCapturedFingerprint = fp
                lastSettledFingerprint = fp
                needsTranslation = false
                stableCount = 0
                onEvent(.pageSettled(KindleWindowSnapshot(windowID: target.windowID, frame: target.frame, image: image, fingerprint: fp)))
                return
            }

            if let prev = lastCapturedFingerprint {
                let diff = fp.meanDiff(from: prev)
                if diff > 2.2 {
                    // Page or Guided View panel is actively moving/changing!
                    stableCount = 0
                    if !needsTranslation {
                        needsTranslation = true
                        onEvent(.pageTransitionStarted(target.frame))
                    }
                } else {
                    // Frame is stationary
                    stableCount += 1
                    if needsTranslation && stableCount >= settleTarget {
                        let diffFromLastTranslated = lastSettledFingerprint.map { fp.meanDiff(from: $0) } ?? 999.0
                        needsTranslation = false
                        if diffFromLastTranslated > 2.2 {
                            lastSettledFingerprint = fp
                            onEvent(.pageSettled(KindleWindowSnapshot(windowID: target.windowID, frame: target.frame, image: image, fingerprint: fp)))
                        }
                    }
                }
            } else {
                // First capture ever
                needsTranslation = true
                stableCount = settleTarget
            }

            lastCapturedFingerprint = fp
        } catch let err as NSError {
            if err.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && err.code == -3801 {
                logDebug("ScreenCaptureKit permission error (-3801): \(err.localizedDescription)")
                onEvent(.permissionDenied("录屏权限未生效：请在系统设置中勾选并重启本应用"))
                isPaused = true
            } else if err.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && err.code == -3811 {
                // Transient error when Kindle slides off-screen during macOS Space swipe; ignore and keep watching
                logDebug("Transient -3811 (Kindle mid-swipe/off-screen), continuing...")
            } else {
                logDebug("ScreenCaptureKit error: domain=\(err.domain) code=\(err.code) desc=\(err.localizedDescription)")
            }
        }
    }
}
