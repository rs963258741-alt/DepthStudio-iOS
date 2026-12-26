# Depth Studio 1.9.0（iOS）／1.11.0（Android）— 交付紀錄（2026-12-24 DepthStudio-Claude-V2）

改版前：
- iOS 1.8.3（commit `fdabc81`）。
- Android 1.10.0（commit `3efa281`）。

分支：
- iOS：`claude/diving-app-workflow-6tzj8r`。
- Android：`claude/depthstudio-android-launch-4d53c6`。

測試環境：
- iOS：GitHub Actions `macos-15`、Xcode 26、iPhone 模擬器（`scripts/ci_test.sh`）。
- Android：GitHub Actions ubuntu，執行 `:core:test testDebugUnitTest lintRelease assembleRelease bundleRelease`；`:core` 另外在容器內以 kotlinc＋JUnit 執行。

依報告書，只檢查本次新增與直接受影響的功能（以 `[only: …]` 指定），沒有做全系統測試。

**沒有實機**：需要實機的項目在第六節，標「未測」。

---

## 一、結論

三項功能兩個平台都已完成，兩輪檢查都通過，詳見第三、四節。

1. **深度曲線寬高分別調整**：在 03 選取深度曲線並開啟排版時，四邊與四角出現手柄。
   - 邊中點只改寬或只改高，對邊固定。
   - 四角或雙指縮放維持目前比例。
   - 拖曳曲線內部是移動。
   - 依曲線自己的軸計算，旋轉後也正確。
   - 寬高各有上下限：預設框的 0.5–3 倍，不會翻轉或變成 0。
   - 寬高以畫面比例儲存。
   - 舊專案以原本顯示的大小開啟，「大小」不會乘兩次。
   - 拉伸時文字與圓點不變形，計算不變。
2. **出水後隱藏所有數據**：03 新增勾選，預設關閉，跟著設定儲存。
   - 從出水那一格起整個 HUD 消失，影片與聲音照常。
   - 手錶數據：用目前選取的潛次、經過目前的同步換成影片時間。
   - 手動節點：用「回到水面」。
   - 找不到可靠的出水時間時，顯示「尚未確認出水時間，請檢查同步或出水節點」並保留 HUD。
   - 每格判斷，倒帶、背景輸出（CPU 繪製）結果相同。
3. **Reels 安全區**：03 新增「顯示 Reels 安全區」，預設關閉，兩種模式都有。
   - 9:16 時顯示遮罩：上 14%、下 35%、左 6%、右 15%（1080×1920：x 65–918、y 269–1248）。
   - **1.9.1 已更正**：上面是 Meta 廣告規範的矩形，與一般貼文的實際畫面不符；改為 L 形（上 250、下 420、左 70、右 55，右下按鈕欄寬 200、從 y 860 開始）。下方測試紀錄中的 Reels 數值是 1.9.0 的。
   - 非 9:16 顯示提示，不裁切。
   - 超出安全區的欄位加橘色外框，依旋轉後的完整範圍判斷。
   - 不改任何位置，拖曳照常；只在主舞台顯示，輸出影片不會有。
4. **不受影響**：以下都已檢查，結果與 1.8.3 相同。
   - 輸出畫質、尺寸、影格率、音訊。
   - 背景輸出、輸出速度。
   - Early Turn、同步、手動節點。
   - 預設1／2、恢復預設位置。

---

## 二、修改的檔案

### iOS

| 檔案 | 內容 |
|---|---|
| `HUDResize.swift`（新增） | `DepthProfileBox`（預設 0.91×0.18，各軸 0.5–3 倍）、`HUDResizeHandle`（四邊＋四角）、`DepthProfileResize.apply`（邊只改一軸、對邊固定；角落與雙指保持比例，`scale` 0.3–3；依曲線自己的軸，旋轉後正確）、手柄 `HUDResizeHandles` |
| `DiveSurfacing.swift`（新增） | 出水時間：最深點之後第一段 ≤0.5 m 且持續 1 秒（或到紀錄結束）的開始；經 `currentSync` 轉成影片時間；手動節點用「回到水面」；`hides(at:from:)`、文字 |
| `ReelsSafeArea.swift`（新增） | 安全區範圍、旋轉後四角是否在內、主舞台遮罩 `ReelsSafeAreaGuide` |
| `HUDSettings.swift`、`PoolHUDSettings.swift` | `HUDTransform.width／height`（只有深度曲線）、`hidesAfterSurfacing`、`showsReelsSafeArea`；舊設定 `decodeIfPresent`（缺 key＝預設關），`mergingDefaults` 夾住曲線寬高、清除其他欄位的寬高 |
| `DiveHUDOverlay.swift`、`DiveVideoPreview.swift` | `DepthProfileGeometry(reference:)`（邊距依預設框，文字與圓點不隨拉伸變形）、手柄與雙指縮放、出水後隱藏（`hidesAll`）、Reels 遮罩與橘框 |
| `DiveVideoExporter.swift`、`HUDLayerFactory.swift`、`HUDVideoCompositor.swift` | 輸出用同一個曲線框；`DiveExportSettings.hideHUDFrom` → `HUDLayerTracks.hiddenFrom`，合成器從該時間起回傳空的 HUD（GPU／CPU 相同） |
| `ContentView.swift` | 03 的兩個開關、出水時間或「尚未確認」提示、Reels 比例提示；出水時間用 `currentSync` |
| `PoolHUDOverlay.swift`、`PoolModeView.swift` | 泳池 03 的 Reels 開關、遮罩與橘框 |
| `project.yml` | 版本 1.9.0；加入三個新檔 |
| 測試 | `AppTests/Version19Tests.swift`、`AppTests/Version19IntegrationTests.swift`（`[v2]`）、`AppUITests/Version19UITests.swift`（`[v2-ui]`）；`scripts/ci_test.sh` 的 console 顯示 `[v2]`、`[v2-ui]` |
| `CLAUDE.md` | 1.9.0 說明 |

### Android

| 檔案 | 內容 |
|---|---|
| `core/HudResize.kt`（新增） | `DepthProfileBox`、`HUDResizeHandle`、`DepthProfileResize`、`ReelsSafeArea`、`DiveSurfacing`（與 iOS 同規則） |
| `core/HudModels.kt` | `HUDTransform.width／height`（`withChartBox`）、`HUDSettings.hidesAfterSurfacing`／`showsReelsSafeArea`、`PoolHUDSettings.showsReelsSafeArea`（預設關，舊設定相容） |
| `hud/HudItems.kt`、`hud/HudScene.kt` | 曲線依自己的寬高繪製，文字與圓點依預設框（預覽與輸出共用） |
| `ui/HudStage.kt` | 手柄、雙指縮放、出水後隱藏、Reels 遮罩與橘框（只在主舞台） |
| `export/HudVideoExporter.kt` | `HudFrameDrawer.hiding`：從出水那一格起不畫 HUD，依實際影格時間判斷，不受 20 Hz HUD 量化影響 |
| `ui/HudEditors.kt`、`ui/DepthModeScreen.kt`、`ui/PoolModeScreen.kt` | 03 的開關與提示 |
| `app/build.gradle.kts` | `versionName` 1.11.0 |
| 測試 | `core/src/test/.../V2BriefTest.kt`、`V2IntegrationTest.kt`（`[v2]`） |
| `CLAUDE.md` | 1.11.0 說明 |

兩個平台都沒有修改：
- 同步（三種模式）、手動節點、Early Turn。
- 錶檔解析、潛次切分。
- 其他 HUD 欄位的排版與樣式。
- 輸出的編碼、影格率、尺寸、檔名、存照片與背景輸出。
- iOS 的 `index.html`／`sw.js`／`fit-import.js`。

---

## 三、第一輪：逐項檢查

### iOS

第一輪全部 19 項：
- 單元測試 `Version19Tests` 8 項與 `ExportPipelineTests` 7 項，第一次就通過。
- UI 測試 `Version19UITests` 4 項，修正測試後通過（修正內容見下方）。

| 項目 | 結果 | 測試 |
|---|---|---|
| 報告書範例 300×180 → 右邊 450×180 → 下邊 450×100 → 角落 ×1.2 | 540×120；儲存後重新讀取相同 | `testBriefExampleEdgesThenCornerAndSaveReload` |
| 邊只改一軸、對邊固定、旋轉後依曲線自己的軸、最小／最大值、不翻轉 | 通過 | `testResizeFollowsTheChartsOwnAxesAndLimits` |
| 舊設定（沒有寬高）以原本大小開啟、「大小」不乘兩次 | 曲線框 1965.6×691.2 × 大小 1.4 | `testOldSettingsKeepTheChartAndItsScale` |
| 拉伸／旋轉後的曲線：4K 預覽 vs 輸出 | 差異 7.70–7.75（與 1.8.3 既有的預覽 vs 輸出 7.7–8.4 相同等級）；文字大小不變 | `testStretchedChartPreviewMatchesExportAndKeepsTextSize` |
| 出水時間：手錶（選取的潛次、同步 delay 12／−3.5）、手動節點、找不到時 | 紀錄 60 秒 → 影片 01:12.000（delay 12）、00:56.500（delay −3.5） | `testSurfacingOfTheSelectedDive` |
| 30 FPS、出水 01:12.000：01:11.967 顯示、01:12.000 隱藏、回到 01:10 再顯示、取消勾選＝1.8.3 | 通過 | `testRendererHidesTheWholeHUDFromTheSurfacing` |
| 實際輸出 30 FPS（GPU 與 CPU）：出水前一格有 HUD、出水那一格起只有影片 | 深度區域與原始影片的差異：前一格 38.4，出水那一格 0.0004（GPU、CPU 相同） | `testExportedFramesHideFromTheSurfacingFrameOnGPUAndCPU` |
| Reels 範圍、9:16 判斷、旋轉後的四角、預設曲線在安全區外 | 1080×1920：x 64.8–918、y 268.8–1248 | `testReelsSafeAreaFrameAndCheck` |
| App 內：曲線的邊與角落、重新開啟 | 右邊 −40：寬 272.7 → 232.8、高 96 不變；上邊 +20：高 96 → 75.9、寬不變；角落：比例 3.0672 → 3.0672；重新開啟後寬高相同 | UI `testChartEdgesChangeOneSideCornersKeepTheRatioAndReopen` |
| App 內：出水後隱藏（手錶示範資料、手動節點、倒帶、移動「回到水面」、取消勾選） | 手錶示範資料「出水時間：影片 00:36.000」；手動節點未完成時顯示「尚未確認出水時間…」；3.5 秒整個 HUD 隱藏、回到 2.0 秒再出現 | UI `testHideAfterSurfacingWithTheWatchLogAndTheManualNodes` |
| App 內：Reels（遮罩範圍、橘框、其他版型的提示、拖曳不受限制、關閉） | 334×593 舞台上 x 20–283、y 83–385 | UI `testReelsSafeAreaFrameOutlinesShapesAndSwitch`、`testPoolModeHasTheReelsSwitchToo` |
| 既有輸出（受影響：曲線改用新的框） | 含 HUD 的輸出逐格比對 7 項通過；預覽 vs 輸出 7.7–8.4、逐格 0.13–0.25（與 1.8.3 相同） | `ExportPipelineTests` |

第一輪中修正的是**測試本身**，App 的程式沒有改：
- 泳池模式的 03 預設收合，測試要先點開標題。
- 欄位大小比較改為容許 0.5 pt 的小數誤差。
- 關閉開關前要先收起鍵盤。

### Android

CI run 51856964659 通過：`:core` 測試、App 單元測試、lint、APK、AAB。

| 項目 | 結果 | 測試 |
|---|---|---|
| 報告書範例 | 540×120；儲存後重新讀取相同 | `V2BriefTest.briefExampleEdgesThenCornerAndSaveReload` |
| 依自己的軸、上下限 | 通過 | `resizeFollowsTheChartsOwnAxesAndLimits` |
| 舊設定 | 曲線以原本大小開啟 | `oldSettingsKeepTheChartAndItsScale` |
| 出水時間 | 影片 01:12.000（delay 12）、00:56.500（delay −3.5）；01:11.967 顯示、01:12.000 隱藏 | `surfacingOfTheSelectedDive` |
| Reels | 1080×1920：x 64.8–918、y 268.8–1248 | `reelsSafeAreaFrameAndCheck` |

第一次 CI 有一個 Compose 編譯錯誤：`HudAppearanceContent` 的 trailing lambda 接到錯的參數。調整參數順序後通過。

---

## 四、第二輪：整合檢查

### iOS

整合檢查跑了 11 個測試類別：
- 74 項第一次就通過。
- 2 項是測試本身的錯誤，修正後重跑通過（見本節最後）。

| 項目 | 結果 | 測試 |
|---|---|---|
| 三項同時開啟：曲線拉成 1.0×0.10、出水後隱藏、Reels 安全區、Early Turn；同步 −0.1 秒 | 輸出 1080p（GPU）、1080p（CPU，＝背景輸出）、4K（GPU） | `Version19IntegrationTests.testCombinedItemsIn1080pAnd4KExportsOnGPUAndCPU` |
| ↳ 輸出與預期畫面（來源＋該時間的 HUD） | 1080p 0.14／0.28／0.01；4K 0.09／0.23／0.007 | 同上 |
| ↳ 輸出與 App 預覽 | 1.60–1.90（1080p、4K 相同） | 同上 |
| ↳ Reels 遮罩沒有進到輸出 | 上方 14% 與原始影片差異 0.007–0.016 | 同上 |
| ↳ 1.467 秒（出水前一格）有 HUD，1.500 秒（出水）只有影片 | 與原始影片的差異：5.1 → 0.01 | 同上 |
| ↳ 尺寸、30 FPS、聲音 | 1080×1920／2160×3840、30 FPS、音訊 2.12 秒完整 | 同上 |
| 舊專案（沒有新 key）開啟、新專案儲存後重新開啟 | 舊專案的曲線與預設框差異 0.0；新專案的寬高與兩個開關重新開啟相同；泳池舊設定預設關 | `testOldAndNewSettingsReopen` |
| 既有輸出（逐格比對、預覽 vs 輸出） | 7 項通過 | `ExportPipelineTests` |
| 高影格率（30／50／59.94／60／120、1080p120、4K60、20 秒、動作相機、影像晚於音訊） | 10 項通過 | `HighFrameRateExportTests` |
| 背景輸出（系統接手、拒絕、取消、到期、照片權限、重試儲存、中斷） | 18 項通過 | `ExportJobTests` |
| App 內輸出流程（階段文字、取消、離開 App 10 秒） | 3 項通過 | `ExportJobUITests` |
| 輸出速度 | 與 1.8.2 相同等級（第五節） | `ExportSpeedTests`（8 項通過） |
| Early Turn（宣告深度、黃色標記時間、預覽 vs 輸出） | 7＋2 項通過；黃色標記從轉折時間起出現（預覽與影片相同） | `EarlyTurnTests`、`EarlyTurnUITests` |
| HUD 排版（拖曳各欄位、預設1／2、各版型、重新開啟） | 7 項通過 | `HUDLayoutUITests` |
| V2 第一輪項目重跑 | 8＋4 項通過 | `Version19Tests`、`Version19UITests` |

修正的 2 項是**測試的錯誤**，App 程式沒有改：
- **影片長度**：測試的來源影片音訊比影像長 0.12 秒。輸出依整段長度，最後一格停到聲音結束，1.8.3 也是如此，`HighFrameRateExportTests` 已接受這一點。原本的測試寫成「必須等於影像長度」，改為「每一格都保留、不超過來源長度」。
- **取消勾選前收起鍵盤**：「實際最大深度」的數字鍵盤沒有完成鍵，捲動頁面也不會收起（重跑時在鍵盤正上方拖曳 4 次，頁面有捲動，鍵盤仍在）。測試改為點同一區塊的「宣告深度」再按它的「完成」，不改任何數值。

重跑：
- `Version19IntegrationTests` 2 項通過（數字與上表相同）。
- `Version19UITests` 4 項通過（run 51876800349）。
  - 以「完成」收起鍵盤後，關閉開關，出水後照常顯示勾選的欄位（＝1.8.3）。
  - 其他三項數字與第一輪相同。

### Android

CI run 51860973885 通過；容器內 `:core` 48 項全部通過。

| 項目 | 結果 | 測試 |
|---|---|---|
| 三潛的整段活動：每一潛的出水時間依該潛次、依同步、互不相同 | 第 2 潛：該潛 01:10.000（整段 02:31.000）；第 3 潛：01:00.000（整段 03:52.000，整段結束 04:12） | `V2IntegrationTest.surfacingFollowsTheSelectedDiveAndTheSync` |
| Early Turn 與出水後隱藏互不影響 | Early Turn 從紀錄 00:21.286 起；HUD 從 01:10.000 起隱藏；手動節點 61.5 秒隱藏、前一格不隱藏 | `theEarlyTurnAndTheHidingDoNotChangeEachOther` |
| 舊（1.10）設定與新設定 | 舊設定的曲線 1289.9×453.6（與原本相同）；右邊 +120 後儲存、重新讀取相同；預設1 帶寬高；恢復預設位置還原曲線框；泳池開關保存 | `oldAndNewSettingsReopenFromTheStore` |
| 既有測試（同步、FIT、手動節點、Early Turn、輸出命名…） | 全部通過 | `:core:test`、`testDebugUnitTest` |
| lint、APK、AAB | 通過 | CI |

---

## 五、輸出效能（iOS，`ExportSpeedTests`，各 5 次的中位數）

App 使用的輸出路徑：

| 素材 | 1.9.0（本次） | 1.8.2 第一輪 | 1.8.2 第二輪 |
|---|---|---|---|
| 1080p 直式 30 FPS 10 秒（深度） | 13.05 s | 19.45 s | 11.82 s |
| 4K 橫式 30 FPS 5 秒（深度） | 32.74 s | 44.14 s | 26.88 s |
| 1080p 橫式 60 FPS 10 秒（深度） | 23.88 s | 39.33 s | 22.57 s |
| 1080p 直式 30 FPS 10 秒（泳池） | 12.15 s | 22.52 s | 9.03 s |

只量合成器（每格毫秒）：

| 素材 | 1.9.0 | 1.8.2 |
|---|---|---|
| 1080p 30 FPS | 33.2 | 30.7 |
| 4K 30 FPS | 128.9 | 124.1–132.6 |
| 1080p 60 FPS | 23.6 | 25.4–30.1 |

- 都落在 1.8.2 兩輪之間，模擬器同一設定重跑本來就會差 2–3 倍，所以判斷**效能沒有變化**。
- 新增的判斷只有每格比較一次時間；出水後不畫 HUD，反而較少工作。
- CPU 繪製（背景輸出）與 GPU 畫面相同，差異 0.000。

---

## 六、尚未確認（需要實機）

| 項目 | 平台 | 說明 |
|---|---|---|
| 手柄與雙指縮放的手感 | 兩者 | 模擬器以程式拖曳確認數值，實際手指的大小與誤觸請實測 |
| Reels 安全區與 Instagram 實際介面 | 兩者 | 依報告書的比例；不同手機、IG 版本的按鈕位置可能不同 |
| 真實 Garmin／ATMOS 檔的出水判斷 | 兩者 | 規則：≤0.5 m 持續 1 秒；示範資料與合成的三潛活動正確，真實錶檔（水面波動、取樣間隔）請實測 |
| 4K 實機輸出、存入照片、背景輸出 | iOS | 模擬器已輸出 4K 並逐格比對；實機速度與背景作業需實測 |
| 手動節點「實際最大深度」的鍵盤 | iOS | 1.8.0 起就是如此（本次沒有修改）：數字鍵盤沒有完成鍵，模擬器上捲動頁面也不會收起，要點「宣告深度」再按「完成」才收起。請在實機確認是否造成不便；需要的話可以像「宣告深度」一樣加上「完成」鍵 |
| Android 的畫面操作 | Android | Compose 沒有 UI 測試，只有 CI 編譯、lint 與核心計算的單元測試；請實測 03 的手柄、勾選、遮罩 |
| Android 實機輸出 | Android | 輸出時依每格的實際時間判斷是否隱藏；判斷規則有單元測試，但 Media3 輸出的實際 MP4 沒有自動測試（容器與 CI 沒有 Android 模擬器），需實機確認出水那一格起沒有 HUD |

說明：
- **泳池平潛**只有第 03 項（Reels）。報告書的 01、02 是深度潛水的功能。
- **Early Turn 的黃色標記**在深度指示計上，出水後跟著整個 HUD 一起隱藏；在出水之前照常顯示。
- 手錶整段活動切成單次潛水時，每一潛只保留前後各一個水面樣本，所以該潛的出水時間就是那個水面樣本（等於潛水紀錄結束）。這符合「≤0.5 m 持續到紀錄結束」的規則，換算回整段活動的時間也正確（第四節）。
- 測試截圖（預覽 vs 輸出比對圖、出水後隱藏的畫面）在 GitHub Actions 的 artifact `test-results-70-run1`。

---

## 七、發佈

- iOS AltStore：`v1.9.0-build.1097`（https://github.com/rs963258741-alt/DepthStudio-iOS/releases/tag/v1.9.0-build.1097）。
- iOS TestFlight：1.9.0（build 2056），已上傳 App Store Connect。
- Android：`v1.11.0-build.126`（https://github.com/rs963258741-alt/DepthStudio-Android/releases/tag/v1.11.0-build.126），APK 與 AAB。

## 1.9.1 更正：Reels 安全區（2026-12-26）

- 改為 Instagram 一般貼文的 L 形（數值見上方第 3 項），iOS、Android、網頁相同。
- iOS：兩輪模擬器測試各 14 項通過（run 51887161466）。334×593 舞台上 x 22–316、y 77–462，右下按鈕從 x 271、y 265 開始。發佈 v1.9.1-build.1099（AltStore）、1.9.1（2060）（TestFlight）。
- Android：v1.11.1-build.127（APK、AAB），單元測試與編譯通過，沒有 UI 測試。
- 網頁：V11.2（`DepthStudio` PR #8），瀏覽器兩輪通過。
- 尚未確認：Instagram 沒有公布一般貼文的數值，仍需以手機上的實際畫面校正。

## 1.9.2 更正：Reels 安全區＝整個 9:16 畫面（2026-12-26）

使用者說明「安全區的意思是只要不要超過 9:16 的螢幕外就好了」。1.9.0 的矩形與 1.9.1 的 L 形都移除：9:16 舞台邊緣畫細框，沒有遮罩，欄位（旋轉後）有任何一角超出畫面才加橘色外框。iOS 1.9.2、Android 1.11.2、網頁 V11.3 相同。

- iOS：第一次兩輪各 13 項通過、1 項失敗（UI 測試用了不存在的欄位代號，App 沒有問題）；修正測試後 Reels 的 2 項 UI 測試重跑兩次都通過（run 51897831509）。發佈 v1.9.2-build.1102（AltStore）、1.9.2（2064）（TestFlight）。
- Android：v1.11.2-build.128（APK、AAB），單元測試與編譯通過，畫面未在實機確認。
- 網頁：V11.3（`DepthStudio` PR #9），瀏覽器兩輪 81 項通過。

## 1.9.3：移除 Reels 安全區（2026-12-26）

使用者認為效果不大，要求移除所有安全區功能。iOS 1.9.3、Android 1.11.3、網頁 V11.4 移除 03 的開關、說明與提示、舞台框線、橘色外框與相關程式；上面第 03 項的內容只作為紀錄。深度曲線寬高、出水後隱藏所有數據與其他功能不變。舊設定中的開關會被忽略，其他設定保留。

- iOS：兩輪各 14 項通過、0 項失敗（run 51920237896）；發佈 v1.9.3-build.1104（AltStore）、1.9.3（2067）（TestFlight）。
- Android：v1.11.3-build.129（APK、AAB），單元測試與編譯通過，畫面未在實機確認。
- 網頁：V11.4（`DepthStudio` PR #10），瀏覽器兩輪 67 項通過。
