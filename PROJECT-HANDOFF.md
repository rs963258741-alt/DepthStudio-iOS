# Depth Studio iOS — 專案交接（目前版本 1.7.0）

給下一個對話視窗的 Claude：先讀這份，再讀 `CLAUDE.md`（完整開發與發佈守則）。

## 目前狀態（2026-11-29）

| 項目 | 內容 |
|---|---|
| 最新發佈 | **1.7.0（build 1051）**：https://github.com/rs963258741-alt/DepthStudio-iOS/releases/tag/v1.7.0-build.1051 |
| 程式所在 | GitHub `rs963258741-alt/DepthStudio-iOS`，分支 `claude/diving-app-workflow-6tzj8r`（所有版本都在這個分支開發與發佈） |
| AltStore 來源 | `https://github.com/rs963258741-alt/DepthStudio-iOS/releases/latest/download/altstore-source.json` |
| 編譯／發佈 | GitHub Actions：`ios-build.yml`（workflow_dispatch，`notes` + `publish: "true"` 發佈）、`ios-tests.yml`（模擬器測試） |

## 新對話開始時

1. 若對話已連上 GitHub repo：直接 checkout 分支 `claude/diving-app-workflow-6tzj8r`，以 repo 內容為準（比上傳的壓縮檔新）。
2. 若只有上傳的壓縮檔：解壓後的資料夾含 `.git`（完整歷史），push 前先 `git fetch` 確認遠端沒有更新的 commit。
3. 讀 `CLAUDE.md`，依「改程式 → 本機測試 → push → CI 測試 → 發佈 → 回報」流程進行。
4. 修改前先備份（`git tag backup/before-<版本>` 或 `git bundle`），不要影響既有功能。

## 使用者的工作偏好

- 使用者只描述想要的功能／修正，以繁體中文溝通；其餘（實作、測試、發佈）由 Claude 完成。
- 「測試通過直接發佈並回報」：更新的部分測試通過即可發佈；使用者表示不需每次都做完整功能測試（1.7.0 起），除非另外要求。
- 回報內容：Release 連結、變更摘要、根本原因（若是修 bug）、測試結果、需要實機驗證的項目。
- 不要在 commit／程式中寫模型名稱；使用者提供的原始手錶檔案（含 GPS、序號）不要 commit，只能用去識別化的版本。

## 版本歷程（重點）

- 1.5：Smart Sync（智慧／進階／手動同步）、固定預覽、另存新檔。
- 1.6：說明文字預設隱藏（「?」按鈕）、高影格率輸出修正（59.94／60／120 FPS、4K60 用 HEVC）。字體調整功能依使用者指示放棄。
- 1.7：數值與標籤合併成同一區塊；移除多個欄位；02 同步區塊精簡；拖曳在各版型手感一致（觸控範圍、固定吸附距離、`liveDrag`、`drawOrder`）；泳池 HUD 可拖曳；Garmin 多潛 FIT 自動分潛（`DiveSession.swift`）。

## 1.7.0 測試紀錄

- 針對性測試全部通過：Version17Tests（含使用者 Garmin 檔去識別化 fixture：10 潛，最深 35.956 m）、ExportPipelineTests、HUDLayoutUITests（兩種模式 × 五種版型拖曳）、Round3UITests（浮動預覽等比例）。
- 完整測試（修正前兩輪）：各 102 項中 100 通過，2 項（浮動預覽比例）失敗 → 已修正並重測通過；修正後未再跑完整測試（使用者同意）。

## 待使用者實機確認

- 各版型拖曳手感（特別是泳池平潛）。
- 匯入 Garmin FIT、切換「選擇潛水」。
- 輸出影片存入相簿、4K 輸出。

## 尚未實作（之前提過的下一階段）

- 泳池平潛：AI 人體與背景追蹤、浮動速率、任意時間點距離校正（V1.1／V1.2），踢動頻率與滑行效率（V2.0）。
- 泳池平潛目前不讀手錶數據（V1 設計）。
