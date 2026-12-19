import Foundation

struct IndexFilter: Equatable, Hashable {
    var region = 1
    var genre = -1
    var year = -1
    var sort = 3
    var minScore = 0.0
    var free = false
    var finished = -1
    static let genres: [(Int,String)] = [(-1,"全部"),(10018,"奇幻"),(10016,"热血"),(10029,"恋爱"),(10022,"日常"),(10025,"治愈"),(10021,"搞笑"),(10026,"校园"),(10020,"战斗"),(10023,"科幻"),(10032,"冒险"),(10040,"音乐"),(10041,"推理"),(10038,"运动"),(10044,"催泪"),(10024,"萌系"),(10045,"美食"),(10017,"穿越"),(10043,"智斗"),(10039,"励志"),(10033,"历史"),(10035,"机战"),(10031,"魔法"),(10048,"职场"),(10046,"偶像")]
    static let sorts = [(3,"追番最多"),(4,"评分最高"),(0,"最近更新"),(5,"最新开播"),(2,"播放最多")]
    static var thisYear: Int {Calendar(identifier:.gregorian).component(.year,from:Date())}
}
struct DayList: Identifiable {
    let id: Int
    let weekday: Int
    let date: String
    let today: Bool
    let shows: [Card]
}
enum Catalog {
    private typealias Row = [String:Any]
    static let selection: [Card] = {
        guard let url = Bundle.main.url(forResource:"selection",withExtension:"json"),
              let data = try? Data(contentsOf:url), let rows = try? JSONDecoder().decode([Card].self,from:data) else {return []}
        return rows
    }()
    private static let client: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 18
        cfg.httpAdditionalHeaders = ["User-Agent":"AniFrame/1.0.1 (macOS)"]
        return URLSession(configuration:cfg)
    }()
    enum ErrorType: LocalizedError {
        case missing, network
        var errorDescription: String? {self == .network ? "暂时连不上哔哩哔哩，请检查网络或稍后重试" : "未能读取番剧目录，请稍后重试"}
    }
    private static func fetch(_ path:String, _ params:[String:String]) async throws -> Row {
        var parts = URLComponents(string:"https://api.bilibili.com/"+path)!
        parts.queryItems = params.sorted{$0.key<$1.key}.map{URLQueryItem(name:$0.key,value:$0.value)}
        guard let url = parts.url else {throw ErrorType.missing}
        guard let (data,resp) = try? await client.data(from:url),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {throw ErrorType.network}
        try Task.checkCancellation()
        guard let root = try JSONSerialization.jsonObject(with:data) as? Row,
              root["code"] as? Int == 0 else {throw ErrorType.missing}
        return root
    }
    static func index(_ f:IndexFilter, page:Int) async throws -> ([Card],Bool) {
        let y = f.year == -1 ? "-1" : "[\(f.year),\(f.year+1))"
        let params = ["season_type":"\(f.region)", "st":"\(f.region)", "type":"1","page":"\(page)","pagesize":"30","order":"\(f.sort)","sort":"0","year":y,"style_id":"\(f.genre)","is_finish":"\(f.finished)","season_status":f.free ? "1" : "-1","season_version":"-1","area":"-1","copyright":"-1","season_month":"-1"]
        let root = try await fetch("pgc/season/index/result",params)
        return try parseIndex(root, f)
    }
    static func parseIndex(_ root: [String:Any], _ f: IndexFilter) throws -> ([Card], Bool) {
        guard let data = root["data"] as? Row,let rows = data["list"] as? [Row] else {throw ErrorType.missing}
        let cards:[Card] = rows.compactMap { row in
            guard let id = row["season_id"] as? Int64, let title = row["title"] as? String else {return nil}
            let score = Double(row["score"] as? String ?? "") ?? row["score"] as? Double
            guard (score ?? 0) >= f.minScore else {return nil}
            let cover = (row["cover"] as? String ?? "").https
            let wide = ((row["first_ep"] as? Row)?["cover"] as? String ?? "").https
            return Card(sid:id,title:title,cover:cover,wide:wide,subtitle:row["subTitle"] as? String ?? "",year:f.year == -1 ? "" : String(f.year),note:row["index_show"] as? String ?? "",score:score)
        }
        return (cards, (data["has_next"] as? Int ?? 0) == 1 && !(f.sort == 4 && f.minScore > 0 && rows.count > cards.count))
    }
    static func week() async throws -> [DayList] {
        let root = try await fetch("pgc/web/timeline",["types":"1,4","before":"6","after":"0"])
        guard let data = root["result"] as? [Row] else {throw ErrorType.missing}
        var days = [DayList]()
        for day in data {
            guard let stamp = day["date_ts"] as? Int,let wd = day["day_of_week"] as? Int,let date = day["date"] as? String,let eps = day["episodes"] as? [Row] else {continue}
            var seen = Set<Int64>()
            let cards = eps.compactMap { row -> Card? in
                guard let id = row["season_id"] as? Int64, let title = row["title"] as? String,seen.insert(id).inserted else {return nil}
                return Card(sid:id,title:title,cover:(row["cover"] as? String ?? "").https,wide:(row["ep_cover"] as? String ?? "").https,subtitle:row["pub_time"] as? String ?? "",note:row["pub_index"] as? String ?? "")
            }
            days.append(DayList(id:stamp,weekday:wd,date:date,today:Calendar.current.isDateInToday(Date(timeIntervalSince1970:Double(stamp))),shows:cards))
        }
        guard !days.isEmpty else {throw ErrorType.missing}
        return days
    }
}
