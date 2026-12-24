# Navdy HUD — 社群版 iOS App（實驗性）

讓 iPhone（iOS 17 以上，含 iOS 27）重新可以把目的地送到 Navdy HUD 開始導航。
不需要 Mac：專案在 GitHub 的雲端 Mac 上編譯，再從 Windows 用 Sideloadly 安裝到 iPhone。

> 目前狀態：**協定層已用 Google protobuf 產生的標準位元組驗證**；與實機 HUD 的連線尚未測試。
> 第一次使用請照「第一次實機測試」做，並把 App 內的通訊紀錄回報回來。

## 運作方式

```
iPhone App ──藍牙 iAP2 (MFi)──▶ HUD
  └ EA 協定 com.navdy.hud.api.v1：5-byte 訊框 + NavdyEvent protobuf
```

這些都是從 HUD 韌體原始碼（alelec/navdy-display-Hud-java）讀出來的，不是猜的：

| 項目 | 來源 |
|---|---|
| EA 協定字串 `com.navdy.hud.api.v1` / `com.navdy.hud.proxy.v1` | `com/navdy/hud/mfi/iAPProcessor.java` |
| HUD 開啟 api.v1 後走跟 Android 相同的 protobuf 連線 | `com/navdy/hud/device/connection/iAP2Link.java` (`onSessionStart`) |
| 訊框：`Frame{fixed32 size}` 固定 5 bytes | `NavdyEventReader.java` / `NavdyEventWriter.java` |
| 訊息內容 `NavdyEvent.type` + 欄位號 = type + 100 | `Ext_NavdyEvent.java`（140 種全部對上） |
| 連線後互送 DeviceInfo、60 秒沒訊息會斷線 | `ConnectionService.java` |
| `autoNavigate=true` 時 HUD 算完路線自動開始導航 | `HereRouteManager.java` |

導航本身（路線計算、轉彎提示、HUD 上的地圖畫面）是 HUD 用內建 GPS 與離線 HERE 地圖做的，這部分換不成 Google 地圖——
HUD 韌體只內建 HERE 引擎，Google 也沒有能放進 HUD 的離線地圖。原廠和社群版 Android App 也是同樣分工：手機只負責「找目的地」。

App 找目的地的方式（可在右上角齒輪切換）：

| 方式 | 需要 API 金鑰 | 說明 |
|---|---|---|
| **Google 地圖搜尋** | 要（自己申請，見第三節） | Google Places API (New)，台灣店家、地標資料最完整 |
| **貼上 Google 地圖分享連結** | 不用 | 在 Google 地圖 App 找到地點 → 分享 → 複製 → 回 App 按「貼上」 |
| Apple 地圖搜尋 | 不用 | 沒設定金鑰時自動使用 |

## 目錄

| 路徑 | 內容 |
|---|---|
| `NavdyHUD/` | App（SwiftUI）：`HUD/HUDLink.swift` 藍牙連線、`HUD/HUDController.swift` 握手與訊息、`Search/` 目的地搜尋、`SpeedCam/` 測速照相提醒 |
| `Packages/NavdyWire/` | `NavdyWire` 協定層、`NavdyPlaces` Google 連結解析與 Places API 格式、`NavdySpeedCams` 測速點解析與提醒邏輯（純 Foundation，可在 Linux 跑測試） |
| `Proto/navdy.proto` | 完整協定（204 個型別），由韌體自動還原 |
| `Tools/wire2proto.py` | 從韌體的 Wire 類別重新產生 `navdy.proto` |
| `Tools/gen_vectors.py` | 用官方 protobuf 產生測試向量 |
| `project.yml` | XcodeGen 專案設定（雲端自動產生 .xcodeproj） |
| `.github/workflows/build.yml` | 雲端建置，產出未簽章的 `.ipa` |

## 一、在 GitHub 雲端編譯

1. 註冊／登入 GitHub，建立新的 repository（建議 **Public**：公開 repo 使用標準 runner 不計費；Private 的每月免費分鐘數在 macOS 上以 10 倍計，大約只夠二、三十次建置）。
2. 把這個專案推送到 repo（已推送可略過）。
3. 到 repo 的 **Actions** 分頁，等「Build unsigned IPA」跑完（約 5–10 分鐘）。
4. 點進該次執行，下載 **NavdyHUD-unsigned-ipa**，解壓縮得到 `NavdyHUD-unsigned.ipa`。

建置失敗時，下載 **build-log** 把錯誤訊息貼回來即可。

## 二、從 Windows 安裝到 iPhone

1. 在 Windows 安裝 **Apple 官網版**的 iTunes 與 iCloud（不是 Microsoft Store 版），以及 Sideloadly。
2. iPhone 用 USB 接電腦，信任這台電腦。
3. Sideloadly：拖入 `.ipa`，填入你的 Apple ID，按 Start。
4. iPhone：設定 → 隱私權與安全性 → **開發者模式** 打開（會重新開機）；
   設定 → 一般 → VPN 與裝置管理 → 信任你的 Apple ID。
5. 免費 Apple ID 簽的 App **7 天後失效**，需再用 Sideloadly 重簽（資料保留）；付費開發者帳號為一年。

## 三、Google 地圖搜尋的 API 金鑰（選用）

只想用「貼上分享連結」或 Apple 地圖，可以跳過這節。

1. 到 [Google Cloud Console](https://console.cloud.google.com/) 建立一個專案。
2. 綁定**計費帳戶**（Google 規定要信用卡；個人使用量遠低於免費額度，正常不會扣款）。
3. 「API 和服務」→「程式庫」→ 搜尋並啟用 **Places API (New)**（不是舊版「Places API」）。
4. 「API 和服務」→「憑證」→「建立憑證」→「API 金鑰」，再編輯這把金鑰：
   - **API 限制**：只允許 Places API (New)。
   - **應用程式限制**：選「iOS 應用程式」，Bundle ID 填 App 設定頁顯示的值（先裝好 App 再填；Sideloadly 可能改過 Bundle ID）。
5. 防盜刷（建議）：在 Places API (New) 的「配額與系統限制」把請求上限調低（例如每分鐘 60 次），並在「帳單」設預算快訊（例如 US$1）。
6. App 右上角齒輪 → 貼上金鑰 → 儲存 → **測試金鑰** 出現 ✅ 即可。金鑰存在 iPhone 鑰匙圈。

費用（Google Maps Platform 價目表，每月免費額度）：

| 項目 | 每月免費 | App 何時用到 |
|---|---|---|
| Autocomplete 請求 | 10,000 次 | 打字搜尋（有 0.3 秒防抖）；選了結果的那次搜尋整段免費 |
| Place Details Essentials | 10,000 次 | 選定地點時取座標與地址，一次 |

App 只向 Google 要座標與地址兩個欄位（Essentials 等級），刻意不要店名欄位（那會變成較貴的 Pro 等級），店名直接用搜尋建議的文字。

## 四、第一次實機測試

1. 車上發動、HUD 開機。若之前配對過其他手機而連不上，先把 iPhone 藍牙裡舊的 Navdy 項目「忘記此裝置」，必要時也清除 HUD 端的配對紀錄。
2. iPhone 打開藍牙，開 App → **配對 HUD（第一次使用）**，在 iOS 跳出的清單選 Navdy。
3. 狀態變成綠色勾勾並顯示 HUD 韌體版本 = 握手成功。
4. 停車狀態下搜尋目的地（或貼上 Google 地圖分享連結），點選結果 → HUD 應開始計算路線並導航。
5. 不論成功與否，展開「通訊紀錄」→ **複製全部紀錄**，貼回來分析。

常見狀況：

- 一直「尋找 HUD 中」：紀錄裡會列出 iPhone 看到的配件與協定字串；沒有 `com.navdy.hud.api.v1` 表示 iAP2 配對沒成功。
- 「無法開啟 EASession」：Info.plist 協定宣告有問題（Sideloadly 不會改它，通常是建置設定）。
- 路線失敗 `NOT_READY`／引擎未就緒：HUD 地圖還在載入或沒有離線地圖，等一下再試。
- Google 搜尋出錯：畫面會直接說明原因（金鑰無效、未啟用 Places API (New)、未綁計費、Bundle ID 限制不符）。
- 貼上連結後位置不準：連結若只有地名沒有座標，會再搜尋一次地名；紀錄裡有「短網址展開」的結果，可以貼回來檢查。


## 五、固定桿測速照相提醒（v0.2）

提醒方式可選「通知卡片」（預設，在 HUD 前向右揮手可關閉）或「切到時速表」（通過後 App 自動切回地圖，不支援揮手）。

用 iPhone 的 GPS 判斷前方的固定式測速照相，在 HUD 跳出提醒卡片（標題「測速照相 限速 60」、副標「前方 500 公尺」、內容是設置地點），也可以用手機語音唸出來（會經由車上藍牙音響）。

**資料**

App 內建一份警政署「測速執法設置點」資料（`NavdyHUD/Resources/speedcams_npa.csv`，2026-12 下載，1,908 處有座標），裝好就能用。
開啟 App 時若資料超過 7 天，會自動從內政部開放資料平臺下載最新版（設定頁可按「立即更新」，或改網址／匯入其他縣市、國道的 CSV/JSON）。
第一次使用請允許定位權限（「使用 App 期間」即可），再按設定頁的「測試提醒」確認 HUD 卡片與語音。

**提醒規則**

| 規則 | 說明 |
|---|---|
| 提醒距離 | 預設依車速：每 km/h 10 公尺，介於 300 公尺～1 公里（50 km/h 約 500 公尺、100 km/h 約 1 公里）；設定裡可改固定距離 |
| 只提醒前方 | 測速點要在行進方向 ±40° 內，車速低於 15 km/h（停車、塞車）不提醒 |
| 單向取締 | 資料的「拍攝方向」若是單向（如「北向南」「南下」「西南向東北」），只在該方向提醒，對向車道不會誤報；雙向、「東西向」、「往大溪方向」這類無法判斷的一律提醒（現有資料約 1,200 處單向、700 處雙向） |
| 次數 | 每個測速點每次經過提醒一次；接近到 200 公尺內仍高於速限，會再提醒「超速！」一次。離開 1.5 公里後重新啟用 |

行車時 App 在背景持續定位（狀態列會出現藍色定位圖示），比較耗電，建議接車充。HUD 沒連線時仍會有手機語音提醒。

協定上用的是 HUD 韌體原本就支援的「通用 Glance 通知」（`GlanceEvent`、`GLANCE_TYPE_GENERIC`，見 `com/navdy/hud/app/framework/glance/GlanceHandler.java`），不需要改 HUD 韌體。

> 測速點資料以警政署公告為準，可能有新增、移除或座標誤差；提醒只是輔助，請依路旁標誌行駛。
## 六、HUD 定位（v0.2.2–0.2.3）

HUD 剛開機時自己的 GPS 還沒定位，這時送出路線會被拒絕（`status=3 No current position`）。現在 App 會：

- 在 HUD 還沒定位時，把 iPhone 的 GPS 位置每秒傳給 HUD（`LocationPkg.Coordinate`，訊息類型 1）。韌體 `GpsManager.feedLocation` 在自己沒有定位時會把定位來源切到手機、暫停 u-blox 回報，之後用 `TransmitLocation`（類型 52）通知手機開始／停止，所以一旦開始傳就持續傳，直到 HUD 說停（v0.2.3 修正：v0.2.2 會在看到 `TripUpdate` 時就停，可能讓 HUD 在兩個來源間來回切換）。
- 路線請求遇到「尚未定位」會每 5 秒自動重試，最多約 1 分鐘；HUD 一定位就立刻重送。
- 回覆 HUD 的 `TripUpdate`（`TripUpdateAck`），連線時 HUD 詢問的選用資料只在紀錄出現一次。
- 「停止導航」會清掉 App 的導航卡片並顯示結果（HUD 沒有進行中的導航時也會告訴你）。

主畫面「連線」區塊會顯示 HUD 定位狀態：HUD GPS 已定位／使用手機 GPS／等待定位。

## 七、常用地點與最近搜尋（v0.2.4）

- 主畫面「目的地」上方有三個一鍵按鈕：**台中**（台中市大容東街88號）、**竹北**（新竹縣竹北市十興里莊敬六街29號）、**公司**（新竹縣湖口鄉光復北路39號）。名稱與地址可在「設定 → 常用地點」修改；第一次按下時查座標（有 Google 金鑰用 Google，否則用 Apple）並記住，改地址後重查。
- 搜尋框下方列出最近三筆在 App 裡搜尋過的目的地，點一下直接導航（已有座標，不用再查）。
- 「配對 HUD」「重新掃描」與通訊紀錄移到設定頁。

## 八、時間同步、抵達自動結束、HUD 設定與最愛（v0.2.5–0.3.0）

- **時間**：連上 HUD 後送出 `DateTimeConfiguration`（手機時間、時區 id 如 Asia/Taipei、12/24 小時制），之後每小時與 iOS 時間／時區改變時再送。HUD 沒有網路校時，不送的話右上角時間會錯。
- **抵達自動結束**：HUD 回報 `ARRIVED` 後 5 秒自動送出停止導航（設定 → HUD 連線，可關閉）。
- **HUD 設定**（原 Navdy App 的功能）：語言、公制／英制、自動開機、精簡顯示、最快／最短路線、依路況重新規劃、語音逐向導航、超速提醒、HUD 內建測速語音、避開高速公路／收費道路／隧道／渡輪／未鋪面道路。HUD 連線時用 `DriverProfilePreferencesRequest` / `NavigationPreferencesRequest` 帶序號詢問，App 依序號回 `VERSION_IS_CURRENT` 或新設定；連線中修改會立刻推送。
- **HUD 最愛／建議目的地**：常用地點（台中／竹北／公司）回應 `FavoriteDestinationsRequest`，最近三筆搜尋回應 `RecommendedDestinationsRequest`，可以直接在 HUD 上用旋鈕選目的地。

## 九、遙控旋鈕（v0.3.1）

主畫面「連線」區的「遙控旋鈕」：手機變成 Navdy Dial。
- 轉動外圈（每 24° 一格，有震動回饋）＝旋鈕左／右轉；點中間＝按下；按住 0.6 秒＝長按；另有雙擊（地圖↔儀表）、四擊（亮度）按鈕。
- 送出 `InputPkg.DialSimulationEvent`（類型 60），HUD 韌體 `DialSimulatorMessagesHandler` 轉成與實體旋鈕相同的按鍵；3098 起手機遙控也能略過旋鈕配對畫面。
- 快捷鍵用 `UiPkg.ShowScreen`（類型 15）直接切到主選單、返回、地圖、儀表板、最愛地點、建議地點、音樂、亮度、HUD 設定、旋鈕配對。

## 十、熄火後自動關機（v0.3.2）

HUD 平常靠 OBD（轉速、電壓）判斷熄火後自己關機，有些車判斷不出來，HUD 就一直開著耗電。原本的 Navdy App 另有一招：手機偵測到「開車後下車步行」就送 `HudcontrolPkg.AccelerateShutdown`（類型 129，原因 WALKING）叫 HUD 提早關機。

App 用 Core Motion 的活動偵測做同樣的事：開車（automotive）後 20 分鐘內出現信心度中以上的步行，就通知 HUD 關機，每趟只送一次。設定 → HUD 電源可關閉，另有「讓 HUD 立即關機」按鈕。

## 尚未實作／已知限制

- **`com.navdy.hud.proxy.v1` 網路代理**：HUD 透過手機上網（即時路況、線上搜尋）的功能還沒做。
- 原廠 App 的通知、音樂、行事曆、聯絡人同步都沒做；HUD 韌體自己透過 iAP2 處理的部分可能可用，未驗證。
- 只能側載安裝，無法上架 App Store（需要原廠向 Apple 登記的 MFi 授權，Navdy 已不存在）。

請勿在行駛中操作手機，目的地請在停車時設定。

## 授權

協定定義衍生自 alelec/navdy 社群專案的反編譯原始碼，僅供 Navdy 車主自用與互通性用途。
