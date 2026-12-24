import CoreLocation
import NavdyWire
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    static var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v)（\(b)）"
    }

    @EnvironmentObject private var hud: HUDController
    @EnvironmentObject private var search: PlaceSearch
    @EnvironmentObject private var quickPlaces: QuickPlaces
    @EnvironmentObject private var hudPrefs: HUDPreferences
    @EnvironmentObject private var walkAway: WalkAwayMonitor
    @EnvironmentObject private var speedCams: SpeedCamMonitor
    @State private var showImporter = false
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
                Section("HUD 連線") {
                    Button("配對 HUD（第一次使用）") { hud.pair() }
                    Button("重新掃描") { hud.rescan() }
                    Toggle("抵達目的地後自動結束導航", isOn: Binding(get: { hud.autoStopOnArrival },
                                                         set: { hud.autoStopOnArrival = $0 }))
                    Button("同步 HUD 時間") { hud.syncClock() }.disabled(!hud.isConnected)
                    if hud.isConnected {
                        LabeledContent("OBD", value: hud.obdStatus.map { $0.isConnected ? "已連線" : "未連線" } ?? "—")
                        if let vin = hud.obdStatus?.vin, !vin.isEmpty { LabeledContent("車身號碼 VIN", value: vin) }
                    }
                }

                Section {
                    Toggle("下車步行時讓 HUD 關機", isOn: $walkAway.enabled)
                        .disabled(!walkAway.available)
                    if walkAway.enabled && hud.isConnected {
                        LabeledContent("目前偵測", value: walkAway.lastActivity)
                    }
                    Button("讓 HUD 立即關機", role: .destructive) { walkAway.shutdownNow() }
                        .disabled(!hud.isConnected)
                } header: {
                    Text("HUD 電源")
                } footer: {
                    Text("HUD 熄火後會自己出現關機倒數再關機。下車步行通知只在 HUD 沒連 OBD 時有作用（HUD 連著 OBD 時以 OBD 判斷熄火為準）。第一次使用 iOS 會詢問「動作與健身」權限，請允許。")
                }

                Section {
                    Picker("HUD 語言", selection: $hudPrefs.language) {
                        ForEach(HUDPreferences.Language.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("單位", selection: $hudPrefs.metric) {
                        Text("公制（公里）").tag(true)
                        Text("英制（英里）").tag(false)
                    }
                    Toggle("發動車子時自動開機", isOn: $hudPrefs.autoOn)
                    Toggle("精簡顯示", isOn: $hudPrefs.compactDisplay)
                    Picker("儀表板中央", selection: $hudPrefs.tachometer) {
                        Text("時速表").tag(false)
                        Text("轉速表").tag(true)
                    }
                    Toggle("手勢控制（在 HUD 前揮手）", isOn: $hudPrefs.useGestures)
                    Toggle("旋鈕低靈敏度", isOn: $hudPrefs.lowDialSensitivity)
                } header: {
                    Text("HUD 顯示")
                } footer: {
                    Text("連上 HUD 時自動同步，連線中修改會立刻送到 HUD。")
                }

                Section {
                    Picker("路線", selection: $hudPrefs.shortestRoute) {
                        Text("最快").tag(false)
                        Text("最短").tag(true)
                    }
                    Picker("依路況重新規劃", selection: $hudPrefs.reroute) {
                        Text("自動").tag(NavigationPreferences.RerouteForTraffic.automatic)
                        Text("先詢問").tag(NavigationPreferences.RerouteForTraffic.confirm)
                        Text("不要").tag(NavigationPreferences.RerouteForTraffic.never)
                    }
                    Toggle("語音逐向導航", isOn: $hudPrefs.spokenTurnByTurn)
                    Toggle("超速語音提醒", isOn: $hudPrefs.spokenSpeedLimitWarnings)
                    Toggle("HUD 內建測速照相語音", isOn: $hudPrefs.spokenCameraWarnings)
                    Toggle("走高速公路", isOn: $hudPrefs.allowHighways)
                    Toggle("走收費道路", isOn: $hudPrefs.allowTollRoads)
                    Toggle("走隧道", isOn: $hudPrefs.allowTunnels)
                    Toggle("搭渡輪", isOn: $hudPrefs.allowFerries)
                    Toggle("走未鋪面道路", isOn: $hudPrefs.allowUnpavedRoads)
                } header: {
                    Text("HUD 導航")
                } footer: {
                    Text("「HUD 內建測速照相語音」用的是 HUD 地圖裡的舊資料，預設關閉；App 的測速照相提醒用的是警政署最新資料。")
                }

                Section {
                    ForEach($quickPlaces.places) { $place in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("名稱", text: $place.name).font(.headline)
                            TextField("地址", text: $place.address, axis: .vertical)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    Button("恢復預設地點") { quickPlaces.resetPlaces() }
                    if !quickPlaces.recents.isEmpty {
                        Button("清除最近搜尋（\(quickPlaces.recents.count) 筆）", role: .destructive) {
                            quickPlaces.clearRecents()
                        }
                    }
                } header: {
                    Text("常用地點")
                } footer: {
                    Text("主畫面「目的地」上方的三個按鈕，也會同步到 HUD 的「最愛」選單，可以直接用 HUD 選。最近三筆搜尋會出現在 HUD 的建議目的地。改了地址後會重新查座標。")
                }

                VoiceSection(speaker: hud.speaker)

                Section {
                    NavigationLink("通訊紀錄（\(hud.logLines.count)）") { LogView().environmentObject(hud) }
                    Button("複製全部紀錄") { UIPasteboard.general.string = hud.logLines.joined(separator: "\n") }
                    Button("取得 HUD 系統紀錄") { hud.requestHudLogs() }
                        .disabled(!hud.isConnected)
                    if let status = hud.hudLogStatus {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let file = hud.hudLogFile {
                        ShareLink(item: file) { Label("分享 HUD 系統紀錄", systemImage: "square.and.arrow.up") }
                    }
                } header: {
                    Text("紀錄")
                } footer: {
                    Text("「取得 HUD 系統紀錄」會請 HUD 打包它自己的系統紀錄和目前畫面截圖傳到手機，用來查 HUD 端的問題。")
                }

                Section {
                    Picker("搜尋來源", selection: $search.provider) {
                        ForEach(SearchProvider.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("HUD 上顯示的地圖與路線由 HUD 內建的 HERE 離線地圖計算，這裡只決定手機用哪家搜尋目的地。" +
                         "從 Google 地圖 App 分享的連結，兩種來源都能用。")
                }

                Section {
                    SecureField("貼上 API 金鑰（AIza…）", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("儲存金鑰") {
                        search.apiKey = keyDraft
                        testResult = nil
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces) == search.apiKey)
                    if !search.apiKey.isEmpty {
                        Button(testing ? "測試中…" : "測試金鑰") { Task { await test() } }
                            .disabled(testing)
                        Button("刪除金鑰", role: .destructive) {
                            search.apiKey = ""
                            keyDraft = ""
                            testResult = nil
                        }
                    }
                    if let testResult { Text(testResult).font(.footnote) }
                } header: {
                    Text("Google Places API 金鑰")
                } footer: {
                    Text(search.apiKey.isEmpty
                         ? "未設定金鑰時，搜尋會使用 Apple 地圖。申請步驟見 README。"
                         : "金鑰存在這支手機的鑰匙圈中，不會上傳到其他地方。")
                }

                speedCamSection

                Section {
                    LabeledContent("Bundle ID", value: search.bundleId)
                    Button("複製 Bundle ID") { UIPasteboard.general.string = search.bundleId }
                } header: {
                    Text("金鑰限制用")
                } footer: {
                    Text("在 Google Cloud 把金鑰限制為「iOS 應用程式」時，要填這個 Bundle ID。" +
                         "用 Sideloadly 安裝時 Bundle ID 可能被改過，請以這裡顯示的為準。")
                }
                Section("關於") {
                    LabeledContent("版本", value: Self.appVersion)
                    if let info = hud.hudInfo {
                        LabeledContent("HUD 韌體", value: info.clientVersion)
                    }
                }
            }
            .navigationTitle("設定")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onAppear { keyDraft = search.apiKey }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.commaSeparatedText, .json, .plainText, .data]) { result in
                if case .success(let url) = result { speedCams.importFile(url) }
            }
        }
    }

    // MARK: Speed cameras

    @ViewBuilder private var speedCamSection: some View {
        Section {
            Toggle("固定桿測速照相提醒", isOn: $speedCams.enabled)
            Toggle("在 HUD 顯示", isOn: $speedCams.hudEnabled)
            Toggle("手機語音提示", isOn: $speedCams.voiceEnabled)
            Picker("HUD 提醒方式", selection: $speedCams.switchToDashboard) {
                Text("通知卡片（可揮手關閉）").tag(false)
                Text("切到時速表").tag(true)
            }
            Toggle("未連接 HUD 時也提醒", isOn: $speedCams.alertsWithoutHUD)
            Picker("提醒距離", selection: $speedCams.warnDistance) {
                Text("依車速自動").tag(0)
                Text("300 公尺").tag(300)
                Text("500 公尺").tag(500)
                Text("800 公尺").tag(800)
                Text("1 公里").tag(1000)
            }
            Button("測試提醒") { speedCams.test() }
            if speedCams.authorization == .denied || speedCams.authorization == .restricted {
                Text("定位權限被關閉：請到 iPhone 設定 → 隱私權與安全性 → 定位服務 → Navdy HUD 開啟。")
                    .font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("測速照相提醒")
        } footer: {
            Text("通知卡片：地圖留在畫面上，在 HUD 前向右揮手即可關閉，約 25 秒後也會自動消失。" +
                 "切到時速表：通過後由 App 切回地圖，HUD 的時速表畫面不支援揮手。\n" +
                 "用 iPhone 的 GPS 判斷前方、同方向的固定式測速照相，提醒一次；接近時仍超速會再提醒一次。" +
                 "單向取締的點只在該方向提醒。連著 HUD 時 App 在背景持續定位（狀態列藍色定位圖示），HUD 斷線（熄火）就停止定位以省電，除非開啟「未連接 HUD 時也提醒」。")
        }

        Section {
            LabeledContent("目前資料", value: speedCams.cameraCount == 0 ? "尚未載入" : "\(speedCams.cameraCount) 處")
            if let d = speedCams.dataDate {
                LabeledContent("更新時間", value: d.formatted(date: .abbreviated, time: .shortened))
            }
            if let s = speedCams.dataSource { LabeledContent("來源", value: s) }
            Button("從「檔案」匯入 CSV / JSON") { showImporter = true }
            TextField("資料網址（CSV 或 JSON）", text: $speedCams.sourceURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button(speedCams.busy ? "下載中…" : "立即更新") { Task { await speedCams.downloadFromURL() } }
                .disabled(speedCams.busy || speedCams.sourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
            if let m = speedCams.importMessage { Text(m).font(.footnote) }
        } header: {
            Text("測速照相資料")
        } footer: {
            Text("資料來源：警政署「測速執法設置點」（政府資料開放平臺 data.gov.tw 資料集 7320）。" +
                 "App 已內建一份資料，開啟時若超過 7 天未更新會自動從上方網址下載最新版。" +
                 "也可以匯入各縣市與國道的測速點 CSV / JSON（需含經緯度欄位）。")
        }
    }

    private func test() async {
        guard let client = search.googleClient else { return }
        testing = true
        defer { testing = false }
        do {
            let r = try await client.autocomplete("台北車站", sessionToken: UUID().uuidString, near: search.here)
            testResult = r.isEmpty ? "金鑰可用，但沒有搜尋結果。" : "✅ 金鑰可用：\(r[0].mainText)"
        } catch {
            testResult = "❌ " + GooglePlacesClient.describe(error)
        }
    }
}

/// HUD communication log, newest first.
struct LogView: View {
    @EnvironmentObject private var hud: HUDController

    var body: some View {
        List {
            ForEach(Array(hud.logLines.suffix(300).enumerated().reversed()), id: \.offset) { item in
                Text(item.element).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
            }
        }
        .navigationTitle("通訊紀錄")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("複製") { UIPasteboard.general.string = hud.logLines.joined(separator: "\n") }
            }
        }
    }
}

/// The HUD's spoken prompts (HUDSpeaker is its own ObservableObject, so it gets its own view to refresh).
private struct VoiceSection: View {
    @ObservedObject var speaker: HUDSpeaker
    var body: some View {
        Section {
            Toggle("HUD 語音導航", isOn: $speaker.enabled)
            Toggle("HUD 測速／超速語音", isOn: $speaker.speakWarnings)
            Button("測試語音") { speaker.test() }
        } header: {
            Text("語音")
        } footer: {
            Text("HUD 沒有喇叭，轉彎、改道等語音由手機念出（可透過車上藍牙播放）。")
        }
    }
}
