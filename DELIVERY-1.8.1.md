# Depth Studio iOS 1.8.1 — 交付紀錄（2026-12-14 Early Turn 改版報告書）

改版前：分支 `claude/diving-app-workflow-6tzj8r`、commit `be99a2b`、版本 1.8.0（AltStore build 1073、TestFlight 2023），備份 tag `backup/before-1.8.1`。
發佈：AltStore `v1.8.1-build.1079`（https://github.com/rs963258741-alt/DepthStudio-iOS/releases/tag/v1.8.1-build.1079）、TestFlight 1.8.1（build 2030）。
測試環境：GitHub Actions `macos-15`、Xcode 26、iPhone 模擬器（`scripts/ci_test.sh`）。**沒有實機**：需要 iPhone 實機、相簿或真實錶檔的項目標「未測」。
依報告書只檢查本次功能與直接相依的預覽、輸出、資料切換；沒有做整體系統的全面檢查，沒有動泳池模式、速率演算法、錶檔解析、影片編碼與發佈流程。

---

## 一、修改摘要

| 檔案 | 內容 |
|---|---|
| `EarlyTurn.swift`（新增） | `DepthEntry`（空白／大於 0 的有限數字／無效；全形數字、逗號小數、「m」可接受）、`WatchTurnInputs`（手錶潛次的兩個欄位，照輸入保留精度）、`EarlyTurnPlan`（宣告深度、黃色標記深度、標記開始的紀錄時間、提示）、`EarlyTurnRules`（手錶／手動兩種判斷、首次抵達深度的內插時間）、02 的欄位畫面 `OptionalDepthField`／`WatchEarlyTurnFields`。 |
| `ContentView.swift` | 02 手錶數據加上「宣告深度」「Early Turn 深度」（三種同步模式共用同一組值）；`turnPlan` 同時給主預覽、浮動預覽、固定預覽、未載入影片的靜態預覽與輸出；換紀錄、換潛次、示範資料時清空；03 的指示計選項只剩鏡像。 |
| `DiveManualNodes.swift`、`ManualNodesPanel.swift` | 手動節點加上選填「宣告深度」與判斷說明；沿用實際最大深度與三個時間節點，不另設 Early Turn 欄位。 |
| `DepthGauge.swift` | 量程＝max(實際最大深度, 宣告深度) 再交給原本的刻度函式；「宣告 X m」（青綠色線＋文字，在自己的數值位置；與刻度數字重疊時移開並保留引線；放不下時縮小字級）；黃色 Early Turn 只在計畫要求時畫；輸出的黃色標記改為依時間顯示的群組。`DepthGaugeOptionsEditor` 只剩左右鏡像。 |
| `DiveHUDOverlay.swift`、`DiveVideoPreview.swift` | 舞台與浮動預覽用同一個 `showsTurn(at:)` 判斷每一格是否顯示黃色標記。 |
| `DiveVideoExporter.swift` | `DiveExportSettings.turnPlan`；黃色群組顯示區間＝轉折的影片時間（經同一個同步換算）到潛水結束。 |
| `HUDSettings.swift` | 舊版 `earlyTurnDepth` 仍可讀，但無法確定屬於哪一潛，一律不套用（`mergingDefaults` 清除）；鏡像與排版不變。 |
| `project.yml` | 加入 `EarlyTurn.swift`；版本 1.8.1。 |
| 測試 | 新增 `AppTests/EarlyTurnTests.swift`、`AppUITests/EarlyTurnUITests.swift`；1.8 的兩個指示計比對測試改由潛次計畫提供 Early Turn；03 的 UI 測試改為只檢查鏡像。 |

### 採用的規則

- **手錶數據**：宣告深度照輸入顯示；Early Turn 深度＝錶檔下潛時第一次到達該深度的時間（兩個樣本之間線性內插），經目前的同步換成影片時間；從那一格起顯示到潛水結束，倒退到轉折之前即隱藏，跳到上升段即出現。兩欄都填時 Early Turn 必須小於宣告深度。錶檔沒到該深度 →「本潛次未達設定深度」、不顯示；錶檔之後繼續下潛 → 提示核對，仍依錶檔播放，不強制折返。
- **手動節點**：只有宣告深度；實際最大深度 < 宣告深度（依輸入精度，29.9 < 30）→ 黃色 Early Turn 在實際最大深度，從「抵達最大深度」節點那一格起顯示；等於或大於 → 不顯示；宣告深度空白 → 不判斷。
- **共同**：宣告深度不寫入實際最大深度；摘要、曲線、平均速率、白色最大深度標記都用實際值。0、負數、非數字 → 欄位下方提示修正、該標記不套用、不沿用舊值。黃色只用在 Early Turn；宣告深度是青綠色「宣告 X m」。

---

## 二、兩輪檢查結果

（GitHub Actions 模擬器：第一輪 commit `7344e09`（run 49295107461）21 通過／1 失敗；修正後第二輪 commit `54530bb`（run 49311402106）**22 通過／0 失敗**。`[turn]`、`[ui-test]` 為測試輸出的數據。）

### 第一輪

| 項目 | 預期 | 實際 | 結果 | 證據 |
|---|---|---|---|---|
| A1 三種同步模式 02 都有兩欄、同一潛次保留；03 無 Early Turn；鏡像正常 | 見左 | 智慧→進階→手動→智慧，宣告 30／ET 10 都保留，指示計顯示「宣告 30 m」；03 沒有 Early Turn 欄位（另一個 1.8 測試也確認）；鏡像開關在第一輪點不到 | 第一輪失敗（數字鍵盤沒有關閉、蓋住開關，見問題 2）→ 修正後第二輪通過 | `EarlyTurnUITests.testA1FieldsIn02ForEverySyncMode`、`Version18UITests.testGaugeMirrorAndEarlyTurnFields` |
| A2 手錶最大 20、宣告 30、ET 20 | 下潛 12 m 無黃標；20 m 出現；上升 8 m 仍在；兩欄清空回原樣 | 12 m：黃 0 px；20 m：黃 1008 px；8 m 上升：黃 1010 px；宣告文字三格都在；清空後與 1.8 原畫面差 0、量程回 0–20 | 通過 | `testA2WatchDeclaredAndEarlyTurn` |
| A3 手動宣告 30 | 實際 20、29.9 有標記；30、32 無；清空宣告取消判斷 | 20 → ET 20 m（紀錄時間 20 s）；29.9 → ET 29.9 m；30、32 → 無並提示；32 時量程 0–40、白色標記 32；清空 → 無計畫 | 通過 | `testA3ManualDeclaredJudgement` |
| A4 單欄空白、錯誤值、未達深度 | 不殘留、不強制折返、照常播放 | ET 0 → 提示修正、無黃標；宣告 −5 → 提示、ET 仍可用；ET ≥ 宣告 → 提示、無黃標；ET 25（只到 20 m）→「本潛次未達設定深度」；ET 15 → 15 s 出現並提示繼續下潛；錶檔樣本不變；這些情況輸出都沒有黃色群組 | 通過 | `testA4InvalidAndUnreachedValues` |

### 第二輪

| 項目 | 預期 | 實際 | 結果 | 證據 |
|---|---|---|---|---|
| B1 手動 00:10／00:30／00:55，宣告 30、實際 20 | 00:30 前一格無標記，00:30 起有；最深節點改 00:35 → 00:30 無標記；平均 0.8／1.0／0.9 | 29.9667 s：預覽無、影片無；30.000 s：預覽有、影片有（顯示區間 29.999999–55.0 s）；改 00:35：34.9667 s 無、35.000 s 有、30.000 s 無；平均 10/30/55 = 下潛 1.0／上升 0.8／整體 0.9，10/35/55 = 0.8／1.0／0.9 m/s | 通過 | `testB1ManualTurnFrame` |
| B2 三種手錶同步模式調整對齊、跳轉與倒退 | 標記跟著移動；樣本與最大深度不變 | 智慧 delay 0 → 影片 20.000 s 起；進階 +5 → 25.000 s；手動 −3.5 → 16.500 s；手動 +12.3 → 32.300 s；前進、跳到上升段、倒退到轉折前、再回轉折，預覽與影片每一點都一致；樣本與最大深度不變 | 通過 | `testB2WatchSyncModesMoveTheMark` |
| B3 手錶與手動短片輸出（鏡像、縮放） | 轉折前、轉折、上升三格：主預覽、浮動預覽、MP4 一致 | 手錶（鏡像、1.2 倍）：MP4 與預期畫面差 0.09–0.11，主預覽與影片 HUD 差 0.38–0.40；轉折前三者都沒有黃標，轉折與上升三者都有，位置差 < 1 px（浮動預覽等比例）。手動（0.9 倍）：差 0.06–0.08／0.22–0.24，結果相同 | 通過 | `testB3PreviewFloatingAndVideoAgree`；比對圖 `early-turn-*-preview-vs-export.png` |
| B4 舊設定、切換潛次與資料來源 | 不殘留；空白時同舊版；HUD 位置、鏡像、實際深度、分段統計正確 | 1.8 設定（鏡像、指示計位置 30／45、earlyTurnDepth 8）：鏡像與位置保留、舊值不套用、預覽與輸出都沒有黃標；App 內：換到第 1 潛兩欄清空、指示計無宣告；切到手動節點宣告欄空白、無 Early Turn 欄；手動填 40 後回手錶仍是該潛次的 12（不帶入 40）；平均速率與最大深度只依實際值 | 通過 | `testB4OldSettingsAndSwitching`、`EarlyTurnUITests.testB4AnotherDiveAndManualNodesStartEmpty` |
| A1 重驗 | 同第一輪 | 加上「完成」鍵後鍵盤關閉（keyboards 0），鏡像開關可點、可切換，02 的值不變 | 通過 | `testA1FieldsIn02ForEverySyncMode` |
| 受影響的既有功能（02、手動節點、浮動預覽） | 照常 | 時間同步 10 項 UI 測試、手動節點、浮動預覽三種大小／拖曳／時間軸、03 鏡像全部通過 | 通過 | `SmartSyncUITests`、`Version18UITests` |

---

## 三、發現的問題與修正

1. 測試目標編譯失敗：一個測試資料表 Swift 推斷型別過久 → 拆成有型別的輔助函式（App 程式沒變）。
2. 新欄位是數字鍵盤，沒有 return 鍵，打完數字鍵盤一直開著（UI 測試中蓋住 03 的鏡像開關；實機使用者也會遇到）→ 兩個新欄位在輸入時顯示「完成」鍵（取代「清除」，列寬不變）。
3. 02 手錶模式加了兩欄後變高，固定預覽較早出現並蓋住最上方的「手動節點」按鈕（1.8 的 UI 測試點不到）→ 這是固定預覽原本的設計（02 佔滿下方時顯示），測試改為先把按鈕捲到下方再點，和同步控制項的測試相同。
4. GitHub 的 macOS 機器一度排不到（15 分鐘後取消）→ 重新執行。

---

## 四、未測（需要實機）

- iPhone 實機輸入（數字鍵盤、「完成」鍵）、實際錶檔（Garmin／ATMOS）設定宣告與 Early Turn 後輸出 4K 影片並存入相簿。
- 請在實機確認：02 兩欄輸入與清除、換潛次後清空、預覽拖時間軸時黃色標記出現／消失的那一格，以及輸出影片同一格是否一致。
