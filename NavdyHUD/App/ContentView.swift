import CoreLocation
import NavdyWire
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var hud: HUDController
    @EnvironmentObject private var search: PlaceSearch
    @EnvironmentObject private var speedCams: SpeedCamMonitor
    @EnvironmentObject private var quickPlaces: QuickPlaces
    @EnvironmentObject private var hudPrefs: HUDPreferences
    @EnvironmentObject private var walkAway: WalkAwayMonitor
    @State private var resolving = false
    @State private var resolveError: String?
    @State private var showSettings = false
    @State private var showDial = false

    var body: some View {
        NavigationStack {
            List {
                searchSection
                connectionSection
                navigationSection
                speedCamSection
            }
            .navigationTitle("Navdy HUD")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showDial) { DialView().environmentObject(hud) }
            .sheet(isPresented: $showSettings) {
                SettingsView()
                    .environmentObject(hud)
                    .environmentObject(search)
                    .environmentObject(speedCams)
                    .environmentObject(quickPlaces)
                    .environmentObject(hudPrefs)
                    .environmentObject(walkAway)
            }
        }
    }

    // MARK: Connection

    private var connectionSection: some View {
        Section("連線") {
            switch hud.connection {
            case .searching:
                Label("尋找 HUD 中…", systemImage: "antenna.radiowaves.left.and.right")
                Text("第一次使用請到「設定 → HUD 連線」配對").font(.footnote).foregroundStyle(.secondary)
            case .connecting(let name):
                Label("連線到 \(name)…", systemImage: "hourglass")
            case .connected(let name):
                Label(name, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if let info = hud.hudInfo {
                    LabeledContent("HUD 韌體", value: info.clientVersion)
                }
                Button { showDial = true } label: {
                    Label("遙控旋鈕", systemImage: "dial.low")
                }
                LabeledContent("HUD 定位", value: hud.sendingPhoneLocation ? "使用手機 GPS"
                               : hud.hudHasGPS ? "HUD GPS 已定位" : "等待定位…")
            }
        }
    }

    // MARK: Navigation

    @ViewBuilder private var navigationSection: some View {
        if hud.activeLabel != nil || hud.maneuver != nil || hud.lastRouteStatus != nil {
            Section("導航") {
                if let label = hud.activeLabel { LabeledContent("目的地", value: label) }
                if let status = hud.lastRouteStatus { Text(status).font(.footnote).foregroundStyle(.secondary) }
                if let m = hud.maneuver {
                    HStack(spacing: 16) {
                        Image(systemName: TurnText.symbol(m.pendingTurn))
                            .font(.system(size: 40, weight: .semibold))
                            .frame(width: 56)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(m.distanceToPendingTurn) 後\(TurnText.text(m.pendingTurn))").font(.headline)
                            if !m.pendingStreet.isEmpty { Text(m.pendingStreet) }
                            Text("目前：\(m.currentRoad)　抵達 \(m.eta)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let s = hud.sessionState { LabeledContent("狀態", value: TurnText.state(s)) }
                Button("停止導航", role: .destructive) { hud.stopNavigation() }
            }
        }
    }

    // MARK: Speed cameras

    private var speedCamSection: some View {
        Section("測速照相提醒") {
            if speedCams.cameraCount == 0 {
                Button("尚未載入測速照相資料，到設定匯入") { showSettings = true }
            } else if !speedCams.enabled {
                Label("已關閉（\(speedCams.cameraCount) 處）", systemImage: "camera.metering.none")
                    .foregroundStyle(.secondary)
            } else if speedCams.authorization == .denied || speedCams.authorization == .restricted {
                Label("需要定位權限：設定 → 隱私權 → 定位服務 → Navdy HUD", systemImage: "location.slash")
                    .foregroundStyle(.red)
            } else {
                Label(speedCams.running ? "監控中（\(speedCams.cameraCount) 處）" : "等待定位權限…",
                      systemImage: "camera.metering.center.weighted")
                    .foregroundStyle(speedCams.running ? Color.green : Color.secondary)
                if let v = speedCams.currentSpeedKmh {
                    LabeledContent("GPS 車速", value: "\(Int(v.rounded())) km/h")
                }
            }
            if speedCams.enabled && speedCams.cameraCount > 0 {
                Button {
                    speedCams.toggleVoice()
                } label: {
                    Label(speedCams.voiceEnabled ? "測速語音播報：開（按一下關閉）" : "測速語音播報：關（按一下開啟）",
                          systemImage: speedCams.voiceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
                if speedCams.onCameraDashboard {
                    Button { speedCams.backToMap() } label: {
                        Label("HUD 回到地圖", systemImage: "map")
                    }
                }
            }
            if let a = speedCams.lastAlert {
                VStack(alignment: .leading, spacing: 2) {
                    Text(a).font(.footnote)
                    if let t = speedCams.lastAlertTime {
                        Text(t, style: .relative).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: Search

    private var searchSection: some View {
        Section {
            HStack(spacing: 10) {
                ForEach(quickPlaces.places) { place in
                    Button { go(place) } label: {
                        Text(place.name).font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .disabled(resolving)
                }
            }
            .listRowSeparator(.hidden)
            TextField(search.effectiveProvider == .google ? "搜尋 Google 地圖" : "搜尋地點或地址",
                      text: $search.query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            PasteButton(payloadType: String.self) { strings in
                guard let text = strings.first else { return }
                Task { @MainActor in go(search.linkSuggestion(for: text)) }
            }
            .labelStyle(.titleAndIcon)
            if let e = search.error ?? resolveError {
                Text(e).font(.footnote).foregroundStyle(.red)
            }
            if resolving { ProgressView("取得座標中…") }
            ForEach(search.suggestions) { s in
                Button {
                    go(s)
                } label: {
                    VStack(alignment: .leading) {
                        Text(s.title).foregroundStyle(.primary)
                        if !s.subtitle.isEmpty { Text(s.subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .disabled(resolving)
            }
            if search.query.isEmpty {
                ForEach(Array(quickPlaces.recents.enumerated()), id: \.offset) { _, d in
                    Button { start(d) } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(d.name).foregroundStyle(.primary)
                                if let a = d.address, !a.isEmpty {
                                    Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        } icon: {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
                        }
                    }
                    .disabled(resolving)
                }
            }
        } header: {
            Text("目的地")
        } footer: {
            Text("上方三個按鈕是常用地點（到設定修改地址），下方是最近三筆搜尋。搜尋來源：\(search.effectiveProvider.title)；也可以在 Google 地圖 App 按「分享」→「複製」，再按「貼上」。")
        }
    }

    private func go(_ s: Suggestion) {
        resolving = true
        resolveError = nil
        Task { @MainActor in
            defer { resolving = false }
            do {
                let dest = try await search.resolve(s) { msg in Task { @MainActor in hud.note(msg) } }
                quickPlaces.addRecent(dest)
                search.query = ""
                start(dest)
            } catch {
                resolveError = error.localizedDescription
                hud.note("解析目的地失敗：\(error)")
            }
        }
    }

    private func go(_ place: QuickPlace) {
        resolving = true
        resolveError = nil
        Task { @MainActor in
            defer { resolving = false }
            do {
                start(try await quickPlaces.resolve(place, google: search.googleClient, near: search.here))
            } catch {
                resolveError = error.localizedDescription
                hud.note("解析常用地點失敗：\(error)")
            }
        }
    }

    /// Sends a destination whose coordinates are already known.
    private func start(_ dest: Destination) {
        resolveError = nil
        hud.note("目的地：\(dest.name) \(dest.address ?? "") (\(dest.latitude), \(dest.longitude))")
        guard hud.isConnected else {
            resolveError = "已取得「\(dest.name)」的座標，但 HUD 尚未連線。"
            return
        }
        hud.navigate(to: dest)
    }
}

enum TurnText {
    static func text(_ t: NavigationTurn?) -> String {
        switch t {
        case .left: return "左轉"
        case .right: return "右轉"
        case .easyLeft, .keepLeft: return "靠左"
        case .easyRight, .keepRight: return "靠右"
        case .sharpLeft: return "向左急轉"
        case .sharpRight: return "向右急轉"
        case .straight, .followRoute: return "直行"
        case .uturnLeft, .uturnRight: return "迴轉"
        case .exitLeft: return "左側出口"
        case .exitRight: return "右側出口"
        case .mergeLeft: return "向左匯入"
        case .mergeRight: return "向右匯入"
        case .motorway: return "上高速公路"
        case .exitRoundabout: return "離開圓環"
        case .roundaboutN, .roundaboutNE, .roundaboutE, .roundaboutSE,
             .roundaboutS, .roundaboutSW, .roundaboutW, .roundaboutNW: return "進入圓環"
        case .ferry: return "搭渡輪"
        case .end: return "抵達目的地"
        case .start: return "出發"
        default: return ""
        }
    }

    static func symbol(_ t: NavigationTurn?) -> String {
        switch t {
        case .left, .sharpLeft: return "arrow.turn.up.left"
        case .right, .sharpRight: return "arrow.turn.up.right"
        case .easyLeft, .keepLeft, .exitLeft, .mergeLeft: return "arrow.up.left"
        case .easyRight, .keepRight, .exitRight, .mergeRight: return "arrow.up.right"
        case .uturnLeft: return "arrow.uturn.down"
        case .uturnRight: return "arrow.uturn.down"
        case .end: return "flag.checkered"
        case .roundaboutN, .roundaboutNE, .roundaboutE, .roundaboutSE,
             .roundaboutS, .roundaboutSW, .roundaboutW, .roundaboutNW, .exitRoundabout: return "arrow.triangle.turn.up.right.circle"
        default: return "arrow.up"
        }
    }

    static func state(_ s: NavigationSessionState) -> String {
        switch s {
        case .started: return "導航中"
        case .stopped: return "已停止"
        case .paused: return "暫停"
        case .arrived: return "已抵達"
        case .rerouted: return "重新規劃路線"
        case .engineReady: return "導航引擎就緒"
        case .engineNotReady: return "導航引擎未就緒（地圖載入中？）"
        case .locationServicesNotReady: return "HUD 尚未定位"
        case .error: return "錯誤"
        }
    }
}
