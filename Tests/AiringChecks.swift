import Foundation

enum AiringChecks {
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static func run() throws -> String {
        typealias Row = [String: Any]
        let start = 1797609600 // 2026-12-19 00:00 in Shanghai (Saturday)
        let now = Date(timeIntervalSince1970: Double(start + 3600))
        let upcoming: Row = ["season_id": 1, "episode_id": 10, "title": "测试动画", "pub_ts": start + 7200, "pub_time": "02:00",
                             "pub_index": "即将更新 第3话", "published": 0, "cover": "http://example.org/1.jpg"]
        let rows: [Row] = [
            upcoming, upcoming,
            ["season_id": 2, "title": "延期", "pub_ts": start + 4200, "delay": 1],
            ["season_id": 3, "title": "已更新", "pub_ts": start + 4800, "published": 1],
            ["season_id": 4, "title": "待确认", "pub_ts": start + 1800, "published": 0],
            ["season_id": 5, "title": "未知", "pub_ts": 0],
            ["season_id": 6, "title": "错误单位", "pub_ts": start * 1000],
            ["season_id": 7, "title": "时间待定", "pub_ts": start, "pub_time": "待定"],
            ["title": "缺失番剧 ID"]
        ]
        let tomorrow: Row = ["season_id": 1, "episode_id": 11, "title": "测试动画", "pub_ts": start + 86400 + 7262]
        let data = try JSONSerialization.data(withJSONObject: ["result": [
            ["date_ts": start + 86400, "episodes": [tomorrow]], ["date_ts": start, "episodes": rows]
        ]])
        let root = try JSONSerialization.jsonObject(with: data) as? Row ?? [:]
        let days = try Catalog.parseWeek(root, now: now, timeZone: TimeZone(secondsFromGMT: 8 * 3600)!)
        guard days.count == 2, days[0].date == "12-19", days[0].weekday == 6, days[0].today, !days[1].today,
              days[0].shows.count == 7, days[0].events.first?.status(at: now) == "待确认",
              days[0].events[1].status(at: now) == "延期", days[0].events[2].status(at: now) == "已更新",
              days[0].events.suffix(3).allSatisfy({ $0.status(at: now) == "时间待定" }) else {
            throw Failure("放送日期、排序、去重或播出状态错误")
        }
        guard let next = Airing.next(in: days, at: now), let date = next.date, next.time == "02:00",
              next.card.note == "第3话", next.card.cover.hasPrefix("https://"),
              next.countdown(at: now) == "01:00:00", next.countdown(at: date.addingTimeInterval(-0.1)) == "00:00:01",
              next.countdown(at: date) == nil, next.status(at: date) == "待确认",
              Airing.next(in: days, at: date)?.countdown(at: date) == "1 天 00:01:02",
              Airing.next(in: days, at: .distantFuture) == nil else {
            throw Failure("倒计时边界、下一集切换或延期过滤错误")
        }
        let utc = try Catalog.parseWeek(root, now: now, timeZone: TimeZone(secondsFromGMT: 0)!)
        guard utc.first?.date == "12-18", utc.first?.today == true, Airing.next(in: utc, at: now)?.time == "18:00",
              (try? Catalog.parseWeek([:])) == nil else { throw Failure("跨时区换日或异常数据处理失败") }
        return "排期去重、跨时区换日、延期与倒计时边界"
    }
}
