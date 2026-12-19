import Foundation

struct DayList: Identifiable, Sendable {
    let id: Int
    let weekday: Int // Monday = 1
    let date: String
    let today: Bool
    let events: [Airing]
    var shows: [Card] { events.map(\.card) }
}

struct Airing: Identifiable, Sendable {
    let id: String
    let card: Card
    let date: Date?
    let time: String
    let published: Bool
    let delayed: Bool

    private func upcoming(at now: Date) -> Bool {
        !published && !delayed && (date ?? .distantPast) > now
    }

    func countdown(at now: Date) -> String? {
        guard upcoming(at: now), let date else { return nil }
        let remaining = Int(ceil(date.timeIntervalSince(now)))
        let days = remaining / 86400
        let clock = String(format: "%02d:%02d:%02d", remaining / 3600 % 24, remaining / 60 % 60, remaining % 60)
        return days > 0 ? "\(days) 天 \(clock)" : clock
    }

    func status(at now: Date) -> String {
        if published { return "已更新" }
        if delayed { return "延期" }
        guard let date else { return "时间待定" }
        // A scheduled time is not confirmation that playback is available.
        return date > now ? "预计更新" : "待确认"
    }

    static func next(in days: [DayList], at now: Date) -> Airing? {
        for day in days {
            if let event = day.events.first(where: { $0.upcoming(at: now) }) { return event }
        }
        return nil
    }
}

extension Catalog {
    static func parseWeek(_ root: [String: Any], now: Date = Date(), timeZone: TimeZone = .current) throws -> [DayList] {
        typealias Row = [String: Any]
        guard let days = root["result"] as? [Row] else { throw ErrorType.missing }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var groups: [Date: [Airing]] = [:]
        var seen = Set<String>()
        for day in days {
            guard let start = day["date_ts"] as? Int, start > 0, start < Int(Date.distantFuture.timeIntervalSince1970),
                  let rows = day["episodes"] as? [Row] else { continue }
            // Bilibili groups by midnight in Shanghai. Seed empty days using noon,
            // then place timed episodes by their actual day in the device time zone.
            let fallback = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(start + 43200)))
            if groups[fallback] == nil { groups[fallback] = [] }
            for row in rows {
                guard let sid = row["season_id"] as? Int, sid > 0,
                      let title = row["title"] as? String, !title.trimmed.isEmpty else { continue }
                let ep = row["episode_id"] as? Int ?? 0
                var note = (row["pub_index"] as? String ?? "").trimmed
                if note.hasPrefix("即将更新") { note = String(note.dropFirst(4)).trimmed }
                let id = ep > 0 ? "\(sid):\(ep)" : "\(sid):\(start):\(note)"
                guard seen.insert(id).inserted else { continue }

                var date: Date?
                var time = ""
                // Ignore placeholders for an unannounced hour, even if the feed
                // also supplies a default timestamp at the beginning of the day.
                let hasTime = (row["pub_time"] as? String).map { text in
                    let parts = text.split(separator: ":")
                    return parts.count >= 2 && (0...23).contains(Int(parts[0]) ?? -1)
                        && (0...59).contains(Int(parts[1]) ?? -1)
                } ?? true
                if hasTime, let stamp = row["pub_ts"] as? Int, (start..<(start + 86400)).contains(stamp) {
                    let instant = Date(timeIntervalSince1970: Double(stamp))
                    date = instant
                    time = String(format: "%02d:%02d", calendar.component(.hour, from: instant), calendar.component(.minute, from: instant))
                }
                let card = Card(sid: Int64(sid), title: title, cover: (row["cover"] as? String ?? "").https,
                                wide: (row["ep_cover"] as? String ?? "").https, subtitle: time, note: note)
                let event = Airing(id: id, card: card, date: date, time: time,
                                   published: row["published"] as? Int == 1, delayed: row["delay"] as? Int == 1)
                let localDay = date.map { calendar.startOfDay(for: $0) } ?? fallback
                groups[localDay, default: []].append(event)
            }
        }
        guard !groups.isEmpty else { throw ErrorType.missing }
        return groups.keys.sorted().map { date in
            let weekday = (calendar.component(.weekday, from: date) + 5) % 7 + 1
            let label = String(format: "%02d-%02d", calendar.component(.month, from: date), calendar.component(.day, from: date))
            let events = (groups[date] ?? []).sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            return DayList(id: Int(date.timeIntervalSince1970), weekday: weekday, date: label,
                           today: calendar.isDate(date, inSameDayAs: now), events: events)
        }
    }
}
