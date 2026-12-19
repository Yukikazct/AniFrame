import Foundation

/// Cache a route's measured quality across one season, never the playable URL
/// or a raw episode offset. Both may have changed since the last search.
struct QualityCache {
    typealias Option = (candidate: StreamCandidate, check: StreamCheck?)

    private struct Route: Codable, Hashable {
        let group: String
        let source: String
        let title: String
        let year: String
        let edition: String

        init(_ item: StreamCandidate, group: String) {
            self.group = group
            source = item.source.id
            title = item.source.title.key
            year = item.source.year
            let ep = item.source.episodes[item.index]
            let extra = ep.extraName
            edition = ep.number == nil || ["国语", "粤语", "原声"].contains(extra) ? extra : ""
        }
    }

    private struct Result: Codable {
        let date: Date
        let width: Int
        let height: Int
        let bitrate: Double
        let seconds: Double
        var success: Bool { width > 0 && height > 0 }

        func valid(_ now: Date) -> Bool {
            let age = now.timeIntervalSince(date)
            // Failed probes only suppress duplicate work for one minute.
            return age >= 0 && age < (success ? 12 * 3600 : 60)
        }
        func check(_ id: String) -> StreamCheck {
            StreamCheck(sourceID: id, width: width, height: height, bitrate: bitrate, seconds: seconds, success: success)
        }
    }

    private static let defaultsKey = "measuredSeasonQuality.v1"
    private let defaults: UserDefaults?
    private var entries: [Route: Result] = [:]

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode([Route: Result].self, from: data) {
            entries = saved
        }
    }

    static func candidates(_ sources: [ShowSource], for source: ShowSource, index: Int) -> [StreamCandidate] {
        guard source.episodes.indices.contains(index) else { return [] }
        let ep = source.episodes[index]
        var seen = Set<String>()
        return sources.compactMap { other in
            guard let i = other.index(matching: ep, fallback: index), !other.episodes[i].locked,
                  seen.insert(other.id).inserted else { return nil }
            return StreamCandidate(source: other, index: i)
        }
    }

    /// Only for background measurements. Never substitute another episode
    /// in the playable candidates returned above.
    static func samples(_ sources: [ShowSource], preferred: StreamCandidate) -> [StreamCandidate] {
        guard sources.count > 1, preferred.source.episodes.indices.contains(preferred.index) else { return [] }
        func regular(_ ep: Episode) -> Bool {
            guard !ep.locked, let number = ep.number, number > 0 else { return false }
            let extra = #"特别篇|特别编|番外|特典|预告|先导|花絮|总集|合集|合辑|全季|OVA|OAD|PV|SP|[-–—~～至到]\s*第?\s*\d"#
            return ep.name.range(of: extra, options: [.regularExpression, .caseInsensitive]) == nil
        }
        let episode = preferred.source.episodes[preferred.index]
        var seen = Set<String>()
        return sources.compactMap { source in
            guard !source.local, source.category != "公开视频", seen.insert(source.id).inserted else { return nil }
            let match = source.index(matching: episode, fallback: preferred.index)
            if let match, regular(source.episodes[match]) { return StreamCandidate(source: source, index: match) }
            guard let first = source.episodes.firstIndex(where: regular) else { return nil }
            return StreamCandidate(source: source, index: first)
        }
    }

    func ranked(_ list: [StreamCandidate], group: String, now: Date = Date()) -> [Option] {
        let options: [Option] = list.map { item in
            let result = entries[Route(item, group: group)]
            return (item, result?.valid(now) == true ? result?.check(item.source.id) : nil)
        }
        return options.sorted { a, b in
            // Keep untested routes as backups ahead of recently failed routes.
            guard let x = a.check, let y = b.check else {
                return a.check?.success == true || b.check?.success == false
            }
            let px = Double(x.width) * Double(x.height), py = Double(y.width) * Double(y.height)
            if px != py { return px > py }
            if x.bitrate != y.bitrate { return x.bitrate > y.bitrate }
            return x.seconds < y.seconds
        }
    }

    mutating func store(_ results: [String: StreamCheck], for list: [StreamCandidate], group: String, now: Date = Date()) {
        for item in list where !item.source.local && item.source.category != "公开视频" {
            guard let check = results[item.source.id] else { continue }
            let route = Route(item, group: group)
            entries[route] = Result(date: now, width: check.success ? check.width : 0, height: check.success ? check.height : 0,
                                    bitrate: check.bitrate, seconds: check.seconds)
        }
        entries = entries.filter { $0.value.valid(now) }
        if entries.count > 256 {
            for pair in entries.sorted(by: { $0.value.date < $1.value.date }).prefix(entries.count - 256) {
                entries.removeValue(forKey: pair.key)
            }
        }
        if let defaults, let data = try? JSONEncoder().encode(entries.filter { $0.value.success }) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

    mutating func failed(_ candidate: StreamCandidate, group: String) {
        let id = candidate.source.id
        store([id: StreamCheck(sourceID: id, width: 0, height: 0, bitrate: 0, seconds: 0, success: false)],
              for: [candidate], group: group)
    }
}
