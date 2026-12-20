import Foundation
import AVFoundation

/// HLS downloads must stay in AVFoundation's managed directory. No playlist
/// rewriting or segment concatenation; AVPlayer opens the resulting package.
@MainActor enum HLSOffline {
    private enum Failure: LocalizedError {
        case unsupported, encrypted, live, quality, incomplete, storage
        var errorDescription: String? {
            switch self {
            case .unsupported: return "此线路没有可离线保存的点播列表，请尝试其他线路。"
            case .encrypted: return "加密或受保护的节目无法缓存。"
            case .live: return "直播和仍在更新的播放列表无法缓存。"
            case .quality: return "当前清晰度不可用，请重新选择。"
            case .incomplete: return "离线播放包不完整，请重新缓存。"
            case .storage: return "系统未提供有效的离线存储位置。"
            }
        }
    }

    private static var library: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
    }

    private static func normalized(_ url: URL) -> URL {
        // Darwin may add /.nofollow/ to paths from a background session.
        var path = url.absoluteURL.path
        if path.hasPrefix("/.nofollow/") { path.removeFirst("/.nofollow".count) }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    static func key(for url: URL) -> String? {
        guard url.isFileURL else { return nil }
        let root = normalized(library).resolvingSymlinksInPath().path + "/"
        let path = normalized(url).resolvingSymlinksInPath().path
        guard path.hasPrefix(root) else { return nil }
        let key = String(path.dropFirst(root.count))
        return location(for: key) == nil ? nil : key
    }

    /// Only accept a direct child of an app-owned AVFoundation directory.
    /// Persist a relative key because updates can change the iOS container UUID.
    static func location(for key: String) -> URL? {
        let parts = key.components(separatedBy: "/")
        guard let name = parts.last, name.hasPrefix("AniFrame-"), name.hasSuffix(".movpkg"),
              name.utf8.count <= 255, !name.contains("\0") else { return nil }
        #if os(iOS)
        guard parts.count == 2, parts[0].range(of: #"^com\.apple\.UserManagedAssets(?:\.[A-Za-z0-9]+)?$"#,
                                               options: .regularExpression) != nil else { return nil }
        #else
        guard let bundle = Bundle.main.bundleIdentifier, parts.count == 5,
              Array(parts.prefix(4)) == ["Caches", "com.apple.nsurlsessiond", "Downloads", bundle] else { return nil }
        #endif
        let root = library.resolvingSymlinksInPath()
        let url = root.appendingPathComponent(key, isDirectory: true)
        guard url.resolvingSymlinksInPath().path == url.path else { return nil }
        return url
    }

    static func download(url: URL, title: String, maximumHeight: Int?,
                         preparing: @escaping @MainActor (String) -> Void = { _ in },
                         progress: @escaping @MainActor (Double, Int64) -> Void) async throws -> URL {
        try Task.checkCancellation()
        try await validatePlaylists(url)
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        let (playable, protected, duration, variants) = try await asset.load(
            .isPlayable, .hasProtectedContent, .duration, .variants)
        try Task.checkCancellation()
        guard !protected else { throw Failure.encrypted }
        guard duration.seconds.isFinite, duration.seconds > 0 else { throw Failure.live }
        guard playable else { throw Failure.unsupported }

        let id = "AniFrame-" + UUID().uuidString
        // The system may display the title in a download notification and use
        // it in the escaped filename. Keep both the name and its length safe.
        let label = String(title.filter { $0.isLetter || $0.isNumber || $0 == " " }.prefix(14))
        let config = AVAssetDownloadConfiguration(asset: asset, title: label.isEmpty ? id : "AniFrame-" + label)
        // Prefer the highest supported rendition within the user's selected cap.
        // A predicate lets AVFoundation reject incompatible codecs itself.
        let heights = Set(variants.compactMap { $0.videoAttributes?.presentationSize.height }
            .filter { $0.isFinite && $0 > 0 })
        let accepted = heights.filter { $0 <= CGFloat(maximumHeight ?? Int.max) }.sorted(by: >)
        if maximumHeight != nil && !heights.isEmpty && accepted.isEmpty { throw Failure.quality }
        config.primaryContentConfiguration.variantQualifiers = accepted.map {
            let p = AVAssetVariantQualifier.predicate(forPresentationHeight: $0, operatorType: .equalTo)
            return AVAssetVariantQualifier(predicate: p)
        }
        let job = Transfer(progress: progress, preparing: preparing)
        let local = try await job.run(config, id: id, title: title)
        do {
            try Task.checkCancellation()
            let offline = AVURLAsset(url: local)
            let (canPlay, length) = try await offline.load(.isPlayable, .duration)
            try Task.checkCancellation()
            guard canPlay, offline.assetCache?.isPlayableOffline == true,
                  length.seconds.isFinite, length.seconds > 0 else { throw Failure.incomplete }
            return local
        } catch {
            try? FileManager.default.removeItem(at: local)
            throw error
        }
    }

    private static nonisolated func permitted(_ url: URL) -> Bool {
        #if QA
        if url.scheme == "http" && url.host == "127.0.0.1" { return true }
        #endif
        return WebSources.validAPI(url.absoluteString)
    }

    /// Reject protected or unfinished playlists before handing them to the
    /// system. Inspect alternate audio/subtitle renditions as well as video.
    private static nonisolated func validatePlaylists(_ root: URL) async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        let session = URLSession(configuration: cfg, delegate: Redirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var pending = [root]
        var seen = Set<URL>()
        var remaining = 8 * 1024 * 1024
        var vod = false
        while let url = pending.popLast() {
            try Task.checkCancellation()
            guard seen.insert(url).inserted else { continue }
            guard seen.count <= 64, permitted(url) else { throw Failure.unsupported }
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let base = response.url, permitted(base), response.expectedContentLength <= remaining else {
                throw Failure.unsupported
            }
            var buffer = Data()
            for try await byte in bytes {
                guard remaining > 0 else { throw Failure.unsupported }
                remaining -= 1
                buffer.append(byte)
            }
            guard let text = String(data: buffer, encoding: .utf8), text.hasPrefix("#EXTM3U") else {
                throw Failure.unsupported
            }
            var child = false, segment = false, finished = false
            for raw in text.split(whereSeparator: \.isNewline) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { continue }
                if line.hasPrefix("#EXT-X-KEY:") || line.hasPrefix("#EXT-X-SESSION-KEY:") {
                    throw Failure.encrypted
                }
                if line.hasPrefix("#EXT-X-STREAM-INF:") { child = true; continue }
                if line.hasPrefix("#EXT-X-CONTENT-STEERING:") { throw Failure.unsupported }
                if line == "#EXT-X-ENDLIST" { finished = true }
                let media = line.hasPrefix("#EXT-X-MEDIA:") || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF:")
                if media || line.hasPrefix("#EXT-X-MAP:") {
                    if let start = line.range(of: "URI=\"") {
                        let value = String(line[start.upperBound...].prefix { $0 != "\"" })
                        guard let ref = URL(string: value, relativeTo: base)?.absoluteURL, permitted(ref)
                        else { throw Failure.unsupported }
                        if media { pending.append(ref) }
                    }
                }
                guard !line.hasPrefix("#") else { continue }
                guard let ref = URL(string: line, relativeTo: base)?.absoluteURL, permitted(ref)
                else { throw Failure.unsupported }
                if child { pending.append(ref); child = false }
                else { segment = true }
            }
            if segment {
                guard finished else { throw Failure.live }
                vod = true
            }
        }
        guard vod else { throw Failure.unsupported }
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url.map(HLSOffline.permitted) == true ? request : nil)
        }
    }

    /// Delegate callbacks are serialized by OperationQueue.main. A cancellation
    /// waits for didCompleteWithError before removing the system-owned partial.
    @MainActor private final class Transfer: NSObject, @preconcurrency AVAssetDownloadDelegate {
        private let progress: @MainActor (Double, Int64) -> Void
        private let preparing: @MainActor (String) -> Void
        private var completion: CheckedContinuation<URL, Error>?
        private var location: URL?
        private var current: AVAssetDownloadTask?
        private var timer: Timer?
        private var fraction = 0.0
        private var received: Int64 = 0

        init(progress: @escaping @MainActor (Double, Int64) -> Void,
             preparing: @escaping @MainActor (String) -> Void) {
            self.progress = progress
            self.preparing = preparing
        }

        func run(_ download: AVAssetDownloadConfiguration, id: String, title: String) async throws -> URL {
            try Task.checkCancellation()
            let cfg = URLSessionConfiguration.background(withIdentifier: id)
            cfg.isDiscretionary = false
            cfg.sessionSendsLaunchEvents = false
            cfg.httpShouldSetCookies = false
            cfg.httpCookieStorage = nil
            cfg.urlCredentialStorage = nil
            cfg.timeoutIntervalForResource = 6 * 3600
            let session = AVAssetDownloadURLSession(configuration: cfg, assetDownloadDelegate: self, delegateQueue: .main)
            let task = session.makeAssetDownloadTask(downloadConfiguration: download)
            task.taskDescription = title
            current = task
            defer {
                timer?.invalidate()
                timer = nil
                current = nil
                session.finishTasksAndInvalidate()
            }
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    completion = continuation
                    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                        Task { @MainActor in self?.report() }
                    }
                    task.resume()
                }
            } onCancel: { task.cancel() }
        }

        private func report() {
            guard let current else { return }
            let f = current.progress.fractionCompleted
            if f.isFinite { fraction = max(fraction, min(f, 1)) }
            received = max(received, current.countOfBytesReceived)
            progress(min(fraction, 0.999), received)
        }

        func urlSession(_ session: URLSession, assetDownloadTask task: AVAssetDownloadTask,
                        didLoad timeRange: CMTimeRange, totalTimeRangesLoaded ranges: [NSValue],
                        timeRangeExpectedToLoad expected: CMTimeRange) {
            let total = expected.duration.seconds
            guard total.isFinite, total > 0 else { return }
            let loaded = ranges.reduce(0) { $0 + $1.timeRangeValue.duration.seconds }
            if loaded.isFinite { fraction = max(fraction, loaded / total) }
            report()
        }

        func urlSession(_ session: URLSession, assetDownloadTask task: AVAssetDownloadTask,
                        willDownloadTo location: URL) {
            self.location = location
            if let key = HLSOffline.key(for: location) { preparing(key) }
        }

        func urlSession(_ session: URLSession, assetDownloadTask task: AVAssetDownloadTask,
                        didFinishDownloadingTo location: URL) { self.location = location }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard let completion else { return }
            self.completion = nil
            let url = location.flatMap { HLSOffline.key(for: $0) }.flatMap { HLSOffline.location(for: $0) }
            if let error {
                if let url { try? FileManager.default.removeItem(at: url) }
                completion.resume(throwing: error)
            } else if let url {
                completion.resume(returning: url)
            } else {
                completion.resume(throwing: Failure.storage)
            }
        }
    }
}
