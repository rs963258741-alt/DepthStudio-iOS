# DepthStudio — App Store／TestFlight 上架準備

AltStore 版本（`ios-build.yml`，未簽名）照舊；App Store 版本是另一條流程（`ios-appstore.yml`，用開發者帳號簽名後上傳 App Store Connect）。兩者 Bundle ID 相同（`com.bananaflow.depthstudio`），同一支 iPhone 只能裝其中一個。

## 一、帳號審核通過後（使用者在 Apple 網站操作）

1. developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → `+` → App IDs → App：
   Bundle ID 選 Explicit，填 `com.bananaflow.depthstudio`，描述 `DepthStudio`，不用勾任何 Capability。
2. App Store Connect → Business：同意「Free Apps」協議（日後改付費時再補「Paid Apps」協議與稅務、銀行資料）。
3. App Store Connect → 我的 App → `+` → 新增 App：平台 iOS、名稱 `DepthStudio`、主要語言 繁體中文、Bundle ID 選上面那個、SKU 例如 `depthstudio-ios`、完整存取權。
4. App Store Connect → 使用者與存取 → 整合 → App Store Connect API → 產生 API 金鑰：名稱 `GitHub CI`、存取權「管理（Admin）」（雲端代管的發佈憑證只有 Admin 金鑰能用；App 管理權限會在匯出時出現 Cloud signing permission error）。下載 `AuthKey_XXXX.p8`（只能下載一次），記下 Key ID 與 Issuer ID。
5. GitHub → DepthStudio-iOS → Settings → Secrets and variables → Actions → New repository secret，新增四個（**不要貼在對話裡**）：

| 名稱 | 內容 |
|---|---|
| `ASC_ISSUER_ID` | Issuer ID |
| `ASC_KEY_ID` | Key ID |
| `ASC_PRIVATE_KEY` | `.p8` 檔用文字編輯器打開後的完整內容（含 BEGIN/END 兩行） |
| `APPLE_TEAM_ID` | developer.apple.com → Membership details 的 Team ID（10 碼） |

## 二、上傳到 TestFlight（Claude 操作）

- 推送 commit message 含 `[appstore]` 的 commit 到 `claude/**` 分支（或檔案進到 main 後用 Actions 的 Run workflow）。`[appstore check]` 只檢查簽名、不上傳。
- `scripts/appstore_build.sh`：XcodeGen → `xcodebuild archive`（自動簽名，憑證與描述檔由 API 金鑰自動建立）→ `-exportArchive`（`app-store-connect`，destination `upload`）。
- Build number = run number + 2000（App Store 專用區間，高於 AltStore 的 1000+）；版本號沿用 `project.yml` 的 `MARKETING_VERSION`。
- Info.plist 已設 `ITSAppUsesNonExemptEncryption = NO`（只用系統加密），每次上傳不需回答出口合規問題。
- 上傳後約 5–30 分鐘處理完成，TestFlight 就看得到；內部測試（自己的帳號）不需審查。

## 三、App Store 頁面資料（草稿，使用者確認後填入）

**名稱**：DepthStudio
**副標題**（30 字內）：潛水影片 × 手錶數據 HUD
**類別**：主要「攝影與錄影」，次要「運動」
**價格**：免費（之後可改付費，不需重新送審）

**宣傳文字**：
把潛水電腦錶的深度、時間、水溫做成專業 HUD，直接疊在你的自由潛水影片上。

**描述**：
DepthStudio 把潛水錶的數據變成影片上的專業 HUD，讓每一潛的深度與節奏一目了然。

深度潛水
• 匯入 Garmin FIT 或 ATMOS UDDF 潛水紀錄；Garmin 整段活動會自動分成單次潛水
• 即時深度、潛水時間、水溫、深度變化速度、深度曲線、垂直深度指示計
• 智慧同步：標出影片中的最大深度時間點即可對齊影片與手錶數據，也可進階驗證或手動微調

泳池平潛
• 標記出發、轉身、出水時間，自動計算累積距離、趟次、速率與距離／速率曲線

自由排版與輸出
• 每個欄位都能拖曳、縮放、旋轉，並調整字體顏色、陰影與對比
• 原始、1:1、4:5、9:16、16:9 多種版型，可儲存兩組常用排版
• 依原始影片畫質輸出（最高 4K、最高 120 FPS），另存新檔，不會覆蓋原始影片

隱私
• 影片與潛水紀錄都只在你的 iPhone 上處理，不上傳、不收集任何資料

**關鍵字**（100 字元內，逗號分隔）：
自由潛水,潛水,freediving,HUD,潛水錶,Garmin,ATMOS,深度,影片剪輯,泳池,平潛,dive

**隱私權政策網址**：
`https://github.com/rs963258741-alt/DepthStudio-iOS/blob/main/PRIVACY.md`
（`PRIVACY.md` 需先合併到 main；在那之前可用工作分支的同一路徑。也可以開 GitHub Pages 換成較短的網址。）

**支援網址**：`https://github.com/rs963258741-alt/DepthStudio-iOS`（或你的網站／社群頁）

**App 隱私（App Privacy）**：選「不收集資料（Data Not Collected）」。

**年齡分級問卷**：所有項目選「無」→ 4+。

**審查備註（App Review Information → Notes）**：
DepthStudio adds dive data (depth, time, temperature) from a dive computer log to a video as a HUD. No account or login is needed. To try it without your own files: open the app, choose 深度潛水 (Depth diving); the demo dive data is shown on the preview. Import any video from Photos (01), the HUD follows the video. 06 exports a new MP4 to Photos (the original video is never changed). 泳池平潛 (Pool) mode: import a video and mark the start, turn and finish times in 02.

## 四、截圖

App Store 需要 6.9 吋 iPhone 截圖（1320×2868 或 1290×2796），3–10 張。建議：
1. 深度潛水：影片＋完整 HUD（即時深度、深度曲線、指示計）
2. 02 時間同步（智慧同步）
3. 03 自由排版（拖曳欄位、吸附參考線）
4. 版型選擇（9:16、16:9）
5. 泳池平潛：距離／速率曲線
6. 輸出完成（4K、另存新檔）

用你自己的潛水影片在 iPhone 上截圖效果最好；Claude 也可以用模擬器拍示範畫面。

## 五、中國大陸上架注意

- 1.7.1 已移除「中華民國」國旗選項與圖檔。
- 中國大陸 App Store 上架通常需要 ICP 備案號（2023 年起 App Store Connect 要求填寫）；個人開發者申請較困難。建議先上架其他地區，中國大陸之後再評估。
