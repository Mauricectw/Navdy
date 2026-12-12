import Foundation

/// One GPS fix, as the app gets it from CoreLocation (kept Foundation-only so it tests on Linux).
public struct LocationFix {
    public var latitude: Double
    public var longitude: Double
    /// m/s; negative = invalid (CoreLocation convention).
    public var speed: Double
    /// Degrees from true north; negative = invalid.
    public var course: Double
    public var timestamp: Date

    public init(latitude: Double, longitude: Double, speed: Double, course: Double, timestamp: Date = Date()) {
        self.latitude = latitude; self.longitude = longitude
        self.speed = speed; self.course = course; self.timestamp = timestamp
    }

    public var speedKmh: Double { max(speed, 0) * 3.6 }
}

public struct SpeedCamAlert: Equatable {
    public enum Kind: Equatable {
        /// First warning when the camera comes into range ahead.
        case approaching
        /// Still above the limit when close to the camera.
        case overspeed
    }
    public var kind: Kind
    public var camera: SpeedCamera
    /// Metres from the current position.
    public var distance: Double
    public var speedKmh: Double

    public init(kind: Kind, camera: SpeedCamera, distance: Double, speedKmh: Double) {
        self.kind = kind; self.camera = camera; self.distance = distance; self.speedKmh = speedKmh
    }

    public var isOverLimit: Bool {
        guard let limit = camera.speedLimit else { return false }
        return speedKmh > Double(limit)
    }
}

/// Decides when to warn about a camera. Pure logic: feed fixes in, get alerts out.
///
/// Rules (all tunable):
///   - only while moving (≥ `minSpeedKmh`) with a valid GPS course, so a parked car stays quiet;
///   - the camera must be ahead: bearing to it within ±`aheadToleranceDeg` of the course;
///   - if the camera only enforces one direction, the course must match it within ±`directionToleranceDeg`
///     (stops alerts for cameras on the other carriageway);
///   - warning distance grows with speed: 10 m per km/h, clamped to `minWarnDistance...maxWarnDistance`
///     (50 km/h → 500 m, 100 km/h → 1 km), or a fixed `fixedWarnDistance`;
///   - each camera warns once per pass; an extra `.overspeed` alert fires inside `overspeedDistance`
///     if still above the limit. A camera re-arms after we are `rearmDistance` away from it.
public final class SpeedCamAlerter {
    public var minSpeedKmh: Double = 15
    public var aheadToleranceDeg: Double = 40
    public var directionToleranceDeg: Double = 60
    public var minWarnDistance: Double = 300
    public var maxWarnDistance: Double = 1000
    public var fixedWarnDistance: Double?
    public var overspeedDistance: Double = 200
    /// GPS speed reads a little high; only call it speeding above limit + margin.
    public var overspeedMarginKmh: Double = 3
    /// Going this much faster than a camera's limit almost always means it's on a different, slower road
    /// next to ours (e.g. 台13線 beside 國道一號), so it is skipped.
    public var otherRoadMarginKmh: Double = 40
    public var rearmDistance: Double = 1500

    public private(set) var cameras: [SpeedCamera] = []
    private var grid: [GridKey: [Int]] = [:]
    private var warned = Set<String>()
    private var overspeedWarned = Set<String>()
    private static let cell = 0.02   // ≈ 2.2 km cells

    private struct GridKey: Hashable { let x: Int; let y: Int }

    public init(cameras: [SpeedCamera] = []) { load(cameras) }

    public func load(_ cameras: [SpeedCamera]) {
        self.cameras = cameras
        grid.removeAll()
        warned.removeAll()
        overspeedWarned.removeAll()
        for (i, c) in cameras.enumerated() { grid[key(c.latitude, c.longitude), default: []].append(i) }
    }

    public func reset() {
        warned.removeAll()
        overspeedWarned.removeAll()
    }

    public func warnDistance(forSpeedKmh kmh: Double) -> Double {
        if let fixedWarnDistance { return fixedWarnDistance }
        return min(max(kmh * 10, minWarnDistance), maxWarnDistance)
    }

    /// Cameras within `radius` metres, nearest first.
    public func nearby(_ lat: Double, _ lon: Double, radius: Double) -> [(camera: SpeedCamera, distance: Double)] {
        let span = Int((radius / 111_000 / Self.cell).rounded(.up)) + 1
        let center = key(lat, lon)
        var out: [(SpeedCamera, Double)] = []
        for dx in -span...span {
            for dy in -span...span {
                for i in grid[GridKey(x: center.x + dx, y: center.y + dy)] ?? [] {
                    let c = cameras[i]
                    let d = Geo.distance(lat, lon, c.latitude, c.longitude)
                    if d <= radius { out.append((c, d)) }
                }
            }
        }
        return out.sorted { $0.1 < $1.1 }.map { (camera: $0.0, distance: $0.1) }
    }

    /// Returns at most one alert per fix (the most urgent one).
    public func update(_ fix: LocationFix) -> SpeedCamAlert? {
        let kmh = fix.speedKmh
        let warnAt = warnDistance(forSpeedKmh: kmh)
        let candidates = nearby(fix.latitude, fix.longitude, radius: max(rearmDistance, warnAt))

        // Re-arm cameras we have left behind.
        let inRange = Set(candidates.filter { $0.distance < rearmDistance }.map { $0.camera.id })
        warned.formIntersection(inRange)
        overspeedWarned.formIntersection(inRange)

        guard kmh >= minSpeedKmh, fix.course >= 0 else { return nil }

        for (cam, d) in candidates where d <= warnAt {
            let bearing = Geo.bearing(fix.latitude, fix.longitude, cam.latitude, cam.longitude)
            // Very close, the bearing is noisy: accept anything not clearly behind us.
            let tolerance = d < 60 ? 90 : aheadToleranceDeg
            guard Geo.angleDiff(bearing, fix.course) <= tolerance else { continue }
            if let h = cam.enforcedHeading, Geo.angleDiff(h, fix.course) > directionToleranceDeg { continue }
            if let limit = cam.speedLimit, kmh > Double(limit) + otherRoadMarginKmh { continue }

            if !warned.contains(cam.id) {
                warned.insert(cam.id)
                if d < 50 { continue }   // first noticed when already there (GPS gap): too late to help
                return SpeedCamAlert(kind: .approaching, camera: cam, distance: d, speedKmh: kmh)
            }
            if d <= overspeedDistance, !overspeedWarned.contains(cam.id),
               let limit = cam.speedLimit, kmh > Double(limit) + overspeedMarginKmh {
                overspeedWarned.insert(cam.id)
                return SpeedCamAlert(kind: .overspeed, camera: cam, distance: d, speedKmh: kmh)
            }
        }
        return nil
    }

    private func key(_ lat: Double, _ lon: Double) -> GridKey {
        GridKey(x: Int((lon / Self.cell).rounded(.down)), y: Int((lat / Self.cell).rounded(.down)))
    }
}

public enum Geo {
    static let earthRadius = 6_371_000.0

    public static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dp = p2 - p1, dl = (lon2 - lon1) * .pi / 180
        let a = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadius * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Initial bearing from point 1 to point 2, degrees 0..<360.
    public static func bearing(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180
        let dl = (lon2 - lon1) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Smallest absolute difference between two headings, 0...180.
    public static func angleDiff(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return d > 180 ? 360 - d : d
    }

    /// Point `meters` away from (lat, lon) along `bearing` — used by tests and the in-app simulator.
    public static func offset(_ lat: Double, _ lon: Double, meters: Double, bearing: Double) -> (Double, Double) {
        let d = meters / earthRadius, b = bearing * .pi / 180
        let p1 = lat * .pi / 180, l1 = lon * .pi / 180
        let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(b))
        let l2 = l1 + atan2(sin(b) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
        return (p2 * 180 / .pi, l2 * 180 / .pi)
    }
}

/// Text for the HUD glance and the spoken warning.
public enum SpeedCamText {
    public static func distance(_ m: Double) -> String {
        if m >= 1000 { return String(format: "%.1f 公里", m / 1000) }
        return "\(Int((m / 50).rounded()) * 50) 公尺"
    }

    public static func title(_ a: SpeedCamAlert) -> String {
        let limit = a.camera.speedLimit.map { "限速 \($0)" } ?? "測速照相"
        switch a.kind {
        case .approaching: return a.camera.speedLimit == nil ? "測速照相" : "測速照相 \(limit)"
        case .overspeed: return "超速！\(limit)"
        }
    }

    public static func subtitle(_ a: SpeedCamAlert) -> String {
        switch a.kind {
        case .approaching: return "前方 \(distance(a.distance))"
        case .overspeed: return "目前 \(Int(a.speedKmh.rounded())) km/h，前方 \(distance(a.distance))"
        }
    }

    public static func message(_ a: SpeedCamAlert) -> String {
        let place = [a.camera.region, a.camera.address].filter { !$0.isEmpty }.joined(separator: " ")
        return place.isEmpty ? "固定式測速照相" : place
    }

    public static func spoken(_ a: SpeedCamAlert) -> String {
        switch a.kind {
        case .approaching:
            let limit = a.camera.speedLimit.map { "，限速\($0)" } ?? ""
            return "前方\(distance(a.distance))有測速照相\(limit)"
        case .overspeed:
            return "超速，請減速" + (a.camera.speedLimit.map { "，限速\($0)" } ?? "")
        }
    }
}
