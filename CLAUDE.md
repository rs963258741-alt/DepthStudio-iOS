# Depth Studio iOS — 開發與發佈流程（給 Claude 的工作守則）

使用者只會描述「想要的功能／修正」。從改程式到 iPhone 可安裝的 IPA，其餘步驟都由 Claude 完成：

```
改程式 → 本機測試 → commit/push 到工作分支 → GitHub Actions（macOS）編譯
       → 失敗：讀 log、修正、再 push（重複到成功）
       → 成功：自動建立 GitHub Release（DepthStudio.ipa + altstore-source.json）
       → 回報 Release 連結；使用者在 AltStore 按「更新」
```

## 專案結構重點

- 原生 SwiftUI App，Xcode 專案由 **XcodeGen** 依 `project.yml` 產生（repo 內沒有 `.xcodeproj`）。
- 啟動流程：`DepthStudioRootView`（`ContentView.swift`）→ 啟動動畫 → `ModeSelectionView` 選模式 → 深度潛水 `ContentView` 或泳池平潛 `PoolModeView`。兩種模式各自獨立的介面。
- 泳池平潛（V1 基礎模式）：`PoolTimeline.swift`（泳池長度、時間節點、距離插值、分段平均速率、趟次）、`PoolHUDSettings.swift`（HUD 欄位，1.7 起 9 個）、`PoolHUDOverlay.swift`（預覽 HUD 與距離／速率雙曲線）、`PoolVideoHUDLayer.swift`（輸出用 HUD layer）、`PoolModeView.swift`（畫面）。輸出共用 `DiveVideoExporter.exportVideo`（依來源畫質、音訊、MP4 驗證）。
- 泳池平潛下一階段（尚未實作）：AI 人體與背景追蹤、浮動速率、任意時間點距離校正（V1.1／V1.2），踢動頻率與滑行效率（V2.0）。
- 共用元件（`StudioShared.swift`）：`OutputAspect`（原始／1:1／4:5／9:16／16:9）、`ExportSizing`（輸出依來源畫質：像素量等於來源、上限 3840×2160 的像素量；4K 來源 9:16 = 2160×3840，1080P 來源 9:16 = 1080×1920）、`HUDSnapping`（拖曳時先吸附畫面正中央，再吸附其他欄位）、`HUDMetrics`（HUD 尺寸以畫面短邊為基準，預覽與輸出共用）、`PlaybackController`（@Observable，只有讀取時間的子 View 會在播放時重繪）、`PlayerLayerView`（aspect-fill，與輸出的置中裁切相同）、浮動「預覽影像」、`ExportProgressClock`（剩餘時間）、`HUDLayoutPresetStore`／`HUDPresetSettings`（「將目前排版設為預設1／2」與「預設1／預設2」；預設1 的 key 沿用 1.2 的「設為預設」，「恢復預設位置」只還原預設1 的位置與大小旋轉）。
- 樣式（`HUDStyle.swift`）：`HUDItemStyle`（每個欄位的字體顏色、陰影、對比，存在設定的 `styles`；舊版設定用 `decodeIfPresent` 讀，缺欄位不會被重設）、`HUDTextLook`（每種文字的字型、顏色、光暈；預覽 `HUDTextView` 與輸出 `HUDLayerFactory.textItem` 共用）、`HUDIdentityView`、`HUDStyleEditor`、`HUDPresetButtons`。所有尺寸都以 `HUDMetrics.unit／point` 計算（最小值也是），所以浮動預覽（即時播放器）與舞台、輸出等比例一致。
- 輸出 HUD 一律用 `HUDLayerFactory.swift` 建 layer：`contentsScale = 1`、文字垂直置中、線寬與虛線用 `HUDMetrics.point`。圖表幾何用 `DepthProfileGeometry`／`PoolProfileGeometry`，預覽與輸出共用，修改時兩邊一起看。
- 深度／距離單位（1.4 起）：「M」是即時深度數值（`depthValue`）與累積距離數值（`distanceValue`）的一部分，固定在數值右下角（同一基線），不能單獨移動；沒有 `depthUnit`／`distanceUnit` 欄位了（舊設定由 `mergingDefaults` 移除）。text spec 的 `unit`；預覽 `HUDTextView(unitLabel:)`、輸出 `HUDLayerFactory.textItem(unitLabel:)` 都用兩個文字層畫同一行「數值 單位」（`HUDValueUnitLine`，各自只顯示一部分），各自保留顏色與光暈。隨時間變的這種文字用 `HUDLayerTracks.format`／`show`。
- 垂直深度指示計（`DepthGauge.swift`，欄位 `depthGauge`）：`DepthGaugeGeometry`（170×400 設計單位，以畫面短邊 0.56 倍為高；刻度依最大深度選 10／20／30…／100（每 10 m）…）預覽 `DepthGaugeView` 與輸出 `DepthGaugeLayerBuilder` 共用。青色標記＝目前深度（輸出時為會移動且數字會變的 sprite，只在潛水期間出現），白色標記＝最大深度。字型 DIN Condensed Bold。
- 泳池時間輸入：`PoolFormat.parseTime(_:videoDuration:)`；超過影片長度的時間會被拒絕並提示（之前使用者輸入 `00:12:30` 被當成 12 分 30 秒，出發時間在影片結束之後，HUD 整段停在 0.0 m／00:00）；三段式時間若以時:分:秒會超過影片，則當成 分:秒:小數。摘要卡在出發／出水時間超出影片時顯示警告（`timeline.warning`）。輸入時間的 alert 用 `presenting:` 把節點傳給按鈕。
- 時間同步 Smart Sync（1.5 起，深度潛水）：`DiveSync.swift` 是三種模式（智慧／進階／手動同步）共用的核心 `DiveSyncState`：**數據時間 = 影片時間 − delay**（delay > 0 數據延後）。轉成 `TimelineSync(offsetSeconds: -delay)` 只在 `timelineSync` 一處；舞台、浮動預覽、固定預覽與輸出都用 `ContentView.currentSync`，不要再用 `hudSettings.syncOffset`（只為舊設定相容而保留，已不使用）。`DiveLogLandmarks` 從樣本找首次抵達／停留結束的最大深度，開始下潛與回到水面只有手錶真的記錄到水面（≤0.5 m）才有，否則顯示無法驗證。智慧／進階：設定影片最大深度時間即套用 delay；進階的其他時間點只做誤差驗證（0–1 良好、≤3 微調、>3 重新確認），不改數據。手動：滑桿 ±120 秒、輸入 ±3600 秒、±0.1／±1、自動對齊、任意時間點定位、雙時間軸（`DiveSyncTimelineView`：影片固定，手錶曲線隨 delay 移動，可拖曳）。切換模式保留時間與 delay；手動改過後回到智慧／進階只顯示「套用計算結果」不自動覆蓋。換影片、換潛水紀錄、載入示範資料都會 `syncState.reset()`。UI 在 `DiveSyncPanel.swift`。
- 深度潛水畫面順序（1.5）：01 匯入 → 影像與 HUD 預覽（含播放控制，不編號）→ 02 潛水紀錄摘要與時間同步（摘要預設收合成一行）→ 03 HUD 外觀與自由排版 → 04 顯示與隱藏 → 05 姓名與國旗 → 06 輸出影片。預覽下方重複的摘要已移除。主預覽捲出畫面且 02 區塊仍佔滿下方時，頂端顯示 `DockedPreviewPanel`（同一個播放器、即時 HUD、播放控制；浮動預覽開啟或鍵盤出現時不顯示；只在 02 區塊範圍內出現，不會蓋到其他區塊）。泳池平潛的「02 / 泳池設定與時間節點」同樣有固定預覽（1.5.1）。1.5.1 起同步區塊不再顯示「目前同步」方塊（偏移只留給 VoiceOver／UI 測試的 `sync.delay`）。
- 輸出一律另存新檔（`ExportNaming.swift`）：`原始檔名_DepthStudio.mp4`、`_02`、`_03`…（成功後 `recordExport` 記錄編號，跨啟動延續；已存在的檔名與來源本身會跳過），存到照片用 `PhotoLibrarySaver`（`PHAssetCreationRequest` 新項目，檔名 = 輸出檔名）。匯入的影片是 App 內的複本，原始影片不會被改動。`ImportedMovie.originalName` 保留照片中的原始檔名。
- 說明文字（1.6）：欄位標題下方與欄位下方的說明文字預設隱藏，原文保留在程式中，以 `.helpText()`（`ModeSelectionView.swift`）標記；`HelpToggleButton`（「?」，`help.toggle`）在兩種模式的模式切換鍵旁，顯示／隱藏說明。`HelpTextState` 只存在 `DepthStudioRootView` 的 `@State`（不存檔，每次開啟 App 都是隱藏），切換模式時沿用目前狀態並顯示該模式的說明。錯誤、警告、操作回饋、狀態訊息不可加 `.helpText()`；預設值才是說明的文字用 `.helpText(條件)`（例如輸出資訊、匯入卡的副標、AI 分析說明）。新增說明文字時記得加上 `.helpText()`。
- 輸出影格率（1.6，`ExportFrameRate`，`DiveVideoExporter.swift`）：依來源 `nominalFrameRate` 對齊標準影格率（23.976…59.94、60、119.88、120；舊版用 `minFrameDuration`，在 1/600 time scale 的檔案會把 59.94 變 60），最高 120 FPS、4K 級（>2.5 MP）最高 60 FPS。H.264（`AVAssetExportPresetHighestQuality`）只用在它能承載的範圍（30 FPS 以下或 1080p60 級以下），超過時改用 `AVAssetExportPresetHEVCHighestQuality`（之前 4K60 用 H.264 在模擬器被寫成 30 FPS）。`validateOutput` 會檢查輸出影格率，低於預期 85% 視為失敗並刪檔（不默默降到 30）；`describe(_:)` 把輸出錯誤轉成清楚的中文訊息。測試：`HighFrameRateExportTests`（30／50／59.94／60／120、1080p120、4K60、20 秒長片、動作相機 1/60000 time scale、影像晚於音訊開始）。
- HUD 欄位（1.7）：數值與標籤是同一個區塊、一起移動（深度：即時深度（1.7.2，標籤 DEPTH，「M」仍固定在數值右下角）、潛水時間、水溫、深度變化速度；泳池：累積距離（1.7.2，標籤 DISTANCE，「M」固定在數值右下角）、閉氣時間、目前趟次、估算速率）。text spec 的 `label`／`labelFirst`；幾何 `HUDLabeledValueLayout`（`HUDStyle.swift`），預覽 `HUDLabeledValueView`、輸出 `HUDLayerFactory.labeledTextItem` 共用；區塊位置 = 區塊中心。已移除：深度的品牌文字、影片時間、深度曲線標題、裝置名稱、最大深度；泳池的品牌文字、蕉流自潛設計、總距離（舊設定的這些 key 由 `mergingDefaults` 丟掉）。
- 拖曳（1.7）：`HUDHitArea`（文字欄位外加 18 pt 觸控範圍，曲線與指示計不加）、`HUDSnapping.snap(…size:)`（吸附距離固定 6 pt，各版型相同）、拖曳中位置放在 overlay 的 `liveDrag`，每 0.12 秒與放開時才寫回設定（每次移動都寫設定會重繪整頁，實機拖曳卡住）。泳池 `PoolTimelineCache`：時間軸只在標記改變時重算。預覽與輸出都依 `drawOrder` 疊放（曲線圖、深度指示計在最下層，文字欄位在上；16:9 時指示計原本蓋住水溫的下半部並搶走觸控）。
- Garmin FIT（1.7）：Garmin 一個 FIT 是整段自潛活動（多次下潛＋水面時間）；`DiveSessionSplitter`（`DiveSession.swift`）依深度切成單次潛水（≥1.2 m 開始、<0.6 m 結束，最大 <2 m 或 <5 秒忽略，前後各留一個水面樣本），兩次以上時預設顯示最深的一潛，02 有「選擇潛水」（`dive.select`），切換會重設同步。`GarminFITParser` 的最大深度改用最深的 dive summary，且與樣本相差 ≤1 m 才採用（1.6 用第一筆 summary，整段活動顯示成第一潛的 11.7 m）。ATMOS 單次潛水不受影響。泳池平潛不讀手錶數據（V1 設計）。UI 測試 `-uitest-session-log` 載入三潛的模擬活動。
- 輸出合成（`HUDVideoCompositor.swift`）：自訂 `AVVideoCompositing`，每一格用 Core Image 合成「來源畫面（旋轉＋置中裁切）＋該時間的 HUD」。隨時間變化的內容（數值文字、曲線標記位置、顯示區間）由 `HUDLayerFactory.addSampledText／addPositionAnimation／addVisibility` 記錄成 `HUDLayerTracks`，由 `HUDOverlayRenderer` 逐格計算；不要再用 Core Animation keyframe 動畫（1.2 在實機上動畫被忽略：數據不動、一開始隱藏的欄位不出現）。每個欄位只在內容改變時重畫，移動的標記只平移。
- HUD 欄位的手勢必須加在 `.position()` 之前（否則觸控範圍變成整個畫面），並用 `.allowsHitTesting(isEditing)`。
- 泳池平潛速率：`PoolTimeline` 以 0.1 秒為單位的速率曲線，各段距離固定等於標記；`PoolMotionAnalyzer`（Vision 光流＋人體／顯著物偵測）提供 AI 形狀，否則為 ±0.22 m/s 內的模擬浮動。
- `project.yml` 的 `sources:` 是**逐檔列出**。新增 Swift 檔／資源時必須同步加進去，否則不會被編譯。
- 國家選項（1.7.1）：已移除「中華民國」與 `FlagROC` 圖檔（為了在中國大陸 App Store 上架）；舊設定的 `roc` 由 `mergingDefaults` 改為中華台北。網頁版對照基準不變。
- 1.8（2026-12-14 報告書）：
  - 即時速率：`DiveDataInterpolator` 每個樣本有帶正負號的速度（`DiveSample.verticalSpeedMetersPerSecond`，手動節點自帶；手錶紀錄由前後樣本斜率依間距加權推導，>10 秒的缺口不內插），樣本之間依時間線性內插；HUD 文字 `HUDSpeedFormat`（絕對值、十進位截至一位、無負零）。重複時間戳保留最後一筆（`normalized`）。
  - 水溫：`WaterTemperature.celsius(_:units:)` 依檔案單位只換算一次（K、°F、°C）；FIT developer field 讀 units；不做固定補償。使用者 Garmin 檔本身是整數 29–30 °C（手錶感測器）。
  - 深度手動節點：`DiveManualNodes.swift`（`DepthDataSource`、`DepthManualNodes` 驗證、`ManualDiveProfile` F(u)=u−0.10·sin(2πu)/(2π)、`DiveAverageSpeeds`）、`ManualNodesPanel.swift`（02 的手動節點編輯與三項平均速率 `AverageSpeedsRow`）。`ContentView.hudRecord`／`currentSync`：手動時為推算的 record 與 video−t₀；手錶紀錄與同步保留不動。手動模式隱藏水溫（`hiddenIDs`）。
  - 浮動預覽：`FloatingPreviewPanel` 小／中／大（1.0／1.35／1.70，螢幕放不下時中大縮小）、拖曳影片或上方空白移動並限制在畫面內、自己的時間軸與播放鍵（同一個 PlaybackController）、HUD 不可操作；`FloatingPreviewPlacement` 存在畫面的 @State。
  - 深度指示計：`HUDSettings.gaugeMirrored`（舊設定 decodeIfPresent → 關閉）；`DepthGaugeGeometry(mirrored:earlyTurnDepth:declaredDepth:)` 預覽與輸出共用；`DepthGaugeOptionsEditor`（1.8.1 起只有鏡像）在 03 選取指示計時出現。
  - 效能：`DiveInterpolatorCache`（預覽讀值重用同一陣列的 interpolator）、`ManualRecordCache`、PhotosPicker `preferredItemEncoding: .current`。量測：`AppTests/PerformanceMeasurementTests.swift`（`[perf]` 行）。`scripts/ci_test.sh` 的 console 也顯示 `[perf]`、`[check]`、`[round4]`、`[smart-sync]`、`[turn]`。
- 1.8.1（2026-12-14 Early Turn 改版報告書）：Early Turn 移到 02（`EarlyTurn.swift`）。手錶數據：`WatchEarlyTurnFields`（`turn.declared`／`turn.earlyTurn`，三種同步模式共用，換紀錄／換潛次／示範資料時 `watchTurn` 清空）；手動節點：`DepthManualNodes.declaredText`（`manual.declared`），實際最大深度 < 宣告深度時在最深節點顯示 Early Turn。`EarlyTurnRules` 產生 `EarlyTurnPlan`（宣告深度、黃色標記深度、標記開始的紀錄時間、提示）；`ContentView.turnPlan` 同時給舞台、浮動／固定預覽與輸出（`DiveExportSettings.turnPlan`）。宣告深度不改實際最大深度、曲線、平均速率，只影響指示計（`DepthGaugeGeometry.declaredDepth`：量程＝max(實際, 宣告)、青綠色「宣告 X m」）。黃色標記依時間顯示：預覽 `showsTurn(at:)`（紀錄時間 ≥ 轉折時間），輸出為 `addVisibility` 的群組（轉折到潛水結束）。03 只剩左右鏡像。舊設定的 `earlyTurnDepth` 仍可讀但不套用（`mergingDefaults` 清除）。測試：`AppTests/EarlyTurnTests.swift`（`[turn]`）、`AppUITests/EarlyTurnUITests.swift`。
- 1.8.2（2026-12-15 影片輸出加速與背景作業改版報告書）：
  - 加速（`ExportControl.swift` 的 `ExportTuning`，四個開關，全部關閉＝1.8.1 的程式路徑）：`skipsUnchangedHUD`（HUD 內容沒變或已在快取就不碰 layer／不開 CATransaction）、`pipelinesFrames`（`CIRenderDestination`＋`startTask`，第二個序列佇列等 GPU 完成，同時準備下一格）、`surfaceBackedHUD`（HUD 影像畫在 IOSurface 的 CVPixelBuffer）、`parallelHUD`（各欄位 HUD 用 `concurrentPerform` 同時繪製）。輸出畫質、尺寸、影格率、編碼 preset、HUD、檢查都不變。CI 模擬器量測沒有可重現的加速（無實體 GPU、軟體編碼、3 核），所以**全部關閉**（`ExportJobManager.start` 每次 `restoreDefaults()`）。1.8.2 的「加速輸出（實驗）」開關在使用者實機（4K 1:52 約 3 分鐘，開關時間幾乎相同；時間花在 4K 解碼與最高畫質編碼）也沒有效果，1.8.3 移除（啟動時刪除舊設定 `ExportTuning.retiredFastExportKey`）；開關只留給 `ExportSpeedTests` 量測用。關閉加速時的同步繪製也改用 `startTask`＋`waitUntilCompleted`，GPU 失敗（App 離開畫面）時以 CPU 重畫該格。`ExportTimings` 記錄各階段與每格 HUD／繪製時間。量測與數字見 `DELIVERY-1.8.2.md`。
  - 背景輸出（`ExportJobs.swift`）：`ExportJobManager.shared`（@MainActor @Observable），兩種模式共用、一次只有一個輸出；按下輸出立刻開始，同時向 iOS 26 申請 `BGContinuedProcessingTask`（`.fail`、identifier `com.bananaflow.depthstudio.export.<UUID>`，`AppInfo.plist` 的 `BGTaskSchedulerPermittedIdentifiers` 萬用字元與 `UIBackgroundModes` processing），系統接手才顯示「輸出中，可切換 App。」，否則「本次輸出請留在 App 內。（原因）」；iOS 26 以下只有 `beginBackgroundTask` 的短暫時間。iPhone 沒有背景 GPU，App 不在前景時 `ExportRenderPolicy` 改用 Core Image CPU 繪製（畫面相同，較慢），不需要任何 entitlement。系統取消／到期 → 停止並 `setTaskCompleted` 一次；照片權限只在前景詢問（背景完成時 `waitingForForeground`）；存照片失敗或沒有權限時，通過檢查的 MP4 移到 `Application Support/DepthStudio Pending Exports`，可分享或「重試儲存」。工作紀錄 `depthstudio.export-job.v1`：重新開啟時未完成的輸出只刪除 exports 資料夾內的半成品並顯示中斷，儲存中被關閉顯示「無法確認」不自動重存。進度：編碼 0–99%，MP4 檢查通過後才 100%。畫面：`ExportJobStatusView`（`export.progressText`／`export.background`／`export.cancel`／`export.result`／`export.retrySave`）。
  - 測試：`AppTests/ExportSpeedTests.swift`（`[speed]`，1.8.1 路徑（App 使用）與全開交替各 5 次、合成器逐開關量測、畫面相同、CPU 繪製相同、切換 GPU/CPU、各階段取消）、`AppTests/ExportJobTests.swift`（`[job]`，系統答覆以假物件注入）、`AppUITests/ExportJobUITests.swift`。
- 1.9.0（2026-12-24 DepthStudio-Claude-V2，iOS 與 Android 同步）：
  - 深度曲線寬高分別調整（`HUDResize.swift`）：`HUDTransform.width／height`（畫面寬／高的比例，只有 `profileBlock` 有；其他欄位由 `mergingDefaults` 設為 nil 並夾在 `DepthProfileBox` 範圍內：預設 0.91×0.18，各軸 0.5–3 倍）。舊設定 nil＝預設框，「大小」只乘一次。`DepthProfileGeometry(reference:)`：繪圖區的邊距依預設框計算，所以文字大小、圓點不隨拉伸變形；計算不變。`DepthProfileResize.apply`：邊中點只改寬或高、對邊固定（中心移動 Δ/2，依曲線自己的軸，旋轉後也正確），角落／雙指縮放保持比例（改 `scale`，0.3–3）。手柄 `HUDResizeHandles`（`hud.profileBlock.handle.<rawValue>`）只在 03 選取曲線且開啟排版時出現。預設1／2、恢復預設位置都帶寬高。
  - 出水後隱藏所有數據（`DiveSurfacing.swift`，`HUDSettings.hidesAfterSurfacing`，預設關）：手錶＝目前選取的潛次、最深點之後第一段 ≤0.5 m 且持續 1 秒（或到紀錄結束）的開始時間，經 `currentSync` 轉成影片時間（不用最後一筆樣本、缺口不補 0）；手動節點＝「回到水面」。找不到時 03 顯示 `DiveSurfacing.unknownMessage` 並保留 HUD。預覽每格判斷（`DiveHUDOverlay.hidesAll`，只留 1×1 的 `hud.hiddenAfterSurfacing`），輸出 `DiveExportSettings.hideHUDFrom` → `HUDLayerTracks.hiddenFrom`，合成器在該時間起回傳空 overlay（GPU／CPU 背景輸出相同）。Early Turn 不受影響（黃色標記在指示計）。
  - Reels 安全區（`ReelsSafeArea.swift`，兩種模式 `showsReelsSafeArea`，預設關）：範圍見下方 1.9.1，只在主舞台顯示（浮動／固定預覽、輸出都沒有）；非 9:16 顯示提示 `hud.reelsRatioHint`；欄位旋轉後的四角超出時加橘色外框（無障礙值加「｜超出 Reels 安全區」）。不改任何位置。
  - 測試：`AppTests/Version19Tests.swift`、`Version19IntegrationTests.swift`（`[v2]`）、`AppUITests/Version19UITests.swift`（`[v2-ui]`）。
- 1.9.1（使用者回報 1.9.0 的安全區與實際 Instagram 不符）：安全區改為一般貼文的 **L 形**（1080×1920：上 250、下 420、左 70、右 55；右下按鈕欄寬 200、從 y 860 開始）。1.9.0 的 14%／35% 矩形是 Meta 的**廣告**規範。Instagram 沒有公布一般貼文的數值，這裡取公開量測中較嚴格的一組；左右邊也包含較長手機裁掉的兩側。`ReelsSafeArea.outline`（六個角）、`notch`（L 的內角）、`contains`（旋轉後的邊跨過內角也算超出）。iOS、Android（`HudResize.kt`）、網頁（`hud-engine.js`）三邊數值相同，要校正時一起改。
- 依賴：Garmin FIT Objective-C SDK（Swift Package，鎖定 revision）。
- Bundle ID：`com.bananaflow.depthstudio`；最低 iOS 17；只支援 iPhone。
- `index.html`、`sw.js`、`fit-import.js` 是網頁版 V8.18 的對照基準，**不要修改**（`tests/test_web_native_parity.py` 會檢查）。
- IPA 為**未簽名**，由 AltStore 用使用者的 Apple ID 簽名。不要加入簽名設定或需要付費開發者帳號的 entitlements／capabilities。
- App Store／TestFlight（2026-12 準備）：另一條流程 `.github/workflows/ios-appstore.yml` + `scripts/appstore_build.sh`，只在這裡用開發者帳號簽名（API 金鑰在 GitHub secrets：`ASC_ISSUER_ID`、`ASC_KEY_ID`、`ASC_PRIVATE_KEY`、`APPLE_TEAM_ID`；build number = run + 2000）。觸發：commit message 含 `[appstore]`（`[appstore check]` 只檢查不上傳）。AltStore 流程與 `project.yml` 的 `CODE_SIGNING_ALLOWED: NO` 不變。上架資料、隱私權政策：`APPSTORE.md`、`PRIVACY.md`。

## 版本號

- 只在 `project.yml` 維護：`MARKETING_VERSION`（例如 `1.0.4`）。每次交付使用者可見的變更就遞增。
- Build number 由 CI 自動產生（GitHub：`GITHUB_RUN_NUMBER + 1000`，1.5.1 起，高於 Codemagic 的 1011–1013；Codemagic：編號 + 1000），不用手動改 `CURRENT_PROJECT_VERSION`。
- 不要在其他檔案寫死版本號；`scripts/package_ipa.py` 與 `scripts/make_altstore_source.py` 都從 build 產物讀取。
- 新增權限說明（例如相機）用 `INFOPLIST_KEY_NS...UsageDescription` 寫在 `project.yml`；AltStore source 會自動從 Info.plist 帶入，不需另外處理。

## 本機（Linux 容器）可做的檢查

```bash
python3 -m unittest discover -s tests -p 'test_*.py' -v
node --test tests/fit-import.test.mjs
python3 -m py_compile scripts/*.py && bash -n scripts/ci_build.sh
```

容器內沒有 Xcode，Swift 是否能編譯只能靠 CI 驗證。

## CI：`.github/workflows/ios-build.yml`

- 觸發：push 到 `main` 或 `claude/**`（只改 `.md`/`.txt` 不觸發），或手動 `workflow_dispatch`（可填 `notes`）。
- `checks`（ubuntu）跑上面的測試 → `build`（`macos-15`）執行 `scripts/ci_build.sh` → 發佈 Release。
- 完整 xcodebuild log 存在 artifact；console 只印 error，失敗時最後會印 `BUILD FAILURE SUMMARY`。
- Release tag：`v<MARKETING_VERSION>-build.<N>`，並標為 latest。
- **Commit message 第一段（到第一個空行為止）會成為 Release 與 AltStore 顯示的更新說明**，請用繁體中文寫給使用者看的變更摘要；技術細節寫在後面的段落。
- Commit message 含 `[no release]` 時只編譯檢查、不發佈 Release（用於未完成的中間版本，避免使用者收到不完整的更新）。
- `codemagic.yaml` 呼叫同一支 `scripts/ci_build.sh`，是手動備援，不會自動觸發。

### 監看與修正（使用 GitHub MCP 工具）

1. push 後用 `mcp__github__actions_list`（`method: list_workflow_runs`，`resource_id: ios-build.yml`，`workflow_runs_filter.branch` = 目前分支）找到最新 run。
2. 一次編譯約 5–15 分鐘。等待時用背景指令計時（例如 `sleep 300` 以 `run_in_background` 執行），不要密集輪詢。
3. 失敗時：`mcp__github__get_job_logs`（`run_id`、`failed_only: true`、`return_content: true`、`tail_lines: 300`），從 `BUILD FAILURE SUMMARY` 找到錯誤，修正後再 commit/push。
4. 成功時：用 `mcp__github__list_releases` 取得最新 Release，回報給使用者：版本、變更摘要、Release 連結，以及 AltStore 更新方式。

### 發佈（2026-11 起的做法）

- GitHub macOS 可用時：以 `mcp__github__actions_run_trigger` 對 `ios-build.yml` 做 `workflow_dispatch`（`ref` = 工作分支，inputs `notes`＝繁中更新說明、`publish`＝`"true"`），會用 `scripts/select_xcode.sh` 選的 Xcode 26 編譯並發佈 Release（build number = run number + 1000）。1.5.1 即以此發佈。
- 測試用 `ios-tests.yml`（commit message 含 `[tests x3]`）。Codemagic 免費額度用完時回傳 `BILLING_NOT_ENABLED`。

### 備援：GitHub macOS 無法使用時改用 Codemagic（Claude 可直接操作）

GitHub 的 macOS runner 曾整段時間拿不到機器（job 排隊 15 分鐘後被取消）。此時：

1. Codemagic API 金鑰存在雲端環境「DepthStudio (Codemagic)」的 network secret（header `x-auth-token`，由 proxy 注入，不要自己帶值）。
2. 啟動編譯：`POST https://api.codemagic.io/builds`，body `{"appId":"6b057eb0ef86a3ac863f9d89","workflowId":"depth-studio-unsigned-ios","branch":"<分支>"}`。
3. 查狀態：`GET https://api.codemagic.io/builds/<buildId>`（`build.status`、`buildActions[].status`、`buildActions[].logUrl`、`artefacts[].url`）。用背景迴圈每分鐘查一次。
4. 成功後建立公開下載連結：`POST <artefact url>/public-url`，body `{"expiresAt": <unix 秒>}`。
5. 以該連結觸發 `.github/workflows/publish-ipa.yml`（Linux，`workflow_dispatch`，inputs：`ipa_url`、`notes`、`built_by`），它會檢查 IPA、產生 AltStore source 並發佈 Release（標為 latest），AltStore 即可更新。
6. Codemagic 的 build number = Codemagic 編號 + 1000（見 `codemagic.yaml`）。

### 自動測試（iPhone 模擬器）

- `AppTests/`（XCTest）：泳池計算、輸出尺寸、預設1／2、樣式、吸附、實際輸出含 HUD 的影片並逐格比對、輸出與預覽比對；圖片寫到 `build/test-artifacts/`（`*-preview-vs-export.png`、`*-expected-vs-exported.png`、`stage-vs-floating-preview.png`）。
- `AppUITests/`（XCUITest）：拖曳每個 HUD 欄位、排版開關、預設1／2 儲存與套用（含重新啟動）、各版型置中吸附、浮動預覽即時且等比例、AI 提醒、樣式控制、輸出規格；`SmartSyncUITests`：區塊順序、三種同步模式、擷取時間、進階驗證、手動時間軸與偏移、固定預覽、另存新檔。同步區塊的控制項請捲到畫面 470 pt 以下再點（固定預覽可能蓋住上方）。
- GitHub 的 macos-15 預設是 Xcode 16.4；`scripts/select_xcode.sh` 會選最新安裝的正式版 Xcode（與 Codemagic 的 Xcode 26 一致），`ios-build.yml` 與 `ios-tests.yml` 都會先執行它。用 Xcode 16.4 時泳池 `footerBrand` 拖曳測試會失敗（Codemagic／Xcode 26 正常）。
- 執行：`scripts/ci_test.sh`；GitHub Actions `.github/workflows/ios-tests.yml`（commit message 含 `[tests]` 跑一次、`[tests x3]` 同時跑三次；檔案進到 main 後也可 `workflow_dispatch`；macos-15；結果在 log 結尾的 TEST SUMMARY 與 artifact `test-results-<N>`）或 Codemagic workflow `depth-studio-tests`（`POST /builds` 的 `workflowId`；2026-11 免費額度用完時回傳 `BILLING_NOT_ENABLED`）。修改 HUD、輸出或排版相關程式後都要跑一次，並下載比對圖檢查。
- 只跑部分測試：環境變數 `TEST_FILTER`（空白或逗號分隔，例如 `DepthStudioTests/ExportPipelineTests DepthStudioUITests/Round3UITests`），用 Codemagic `POST /builds` 的 `"environment": {"variables": {"TEST_FILTER": "..."}}` 帶入。
- 含 HUD 的完整輸出在模擬器可以實際執行（自訂合成器不經過 Core Animation 的輸出工具）：`ExportPipelineTests` 會輸出含 HUD 的影片，逐格與「來源畫面＋該時間的 HUD」比對，並確認數值會變、即時欄位在潛水期間出現。
- UI 測試可用啟動參數 `-uitest-sample-video`（`UITestSupport.swift`，只在 Debug 編譯）讓兩種模式自動載入一段產生的 4 秒直式影片（泳池模式也會標好時間節點），以便測版型、浮動預覽、AI 提醒。
- 模擬器的限制（已查證，不是程式錯誤）：
  - `AVVideoCompositionCoreAnimationTool` 在模擬器會當機（IOSurface 配置失敗）；1.3 起輸出已不使用它。
  - Vision 光流（`VNGenerateOpticalFlowRequest`）在模擬器無法建立，AI 分析測試在模擬器上會 skip。
- UI 測試要點：預覽舞台比螢幕下半部還長，拖曳下方欄位前要先捲動（`bringIntoView`）；HUD 欄位只用一個 `highPriorityGesture(DragGesture(minimumDistance: 0))` 同時處理選取與拖曳（另外的 tap 手勢會把短距離拖曳吃掉）。
- 結果下載：`GET /builds/<id>` 的 `artefacts[].url`（zip 內含 `build/test-summary.txt`、`build/test-artifacts/*.png`、`*-results.json`、當機時的 `.ips`）。

## 使用者端安裝（AltStore）

- 一次性設定：AltStore → Sources → `+` → 貼上
  `https://github.com/rs963258741-alt/DepthStudio-iOS/releases/latest/download/altstore-source.json`
- 之後每次有新版：AltStore → My Apps → 下拉重新整理 → 按 Depth Studio 的「Update」。
- 備案：在 iPhone Safari 開 Release 頁面下載 `DepthStudio.ipa` → 分享到 AltStore。
- 免費 Apple ID 的簽名 7 天到期，需讓 AltStore 在同一 Wi‑Fi 下透過 AltServer 自動 refresh。

## 需要實機驗證、CI 無法代替的項目

PhotosPicker 選片、FIT/UDDF 實檔匯入、4K MP4 輸出與存入相簿、全螢幕啟動畫面。交付時提醒使用者實測這些項目，並請其回報問題（截圖或錄影）。
