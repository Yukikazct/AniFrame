import SwiftUI
#if os(iOS)
import UIKit
typealias BulletHost = UIView
typealias BulletRepresentable = UIViewRepresentable
#else
import AppKit
typealias BulletHost = NSView
typealias BulletRepresentable = NSViewRepresentable
#endif
import AVFoundation
import QuartzCore
import CoreText

/// Expects bullets in ascending time order. Recreate with .id(trackID) on track changes.
/// A single Core Animation timeline follows the video clock, including pause and playback speed.
struct BulletOverlay: BulletRepresentable {
    let bullets: [Bullet]
    let player: AVPlayer
    let opacity: Double
    let fontSize: Double
    let area: Double
    let delay: Double
    let density: Double

    #if os(iOS)
    func makeUIView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateUIView(_ view: Surface, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.detach() }
    #else
    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateNSView(_ view: Surface, context: Context) { view.update(self) }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.detach() }
    #endif

    final class Surface: BulletHost {
        private struct Style: Equatable {
            let size: Double
            let area: Double
            let delay: Double
            let density: Double
        }

        // All comments moving in the same direction travel at the same speed.
        // Thus the next comment can enter as soon as its predecessor clears the edge.
        private struct Lane {
            var direction = 0
            var tailEntered = -Double.infinity
            var empty = -Double.infinity

            func available(at time: Double, direction next: Int) -> Bool {
                if next != 0 && next == direction { return time >= tailEntered }
                return time >= empty
            }
        }

        private let container = CALayer()
        private let sync = CALayer()
        private weak var item: AVPlayerItem?
        private var player: AVPlayer?
        private var timeToken: Any?
        private var observations: [NSKeyValueObservation] = []
        private var comments: [Bullet] = []
        private var style = Style(size: 22, area: 0.6, delay: 0, density: 1)
        private var lastSize: CGSize = .zero
        private var lastTime: Double?
        private var cursor = 0
        private var lanes: [Lane] = []
        private var onScreen: [(layer: CALayer, end: Double)] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            container.masksToBounds = true
            #if os(iOS)
            isOpaque = false
            isUserInteractionEnabled = false
            layer.addSublayer(container)
            #else
            wantsLayer = true
            layer?.addSublayer(container)
            #endif
            container.addSublayer(sync)
        }

        required init?(coder: NSCoder) { nil }
        #if os(iOS)
        override func layoutSubviews() {
            super.layoutSubviews()
            refresh()
        }
        #else
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var isOpaque: Bool { false }

        override func layout() {
            super.layout()
            refresh()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            lastTime = nil
            refresh()
        }
        #endif

        func update(_ config: BulletOverlay) {
            let next = Style(size: min(36, max(14, config.fontSize)),
                             area: min(1, max(0.2, config.area)),
                             delay: config.delay.isFinite ? config.delay : 0,
                             density: min(1, max(0.1, config.density)))
            let newPlayer = player !== config.player
            let reset = newPlayer || style != next || comments.count != config.bullets.count
            if reset {
                comments = config.bullets
                style = next
                lastTime = nil
            }
            if newPlayer {
                detach()
                let source = config.player
                player = source
                let updateClock: @Sendable () -> Void = { [weak self] in
                    DispatchQueue.main.async { self?.refresh() }
                }
                observations = [
                    source.observe(\.currentItem, options: [.new]) { _, _ in updateClock() },
                    source.observe(\.timeControlStatus, options: [.new]) { _, _ in updateClock() },
                    source.observe(\.rate, options: [.new]) { _, _ in updateClock() }
                ]
                let interval = CMTime(value: 1, timescale: 4)
                timeToken = source.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refresh() }
                }
            }
            let alpha = Float(min(1, max(0, config.opacity)))
            if alpha != container.opacity {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                container.opacity = alpha
                CATransaction.commit()
            }
            if reset { refresh() }
        }

        func detach() {
            if let token = timeToken { player?.removeTimeObserver(token) }
            timeToken = nil
            observations.forEach { $0.invalidate() }
            observations.removeAll()
            player = nil
            item = nil
            sync.sublayers = nil
            onScreen.removeAll()
            lastTime = nil
        }

        private func lowerBound(_ time: Double) -> Int {
            var low = 0, high = comments.count
            while low < high {
                let mid = low + (high - low) / 2
                if comments[mid].time < time { low = mid + 1 } else { high = mid }
            }
            return low
        }

        private func refresh() {
            guard let player else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            if player.currentItem !== item || player.currentItem == nil {
                sync.sublayers = nil
                onScreen.removeAll(keepingCapacity: true)
                item = player.currentItem
                lastTime = nil
            }
            guard item != nil else { return }
            let size = bounds.size
            let now = player.currentTime().seconds
            if size != lastSize {
                container.frame = bounds
                lastSize = size
                lastTime = nil
            }
            guard size.width > 1, size.height > 1, now.isFinite else { return }
            // CABasicAnimation runs in the compositor. Adjust its shared timebase only
            // at transitions and on drift, avoiding a layout pass for every frame.
            let rate: Float = player.timeControlStatus == .playing ? player.rate : 0
            let tick = container.convertTime(CACurrentMediaTime(), from: nil)
            let drift = abs(sync.convertTime(tick, from: container) - now)
            if lastTime == nil || sync.speed != rate || drift > (rate == 0 ? 0.001 : 0.045) {
                sync.beginTime = tick
                sync.timeOffset = now
                sync.speed = rate
            }
            let spacing = ceil(style.size * 1.43) + 4
            // Keep a dedicated subtitle zone at the bottom even at maximum coverage.
            let count = max(1, Int((size.height * 0.82 * style.area - 8) / spacing))
            let elapsed = now - (lastTime ?? now)
            if lastTime == nil || elapsed < -0.05 || elapsed > 1 {
                sync.sublayers = nil
                sync.frame = container.bounds
                onScreen.removeAll(keepingCapacity: true)
                lanes = Array(repeating: Lane(), count: count)
                // At most 2.2 screen widths / (one screen per 7 seconds).
                cursor = lowerBound(now - style.delay - 16)
            }
            lastTime = now
            onScreen.removeAll { item in
                guard item.end < now - 0.1 else { return false }
                item.layer.removeFromSuperlayer()
                return true
            }
            // Small rolling buffer of layers, never a timer per comment or frame.
            while cursor < comments.count {
                let b = comments[cursor]
                let start = b.time + style.delay
                guard start <= now + 1 else { break }
                cursor += 1
                if style.density < 1 {
                    let sample = UInt64(truncatingIfNeeded: b.id) &* 11_400_714_819_323_198_485
                    if Double(sample >> 48) / 65536.0 >= style.density { continue }
                }
                enqueue(b, at: start, now: now, spacing: spacing, in: sync)
            }
        }

        private func enqueue(_ b: Bullet, at start: Double, now: Double, spacing: Double,
                             in sync: CALayer) {
            let direction = (b.mode == 4 || b.mode == 5) ? 0 : (b.mode == 6 ? 1 : -1)
            let candidates: [Int]
            if b.mode == 4 { candidates = Array(lanes.indices.reversed()) }
            else if direction == 0 { candidates = Array(lanes.indices) }
            else if lanes.count >= 5 { candidates = Array(1..<(lanes.count - 1)) }
            else { candidates = Array(lanes.indices) }
            guard let row = candidates.first(where: { lanes[$0].available(at: start, direction: direction) }) else { return }

            let red = CGFloat((b.color >> 16) & 255) / 255
            let green = CGFloat((b.color >> 8) & 255) / 255
            let blue = CGFloat(b.color & 255) / 255
            let color = CGColor(red: red, green: green, blue: blue, alpha: 1)
            #if os(iOS)
            let font = UIFont.systemFont(ofSize: style.size, weight: .bold)
            let scale = max(1, traitCollection.displayScale)
            #else
            let font = NSFont.systemFont(ofSize: style.size, weight: .bold)
            let scale = window?.backingScaleFactor ?? 2
            #endif
            let text = b.text.components(separatedBy: .newlines).joined(separator: " ")
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
            ]
            var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let limit = max(1, bounds.width * (direction == 0 ? 0.96 : 1.2) - 8)
            if CTLineGetTypographicBounds(line, nil, nil, nil) > limit {
                let marker = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                line = CTLineCreateTruncatedLine(line, limit, .end, marker) ?? marker
            }
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = ceil(CTLineGetTypographicBounds(line, &ascent, &descent, nil)) + 8
            let speed = max(bounds.width / 7, style.size * 3.8)
            let gap = max(14, style.size * 0.8)
            let duration = direction == 0 ? 4.0 : (bounds.width + width) / speed
            let end = start + duration
            lanes[row] = Lane(direction: direction, tailEntered: start + (width + gap) / speed,
                              empty: end + 0.08)
            guard end > max(0, now) else { return }

            // Draw the contour first, then fill the glyphs. Applying a centered
            // stroke to Chinese glyphs can otherwise obscure small interior details.
            let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let image = CGContext(data: nil, width: Int(width * scale), height: Int(spacing * scale),
                                        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: format) else { return }
            image.scaleBy(x: scale, y: scale)
            let origin = CGPoint(x: 4, y: ceil((spacing - ascent + descent) / 2))
            image.textPosition = origin
            image.setTextDrawingMode(.stroke)
            image.setLineJoin(.round)
            image.setLineWidth(max(1.6, style.size * 0.10))
            image.setStrokeColor(CGColor(gray: max(red, green, blue) < 0.35 ? 1 : 0, alpha: 0.86))
            CTLineDraw(line, image)
            image.setTextDrawingMode(.fill)
            image.setFillColor(color)
            image.textPosition = origin
            CTLineDraw(line, image)
            let label = CALayer()
            label.contentsScale = scale
            label.contents = image.makeImage()
            label.bounds = CGRect(x: 0, y: 0, width: width, height: spacing)
            let top = 8 + spacing * (Double(row) + 0.5)
            #if os(iOS)
            label.position = CGPoint(x: bounds.midX, y: top)
            #else
            label.position = CGPoint(x: bounds.midX, y: bounds.height - top)
            #endif
            label.opacity = 0
            sync.addSublayer(label)

            // A nonpositive beginTime would be interpreted as real time by Core Animation.
            // Clip comments from before the origin when a negative delay is selected.
            let begin = max(start, AVCoreAnimationBeginTimeAtZero)
            let visible = CABasicAnimation(keyPath: "opacity")
            visible.fromValue = 1
            visible.toValue = 1
            visible.duration = end - begin
            var animations: [CAAnimation] = [visible]
            if direction != 0 {
                let left = -width / 2
                let right = bounds.width + width / 2
                let from = direction == 1 ? left : right
                let to = direction == 1 ? right : left
                let move = CABasicAnimation(keyPath: "position.x")
                move.fromValue = from + (to - from) * (begin - start) / duration
                move.toValue = to
                move.duration = end - begin
                move.timingFunction = CAMediaTimingFunction(name: .linear)
                animations.append(move)
            }
            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = end - begin
            group.beginTime = begin
            group.isRemovedOnCompletion = false
            label.add(group, forKey: "danmu")
            onScreen.append((label, end))
        }
    }
}
