import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var search: PlaceSearch
    @EnvironmentObject private var speedCams: SpeedCamMonitor
    @State private var showImporter = false
    @Environment(\.dismiss) private var dismiss
    @State private var keyDraft = ""
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        NavigationStack {
            Form {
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
            Text("用 iPhone 的 GPS 判斷前方、同方向的固定式測速照相，提醒一次；接近時仍超速會再提醒一次。" +
                 "單向取締的點只在該方向提醒。行車中 App 在背景持續定位，狀態列會出現藍色定位圖示。")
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
            Button(speedCams.busy ? "下載中…" : "從網址更新") { Task { await speedCams.downloadFromURL() } }
                .disabled(speedCams.busy || speedCams.sourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
            if let m = speedCams.importMessage { Text(m).font(.footnote) }
        } header: {
            Text("測速照相資料")
        } footer: {
            Text("資料來源：警政署「測速執法設置點」（政府資料開放平臺 data.gov.tw 資料集 7320）。" +
                 "在 iPhone 用 Safari 開啟該頁，下載 CSV 或 JSON 存到「檔案」後按上方匯入；" +
                 "或把下載連結貼到網址欄，之後按「從網址更新」即可取得最新資料。" +
                 "也接受各縣市與國道的測速點資料（需含經緯度欄位）。")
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
