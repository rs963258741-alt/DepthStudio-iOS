# DepthStudio — 中國大陸 App Store 合規資訊（草稿）

用於 App Store Connect →「App 合規資訊」（China mainland compliance）。2026-12-02 依 App 實際功能整理；送出前請以 Apple 頁面上的實際題目為準，並由開發者本人確認內容屬實。

---

## 一、App 實際功能（兩份聲明的依據）

| 項目 | 實際情況 |
|---|---|
| 主要用途 | 本機影片編輯工具：把潛水電腦錶紀錄（Garmin FIT／ATMOS UDDF）中的深度、時間、水溫等數據，以 HUD 疊加在使用者自己的潛水影片上，輸出新的 MP4 |
| 網路 | App 不連線任何伺服器（無 API、無雲端、無帳號登入），所有處理都在裝置上完成 |
| 使用者內容 | 不提供發佈、分享、留言、聊天、直播、社群、新聞資訊等功能；輸出的影片只存到使用者自己的照片圖庫 |
| 個人資料 | 不收集、不上傳任何個人資料；無廣告、無分析、無追蹤 |
| AI 相關 | 泳池模式有「AI 動作分析」：使用 Apple 系統內建的 Vision 框架（光流、人體／物體偵測）在裝置上分析游泳者的移動，只用來估算速率曲線的形狀。**不生成、不合成任何文字、圖片、音訊、影片或人臉／人聲**，也不使用任何大型語言模型或第三方 AI 模型 |

---

## 二、AIGC 服務聲明（人工智慧生成或合成內容）

**建議回答：本 App 不提供生成式人工智慧（AIGC）服務。**

聲明文字（可直接貼上）：

> 本 App「DepthStudio」為在裝置本機執行的潛水影片數據疊加工具，不向公眾提供生成式人工智慧服務，不提供文字、圖片、音訊、影片等內容的生成或合成功能，亦不提供人臉、人聲的生成、替換或編輯功能。App 未接入任何大型語言模型或第三方生成式 AI 模型，亦無需辦理生成式人工智慧服務備案或深度合成演算法備案。
>
> App 中的「動作分析」功能僅使用 Apple iOS 系統內建的 Vision 框架，在使用者裝置上分析使用者自行匯入的影片中游泳者的位移，以估算速率曲線；此功能不產生任何新內容，分析結果不離開裝置。

English (if an English field is required):

> DepthStudio is an on-device tool that overlays dive-computer data on the user's own diving videos. It does not provide generative AI services to the public: it does not generate or synthesize text, images, audio or video, and does not generate, swap or edit faces or voices. It uses no large language model and no third-party generative AI model, so no generative AI service filing or deep-synthesis algorithm filing applies. The "motion analysis" feature uses Apple's built-in Vision framework on the device only to estimate a swimmer's movement in the user's own video for a speed curve; it creates no new content and its results never leave the device.

---

## 三、安全性評估

依《具有輿論屬性或社會動員能力的互聯網信息服務安全評估規定》，需要做安全評估的是提供論壇、部落格、微博、聊天室、通訊群組、公眾帳號、短影音、直播、資訊分享等，具有輿論屬性或社會動員能力的網路資訊服務。

**建議回答：本 App 不具輿論屬性或社會動員能力，不屬於須進行安全評估的服務。**

聲明文字（可直接貼上）：

> 本 App「DepthStudio」不提供任何網路資訊服務：App 不連線伺服器，無使用者註冊與登入，不提供資訊發佈、評論、轉發、聊天、群組、直播、短影音分享或新聞資訊等功能，使用者之間無法透過本 App 互動或傳播資訊。App 所有功能均在使用者裝置本機完成，處理的影片與潛水紀錄僅為使用者自行匯入的檔案，輸出結果僅儲存於使用者自己的照片圖庫。因此本 App 不具輿論屬性或社會動員能力，不屬於《具有輿論屬性或社會動員能力的互聯網信息服務安全評估規定》所規範須進行安全評估的服務。

English:

> DepthStudio provides no online information service: it does not connect to any server, has no accounts, and offers no posting, commenting, sharing, chat, groups, live streaming, short-video sharing or news features; users cannot interact or spread information through the app. Everything runs on the user's device on files the user imports, and output is saved only to the user's own photo library. The app therefore has no public-opinion attributes or social-mobilization capability and is not a service that requires a security assessment under the PRC Provisions on Security Assessment of Internet Information Services with Public Opinion Attributes or Social Mobilization Capability.

### 自評報告（若 Apple 頁面要求上傳報告檔案）

《DepthStudio 安全自評報告》

1. **基本資訊**：App 名稱 DepthStudio；Bundle ID com.bananaflow.depthstudio；開發者：（填開發者名稱）；版本 1.7.3；評估日期：（填日期）。
2. **服務類型**：本機影片編輯工具，不提供網路資訊服務（見上方功能表）。
3. **是否具有輿論屬性或社會動員能力**：否。無資訊發佈、傳播、互動功能；無伺服器、無帳號。
4. **資料處理**：不收集個人資料；影片、潛水紀錄、設定只存於裝置；照片權限只用於「新增」輸出影片。
5. **生成式 AI**：無（見第二節）。
6. **安全措施**：App 不開放任何網路介面；匯入檔案僅作唯讀解析；原始影片不被修改。
7. **結論**：本 App 不屬於須辦理安全評估或演算法／生成式 AI 備案的服務。日後若新增網路、分享或生成式 AI 功能，將在上線前依規定重新評估並辦理相關手續。

---

## 四、提醒

- 以上是依 App 功能整理的聲明草稿，不是主管機關核發的證明。若 Apple 的表單只接受「已完成評估的證明」（而沒有「不適用」選項），代表需要在國家網信辦相關平台實際辦理，通常需要中國大陸主體與 ICP 備案，個人開發者較難完成。
- 中國大陸 App Store 另需 **ICP 備案號**（App 不連網也常被要求填寫）。
- 依目前報導，未通過驗證時，新版本仍可在其他地區上架，只是不會出現在中國大陸 App Store。
