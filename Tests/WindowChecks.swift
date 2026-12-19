#if QA
import AppKit

@MainActor enum WindowChecks {
    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    /// NSView.hitTest expects coordinates in its superview, even for the
    /// flipped SwiftUI hosting view in a full-size content window.
    private static func hit(_ view: NSView, _ point: NSPoint) -> NSView? {
        view.hitTest(view.convert(point, to: view.superview))
    }

    static func verify(_ window: NSWindow, playing: Bool) -> Bool {
        guard !window.isMovableByWindowBackground, window.styleMask.contains(.resizable),
              let host = window.contentView else { return false }
        host.layoutSubtreeIfNeeded()
        let views = descendants(host)
        let handles = views.compactMap { $0 as? WindowDragArea.Surface }
        guard handles.count == 1, let handle = handles.first else { return false }
        let rect = host.convert(handle.bounds, from: handle)
        guard rect.width > 0, rect.minY >= 0, rect.maxY <= (playing ? 53 : 76),
              hit(host, NSPoint(x: rect.midX, y: rect.midY)) === handle else { return false }
        let video = views.first { $0 is MovieSurface.VideoHost }
        guard (video != nil) == playing else { return false }
        // Include sidebar and control-strip positions outside the header.
        let points = [NSPoint(x: 80, y: 200), NSPoint(x: host.bounds.midX, y: host.bounds.maxY - 65),
                      NSPoint(x: host.bounds.maxX - 80, y: host.bounds.midY)]
        return points.allSatisfy { hit(host, $0) !== handle }
    }

    /// Exercise SwiftUI's scrub gesture without posting events globally or
    /// moving the system cursor. The player must be ready with controls shown.
    static func scrub(_ window: NSWindow, player: Playback) async -> Bool {
        guard player.ready, player.duration > 0.5, verify(window, playing: true),
              let host = window.contentView,
              let video = descendants(host).first(where: { $0 is MovieSurface.VideoHost }) else { return false }
        let frame = window.frame
        let movie = host.convert(video.bounds, from: video)
        let duration = player.duration, before = player.position
        let target = before < duration / 2 ? 0.75 : 0.25
        let drag: [(NSEvent.EventType, Double)] = [
            (.leftMouseDown, 1 - target), (.leftMouseDragged, 0.5),
            (.leftMouseDragged, target), (.leftMouseUp, target)
        ]
        var events: [NSEvent] = []
        for (type, fraction) in drag {
            // The 17pt scrub track immediately below the movie has 16pt side insets.
            let point = NSPoint(x: movie.minX + 16 + (movie.width - 32) * fraction, y: movie.maxY + 8.5)
            guard hit(host, point) === host,
                  let event = NSEvent.mouseEvent(with: type, location: host.convert(point, to: nil),
                      modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + Double(events.count) / 50,
                      windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
                  event.window === window else { return false }
            events.append(event)
        }
        for event in events {
            switch event.type {
            case .leftMouseDown: host.mouseDown(with: event)
            case .leftMouseDragged: host.mouseDragged(with: event)
            case .leftMouseUp: host.mouseUp(with: event)
            default: return false
            }
            if event.type != .leftMouseUp { try? await Task.sleep(nanoseconds: 20_000_000) }
        }
        return window.frame == frame && abs(player.position - before) > duration * 0.1
            && abs(player.position - duration * target) < max(0.05, duration * 0.01)
    }
}
#endif
