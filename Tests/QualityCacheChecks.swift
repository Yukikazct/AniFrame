import Foundation

enum QualityCacheChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run() throws -> String {
        let suite = "AniFrame.QualityTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw Failure("无法创建隔离的质量缓存") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        func source(_ id: String, _ numbers: [Int], year: String = "2025", dub: String = "") -> ShowSource {
            let episodes = numbers.map { number in
                Episode(id: "\(id):\(number)", name: "第\(number)集" + dub, url: "https://example.org/\(number).mp4?temporary-token")
            }
            return ShowSource(id: id, provider: id, title: "测试动画 第2季", image: "", year: year,
                              category: "番剧", remarks: "", summary: "", episodes: episodes)
        }
        let a = source("A", [1, 2, 3]), b = source("B", [1, 3]), c = source("C", [1, 2, 3]), d = source("D", [3])
        var locked = source("bili:ss42", [1, 2])
        locked.episodes[0] = Episode(id: "bili:1", name: "第1集 · 会员", url: "")
        let choices = [a, b, c, d, locked]
        let first = QualityCache.candidates(choices, for: a, index: 0)
        let second = QualityCache.candidates([a, b, c], for: a, index: 1)
        let third = QualityCache.candidates(choices, for: a, index: 2)
        guard first.map({ $0.source.id }) == ["A", "B", "C"], second.map({ $0.source.id }) == ["A", "C"],
              third.map(\.index) == [2, 1, 2, 0] else { throw Failure("缺集、锁定集或跨线路编号匹配错误") }
        var extras = source("E", [])
        extras.episodes = ["第0集", "第1集 特别篇", "第2集-第4集", "第5集 合集", "OVA", "第6集 预告"].map {
            Episode(id: $0, name: $0, url: "")
        }
        let samples = QualityCache.samples(choices + [extras], preferred: first[0])
        guard samples.map({ $0.source.id }) == ["A", "B", "C", "D", "bili:ss42"],
              samples.map({ $0.source.episodes[$0.index].number }) == [1, 1, 1, 3, 2],
              QualityCache.samples([a], preferred: first[0]).isEmpty,
              QualityCache.samples(choices, preferred: third[0]).first?.index == 2 else {
            throw Failure("未优先采样续播正片，或错误采样了受限集、特别篇、合集")
        }

        func measured(_ id: String, _ height: Int, _ bitrate: Double) -> StreamCheck {
            StreamCheck(sourceID: id, width: height * 16 / 9, height: height, bitrate: bitrate, seconds: 1, success: true)
        }
        let checks = ["A": measured("A", 720, 2000), "B": measured("B", 1080, 3000), "C": measured("C", 720, 2500)]
        let group = a.card.key
        var cache = QualityCache(defaults: defaults)
        cache.store(checks, for: first, group: group, now: now)
        cache = QualityCache(defaults: defaults)
        let ranked = cache.ranked(third, group: group, now: now)
        guard ranked.map({ $0.candidate.source.id }) == ["B", "C", "A", "D"], ranked.last?.check == nil,
              cache.ranked(second, group: group, now: now).first?.candidate.source.id == "C",
              cache.ranked(third, group: group + "国语", now: now).allSatisfy({ $0.check == nil }),
              cache.ranked(third, group: group, now: now.addingTimeInterval(43200)).allSatisfy({ $0.check == nil }) else {
            throw Failure("同季复用、排序、版本隔离或缓存过期错误")
        }
        let changed = [source("A", [1], year: "2021"), source("C", [1], dub: "国语")].map { StreamCandidate(source: $0, index: 0) }
        guard cache.ranked(changed, group: group, now: now).allSatisfy({ $0.check == nil }) else {
            throw Failure("不同年份或配音复用了相同缓存")
        }
        cache.failed(first[1], group: group)
        guard cache.ranked(third, group: group).last?.candidate.source.id == "B",
              cache.ranked(third, group: group, now: Date().addingTimeInterval(61)).first(where: { $0.candidate.source.id == "B" })?.check == nil,
              QualityCache(defaults: defaults).ranked(third, group: group).first?.candidate.source.id == "C" else {
            throw Failure("播放失败后仍优先选择失效线路，或无法自动重试")
        }
        cache.store(checks, for: first, group: group)
        guard cache.ranked(third, group: group).first?.candidate.source.id == "B" else { throw Failure("重测未恢复高清线路") }
        return "同季跨集复用、持久化、缺集替补、版本隔离、过期与失败恢复"
    }
}
