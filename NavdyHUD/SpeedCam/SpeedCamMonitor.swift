import AVFoundation
import Combine
import CoreLocation
import Foundation
import NavdySpeedCams
import NavdyWire

/// Fixed speed-camera warnings (固定桿測速照相提醒).
///
/// The iPhone's GPS drives the alerts (the HUD does not stream its position to the phone); each alert is
/// sent to the HUD as a generic glance (notification card) and, optionally, spoken through the phone /
/// car audio. Camera locations come from 警政署「測速執法設置點」open data, imported once from a file or URL
/// and kept in Application Support.
///
/// Background: location updates keep the app running while driving (UIBackgroundModes `location`,
/// started in the foreground so "while using" permission is enough; iOS shows the blue location pill).
final class SpeedCamMonitor: NSObject, ObservableObject, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
    static let glanceProvider = "tw.navdy.community.speedcam"
    /// 警政署「測速執法設置點」CSV on the MOI open-data platform (data.gov.tw dataset 7320).
    static let defaultSourceURL =
        "https://opdadm.moi.gov.tw/api/v1/no-auth/resource/api/dataset/EA5E6FCD-B82D-43B7-A5CF-E9893253187E/resource/7205DFCF-0903-4A58-82F9-86B6E034D6FE/download"
    /// Snapshot shipped in the app so alerts work from the first launch, offline.
    static let bundledFile = "speedcams_npa"
    /// Refresh from `sourceURL` at launch when the data is older than this.
    static let refreshInterval: TimeInterval = 7 * 24 * 3600

    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Keys.enabled); applyRunningState() } }
    @Published var voiceEnabled: Bool { didSet { defaults.set(voiceEnabled, forKey: Keys.voice) } }
    @Published var hudEnabled: Bool { didSet { defaults.set(hudEnabled, forKey: Keys.hud) } }
    /// Keep the GPS and alerts running while no HUD is connected. Off by default: the GPS stops when the
    /// HUD disconnects (engine off) and restarts when it reconnects, so the phone does not drain all day.
    /// On an alert, switch the HUD to the dashboard (speedometer in the centre) and back to the map once
    /// the camera is behind.
    @Published var switchToDashboard: Bool { didSet { defaults.set(switchToDashboard, forKey: Keys.switchDash) } }
    @Published var alertsWithoutHUD: Bool { didSet { defaults.set(alertsWithoutHUD, forKey: Keys.withoutHUD); applyRunningState() } }
    /// 0 = automatic (10 m per km/h, 300–1000 m), otherwise a fixed distance in metres.
    @Published var warnDistance: Int { didSet { defaults.set(warnDistance, forKey: Keys.distance); configureAlerter() } }
    @Published var sourceURL: String { didSet { defaults.set(sourceURL, forKey: Keys.url) } }

    @Published private(set) var cameraCount = 0
    @Published private(set) var dataDate: Date?
    @Published private(set) var dataSource: String?
    @Published private(set) var running = false
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var lastAlert: String?
    @Published private(set) var lastAlertTime: Date?
    @Published private(set) var currentSpeedKmh: Double?
    @Published private(set) var busy = false
    @Published private(set) var importMessage: String?

    private let hud: HUDController
    private let defaults = UserDefaults.standard
    private let location = CLLocationManager()
    private let alerter = SpeedCamAlerter()
    private let speech = AVSpeechSynthesizer()
    private var hudLocationSub: AnyCancellable?
    private var hudConnectionSub: AnyCancellable?

    private enum Keys {
        static let enabled = "speedcam.enabled"
        static let voice = "speedcam.voice"
        static let hud = "speedcam.hud"
        static let withoutHUD = "speedcam.withoutHUD"
        static let switchDash = "speedcam.alertStyle.dashboard"   // new key in 0.4.4: card is the default again
        static let distance = "speedcam.distance"
        static let url = "speedcam.url"
        static let date = "speedcam.date"
        static let source = "speedcam.source"
    }

    init(hud: HUDController) {
        self.hud = hud
        enabled = defaults.object(forKey: Keys.enabled) as? Bool ?? true
        voiceEnabled = defaults.object(forKey: Keys.voice) as? Bool ?? true
        hudEnabled = defaults.object(forKey: Keys.hud) as? Bool ?? true
        alertsWithoutHUD = defaults.object(forKey: Keys.withoutHUD) as? Bool ?? false
        switchToDashboard = defaults.object(forKey: Keys.switchDash) as? Bool ?? false
        warnDistance = defaults.object(forKey: Keys.distance) as? Int ?? 0
        let savedURL = defaults.string(forKey: Keys.url) ?? ""
        sourceURL = savedURL.isEmpty ? Self.defaultSourceURL : savedURL
        dataDate = defaults.object(forKey: Keys.date) as? Date
        dataSource = defaults.string(forKey: Keys.source)
        super.init()

        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.activityType = .automotiveNavigation
        location.distanceFilter = 10
        location.pausesLocationUpdatesAutomatically = false
        authorization = location.authorizationStatus
        speech.delegate = self

        // The same GPS also feeds the HUD while it has no fix of its own (navigation needs a position).
        hudLocationSub = hud.$needsPhoneLocation.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyRunningState() }
        hudConnectionSub = hud.$connection.map { c -> Bool in if case .connected = c { return true } else { return false } }
            .removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyRunningState() }

        loadStoredCameras()
        if cameraCount == 0 { loadBundledCameras() }
        configureAlerter()
        applyRunningState()
        refreshIfStale()
    }

    // MARK: - Data

    private static var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("speedcams.json")
    }

    private func loadStoredCameras() {
        guard let data = try? Data(contentsOf: Self.storeURL),
              let cams = try? JSONDecoder().decode([SpeedCamera].self, from: data) else { return }
        alerter.load(cams)
        cameraCount = cams.count
    }

    private func loadBundledCameras() {
        guard let url = Bundle.main.url(forResource: Self.bundledFile, withExtension: "csv"),
              let data = try? Data(contentsOf: url),
              let cams = try? SpeedCameraParser.parse(data) else { return }
        alerter.load(cams)
        cameraCount = cams.count
        if dataSource == nil { dataSource = "App 內建（警政署）" }
    }

    /// Quietly refreshes from the source URL when the data is missing or older than `refreshInterval`.
    private func refreshIfStale() {
        let age = dataDate.map { Date().timeIntervalSince($0) } ?? .infinity
        guard age > Self.refreshInterval, !sourceURL.isEmpty else { return }
        Task { await downloadFromURL(quiet: true) }
    }

    /// Import a CSV/JSON file picked in the Files app.
    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            try install(data, source: url.lastPathComponent)
        } catch {
            importMessage = "❌ 匯入失敗：\(Self.describe(error))"
        }
    }

    /// Download the dataset from `sourceURL`.
    func downloadFromURL(quiet: Bool = false) async {
        let text = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: text), url.scheme?.hasPrefix("http") == true else {
            await MainActor.run { importMessage = "❌ 網址格式不正確" }
            return
        }
        await MainActor.run { busy = true; importMessage = nil }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw NSError(domain: "HTTP", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "伺服器回應 HTTP \(http.statusCode)"])
            }
            try await MainActor.run { try install(data, source: url.host ?? text) }
        } catch {
            await MainActor.run {
                if quiet {
                    hud.note("測速照相資料自動更新失敗：\(Self.describe(error))（沿用現有資料）")
                } else {
                    importMessage = "❌ 下載失敗：\(Self.describe(error))"
                }
            }
        }
        await MainActor.run { busy = false }
    }

    private func install(_ data: Data, source: String) throws {
        let cams = try SpeedCameraParser.parse(data)
        try JSONEncoder().encode(cams).write(to: Self.storeURL, options: .atomic)
        alerter.load(cams)
        cameraCount = cams.count
        dataDate = Date()
        dataSource = source
        defaults.set(dataDate, forKey: Keys.date)
        defaults.set(source, forKey: Keys.source)
        let oneWay = cams.filter { $0.enforcedHeading != nil }.count
        let withLimit = cams.filter { $0.speedLimit != nil }.count
        importMessage = "✅ 已載入 \(cams.count) 處（單向 \(oneWay)、有速限 \(withLimit)）"
        hud.note("測速照相資料：\(cams.count) 處，來源 \(source)")
        applyRunningState()
    }

    private static func describe(_ error: Error) -> String {
        if let e = error as? SpeedCameraParser.ParseError { return e.description }
        return error.localizedDescription
    }

    // MARK: - Location

    private func configureAlerter() {
        alerter.fixedWarnDistance = warnDistance > 0 ? Double(warnDistance) : nil
    }

    func requestPermission() {
        location.requestWhenInUseAuthorization()
    }

    private var alertsActive: Bool { enabled && cameraCount > 0 }

    private func applyRunningState() {
        let want = (alertsActive && (hud.isConnected || alertsWithoutHUD)) || hud.needsPhoneLocation
        let allowed = authorization == .authorizedWhenInUse || authorization == .authorizedAlways
        if want && authorization == .notDetermined {
            location.requestWhenInUseAuthorization()
            return
        }
        if want && allowed {
            if !running {
                location.allowsBackgroundLocationUpdates = true
                location.showsBackgroundLocationIndicator = true
                location.startUpdatingLocation()
                running = true
                hud.note(alertsActive ? "測速照相提醒：開始定位" : "開始定位（提供 HUD 位置）")
            }
        } else if running {
            location.stopUpdatingLocation()
            location.allowsBackgroundLocationUpdates = false
            running = false
            currentSpeedKmh = nil
            alerter.reset()
            dashboardCamera = nil
            onCameraDashboard = false
            hud.note(hud.isConnected ? "停止定位" : "HUD 已斷線，停止定位以省電")
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        applyRunningState()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations where loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy <= 100 {
            // Ignore stale fixes delivered after a pause.
            guard abs(loc.timestamp.timeIntervalSinceNow) < 10 else { continue }
            hud.feedPhoneLocation(LocationFixMessage(
                latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                accuracy: Float(loc.horizontalAccuracy),
                altitude: loc.verticalAccuracy >= 0 ? loc.altitude : nil,
                bearing: loc.course >= 0 ? Float(loc.course) : nil,
                speed: loc.speed >= 0 ? Float(loc.speed) : nil,
                timestamp: Int64(loc.timestamp.timeIntervalSince1970 * 1000)))
            guard alertsActive, loc.horizontalAccuracy <= 50 else { continue }
            let fix = LocationFix(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                                  speed: loc.speed, course: loc.course, timestamp: loc.timestamp)
            currentSpeedKmh = loc.speed >= 0 ? fix.speedKmh : nil
            if let alert = alerter.update(fix) { deliver(alert) }
            checkPassed(fix)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .locationUnknown { return }
        hud.note("定位錯誤：\(error.localizedDescription)")
    }

    // MARK: - Alerts

    private func deliver(_ alert: SpeedCamAlert) {
        let title = SpeedCamText.title(alert)
        let subtitle = SpeedCamText.subtitle(alert)
        let message = SpeedCamText.message(alert)
        lastAlert = "\(title)　\(subtitle)\n\(message)"
        lastAlertTime = Date()
        hud.note("📷 \(title) \(subtitle)：\(message)")
        // Card (default): shown beside the map. The HUD itself dismisses it on a right swipe in front of the
        // display (NotificationView.onGesture) or after 25 s, so the map never has to be restored.
        // Speedometer: the dashboard has no gesture handler and the HUD never reports gestures to the phone,
        // so only the app can go back to the map. Never send both at once.
        let switching = switchToDashboard && hud.isConnected
        if hudEnabled && !switching {
            hud.showGlance(provider: Self.glanceProvider, title: title, subtitle: subtitle, message: message)
        }
        if voiceEnabled { speak(SpeedCamText.spoken(alert)) }
        if switching { showDashboard(for: alert.camera) }
    }

    // MARK: - Dashboard while passing a camera

    /// Camera the HUD was switched to the dashboard for; nil when the HUD is on whatever the driver chose.
    private var dashboardCamera: SpeedCamera?
    @Published private(set) var onCameraDashboard = false
    private var dashboardSince = Date.distantPast
    private var closest = Double.infinity

    private func showDashboard(for camera: SpeedCamera) {
        guard hud.isConnected else { return }
        let first = dashboardCamera == nil
        dashboardCamera = camera
        onCameraDashboard = true
        dashboardSince = Date()
        closest = .infinity
        guard first else { return }
        // The centre gauge may be set to the tachometer; show speed while passing the camera.
        if defaults.bool(forKey: "hud.tachometer") {
            hud.sendMessage(.dashboardPreferences, DashboardPreferences(middleGauge: .speedometer))
        }
        hud.show(.dashboard)
        hud.note("測速照相：HUD 切到時速表")
    }

    /// Back to the map once the camera is behind us (passed, or we turned away from it).
    private func checkPassed(_ fix: LocationFix) {
        guard let cam = dashboardCamera else { return }
        let d = Geo.distance(fix.latitude, fix.longitude, cam.latitude, cam.longitude)
        closest = min(closest, d)
        var passed = false
        if fix.course >= 0, fix.speedKmh >= 10 {
            let toCam = Geo.bearing(fix.latitude, fix.longitude, cam.latitude, cam.longitude)
            // Camera more than 100° off our heading and we have been within 150 m of it, or it is clearly behind.
            if Geo.angleDiff(fix.course, toCam) > 100, closest < 150 || d > 60 { passed = true }
        }
        if closest < 1500, d > closest + 400 { passed = true }            // drove away without reaching it
        if Date().timeIntervalSince(dashboardSince) > 240 { passed = true }  // stopped / jammed: give up after 4 min
        guard passed else { return }
        restoreMap()
    }

    /// Stop the current spoken alert and turn speed-camera voice on/off (main-screen button).
    func toggleVoice() {
        voiceEnabled.toggle()
        if !voiceEnabled { speech.stopSpeaking(at: .immediate) }
    }

    var onDashboardForCamera: Bool { dashboardCamera != nil }

    /// Back to the map right now (main-screen button).
    func backToMap() { restoreMap() }

    private func restoreMap() {
        guard dashboardCamera != nil else { return }
        dashboardCamera = nil
        onCameraDashboard = false
        guard hud.isConnected else { return }
        hud.show(.hybridMap)
        // Repeat once: a menu or notification on the HUD can take over between the two.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.dashboardCamera == nil else { return }
            self.hud.show(.hybridMap)
        }
        if defaults.bool(forKey: "hud.tachometer") {
            hud.sendMessage(.dashboardPreferences, DashboardPreferences(middleGauge: .tachometer))
        }
        hud.note("已通過測速照相：HUD 切回地圖")
    }

    /// Sends a sample alert to check the HUD card and the voice.
    func test() {
        let cam = SpeedCamera(latitude: 24.15, longitude: 120.65, region: "西屯區", address: "台灣大道三段（測試）",
                              direction: "東向西", speedLimit: 60)
        deliver(SpeedCamAlert(kind: .approaching, camera: cam, distance: 500, speedKmh: 55))
    }

    private func speak(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt,
                                 options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-TW")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        speech.speak(utterance)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
