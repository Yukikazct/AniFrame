import AVFoundation
import Foundation

/// Stream direct video files into URLSession's disk-backed temporary storage.
/// A file becomes visible at its final path only after offline validation.
@MainActor enum FileOffline {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func download(request: URLRequest, destination: URL,
                         progress: @escaping @MainActor (Double, Int64) -> Void) async throws {
        try Task.checkCancellation()
        guard allowed(request.url), request.httpMethod == "GET" else {
            throw Failure("仅支持 HTTPS 视频直链。")
        }
        let files = FileManager.default
        guard destination.isFileURL, ["mp4", "m4v", "mov"].contains(destination.pathExtension.lowercased()),
              !files.fileExists(atPath: destination.path) else {
            throw Failure("缓存文件路径无效或已存在。")
        }
        let folder = destination.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".partial-\(UUID().uuidString).\(destination.pathExtension)")
        defer { try? files.removeItem(at: staging) }

        do {
            try capacity(folder, needed: 0)
            let transfer = Transfer(staging: staging, report: progress)
            let bytes = try await transfer.fetch(request)
            try Task.checkCancellation()
            try await verify(staging)
            try Task.checkCancellation()
            try files.moveItem(at: staging, to: destination)
            progress(1, bytes)
        } catch {
            try Task.checkCancellation()
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                throw Failure("设备剩余空间不足，请清理缓存后重试。")
            }
            throw error
        }
    }

    private static func allowed(_ url: URL?) -> Bool {
        guard let url, let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        #if QA
        if host == "127.0.0.1", url.scheme == "http" { return true }
        #endif
        return url.scheme?.lowercased() == "https"
    }

    private static func capacity(_ folder: URL, needed: Int64) throws {
        if let available = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, available - 64 * 1024 * 1024 < needed {
            throw Failure("设备剩余空间不足，请清理缓存后重试。")
        }
    }

    /// Only self-contained, unprotected files with a decodable video track qualify.
    private static func verify(_ url: URL) async throws {
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let invalid = Failure("下载内容不是可离线播放的完整视频，请换一条线路。")
        do {
            if try await asset.load(.hasProtectedContent) {
                throw Failure("此视频受保护，无法离线缓存。")
            }
            let (playable, duration) = try await asset.load(.isPlayable, .duration)
            guard playable, duration.seconds.isFinite, duration.seconds > 0,
                  !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw invalid }
            try Task.checkCancellation()
            let generator = AVAssetImageGenerator(asset: asset)
            generator.maximumSize = CGSize(width: 48, height: 48)
            _ = try await generator.image(at: .zero)
        } catch let failure as Failure { throw failure }
        catch { throw invalid }
    }

    /// Both the completion and cancellation paths serialize on the main queue.
    /// URLSession writes media bytes to disk without copying them to the UI.
    @MainActor private final class Transfer: NSObject, @preconcurrency URLSessionDownloadDelegate {
        private let staging: URL
        private let report: @MainActor (Double, Int64) -> Void
        private var continuation: CheckedContinuation<Int64, Error>?
        private var failure: Error?
        private var received: Int64?
        private var nextCheck: Int64 = 0
        private var lastUpdate = -1.0

        init(staging: URL, report: @escaping @MainActor (Double, Int64) -> Void) {
            self.staging = staging
            self.report = report
        }

        func fetch(_ original: URLRequest) async throws -> Int64 {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.timeoutIntervalForRequest = 45
            config.timeoutIntervalForResource = 6 * 3600
            let session = URLSession(configuration: config, delegate: self, delegateQueue: .main)
            defer { session.invalidateAndCancel() }
            var request = original
            request.httpShouldHandleCookies = false
            for header in ["Cookie", "Range", "If-Range"] { request.setValue(nil, forHTTPHeaderField: header) }
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let task = session.downloadTask(with: request)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { token in
                    continuation = token
                    task.resume()
                    if Task.isCancelled { task.cancel() }
                }
            } onCancel: {
                Task { @MainActor in task.cancel() }
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard allowed(request.url) else {
                failure = Failure("缓存地址重定向到不受支持的链接。")
                completionHandler(nil)
                return
            }
            var next = request
            next.setValue(nil, forHTTPHeaderField: "Cookie")
            if request.url?.host != response.url?.host {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
                next.setValue(nil, forHTTPHeaderField: "Proxy-Authorization")
            }
            completionHandler(next)
        }

        private func validate(_ task: URLSessionTask) throws {
            guard let response = task.response as? HTTPURLResponse, allowed(response.url) else {
                throw Failure("无法识别视频服务器的响应。")
            }
            guard response.statusCode == 200, response.value(forHTTPHeaderField: "Content-Range") == nil else {
                throw Failure("服务器没有提供完整视频（HTTP \(response.statusCode)）。")
            }
            let type = response.mimeType?.lowercased() ?? ""
            guard !type.hasPrefix("text/"), !type.hasPrefix("image/"), !type.hasPrefix("audio/"),
                  !type.contains("json"), !type.contains("mpegurl") else {
                throw Failure("服务器返回的内容不是视频，请换一条线路。")
            }
        }

        func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten total: Int64,
                        totalBytesExpectedToWrite expected: Int64) {
            guard failure == nil else { return }
            if total >= nextCheck {
                do {
                    try validate(task)
                    try capacity(staging.deletingLastPathComponent(), needed: max(0, expected - total))
                    nextCheck = total + 16 * 1024 * 1024
                } catch {
                    failure = error
                    task.cancel()
                    return
                }
            }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - lastUpdate >= 0.12 else { return }
            lastUpdate = now
            report(expected > 0 ? min(0.999, Double(total) / Double(expected)) : 0, total)
        }

        func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            guard failure == nil else { return }
            do {
                try validate(task)
                let bytes = Int64(try location.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                let expected = task.response?.expectedContentLength ?? -1
                guard bytes > 0, expected < 0 || bytes == expected else {
                    throw Failure("视频下载不完整，请重试。")
                }
                try capacity(staging.deletingLastPathComponent(), needed: 0)
                try FileManager.default.moveItem(at: location, to: staging)
                received = bytes
            } catch { failure = error }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            defer { continuation = nil }
            if let problem = failure ?? error { continuation?.resume(throwing: problem) }
            else if let bytes = received { continuation?.resume(returning: bytes) }
            else { continuation?.resume(throwing: Failure("未收到完整视频。")) }
        }
    }
}
