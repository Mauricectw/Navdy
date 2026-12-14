import Combine
import Foundation
import NavdyWire

/// HUD settings the original Navdy app managed (driver profile + navigation preferences).
/// Each group has a serial number (time of last change, ms) that the HUD caches and asks about.
final class HUDPreferences: ObservableObject {
    enum Language: String, CaseIterable, Identifiable {
        case zhTW = "zh_TW", enUS = "en_US"
        var id: String { rawValue }
        var title: String { self == .zhTW ? "繁體中文" : "English" }
    }

    // Driver profile
    @Published var metric = true { didSet { driverChanged() } }
    @Published var language: Language = .zhTW { didSet { driverChanged() } }
    @Published var autoOn = true { didSet { driverChanged() } }
    @Published var compactDisplay = false { didSet { driverChanged() } }

    // Navigation
    @Published var shortestRoute = false { didSet { navChanged() } }
    @Published var reroute: NavigationPreferences.RerouteForTraffic = .automatic { didSet { navChanged() } }
    @Published var spokenTurnByTurn = true { didSet { navChanged() } }
    @Published var spokenSpeedLimitWarnings = true { didSet { navChanged() } }
    /// The HUD's own (HERE) camera warnings; off by default because the app has its own speed-camera alerts.
    @Published var spokenCameraWarnings = false { didSet { navChanged() } }
    @Published var allowHighways = true { didSet { navChanged() } }
    @Published var allowTollRoads = true { didSet { navChanged() } }
    @Published var allowFerries = true { didSet { navChanged() } }
    @Published var allowTunnels = true { didSet { navChanged() } }
    @Published var allowUnpavedRoads = true { didSet { navChanged() } }

    // Input / dashboard
    @Published var useGestures = true { didSet { inputChanged() } }
    @Published var lowDialSensitivity = false { didSet { inputChanged() } }
    @Published var tachometer = false { didSet { if !loading { d.set(tachometer, forKey: "hud.tachometer"); dashboardRevision += 1 } } }
    @Published private(set) var dashboardRevision = 0

    @Published private(set) var inputSerial: Int64
    @Published private(set) var driverSerial: Int64
    @Published private(set) var navSerial: Int64

    private let d = UserDefaults.standard
    private var loading = true

    init() {
        driverSerial = (d.object(forKey: "hud.driverSerial") as? NSNumber)?.int64Value ?? 1
        navSerial = (d.object(forKey: "hud.navSerial") as? NSNumber)?.int64Value ?? 1
        inputSerial = (d.object(forKey: "hud.inputSerial") as? NSNumber)?.int64Value ?? 1
        useGestures = d.object(forKey: "hud.gestures") as? Bool ?? true
        lowDialSensitivity = d.object(forKey: "hud.dialLow") as? Bool ?? false
        tachometer = d.object(forKey: "hud.tachometer") as? Bool ?? false
        metric = d.object(forKey: "hud.metric") as? Bool ?? true
        language = Language(rawValue: d.string(forKey: "hud.language") ?? "") ?? .zhTW
        autoOn = d.object(forKey: "hud.autoOn") as? Bool ?? true
        compactDisplay = d.object(forKey: "hud.compact") as? Bool ?? false
        shortestRoute = d.object(forKey: "hud.shortest") as? Bool ?? false
        reroute = NavigationPreferences.RerouteForTraffic(rawValue: Int32(d.object(forKey: "hud.reroute") as? Int ?? 1)) ?? .automatic
        spokenTurnByTurn = d.object(forKey: "hud.spokenTBT") as? Bool ?? true
        spokenSpeedLimitWarnings = d.object(forKey: "hud.spokenSpeed") as? Bool ?? true
        spokenCameraWarnings = d.object(forKey: "hud.spokenCamera") as? Bool ?? false
        allowHighways = d.object(forKey: "hud.highways") as? Bool ?? true
        allowTollRoads = d.object(forKey: "hud.tolls") as? Bool ?? true
        allowFerries = d.object(forKey: "hud.ferries") as? Bool ?? true
        allowTunnels = d.object(forKey: "hud.tunnels") as? Bool ?? true
        allowUnpavedRoads = d.object(forKey: "hud.unpaved") as? Bool ?? true
        loading = false
    }

    private static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func driverChanged() {
        guard !loading else { return }
        d.set(metric, forKey: "hud.metric")
        d.set(language.rawValue, forKey: "hud.language")
        d.set(autoOn, forKey: "hud.autoOn")
        d.set(compactDisplay, forKey: "hud.compact")
        driverSerial = Self.now()
        d.set(NSNumber(value: driverSerial), forKey: "hud.driverSerial")
    }

    private func inputChanged() {
        guard !loading else { return }
        d.set(useGestures, forKey: "hud.gestures")
        d.set(lowDialSensitivity, forKey: "hud.dialLow")
        inputSerial = Self.now()
        d.set(NSNumber(value: inputSerial), forKey: "hud.inputSerial")
    }

    var input: InputPreferences {
        InputPreferences(serialNumber: inputSerial, useGestures: useGestures,
                         dialSensitivity: lowDialSensitivity ? .low : .standard)
    }

    var dashboard: DashboardPreferences { DashboardPreferences(middleGauge: tachometer ? .tachometer : .speedometer) }

    private func navChanged() {
        guard !loading else { return }
        d.set(shortestRoute, forKey: "hud.shortest")
        d.set(Int(reroute.rawValue), forKey: "hud.reroute")
        d.set(spokenTurnByTurn, forKey: "hud.spokenTBT")
        d.set(spokenSpeedLimitWarnings, forKey: "hud.spokenSpeed")
        d.set(spokenCameraWarnings, forKey: "hud.spokenCamera")
        d.set(allowHighways, forKey: "hud.highways")
        d.set(allowTollRoads, forKey: "hud.tolls")
        d.set(allowFerries, forKey: "hud.ferries")
        d.set(allowTunnels, forKey: "hud.tunnels")
        d.set(allowUnpavedRoads, forKey: "hud.unpaved")
        navSerial = Self.now()
        d.set(NSNumber(value: navSerial), forKey: "hud.navSerial")
    }

    var driverProfile: DriverProfilePreferences {
        var p = DriverProfilePreferences(serialNumber: driverSerial)
        p.unitSystem = metric ? .metric : .imperial
        p.locale = language.rawValue
        p.autoOnEnabled = autoOn
        p.displayFormat = compactDisplay ? .compact : .normal
        return p
    }

    var navigation: NavigationPreferences {
        var p = NavigationPreferences(serialNumber: navSerial)
        p.routingType = shortestRoute ? .shortest : .fastest
        p.rerouteForTraffic = reroute
        p.spokenTurnByTurn = spokenTurnByTurn
        p.spokenSpeedLimitWarnings = spokenSpeedLimitWarnings
        p.spokenCameraWarnings = spokenCameraWarnings
        p.allowHighways = allowHighways
        p.allowTollRoads = allowTollRoads
        p.allowFerries = allowFerries
        p.allowTunnels = allowTunnels
        p.allowUnpavedRoads = allowUnpavedRoads
        return p
    }
}

/// Answers the HUD's data requests the way the original Navdy app did, and pushes changes:
///   DriverProfilePreferences / NavigationPreferences ← HUDPreferences
///   FavoriteDestinations (HUD's Favourites menu)   ← 常用地點 (台中 / 竹北 / 公司)
///   RecommendedDestinations (HUD's suggestions)     ← last three searched destinations
final class HUDSync {
    private let hud: HUDController
    private let prefs: HUDPreferences
    private let places: QuickPlaces
    private let search: PlaceSearch
    private var subs = Set<AnyCancellable>()

    init(hud: HUDController, prefs: HUDPreferences, places: QuickPlaces, search: PlaceSearch) {
        self.hud = hud; self.prefs = prefs; self.places = places; self.search = search
        hud.onSerialRequest = { [weak self] type, serial in self?.answer(type, serial) }

        prefs.$driverSerial.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.push(.driverProfilePreferencesRequest) }.store(in: &subs)
        prefs.$navSerial.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.push(.navigationPreferencesRequest) }.store(in: &subs)
        prefs.$inputSerial.dropFirst().removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.push(.inputPreferencesRequest) }.store(in: &subs)
        prefs.$dashboardRevision.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pushDashboard() }.store(in: &subs)
        // The HUD never asks for DashboardPreferences; send it whenever the link comes up.
        hud.$connection.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] c in
                if case .connected = c {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.pushDashboard() }
                }
            }.store(in: &subs)
        places.$places.dropFirst().debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.push(.favoriteDestinationsRequest) }.store(in: &subs)
        places.$recents.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.push(.recommendedDestinationsRequest) }.store(in: &subs)
    }

    private func pushDashboard() {
        guard hud.isConnected else { return }
        hud.sendMessage(.dashboardPreferences, prefs.dashboard)
    }

    private func push(_ type: MessageType) {
        guard hud.isConnected else { return }
        answer(type, nil)
    }

    /// `hudSerial` nil = unsolicited push (always sends the data).
    private func answer(_ type: MessageType, _ hudSerial: Int64?) {
        switch type {
        case .driverProfilePreferencesRequest:
            let p = prefs.driverProfile
            send(.driverProfilePreferencesUpdate, serial: p.serialNumber, hudSerial: hudSerial, p, name: "駕駛設定")
        case .navigationPreferencesRequest:
            let p = prefs.navigation
            send(.navigationPreferencesUpdate, serial: p.serialNumber, hudSerial: hudSerial, p, name: "導航設定")
        case .inputPreferencesRequest:
            let p = prefs.input
            send(.inputPreferencesUpdate, serial: p.serialNumber, hudSerial: hudSerial, p, name: "手勢／旋鈕設定")
        case .favoriteDestinationsRequest:
            Task { @MainActor in
                let list = await favorites()
                sendDestinations(.favoriteDestinationsUpdate, list, hudSerial: hudSerial, name: "常用地點")
            }
        case .recommendedDestinationsRequest:
            sendDestinations(.recommendedDestinationsUpdate, recents(), hudSerial: hudSerial, name: "最近目的地")
        default:
            break
        }
    }

    private func send<P: ProtoEncodable>(_ type: MessageType, serial: Int64, hudSerial: Int64?, _ p: P, name: String) {
        if hudSerial == serial {
            hud.sendMessage(type, PreferencesUpdate<P>(status: .versionIsCurrent, serialNumber: serial))
        } else {
            hud.sendMessage(type, PreferencesUpdate(status: .success, serialNumber: serial, preferences: p))
            hud.note("→ 同步\(name)到 HUD")
        }
    }

    private func sendDestinations(_ type: MessageType, _ list: [DestinationEntry], hudSerial: Int64?, name: String) {
        let serial = Self.serial(of: list)
        if hudSerial == serial {
            hud.sendMessage(type, DestinationsUpdate(status: .versionIsCurrent, serialNumber: serial))
        } else {
            hud.sendMessage(type, DestinationsUpdate(status: .success, serialNumber: serial, destinations: list))
            hud.note("→ 同步\(name)到 HUD（\(list.count) 筆）")
        }
    }

    /// Quick places with coordinates; looks up any that are missing first.
    @MainActor private func favorites() async -> [DestinationEntry] {
        var out: [DestinationEntry] = []
        for place in places.places {
            guard let dest = try? await places.resolve(place, google: search.googleClient, near: search.here) else { continue }
            out.append(DestinationEntry(position: Coordinate(latitude: dest.latitude, longitude: dest.longitude),
                                        fullAddress: dest.address ?? place.address, title: place.name,
                                        subtitle: dest.address ?? place.address, favoriteType: .custom,
                                        identifier: "quick:\(place.id)"))
        }
        return out
    }

    private func recents() -> [DestinationEntry] {
        places.recents.enumerated().map { i, d in
            DestinationEntry(position: Coordinate(latitude: d.latitude, longitude: d.longitude),
                             fullAddress: d.address ?? d.name, title: d.name, subtitle: d.address ?? "",
                             favoriteType: .none,
                             identifier: String(format: "recent:%.5f,%.5f", d.latitude, d.longitude),
                             suggestionType: .recent, isRecommendation: true)
        }
    }

    /// Stable content hash (FNV-1a), so the HUD's cached copy is recognised as current.
    private static func serial(of list: [DestinationEntry]) -> Int64 {
        var h: UInt64 = 0xcbf29ce484222325
        for d in list {
            for b in d.serialized() { h ^= UInt64(b); h = h &* 0x100000001b3 }
        }
        return Int64(bitPattern: h & 0x7fff_ffff_ffff_ffff) | 1
    }
}
