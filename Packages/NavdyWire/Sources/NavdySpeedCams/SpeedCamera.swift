import Foundation

/// A fixed speed-enforcement camera (固定式測速照相).
///
/// Source: 警政署「測速執法設置點」open data (data.gov.tw dataset 7320) — fields CityName,
/// RegionName, Address, DeptNm, BranchNm, Longitude, Latitude, direct (拍攝方向), limit (速限).
/// County datasets and the 國道 dataset use Chinese headers; the parser accepts both.
public struct SpeedCamera: Codable, Equatable, Identifiable {
    public var id: String
    public var latitude: Double
    public var longitude: Double
    public var city: String
    public var region: String
    public var address: String
    /// Original 拍攝方向 text, e.g. "北向南", "東西雙向", "順向(往機場方向)".
    public var direction: String
    /// Compass heading (degrees, 0 = north) of the traffic the camera enforces; nil = both ways / unknown.
    public var enforcedHeading: Double?
    /// km/h; nil when the dataset doesn't say.
    public var speedLimit: Int?

    public init(latitude: Double, longitude: Double, city: String = "", region: String = "", address: String,
                direction: String = "", speedLimit: Int? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.city = city
        self.region = region
        self.address = address
        self.direction = direction
        self.enforcedHeading = SpeedCamera.heading(fromDirection: direction)
        self.speedLimit = speedLimit
        self.id = String(format: "%.5f,%.5f,", latitude, longitude) + direction
    }

    /// Travel heading named by a 拍攝方向 text, or nil if it is two-way / not a compass direction.
    ///   "北向南" / "北往南" / "往南" / "南向" / "南下(車道)" → 180 (southbound traffic)
    ///   "南向北" / "北上"                                → 0
    ///   "西南向東北"                                     → 45, and the other diagonals likewise
    ///   "東西向" / "南北雙向" / "往大溪方向" / "單向"         → nil
    public static func heading(fromDirection raw: String) -> Double? {
        let s = raw.replacingOccurrences(of: " ", with: "")
        if s.isEmpty || s.contains("雙向") || s.contains("双向") { return nil }
        let chars = Array(s)
        let arrows: Set<Character> = ["向", "往", "至", "到"]
        /// One heading if every mention agrees, nil if they disagree ("南向60北向70" = both ways).
        func agreed(_ list: [Double]) -> Double? { Set(list).count == 1 ? list[0] : nil }

        // "X向Y" / "X往Y" with a compass X: heading toward Y (Y may be a diagonal such as 東北).
        var found: [Double] = []
        for i in chars.indices where arrows.contains(chars[i]) && i > 0 && compass[chars[i - 1]] != nil {
            if let to = compassWord(chars, from: i + 1) { found.append(to) }
        }
        if !found.isEmpty { return agreed(found) }

        // A road axis without a direction ("東西向", "南北向") covers both ways.
        for pair in ["南北", "北南", "東西", "西東", "东西", "西东"] where s.contains(pair) { return nil }
        if s.contains("北上") { return 0 }
        if s.contains("南下") { return 180 }
        if s.contains("東行") || s.contains("东行") { return 90 }
        if s.contains("西行") { return 270 }

        for i in chars.indices {
            // "往Y" (but not "往南崁方向": 南崁 is a place, so the compass word must end there)
            if chars[i] == "往", let to = compassWord(chars, from: i + 1) { found.append(to) }
            // "Y向" (e.g. "南向" = southbound, "西北向" = northwest-bound)
            if chars[i] == "向", i > 0, compass[chars[i - 1]] != nil, compassWord(chars, from: i + 1) == nil {
                let startIdx = i >= 2 && compass[chars[i - 2]] != nil ? i - 2 : i - 1
                if let to = compassWord(chars, from: startIdx) { found.append(to) }
            }
        }
        return found.isEmpty ? nil : agreed(found)
    }

    private static let compass: [Character: Double] = ["北": 0, "東": 90, "东": 90, "南": 180, "西": 270]
    /// Characters that may follow a compass word: "往南方向", "北上", "南下車道", "東向西(區間測速)", "南向60".
    private static let wordEnd: Set<Character> = ["方", "向", "上", "下", "車", "车", "道", "(", "（", ")", "）",
                                                  "、", ",", "，", "/", "0", "1", "2", "3", "4", "5", "6",
                                                  "7", "8", "9", "北", "東", "东", "南", "西"]

    /// Heading of the compass word starting at `index`: one character ("南") or a diagonal ("東北", "西南"),
    /// provided it ends there (end of text or one of `wordEnd`), so "南崁" is not read as south.
    private static func compassWord(_ chars: [Character], from index: Int) -> Double? {
        guard index < chars.count, let first = compass[chars[index]] else { return nil }
        var heading = first
        var length = 1
        if index + 1 < chars.count, let second = compass[chars[index + 1]] {
            let pair = [first, second].sorted()
            let diagonal: Double? = pair == [0, 90] ? 45 : pair == [90, 180] ? 135
                : pair == [180, 270] ? 225 : pair == [0, 270] ? 315 : nil
            if let diagonal { heading = diagonal; length = 2 }
        }
        let next = index + length
        guard next >= chars.count || wordEnd.contains(chars[next]) else { return nil }
        return heading
    }
}

// MARK: - Parsing

public enum SpeedCameraParser {
    public struct ParseError: Error, CustomStringConvertible {
        public let description: String
    }

    private static let latKeys = ["latitude", "緯度", "座標緯度", "lat", "y", "wgs84y", "緯度(y)"]
    private static let lonKeys = ["longitude", "經度", "座標經度", "lon", "lng", "x", "wgs84x", "經度(x)"]
    private static let addressKeys = ["address", "設置地址", "設置地點", "地點", "地址", "設置位置", "位置", "路段"]
    private static let cityKeys = ["cityname", "設置縣市", "縣市", "city"]
    private static let regionKeys = ["regionname", "設置市區鄉鎮", "行政區", "鄉鎮市區", "鄉鎮", "region"]
    private static let directionKeys = ["direct", "拍攝方向", "方向", "取締方向", "direction"]
    private static let limitKeys = ["limit", "速限", "速限(公里/小時)", "限速", "speedlimit"]

    /// Accepts CSV (UTF-8, with or without BOM) or JSON (array of records, or an object that
    /// contains one, e.g. {"result":{"records":[…]}}). Rows without usable coordinates are skipped.
    public static func parse(_ data: Data) throws -> [SpeedCamera] {
        var bytes = data
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        guard let text = String(data: bytes, encoding: .utf8) else {
            throw ParseError(description: "檔案不是 UTF-8 文字（請下載 UTF-8 編碼的 CSV 或 JSON）")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let records: [[String: String]]
        if trimmed.hasPrefix("[") || trimmed.hasPrefix("{") {
            let json = try JSONSerialization.jsonObject(with: Data(trimmed.utf8))
            guard let rows = firstRecordArray(json) else {
                throw ParseError(description: "JSON 裡找不到資料陣列")
            }
            records = rows.map { row in row.mapValues { stringValue($0) } }
        } else {
            records = csvRecords(trimmed)
        }
        guard !records.isEmpty else { throw ParseError(description: "檔案沒有資料列") }
        let cameras = records.compactMap(camera(from:))
        guard !cameras.isEmpty else {
            let headers = records.first.map { $0.keys.sorted().joined(separator: "、") } ?? ""
            throw ParseError(description: "找不到經緯度欄位或座標都不在台灣範圍。欄位：\(headers)")
        }
        // De-duplicate (the dataset sometimes lists the same pole twice)
        var seen = Set<String>()
        return cameras.filter { seen.insert($0.id).inserted }
    }

    static func camera(from record: [String: String]) -> SpeedCamera? {
        var normalized: [String: String] = [:]
        for (k, v) in record {
            normalized[k.trimmingCharacters(in: .whitespaces).lowercased()] = v.trimmingCharacters(in: .whitespaces)
        }
        func value(_ keys: [String]) -> String? {
            for k in keys { if let v = normalized[k], !v.isEmpty { return v } }
            return nil
        }
        guard var lat = value(latKeys).flatMap(Double.init), var lon = value(lonKeys).flatMap(Double.init) else {
            return nil
        }
        if lat > 90 && lon < 90 { swap(&lat, &lon) }   // some county files swap the columns
        guard (20.5...27.0).contains(lat), (116.5...123.0).contains(lon) else { return nil }
        return SpeedCamera(latitude: lat, longitude: lon,
                           city: value(cityKeys) ?? "", region: value(regionKeys) ?? "",
                           address: value(addressKeys) ?? "",
                           direction: value(directionKeys) ?? "",
                           speedLimit: value(limitKeys).flatMap(firstInteger))
    }

    static func firstInteger(_ s: String) -> Int? {
        let digits = s.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard let n = Int(digits), (5...150).contains(n) else { return nil }
        return n
    }

    private static func stringValue(_ any: Any) -> String {
        switch any {
        case let s as String: return s
        case let i as Int: return String(i)
        case let d as Double: return String(d)
        case let n as NSNumber: return n.stringValue
        case is NSNull: return ""
        default: return "\(any)"
        }
    }

    private static func firstRecordArray(_ json: Any) -> [[String: Any]]? {
        if let arr = json as? [[String: Any]], !arr.isEmpty { return arr }
        if let dict = json as? [String: Any] {
            for key in ["records", "result", "data", "Data", "items", "features"] {
                if let v = dict[key], let found = firstRecordArray(v) { return found }
            }
            for v in dict.values { if let found = firstRecordArray(v) { return found } }
        }
        if let arr = json as? [Any] {
            for v in arr { if let found = firstRecordArray(v) { return found } }
        }
        return nil
    }

    /// RFC 4180-ish CSV: quoted fields, doubled quotes, CRLF or LF.
    static func csvRecords(_ text: String) -> [[String: String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var it = text.makeIterator()
        var pending: Character? = nil
        while true {
            let c: Character
            if let p = pending { c = p; pending = nil } else if let n = it.next() { c = n } else { break }
            if inQuotes {
                if c == "\"" {
                    if let n = it.next() {
                        if n == "\"" { field.append("\"") } else { inQuotes = false; pending = n }
                    } else { inQuotes = false }
                } else { field.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\n", "\r\n", "\r":
                    row.append(field); field = ""
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    row = []
                default: field.append(c)
                }
            }
        }
        row.append(field)
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        guard let header = rows.first else { return [] }
        return rows.dropFirst().map { r in
            var d: [String: String] = [:]
            for (i, h) in header.enumerated() where i < r.count { d[h] = r[i] }
            return d
        }
    }
}
