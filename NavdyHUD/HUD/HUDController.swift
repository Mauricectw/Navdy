import Combine
import Foundation
import NavdyWire
import UIKit

/// App-level state: owns the link, does the handshake and keeps the HUD alive.
///
/// Protocol behaviour mirrors the firmware's ConnectionService:
///   - each side sends DeviceInfo once the link is up (protocolVersion "1.0");
///   - the HUD drops a link after 60 s without any incoming message and pings every 4 s,
///     so we ping on a timer and also answer the HUD's pings (timers pause in background,
///     incoming data still wakes us thanks to the external-accessory background mode).
final class HUDController: ObservableObject {
    enum Connection: Equatable {
        case searching
        case connecting(String)
        case connected(String)
    }

    @Published private(set) var connection: Connection = .searching
    @Published private(set) var hudInfo: DeviceInfo?
    @Published private(set) var maneuver: NavigationManeuverEvent?
    @Published private(set) var sessionState: NavigationSessionState?
    @Published private(set) var activeLabel: String?
    @Published private(set) var lastRouteStatus: String?
    @Published private(set) var logLines: [String] = []
    /// Pulling the HUD's own diagnostic log bundle (logcat + screenshot) over the link.
    @Published private(set) var hudLogStatus: String?
    @Published private(set) var hudLogFile: URL?
    /// The HUD's own GPS has a fix (it sends TripUpdate about once a second while it does).
    @Published private(set) var hudHasGPS = false
    /// The phone should feed its position to the HUD: connected and the HUD has no fix or asked for it.
    @Published private(set) var needsPhoneLocation = false
    @Published private(set) var sendingPhoneLocation = false
    /// OBD adapter status reported by the HUD (ObdStatusResponse).
    @Published private(set) var obdStatus: ObdStatusResponse?

    /// Voice prompts the HUD asks the phone to speak.
    let speaker = HUDSpeaker()

    private let link = HUDLink()
    private var pingTimer: Timer?
    private var gpsTimer: Timer?
    private var clockTimer: Timer?
    private var lastSent = Date.distantPast
    private var lastTripUpdate = Date.distantPast
    private var lastFixSent = Date.distantPast
    /// The HUD's last TransmitLocation answer; nil until it has said anything.
    private var hudRequestedLocation: Bool?
    private var loggedUnhandled = Set<Int32>()

    /// A route request waiting for the HUD to know where it is ("No current position").
    private var pendingRoute: Destination?
    private var routeAttempts = 0
    private var retryWork: DispatchWorkItem?
    private static let routeRetryDelay: TimeInterval = 5
    private static let maxRouteAttempts = 12   // ≈ 1 minute

    init() {
        link.log = { [weak self] in self?.log($0) }
        link.onStateChange = { [weak self] in self?.linkStateChanged($0) }
        link.onEvent = { [weak self] in self?.received($0) }
        link.start()
        speaker.sendStatus = { [weak self] in self?.send(.speechRequestStatus, $0) }
        speaker.log = { [weak self] in self?.log($0) }
        UIDevice.current.isBatteryMonitoringEnabled = true
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.sendBattery()
            }
        }
        gpsTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkHudGPS() }
        clockTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.syncClock() }
        for name in [UIApplication.significantTimeChangeNotification, Notification.Name.NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.syncClock()
            }
        }
    }

    // MARK: - Actions

    func pair() { link.showPairingPicker() }
    func rescan() { link.scanConnectedAccessories() }

    var isConnected: Bool {
        if case .connected = connection { return true }
        return false
    }

    func navigate(to dest: Destination) {
        cancelRouteRetry()
        pendingRoute = dest
        routeAttempts = 0
        activeLabel = dest.name
        sendRoute(dest)
    }

    private func sendRoute(_ dest: Destination) {
        let c = Coordinate(latitude: dest.latitude, longitude: dest.longitude)
        let request = NavigationRouteRequest(destination: c, label: dest.name, streetAddress: dest.address,
                                             autoNavigate: true, requestId: UUID().uuidString,
                                             destinationDisplay: c)
        routeAttempts += 1
        if routeAttempts == 1 { lastRouteStatus = "已送出路線請求，等待 HUD 計算…" }
        send(.navigationRouteRequest, request)
        log("→ 路線請求\(routeAttempts > 1 ? "（重試 \(routeAttempts - 1)）" : "")：\(dest.name) (\(dest.latitude), \(dest.longitude))")
    }

    /// The HUD answered "no position yet": keep the request and try again shortly. Meanwhile the phone
    /// feeds its GPS to the HUD, and a retry goes out as soon as the HUD reports a fix of its own.
    private func scheduleRouteRetry(_ dest: Destination) {
        guard routeAttempts < Self.maxRouteAttempts else {
            pendingRoute = nil
            lastRouteStatus = "路線失敗：HUD 一直無法定位。請把車開到空曠處等 HUD 取得 GPS 後再試。"
            return
        }
        let via = sendingPhoneLocation ? "已改用手機 GPS 提供位置，" : ""
        lastRouteStatus = "HUD 還沒取得定位，\(via)\(Int(Self.routeRetryDelay)) 秒後自動重試（第 \(routeAttempts) 次）…"
        let work = DispatchWorkItem { [weak self] in
            guard let self, let dest = self.pendingRoute else { return }
            self.sendRoute(dest)
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.routeRetryDelay, execute: work)
    }

    private func retryRouteNow() {
        guard let dest = pendingRoute, retryWork != nil else { return }
        cancelRouteRetry()
        sendRoute(dest)
    }

    private func cancelRouteRetry() {
        retryWork?.cancel()
        retryWork = nil
    }

    // MARK: - Arrival / clock

    /// Stop the HUD's navigation session a few seconds after it reports arrival (setting, default on).
    var autoStopOnArrival: Bool {
        get { UserDefaults.standard.object(forKey: "nav.autoStopOnArrival") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "nav.autoStopOnArrival"); objectWillChange.send() }
    }
    private var autoStopWork: DispatchWorkItem?

    private func scheduleAutoStop() {
        guard autoStopOnArrival, autoStopWork == nil else { return }
        lastRouteStatus = "已抵達目的地，5 秒後自動結束導航"
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.autoStopWork = nil
            guard self.isConnected, self.sessionState == .arrived else { return }
            self.log("已抵達，自動結束導航")
            self.stopNavigation()
        }
        autoStopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    /// Sends the phone's time and time zone (the HUD has no network clock; without this it shows a
    /// stale or UTC time). Sent after the handshake, hourly, and when iOS changes time or zone.
    func syncClock() {
        guard isConnected else { return }
        let uses24h = !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "H").contains("a")
        let cfg = DateTimeConfiguration.now(use24Hour: uses24h)
        send(.dateTimeConfiguration, cfg)
        log("→ 同步時間：\(TimeZone.current.identifier)，\(uses24h ? "24" : "12") 小時制")
    }

    // MARK: - Phone GPS → HUD

    /// Called for every phone location fix; forwarded (≤ 1 Hz) only while the HUD needs it.
    func feedPhoneLocation(_ fix: LocationFixMessage) {
        guard needsPhoneLocation, isConnected else { return }
        guard Date().timeIntervalSince(lastFixSent) >= 1 else { return }
        if !sendingPhoneLocation {
            sendingPhoneLocation = true
            log("→ HUD 尚未定位，改用手機 GPS 提供位置")
        }
        send(.coordinate, fix)
        lastFixSent = Date()
    }

    private func checkHudGPS() {
        if hudHasGPS, Date().timeIntervalSince(lastTripUpdate) > 30 {
            hudHasGPS = false
            log("HUD GPS 訊號中斷")
        }
        updateNeedsPhoneLocation()
    }

    /// Firmware (GpsManager.feedLocation): with no fix of its own the HUD switches its location source to
    /// the phone and stops reporting its u-blox GPS; from then on it asks with TransmitLocation(true/false).
    /// So: obey TransmitLocation once the HUD has sent one; before that, start feeding while the HUD has no
    /// fix and keep feeding (its TripUpdates may now come from our own position) until it says stop.
    private func updateNeedsPhoneLocation() {
        let needs: Bool
        if let requested = hudRequestedLocation {
            needs = isConnected && requested
        } else {
            needs = isConnected && (!hudHasGPS || sendingPhoneLocation)
        }
        if needs != needsPhoneLocation { needsPhoneLocation = needs }
        if !needs && sendingPhoneLocation {
            sendingPhoneLocation = false
            log("HUD 不再需要手機位置，停止傳送")
        }
    }

    func note(_ s: String) { log(s) }

    /// Shows a notification card (generic glance) on the HUD. Silently skipped when not connected.
    func showGlance(provider: String, title: String, subtitle: String?, message: String) {
        guard isConnected else { return }
        let glance = GlanceEvent.generic(provider: provider, id: UUID().uuidString, title: title, subtitle: subtitle,
                                         message: message, postTime: Int64(Date().timeIntervalSince1970 * 1000))
        send(.glanceEvent, glance)
    }

    func stopNavigation() {
        autoStopWork?.cancel()
        autoStopWork = nil
        cancelRouteRetry()
        pendingRoute = nil
        lastRouteStatus = "已送出停止…"
        send(.navigationSessionRequest, NavigationSessionRequest(newState: .stopped))
        log("→ 停止導航")
    }

    /// Clears the navigation card in the app.
    private func clearNavigation(_ message: String) {
        cancelRouteRetry()
        pendingRoute = nil
        maneuver = nil
        activeLabel = nil
        sessionState = nil
        lastRouteStatus = message
    }

    // MARK: - Link callbacks

    private func linkStateChanged(_ state: HUDLink.State) {
        switch state {
        case .waitingForAccessory:
            connection = .searching
            lastBattery = nil
            obdStatus = nil
            hudInfo = nil
            maneuver = nil
            pingTimer?.invalidate(); pingTimer = nil
            hudHasGPS = false
            hudRequestedLocation = nil
            sendingPhoneLocation = false
            loggedUnhandled.removeAll()
            cancelRouteRetry()
            pendingRoute = nil
            updateNeedsPhoneLocation()
        case .opening(let name):
            connection = .connecting(name)
        case .open(let name):
            connection = .connected(name)
            sendDeviceInfo()
            send(.getNavigationSessionState, EmptyMessage())
            sendBattery()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in self?.requestObdStatus() }
            pingTimer?.invalidate()
            pingTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
                self?.pingIfIdle()
            }
            updateNeedsPhoneLocation()
        }
    }

    private func received(_ bytes: Data) {
        let event: HUDEvent
        do { event = try NavdyEvent.decode(bytes) } catch {
            log("← 無法解析 (\(bytes.count) bytes)：\(error)")
            return
        }
        switch event {
        case .ping:
            pingIfIdle()
        case .deviceInfo(let info):
            hudInfo = info
            log("← HUD：\(info.deviceName) 韌體 \(info.clientVersion) 協定 \(info.protocolVersion)")
            syncClock()
        case .maneuver(let m):
            maneuver = m
            if let s = m.navigationState { sessionState = s }
        case .routeResponse(let r):
            log("← 路線回應 status=\(r.statusRaw) 結果數=\(r.results.count)")
            if (r.status == .noLocationService || r.status == .notReady), let dest = pendingRoute {
                scheduleRouteRetry(dest)
                return
            }
            pendingRoute = nil
            if r.status == .success, let first = r.results.first {
                lastRouteStatus = "路線：\(Self.km(first.lengthMeters))，約 \(first.durationSeconds / 60) 分鐘" +
                    (first.via.map { "，經 \($0)" } ?? "")
            } else {
                lastRouteStatus = "路線失敗：\(Self.statusText(r.status, raw: r.statusRaw)) \(r.statusDetail ?? "")"
            }
        case .routeStatus(let s):
            if let p = s.progress { lastRouteStatus = "HUD 計算路線中… \(p)%" }
        case .sessionStatus(let s):
            sessionState = s.sessionState
            if let label = s.label { activeLabel = label }
            if s.sessionState == .stopped || s.sessionState == .arrived { maneuver = nil }
            log("← 導航狀態：\(s.sessionState.map { "\($0)" } ?? "\(s.sessionStateRaw)")")
            if s.sessionState == .arrived { scheduleAutoStop() }
        case .sessionResponse(let r):
            log("← 導航指令回應 status=\(r.statusRaw) \(r.statusDetail ?? "")")
            switch r.status {
            case .success: clearNavigation("已停止導航")
            case .noLocationService, .invalidState, .notReady: clearNavigation("HUD 目前沒有進行中的導航")
            default: lastRouteStatus = "停止失敗：\(Self.statusText(r.status, raw: r.statusRaw)) \(r.statusDetail ?? "")"
            }
        case .transmitLocation(let t):
            let wants = t.sendLocation ?? false
            hudRequestedLocation = wants
            log("← HUD \(wants ? "要求" : "不再需要")手機位置")
            updateNeedsPhoneLocation()
        case .serialRequest(let type, let r):
            onSerialRequest?(type, r.serialNumber)
        case .tripUpdate(let t):
            send(.tripUpdateAck, TripUpdateAck(tripNumber: t.tripNumber, sequenceNumber: t.sequenceNumber))
            lastTripUpdate = Date()
            if !hudHasGPS {
                hudHasGPS = true
                log("← HUD GPS 已定位")
                updateNeedsPhoneLocation()
                retryRouteNow()
            }
        case .speech(let r):
            speaker.handle(r)
        case .cancelSpeech(let id):
            speaker.cancel(id: id)
        case .voiceAssistRequest:
            // iOS does not let an app start Siri; tell the HUD so it does not wait for a listening phone.
            send(.voiceAssistResponse, VoiceAssistResponse(.notAvailable))
            log("← HUD 要求語音助理（iPhone 不支援由 App 啟動 Siri）")
        case .obdStatus(let o):
            obdStatus = o
            log("← OBD：\(o.isConnected ? "已連線" : "未連線")\(o.vin.map { " VIN \($0)" } ?? "")")
        case .fileTransferResponse(let r):
            onFileTransferResponse(r)
        case .fileTransferData(let d):
            onFileTransferData(d)
        case .disconnectRequest:
            log("← HUD 要求斷線")
        case .other(let type):
            // Mostly the HUD asking for optional data at connect (music, contacts, preferences); log once.
            if loggedUnhandled.insert(type).inserted { log("← 未處理的訊息類型 \(type)（之後不再顯示）") }
        }
    }

    // MARK: - Sending

    // MARK: - Phone battery / OBD

    private var lastBattery: (Int32, Bool)?

    /// Phone battery icon in the HUD's status tray.
    func sendBattery() {
        guard isConnected else { return }
        let dev = UIDevice.current
        guard dev.batteryLevel >= 0 else { return }
        let level = Int32((dev.batteryLevel * 100).rounded())
        let charging = dev.batteryState == .charging || dev.batteryState == .full
        if let last = lastBattery, last.0 == level, last.1 == charging { return }
        lastBattery = (level, charging)
        let status: PhoneBatteryStatus.Status = charging || level > 20 ? .ok : (level > 10 ? .low : .extremelyLow)
        send(.phoneBatteryStatus, PhoneBatteryStatus(status: status, level: level, charging: charging))
    }

    func requestObdStatus() {
        guard isConnected else { return }
        send(.obdStatusRequest, EmptyMessage())
    }

    // MARK: - HUD diagnostic logs

    private var logTransferId: Int32?
    private var logBuffer = Data()
    private var logFileName = "hud_log.zip"
    private var logTimeout: DispatchWorkItem?

    /// Ask the HUD to zip its logs (logcat, environment, screenshot) and send them to the phone.
    func requestHudLogs() {
        guard isConnected else { hudLogStatus = "HUD 未連線"; return }
        logTransferId = nil
        logBuffer = Data()
        hudLogFile = nil
        hudLogStatus = "HUD 正在打包紀錄…（約 10–30 秒）"
        send(.fileTransferRequest, FileTransferRequest(fileType: .logs, supportsAcks: true))
        log("→ 要求 HUD 傳送系統紀錄")
        armLogTimeout()
    }

    private func armLogTimeout() {
        logTimeout?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.hudLogFile == nil, self.hudLogStatus != nil else { return }
            self.hudLogStatus = "HUD 沒有回應（已收到 \(self.logBuffer.count / 1024) KB）"
            self.log("HUD 系統紀錄傳輸逾時")
            self.logTransferId = nil
        }
        logTimeout = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
    }

    private func onFileTransferResponse(_ r: FileTransferResponse) {
        guard r.fileTypeRaw == FileType.logs.rawValue else { return }
        guard r.success, let id = r.transferId else {
            hudLogStatus = "HUD 拒絕傳送紀錄（錯誤碼 \(r.errorRaw.map(String.init) ?? "?")）"
            log("← HUD 拒絕傳送紀錄 error=\(r.errorRaw.map(String.init) ?? "?")")
            logTimeout?.cancel()
            return
        }
        logTransferId = id
        if let name = r.destinationFileName, !name.isEmpty { logFileName = name }
        hudLogStatus = "接收中…"
        log("← HUD 開始傳送紀錄 \(logFileName)")
        armLogTimeout()
    }

    private func onFileTransferData(_ d: FileTransferData) {
        guard let id = logTransferId, d.transferId == id else { return }
        logBuffer.append(d.dataBytes)
        send(.fileTransferStatus, FileTransferStatus(transferId: id, success: true,
                                                      totalBytesTransferred: Int64(logBuffer.count),
                                                      chunkIndex: d.chunkIndex, transferComplete: d.lastChunk))
        hudLogStatus = "接收中… \(logBuffer.count / 1024) KB"
        armLogTimeout()
        guard d.lastChunk else { return }
        logTimeout?.cancel()
        logTransferId = nil
        do {
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("HUDLogs", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent(logFileName)
            try logBuffer.write(to: url)
            hudLogFile = url
            hudLogStatus = "已取得 \(logFileName)（\(logBuffer.count / 1024) KB）"
            log("← HUD 系統紀錄已存檔 \(logFileName) \(logBuffer.count) bytes")
        } catch {
            hudLogStatus = "存檔失敗：\(error.localizedDescription)"
        }
    }

    // MARK: - HUD snapshot (diagnostics)

    /// One click (so the HUD logs `updateScreen … animRunning[…]`), then a burst of clicks: five or more
    /// quick clicks make the HUD dump its logcat + screenshot to /maps/snapshot (readable over USB as F:\snapshot).
    func diagnosticSnapshot() {
        guard isConnected else { return }
        log("→ 診斷：單擊一次，3 秒後連按 6 下讓 HUD 存快照")
        send(.dialSimulationEvent, DialSimulationEvent(.click))
        for i in 0..<6 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3 + Double(i) * 0.12) { [weak self] in
                self?.send(.dialSimulationEvent, DialSimulationEvent(.click))
            }
        }
    }

    // MARK: - Power

    /// Ask the HUD to power down now (driver walked away / manual).
    func accelerateShutdown(_ reason: AccelerateShutdown.Reason) {
        guard isConnected else { return }
        send(.accelerateShutdown, AccelerateShutdown(reason))
        log("→ 通知 HUD 提早關機（\(reason)）")
    }

    // MARK: - Virtual dial

    func dial(_ action: DialSimulationEvent.Action) {
        guard isConnected else { return }
        send(.dialSimulationEvent, DialSimulationEvent(action))
        log("→ 旋鈕：\(action)")
    }

    /// Screens the HUD firmware actually switches to. Anything else (favorite/recommended places, settings,
    /// dial pairing…) has no screen behind it in Main.updateScreen: it sets animationRunning = true and never
    /// clears it, after which every screen change — menus, notifications, even the engine-off shutdown
    /// prompt — is queued forever until the HUD reboots. Never send those.
    static let safeScreens: Set<ShowScreen.Screen> = [.mainMenu, .back, .hybridMap, .dashboard, .music, .brightness]

    func show(_ screen: ShowScreen.Screen) {
        guard isConnected else { return }
        guard Self.safeScreens.contains(screen) else {
            log("略過 HUD 切換畫面 \(screen)（會讓 HUD 畫面卡住）")
            return
        }
        send(.showScreen, ShowScreen(screen))
        log("→ HUD 切換畫面：\(screen)")
    }

    /// Sends any message (used by HUDSync for preferences / destinations).
    func sendMessage<M: ProtoEncodable>(_ type: MessageType, _ payload: M) { send(type, payload) }

    /// Called when the HUD asks for a data set (driver profile, navigation prefs, favorites, recents).
    var onSerialRequest: ((MessageType, Int64?) -> Void)?

    private func send<M: ProtoEncodable>(_ type: MessageType, _ payload: M) {
        guard case .connected = connection else {
            log("尚未連線，略過 \(type)")
            return
        }
        link.send(NavdyEvent.encode(type, payload))
        lastSent = Date()
    }

    private func pingIfIdle() {
        if Date().timeIntervalSince(lastSent) > 3 { send(.ping, EmptyMessage()) }
    }

    private func sendDeviceInfo() {
        let id = Self.stableDeviceId()
        var di = DeviceInfo()
        di.deviceId = id
        di.clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1"
        di.protocolVersion = "1.0"
        di.deviceName = UIDevice.current.name
        di.systemVersion = UIDevice.current.systemVersion
        di.model = Self.hardwareModel()
        di.deviceUuid = id
        di.platform = DeviceInfo.platformIOS
        di.deviceMake = "Apple"
        send(.deviceInfo, di)
        log("→ DeviceInfo（iOS \(di.systemVersion), \(di.model)）")
    }

    // MARK: - Helpers

    private func log(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        logLines.append("\(f.string(from: Date())) \(s)")
        if logLines.count > 500 { logLines.removeFirst(logLines.count - 500) }
    }

    private static func stableDeviceId() -> String {
        let key = "navdy.deviceId"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    private static func hardwareModel() -> String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func statusText(_ status: RequestStatus?, raw: Int32) -> String {
        switch status {
        case .success: return "成功"
        case .notReady: return "HUD 尚未就緒"
        case .noLocationService: return "HUD 尚未定位"
        case .serviceError: return "HUD 服務錯誤"
        case .invalidRequest: return "請求無效"
        case .invalidState: return "狀態不符"
        case .notAvailable: return "無法使用"
        case .alreadyInProgress: return "已在進行中"
        case .cancelled: return "已取消"
        default: return "代碼 \(raw)"
        }
    }

    static func km(_ meters: UInt32) -> String {
        meters >= 1000 ? String(format: "%.1f 公里", Double(meters) / 1000) : "\(meters) 公尺"
    }
}
