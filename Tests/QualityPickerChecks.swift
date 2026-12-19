import Foundation
import AVFoundation
import CoreVideo

/// Fully offline regression test, using short generated color frames in disposable files.
enum QualityPickerChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private static func movie(at url: URL, width: Int, height: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [AVVideoWidthKey: width, AVVideoHeightKey: height, AVVideoCodecKey: AVVideoCodecType.h264]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        guard writer.canAdd(input) else { throw Failure("无法创建测试视频轨道") }
        writer.add(input)
        guard writer.startWriting() else { throw Failure("无法写入临时测试视频") }
        writer.startSession(atSourceTime: .zero)
        var storage: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &storage)
        guard let frame = storage else { throw Failure("无法分配测试视频帧") }
        CVPixelBufferLockBaseAddress(frame, [])
        if let pixels = CVPixelBufferGetBaseAddress(frame) { memset(pixels, 120, CVPixelBufferGetDataSize(frame)) }
        CVPixelBufferUnlockBaseAddress(frame, [])
        let start = ProcessInfo.processInfo.systemUptime
        for n in 0..<12 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing && ProcessInfo.processInfo.systemUptime - start < 8 else { throw Failure("生成测试视频超时") }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            guard adaptor.append(frame, withPresentationTime: CMTime(value: Int64(n), timescale: 10)) else {
                throw Failure("无法写入测试视频帧")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw Failure("视频未生成") }
    }

    @MainActor static func run() async throws -> String {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sizes = [360, 180, 720]
        for h in sizes {
            try await movie(at: directory.appendingPathComponent("\(h).mp4"), width: h * 16 / 9, height: h)
        }
        // Two more playable candidates than the 4-player limit, plus one missing file and one invalid episode.
        let heights = [360, 180, 720, 180, 0, 720, 360, -1]
        let list = heights.enumerated().map { index, height -> StreamCandidate in
            let url = directory.appendingPathComponent("\(height).mp4")
            let ep = Episode(id: "file:\(index):0", name: "第1集", url: url.absoluteString)
            let show = ShowSource(id: "file:\(index)", provider: "本地", title: "色块", image: "", year: "",
                                  category: "测试", remarks: "", summary: "", episodes: [ep])
            return StreamCandidate(source: show, index: height < 0 ? 1 : 0)
        }
        var reports: [StreamCheck] = []
        let ranked = await QualityPicker.ranked(list) { reports.append($0) }
        guard reports.count == list.count, Set(reports.map(\.sourceID)).count == list.count,
              reports.filter({ !$0.success }).count == 2,
              ranked.map(\.height) == [720, 720, 360, 360, 180, 180] else { throw Failure("探测数量、失败处理或分辨率排序错误") }
        var callbacks = 0
        let task = Task { @MainActor in await QualityPicker.ranked(list) { _ in callbacks += 1 } }
        task.cancel()
        let cancelled = await task.value
        guard cancelled.isEmpty && callbacks == 0 else { throw Failure("取消后仍发布过期的结果") }
        return "8 路候选，6 路成功，2 路失效，分辨率排序及取消正确"
    }
}
