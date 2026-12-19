import AVFoundation
import CoreVideo
import Foundation

struct StreamCandidate: Sendable {
    let source: ShowSource
    let index: Int
}

struct StreamCheck: Sendable {
    let sourceID: String
    let width: Int
    let height: Int
    /// Video or muxed stream bitrate in bits per second, zero when unavailable.
    let bitrate: Double
    let seconds: Double
    let success: Bool
}

@MainActor enum QualityPicker {
    private static let limit = 4
    private static var active = 0
    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    private enum Event: Sendable {
        case checked(Int, StreamCheck)
        case deadline
    }

    /// Report all completed and timed-out candidates. A cancelled request must not
    /// publish stale results to the next episode or change the active player.
    static func ranked(_ candidates: [StreamCandidate],
                       report: @escaping @MainActor (StreamCheck) -> Void) async -> [StreamCheck] {
        guard !candidates.isEmpty, !Task.isCancelled else { return [] }
        let start = now
        var results = [Int: StreamCheck]()
        await withTaskGroup(of: Event.self) { group in
            group.addTask {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                return .deadline
            }
            var pending = candidates.indices.makeIterator()
            func enqueue() {
                guard let index = pending.next() else { return }
                let candidate = candidates[index]
                group.addTask { .checked(index, await probe(candidate)) }
            }
            for _ in 0..<min(candidates.count, limit) { enqueue() }
            while results.count < candidates.count, !Task.isCancelled, let event = await group.next() {
                guard !Task.isCancelled, case .checked(let index, let result) = event else { break }
                results[index] = result
                report(result)
                if !Task.isCancelled { enqueue() }
            }
            group.cancelAll()
        }
        guard !Task.isCancelled else { return [] }
        for i in candidates.indices where results[i] == nil {
            if Task.isCancelled { return [] }
            report(failed(candidates[i], start))
        }
        // Use decoded pixels, then the media bitrate, never the user's network throughput.
        return candidates.indices.compactMap { results[$0] }.filter(\.success).sorted { a, b in
            let pixelsA = a.width * a.height, pixelsB = b.width * b.height
            if pixelsA != pixelsB { return pixelsA > pixelsB }
            if a.bitrate != b.bitrate { return a.bitrate > b.bitrate }
            return a.seconds < b.seconds
        }
    }

    private static func failed(_ candidate: StreamCandidate, _ start: Double) -> StreamCheck {
        StreamCheck(sourceID: candidate.source.id, width: 0, height: 0,
                    bitrate: 0, seconds: now - start, success: false)
    }

    private static func probe(_ candidate: StreamCandidate) async -> StreamCheck {
        let start = now
        let show = candidate.source
        guard show.episodes.indices.contains(candidate.index), !Task.isCancelled else { return failed(candidate, start) }
        let episode = show.episodes[candidate.index]
        guard !episode.locked else { return failed(candidate, start) }

        // Also bound overlapping calls while the previous episode is being cancelled.
        while active >= limit && !Task.isCancelled { try? await Task.sleep(nanoseconds: 50_000_000) }
        guard !Task.isCancelled else { return failed(candidate, start) }
        active += 1
        defer { active -= 1 }
        let url: URL
        var options: [String: Any] = [:]
        if show.provider == biliName {
            guard let resolved = try? await Bili.resolve(episode) else { return failed(candidate, start) }
            url = resolved
            options[AVURLAssetHTTPUserAgentKey] = Bili.userAgent
            options["AVURLAssetHTTPHeaderFieldsKey"] = ["Referer": Bili.referer]
        } else if let direct = URL(string: episode.url),
                  direct.scheme == "https" || (show.local && direct.isFileURL) {
            url = direct
        } else { return failed(candidate, start) }
        guard !Task.isCancelled else { return failed(candidate, start) }

        let player = AVPlayer()
        player.isMuted = true
        player.volume = 0
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        let asset = AVURLAsset(url: url, options: options)
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 0.5
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
        output.suppressesPlayerRendering = true
        item.add(output)
        player.replaceCurrentItem(with: item)
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
            item.remove(output)
            asset.cancelLoading()
        }

        while !Task.isCancelled {
            if item.status == .failed || player.status == .failed { break }
            if item.status == .readyToPlay {
                let time = item.currentTime()
                if output.hasNewPixelBuffer(forItemTime: time),
                   let frame = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) {
                    let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
                    guard w > 0 && h > 0 else { break }
                    let event = item.accessLog()?.events.last
                    let rates = [event?.averageVideoBitrate, event?.indicatedAverageBitrate, event?.indicatedBitrate]
                    let bitrate = rates.compactMap { $0 }.first { $0.isFinite && $0 > 0 } ?? 0
                    return StreamCheck(sourceID: show.id, width: w, height: h,
                                       bitrate: bitrate, seconds: now - start, success: true)
                }
                if player.rate == 0 { player.playImmediately(atRate: 1) }
            }
            do { try await Task.sleep(nanoseconds: 80_000_000) } catch { break }
        }
        return failed(candidate, start)
    }
}
