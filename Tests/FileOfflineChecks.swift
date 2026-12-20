import Foundation
import Network

/// Deliver a generated video from a loopback-only fixture. No external service
/// or media files are required. The release app always requires HTTPS.
enum FileOfflineChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    @MainActor static func run() async throws -> String {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let video = folder.appendingPathComponent("sample.mp4")
        try await QualityPickerChecks.movie(at: video, width: 320, height: 180)
        let bytes = try Data(contentsOf: video)
        try files.removeItem(at: video)

        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        defer { server.cancel() }
        server.newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                var body = bytes, status = "200 OK", extra = ""
                if request.hasPrefix("GET /fake ") { body = Data("<html></html>".utf8) }
                if request.hasPrefix("GET /missing ") { status = "404 Not Found" }
                if request.hasPrefix("GET /partial ") { status = "206 Partial Content" }
                if request.hasPrefix("GET /unsafe ") {
                    status = "302 Found"
                    extra = "Location: http://localhost:1/\r\n"
                }
                let slow = request.hasPrefix("GET /cancel ")
                let header = "HTTP/1.1 \(status)\r\n\(extra)Content-Type: video/mp4\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                if slow { body = body.prefix(body.count / 2) }
                connection.send(content: Data(header.utf8) + body, completion: .contentProcessed { _ in
                    if slow { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { connection.cancel() } }
                    else { connection.cancel() }
                })
            }
        }
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { token in
            server.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    server.stateUpdateHandler = nil
                    if let port = server.port { token.resume(returning: port) }
                    else { token.resume(throwing: Failure("无法启动本机视频测试")) }
                case .failed(let error), .waiting(let error):
                    server.stateUpdateHandler = nil
                    token.resume(throwing: error)
                default: break
                }
            }
            server.start(queue: .main)
        }
        func request(_ path: String) -> URLRequest { URLRequest(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!) }
        var updates: [(Double, Int64)] = []
        try await FileOffline.download(request: request("movie"), destination: video) { updates.append(($0, $1)) }
        guard try Data(contentsOf: video) == bytes, updates.last?.0 == 1,
              updates.last?.1 == Int64(bytes.count) else { throw Failure("视频内容或进度错误") }
        try files.removeItem(at: video)
        for path in ["fake", "missing", "partial", "unsafe"] {
            do {
                try await FileOffline.download(request: request(path), destination: video) { _,_ in }
                throw Failure("误保存了无效响应 \(path)")
            } catch let error as Failure { throw error }
            catch { }
        }
        var job: Task<Void, Error>?
        job = Task {
            try await FileOffline.download(request: request("cancel"), destination: video) { _,_ in job?.cancel() }
        }
        do { try await job?.value; throw Failure("下载取消未生效") }
        catch is CancellationError {}
        guard try files.contentsOfDirectory(atPath: folder.path).isEmpty else { throw Failure("取消或失败后残留临时视频") }
        try await OfflineChecks.run(root: request("").url!, directory: folder.appendingPathComponent("cache"))
        return "下载与取消、批量去重、重启、离线弹幕、失效重试、删除清理"
    }
}
