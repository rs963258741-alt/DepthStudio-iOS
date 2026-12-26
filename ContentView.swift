import SwiftUI
import UIKit
import Combine
import AVKit
import UniformTypeIdentifiers
import PhotosUI
import CoreTransferable
import Photos

enum DepthStudioColors {
    static let background = Color(red: 0.025, green: 0.055, blue: 0.08)
    static let card = Color(red: 0.045, green: 0.085, blue: 0.105)
    static let cyan = Color(red: 0.24, green: 0.87, blue: 0.97)
    static let muted = Color(red: 0.55, green: 0.70, blue: 0.75)
}

/// PhotosPicker's temporary movie URL is copied while the transfer remains valid.
/// Shared by the depth and pool screens. The copy is what the app works on; the video in
/// Photos is never changed. `originalName` (e.g. IMG_1234.MOV) names the exports.
struct ImportedMovie: Transferable {
    let url: URL
    var originalName: String? = nil
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let source = received.file
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("DepthStudio-\(UUID().uuidString)")
                .appendingPathExtension(ext)
            try FileManager.default.copyItem(at: source, to: destination)
            return ImportedMovie(url: destination, originalName: source.lastPathComponent)
        }
    }
}

private enum FileImportKind: Equatable { case diveLog, video }

/// 深度潛水 mode (the original V8.18 screen).
struct ContentView: View {
    /// Returns to the mode picker. Nil when shown on its own (e.g. previews).
    var onSwitchMode: (() -> Void)? = nil
    @State private var confirmingModeSwitch = false

    @State private var hudSettings = HUDSettings.load()
    @State private var selectedHUDItem = "depthValue"
    @State private var isEditingLayout = true
    @State private var editorExpanded = true
    @State private var identityExpanded = false
    @State private var visibilityExpanded = false

    @State private var showingFileImporter = false
    @State private var fileImportKind: FileImportKind?
    @State private var selectedPhotoVideo: PhotosPickerItem?
    @State private var diveRecord: DiveRecord? = Self.demoDiveRecord
    @State private var diveLogFileName: String? = "V8.18 示範資料"
    /// The dives of a session log (a Garmin FIT of a whole freediving session), when it
    /// holds more than one; the shown dive is chosen in 02 (1.7).
    @State private var sessionDives: [DiveSessionSplitter.Dive] = []
    @State private var selectedDiveNumber = 0
    @State private var diveLogFormat: String? = "示範潛水紀錄"
    @State private var videoURL: URL?
    /// The imported video's own file name (e.g. DJI_20261128.mp4), used to name exports.
    @State private var videoOriginalName: String?
    /// Not observed here on purpose: only the views that show the playback time read it.
    @State private var playback = PlaybackController()
    /// 時間同步 (智慧／進階／手動): the one offset the previews and the export use.
    /// Reset whenever the video or the dive log changes.
    @State private var syncState = DiveSyncState()
    /// 1.8: where the HUD's dive comes from — the watch log (with its sync) or the manual
    /// nodes. Switching keeps the other one as it is.
    @State private var dataSource: DepthDataSource = .watch
    @State private var confirmingManualNodes = false
    @State private var manualNodes = DepthManualNodes()
    /// 1.8.1: 宣告深度 and Early Turn of the watch log's dive being edited (kept across the
    /// three sync modes; another log or another dive starts empty).
    @State private var watchTurn = WatchTurnInputs()
    @State private var summaryExpanded = false
    /// The docked preview shows while the main preview has scrolled away and the sync
    /// settings fill the screen.
    @State private var previewScrolledAway = false
    @State private var syncFillsScreen = false
    @State private var keyboardShown = false
    @State private var outputAspect: OutputAspect = .original
    @State private var showingFloatingPreview = false
    /// 1.8: the floating preview's size and place, kept while this screen is open.
    @State private var floatingPlacement = FloatingPreviewPlacement()
    /// Preset slot (1 or 2) waiting for 「設為預設」 confirmation.
    @State private var confirmingPresetSlot: Int?
    @State private var savedPresetSlots = HUDSettings.savedPresetSlots()

    @State private var statusMessage = "已載入示範潛水資料。請匯入 iPhone 照片中的影片及你的 FIT／UDDF 紀錄。"
    @State private var errorMessage: String?
    @State private var isImportingDiveLog = false
    @State private var isImportingVideo = false
    /// 1.8.2: the export runs in the app-wide job manager (it outlives this screen and
    /// may continue in the background); this screen starts it and shows its state.
    private var exportJobs: ExportJobManager { .shared }
    private var exportJob: ExportJob? { exportJobs.job(for: .dive) }
    private var isExporting: Bool { exportJob?.phase.isRunning ?? false }

    private var diveLogContentTypes: [UTType] {
        var types: [UTType] = [.data, .xml]
        if let fit = UTType(filenameExtension: "fit", conformingTo: .data) { types.append(fit) }
        if let uddf = UTType(filenameExtension: "uddf", conformingTo: .data) { types.append(uddf) }
        return types
    }

    private var videoContentTypes: [UTType] { [.movie, .mpeg4Movie, .quickTimeMovie] }
    private var canExport: Bool { videoURL != nil && (hudRecord?.samples.count ?? 0) >= 2 && !exportJobs.isBusy }
    /// The manual-node dive, when that source is chosen and the nodes are complete and valid.
    private var manualProfile: ManualDiveProfile? {
        guard dataSource == .manual else { return nil }
        return manualNodes.profile(videoDuration: playback.hasVideo && playback.duration > 0 ? playback.duration : nil)
    }
    /// The dive the HUD, the chart, the gauge and the export show (1.8): the watch log, or
    /// the manual nodes' worked-out dive (nil while they are incomplete or invalid).
    private var hudRecord: DiveRecord? {
        dataSource == .manual ? manualProfile.map { ManualRecordCache.shared.record(for: $0) } : diveRecord
    }
    /// The declared depth and Early Turn of the dive the HUD shows (1.8.1).
    private var turnPlan: EarlyTurnPlan {
        if dataSource == .manual {
            return EarlyTurnRules.manualPlan(declared: DepthEntry(manualNodes.declaredText), profile: manualProfile)
        }
        return EarlyTurnRules.watchPlan(watchTurn, samples: diveRecord?.samples ?? [])
    }
    /// Fields without a source: the manual nodes have no water temperature.
    private var hiddenHUDIDs: Set<String> { dataSource == .manual ? ["tempValue"] : [] }
    private var maximumDepth: Double { hudRecord?.maximumDepthMeters ?? hudRecord?.samples.map(\.depthMeters).max() ?? 10 }
    private var deviceName: String { diveRecord?.computerModel ?? "DEPTH STUDIO" }
    /// The gauge's scale covers the deepest sample (like the stage and the export).
    private var gaugeMaximumDepth: Double { max(maximumDepth, hudRecord?.samples.map(\.depthMeters).max() ?? 0) }
    /// Width ÷ height of the preview stage and of the export.
    private var stageRatio: CGFloat {
        playback.hasVideo ? outputAspect.ratio(source: playback.videoAspect) : 9.0 / 16.0
    }
    private var demoReading: DiveReading? {
        hudRecord.flatMap { (try? DiveDataInterpolator(samples: $0.samples))?.reading(at: stillReadingTime) }
    }
    /// Moments of the current dive log (maximum depth, descent, surface) for syncing.
    private var landmarks: DiveLogLandmarks? { diveRecord.flatMap { DiveLogLandmarks(samples: $0.samples) } }
    /// The sync of the stage, the floating and docked previews and the export.
    /// The time of the still HUD shown before a video is loaded: the demo's 11.8 s, or the
    /// manual dive's deepest point.
    private var stillReadingTime: Double { manualProfile.map { $0.bottomTime - $0.startTime } ?? 11.8 }
    /// Video time → dive time for the HUD: the watch sync, or (manual nodes) video − t₀.
    private var currentSync: TimelineSync { manualProfile?.sync ?? syncState.timelineSync }
    /// 1.9 (V2 item 02): the surfacing in video time — the manual 「回到水面」 node, or the
    /// selected dive's surfacing through the current sync (every sync mode); nil when there
    /// is no reliable end.
    private var surfacingVideoTime: Double? {
        if dataSource == .manual { return manualProfile?.surfaceTime }
        guard let record = diveRecord else { return nil }
        return DiveSurfacing.videoTime(samples: record.samples, sync: self.currentSync)
    }
    /// From this video time on, the whole HUD is hidden (preview and export); nil while the
    /// switch is off or the surfacing is unknown (the HUD then shows as before).
    private var hudHideTime: Double? { hudSettings.hidesAfterSurfacing ? surfacingVideoTime : nil }
    /// 1.9 (V2 item 03): the Reels guide is drawn on a 9:16 stage only.
    private var showsReelsGuide: Bool { hudSettings.showsReelsSafeArea && ReelsSafeArea.applies(toRatio: stageRatio) }
    private var showsDockedPreview: Bool {
        playback.hasVideo && previewScrolledAway && syncFillsScreen && !showingFloatingPreview && !keyboardShown
    }

    var body: some View {
        ZStack {
            DepthStudioColors.background.ignoresSafeArea()

            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header
                        importSection
                        previewSection
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .named("depthScroll")).maxY < 8
                            } action: { previewScrolledAway = $0 }
                        syncSection
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .named("depthScroll")).maxY > 420
                            } action: { syncFillsScreen = $0 }
                        hudAppearanceSection
                        visibilitySection
                        identitySection
                        exportSection
                        statusSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 34)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .scrollIndicators(.hidden)
                .coordinateSpace(.named("depthScroll"))
                .toolbar(.hidden, for: .navigationBar)
                .background(.clear)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.clear)
        }
        .overlay(alignment: .top) {
            if showsDockedPreview {
                DockedPreviewPanel(aspect: stageRatio, playback: playback) {
                    DiveFloatingPreview(
                        playback: playback,
                        samples: hudRecord?.samples ?? [],
                        sync: currentSync,
                        demoReading: demoReading,
                        maximumDepth: maximumDepth,
                        deviceName: deviceName,
                        settings: hudSettings,
                        hiddenIDs: hiddenHUDIDs,
                        turnPlan: turnPlan,
                        hideHUDFrom: hudHideTime
                    )
                }
                .padding(.top, 6)
                .transition(.opacity)
            }
        }
        // While typing (e.g. the offset), the keyboard and the dock would leave little room.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
        .overlay {
            if showingFloatingPreview {
                FloatingPreviewPanel(aspect: stageRatio, playback: playback, placement: $floatingPlacement,
                                     onClose: { showingFloatingPreview = false }) {
                    DiveFloatingPreview(
                        playback: playback,
                        samples: hudRecord?.samples ?? [],
                        sync: currentSync,
                        demoReading: demoReading,
                        maximumDepth: maximumDepth,
                        deviceName: deviceName,
                        settings: hudSettings,
                        hiddenIDs: hiddenHUDIDs,
                        turnPlan: turnPlan,
                        hideHUDFrom: hudHideTime
                    )
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DepthStudioColors.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onDisappear { playback.unload() }
        .confirmationDialog("將目前排版設為預設\(confirmingPresetSlot ?? 1)？", isPresented: presetConfirmationShown,
                            titleVisibility: .visible, presenting: confirmingPresetSlot) { slot in
            Button("設為預設\(slot)") { savePreset(slot) }
            Button("取消", role: .cancel) {}
        } message: { slot in
            Text(slot == 1
                 ? "儲存目前的位置、大小、旋轉、顯示欄位與字體顏色／陰影／對比。之後按「預設1」或「恢復預設位置」就會回到這個排版，重新啟動 App 也一樣。"
                 : "儲存目前的位置、大小、旋轉、顯示欄位與字體顏色／陰影／對比。之後按「預設2」就會套用這個排版，重新啟動 App 也一樣。")
        }
        .confirmationDialog("切換潛水模式？", isPresented: $confirmingModeSwitch, titleVisibility: .visible) {
            Button("回到模式選擇") { onSwitchMode?() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("目前匯入的影片與潛水紀錄不會保留；HUD 外觀設定會保留。")
        }
        .fileImporter(isPresented: $showingFileImporter,
                      allowedContentTypes: fileImportKind == .video ? videoContentTypes : diveLogContentTypes) { result in
            guard let kind = fileImportKind else { return }
            fileImportKind = nil
            switch kind {
            case .diveLog: loadDiveLog(result)
            case .video: loadVideo(result)
            }
        }
        .onChange(of: selectedPhotoVideo) { _, item in
            guard let item else { return }
            Task { await importVideoFromPhotos(item) }
        }
        .onChange(of: hudSettings) { _, newValue in newValue.save() }
        .onChange(of: hudSettings.displayName) { _, newValue in
            if newValue.count > 30 { hudSettings.displayName = String(newValue.prefix(30)) }
        }
        .task { await loadSampleVideoForUITests() }
    }

    private var presetConfirmationShown: Binding<Bool> {
        Binding(get: { confirmingPresetSlot != nil }, set: { if !$0 { confirmingPresetSlot = nil } })
    }

    /// UI tests start with a generated video (launch argument -uitest-sample-video).
    private func loadSampleVideoForUITests() async {
        #if DEBUG
        // -uitest-session-log: a generated session of three dives, like a Garmin FIT (1.7).
        if UITestSupport.loadsSessionLog, sessionDives.isEmpty {
            let dives = DiveSessionSplitter.dives(in: UITestSupport.sessionDiveRecord)
            if let dive = dives.isEmpty ? nil : dives[DiveSessionSplitter.defaultIndex(of: dives)] {
                sessionDives = dives
                selectedDiveNumber = dive.number
                diveRecord = dive.record
                syncState.reset()
                watchTurn = WatchTurnInputs()
                diveLogFileName = "uitest-session.fit"
                diveLogFormat = "Garmin FIT"
            }
        }
        guard UITestSupport.loadsSampleVideo, videoURL == nil,
              let url = try? await UITestSupport.sampleVideoURL() else { return }
        applyImportedVideo(url, displayName: url.lastPathComponent)
        #endif
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("DEPTH STUDIO")
                    .font(.system(size: 25, weight: .black, design: .rounded))
                    .tracking(1.2).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text("DIVE DATA · VIDEO STUDIO")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.2).foregroundStyle(DepthStudioColors.cyan)
            }
            Spacer()
            if onSwitchMode != nil {
                HStack(spacing: 6) {
                    ModeSwitchButton(title: "深度潛水") { confirmingModeSwitch = true }
                    HelpToggleButton()
                }
            }
            Image("JiaoliuLogo")
                .resizable().scaledToFit()
                .frame(width: 54, height: 46)
                .accessibilityLabel("蕉流自潛")
        }
        .padding(.vertical, 5)
    }

    private var importSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("01 / 匯入素材", subtitle: "支援 iPhone 照片影片、MP4／MOV、ATMOS UDDF 及 Garmin FIT。")
            HStack(alignment: .top, spacing: 10) {
                importCard(title: "匯入潛水紀錄",
                           subtitle: isImportingDiveLog ? "正在解析數據…" : (diveLogFileName ?? "Garmin FIT / ATMOS UDDF"),
                           subtitleIsHelp: !isImportingDiveLog && diveLogFileName == nil,
                           icon: "waveform.path", loading: isImportingDiveLog) {
                    beginFileImport(.diveLog)
                }
                PhotosPicker(selection: $selectedPhotoVideo, matching: .videos, preferredItemEncoding: .current,
                         photoLibrary: .shared()) {
                    importCardLabel(title: "從照片匯入影片",
                                    subtitle: isImportingVideo ? "正在載入影片…" : (videoOriginalName ?? videoURL?.lastPathComponent ?? "直接選擇 iPhone 相簿影片"),
                                    subtitleIsHelp: !isImportingVideo && videoOriginalName == nil && videoURL == nil,
                                    icon: "photo.on.rectangle", loading: isImportingVideo)
                }
                .buttonStyle(.plain)
                .disabled(isImportingVideo)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button { beginFileImport(.video) } label: {
                    Label("或從檔案 App 選取影片", systemImage: "folder")
                        .font(.footnote.weight(.semibold)).foregroundStyle(DepthStudioColors.cyan)
                }
                .buttonStyle(.plain)
                Spacer()
                Button { loadDemoData() } label: {
                    Label("載入示範資料", systemImage: "waveform.path.ecg")
                        .font(.footnote.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("影像與 HUD 預覽", subtitle: "排版開啟時可直接拖曳任一 HUD 欄位；點選後可在 03 調整大小與旋轉。")
            layoutButtons

            if playback.hasVideo {
                VStack(alignment: .leading, spacing: 6) {
                    Text("輸出版型").font(.caption.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                    OutputAspectPicker(selection: $outputAspect)
                }
                DiveStageView(
                    playback: playback,
                    samples: hudRecord?.samples ?? [],
                    sync: currentSync,
                    maximumDepth: maximumDepth,
                    deviceName: deviceName,
                    settings: $hudSettings,
                    selectedHUDItem: $selectedHUDItem,
                    isEditing: isEditingLayout,
                    hiddenIDs: hiddenHUDIDs,
                    turnPlan: turnPlan,
                    hideHUDFrom: hudHideTime,
                    showsSafeArea: showsReelsGuide
                )
                .aspectRatio(stageRatio, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(DepthStudioColors.cyan.opacity(0.25), lineWidth: 1))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("previewStage")
                PlaybackControls(playback: playback)
            } else {
                GeometryReader { proxy in
                    ZStack {
                        LinearGradient(colors: [Color(red: 0.04, green: 0.20, blue: 0.28),
                                                Color(red: 0.015, green: 0.055, blue: 0.085)],
                                       startPoint: .top, endPoint: .bottom)
                        VStack(spacing: 8) {
                            Image(systemName: "video.badge.plus")
                                .font(.system(size: 30, weight: .light)).foregroundStyle(DepthStudioColors.cyan)
                            Text("匯入潛水影片以開始預覽")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text("HUD 位置可先在畫面上調整")
                                .font(.caption).foregroundStyle(DepthStudioColors.muted)
                                .helpText()
                        }
                    }
                    .overlay {
                        if let record = hudRecord {
                            DiveHUDOverlay(
                                reading: (try? DiveDataInterpolator(samples: record.samples))?.reading(at: stillReadingTime),
                                samples: record.samples,
                                maximumDepth: maximumDepth,
                                deviceName: deviceName,
                                settings: $hudSettings,
                                selectedItem: $selectedHUDItem,
                                isEditing: isEditingLayout,
                                hiddenIDs: hiddenHUDIDs,
                                turnPlan: turnPlan,
                                showsSafeArea: showsReelsGuide
                            )
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(DepthStudioColors.cyan.opacity(0.25), lineWidth: 1))
                }
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("previewStage")
            }
        }
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var layoutButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    isEditingLayout.toggle()
                } label: {
                    Label(isEditingLayout ? "排版：開" : "排版：關", systemImage: isEditingLayout ? "hand.draw.fill" : "hand.draw")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isEditingLayout ? .black : DepthStudioColors.cyan)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(isEditingLayout ? DepthStudioColors.cyan : DepthStudioColors.background, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("layout.toggle")
                Spacer(minLength: 0)
            }
            HUDPresetButtons(savedSlots: savedPresetSlots,
                             onSave: { confirmingPresetSlot = $0 },
                             onApply: applyPreset)
        }
    }

    private var hudAppearanceSection: some View {
        DisclosureGroup(isExpanded: $editorExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $isEditingLayout) {
                    Label("開啟任意排版", systemImage: "hand.draw")
                        .font(.subheadline.weight(.semibold))
                }
                .tint(DepthStudioColors.cyan)
                .accessibilityIdentifier("layout.freeToggle")
                Text("與預覽區的「排版」按鈕同步；開啟後所有 HUD 欄位都可以直接拖曳。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .helpText()

                Picker("目前編輯項目", selection: $selectedHUDItem) {
                    ForEach(HUDItemDefinition.all) { item in Text(item.title).tag(item.id) }
                }
                .pickerStyle(.menu)

                sliderRow("項目大小", value: selectedScaleBinding, range: 0.3...3.0, suffix: "%", multiplier: 100)
                sliderRow("旋轉角度", value: selectedRotationBinding, range: 0...359, suffix: "°")

                HStack(spacing: 8) {
                    ForEach([0.0, 90.0, 180.0, 270.0], id: \.self) { angle in
                        Button("\(Int(angle))°") { setSelectedRotation(angle) }
                            .buttonStyle(.bordered).tint(DepthStudioColors.cyan)
                    }
                }
                HStack(spacing: 8) {
                    Button("逆時針 90°") { setSelectedRotation(currentRotation - 90) }
                    Button("順時針 90°") { setSelectedRotation(currentRotation + 90) }
                    Button("重設此項目") {
                        hudSettings.transforms[selectedHUDItem] = HUDTransform()
                        hudSettings.save()
                    }
                }
                .buttonStyle(.bordered).tint(DepthStudioColors.muted)

                if selectedHUDItem == "depthGauge" {
                    Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                    DepthGaugeOptionsEditor(mirrored: $hudSettings.gaugeMirrored)
                }
                if selectedHUDItem == "profileBlock" {
                    Text("排版開啟時，拖曳曲線左右兩邊的中點只改寬度、上下兩邊的中點只改高度（另一邊固定）；拖曳角點或雙指縮放維持比例。")
                        .font(.caption2).foregroundStyle(.secondary)
                        .helpText()
                }

                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                HUDStyleEditor(itemTitle: HUDItemDefinition.all.first { $0.id == selectedHUDItem }?.title ?? "",
                               style: selectedStyleBinding,
                               originalColor: HUDSettings.originalColor(for: selectedHUDItem),
                               onApplyToAll: applySelectedStyleToAll)

                Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
                sliderRow("HUD 透明度", value: $hudSettings.opacity, range: 0.2...1.0, suffix: "%", multiplier: 100, id: "hud.opacitySlider")
                sliderRow("HUD 字體大小", value: $hudSettings.fontScale, range: 0.7...1.4, suffix: "%", multiplier: 100, id: "hud.fontScaleSlider")
                sliderRow("HUD 整體垂直偏移", value: $hudSettings.verticalOffset, range: -15...25, suffix: "%")
                surfacingAndReelsSwitches
                HStack {
                    Button("恢復預設位置") {
                        hudSettings.resetLayout()
                        hudSettings.save()
                    }
                    .buttonStyle(.bordered).tint(DepthStudioColors.cyan)
                    Button("重設外觀") {
                        hudSettings = HUDSettings()
                        hudSettings.resetLayout()
                        hudSettings.save()
                    }
                    .buttonStyle(.bordered).tint(DepthStudioColors.muted)
                }
                HStack(spacing: 8) {
                    Text(savedPresetSlots.contains(1) ? "目前預設：預設1（你設定的排版）" : "目前預設：原廠排版")
                        .font(.caption2).foregroundStyle(DepthStudioColors.muted)
                    if savedPresetSlots.contains(1) {
                        Button("改回原廠預設") {
                            HUDSettings.clearCustomDefaultLayout()
                            savedPresetSlots = HUDSettings.savedPresetSlots()
                            statusMessage = "已清除預設1；「恢復預設位置」會回到原廠排版。"
                        }
                        .font(.caption2)
                        .buttonStyle(.bordered).tint(DepthStudioColors.muted)
                    }
                }
                Text("排版模式開啟時，直接拖曳預覽中的任一 HUD 欄位；位置會依畫面比例儲存，項目中心會吸附到畫面正中央（依目前版型）及其他可見欄位。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .helpText()
            }
            .padding(.top, 10)
        } label: {
            sectionHeader("03 / HUD 外觀與自由排版", subtitle: "每個欄位可獨立移動、縮放與旋轉。")
        }
        .tint(DepthStudioColors.cyan)
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var visibilitySection: some View {
        DisclosureGroup(isExpanded: $visibilityExpanded) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("全部顯示") { hudSettings.setAllVisible(true) }
                    Button("全部隱藏") { hudSettings.setAllVisible(false) }
                }
                .buttonStyle(.bordered).tint(DepthStudioColors.cyan)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                    ForEach(HUDItemDefinition.all) { item in
                        Toggle(item.title, isOn: visibilityBinding(for: item.id))
                            .font(.caption)
                            .tint(DepthStudioColors.cyan)
                            .toggleStyle(.switch)
                            .accessibilityIdentifier("visibility.\(item.id)")
                    }
                }
            }
            .padding(.top, 10)
        } label: {
            sectionHeader("04 / HUD 資訊顯示與隱藏", subtitle: "單獨隱藏不會影響其他資訊欄位。")
        }
        .tint(DepthStudioColors.cyan)
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var identitySection: some View {
        DisclosureGroup(isExpanded: $identityExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                TextField("姓名（最多 30 字）", text: $hudSettings.displayName)
                    .onChange(of: hudSettings.displayName) { _, newValue in
                        if newValue.count > 30 { hudSettings.displayName = String(newValue.prefix(30)) }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(11)
                    .background(DepthStudioColors.background, in: RoundedRectangle(cornerRadius: 10))
                Picker("國家／地區", selection: $hudSettings.country) {
                    ForEach(HUDCountryOption.all) { option in Text(option.title).tag(option.id) }
                }
                Picker("潛水種類", selection: $hudSettings.divingType) {
                    ForEach(HUDSettings.diveTypes, id: \.self) { type in Text(type).tag(type) }
                }
                sliderRow("姓名、國旗與潛水種類共同大小", value: $hudSettings.identityScale, range: 0.6...1.8, suffix: "%", multiplier: 100)
                Text("國旗、姓名及潛水種類會作為同一組一起移動、縮放與旋轉。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .helpText()
            }
            .padding(.top, 10)
        } label: {
            sectionHeader("05 / 姓名與國家旗幟", subtitle: "支援七個國家／地區及六種潛水種類。")
        }
        .tint(DepthStudioColors.cyan)
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    /// 02: the dive summary (collapsed to one line) and the time sync, right under the
    /// preview so the video stays in view while marking times.
    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("02 / 潛水紀錄摘要與時間同步", subtitle: "選擇同步模式，一邊看影片一邊擷取時間點。")
            dataSourcePicker
            if dataSource == .manual {
                ManualNodesPanel(nodes: $manualNodes, playback: playback)
            } else {
                if sessionDives.count >= 2 { divePicker }
                if let diveRecord {
                    DisclosureGroup(isExpanded: $summaryExpanded) {
                        diveSummary(diveRecord).padding(.top, 8)
                    } label: {
                        Text(summaryLine(diveRecord))
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(DepthStudioColors.cyan)
                            .accessibilityIdentifier("summary.line")
                    }
                    .tint(DepthStudioColors.cyan)
                    .accessibilityIdentifier("summary.toggle")
                }
                if diveRecord != nil { WatchEarlyTurnFields(inputs: $watchTurn, plan: turnPlan) }
                DiveSyncPanel(state: $syncState, landmarks: landmarks, samples: diveRecord?.samples ?? [],
                              playback: playback, videoURL: videoURL)
            }
        }
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
    }

    /// 1.8: 手錶數據 or 手動節點（無需手錶）. Entering the manual nodes always asks first;
    /// 取消 keeps the current source. The watch log and its sync are kept either way.
    private var dataSourcePicker: some View {
        HStack(spacing: 6) {
            ForEach(DepthDataSource.allCases) { source in
                Button {
                    if source == .manual, dataSource != .manual {
                        confirmingManualNodes = true
                    } else {
                        dataSource = source
                    }
                } label: {
                    Text(source.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .foregroundStyle(dataSource == source ? Color.black : Color.white)
                        .background(dataSource == source ? DepthStudioColors.cyan : Color.white.opacity(0.10),
                                    in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityValue(dataSource == source ? "1" : "0")
                .accessibilityIdentifier("source.\(source.rawValue)")
            }
        }
        .alert("手動節點（無需手錶）", isPresented: $confirmingManualNodes) {
            Button("取消", role: .cancel) {}
            Button("繼續") { dataSource = .manual }
        } message: {
            Text(DepthDataSource.manualReminder)
        }
    }

    /// Which dive of a session log is used (Garmin FIT with several dives).
    private var divePicker: some View {
        HStack(spacing: 8) {
            Text("選擇潛水").font(.caption.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
            Spacer(minLength: 4)
            Menu {
                Picker("選擇潛水", selection: Binding(get: { selectedDiveNumber }, set: selectDive)) {
                    ForEach(sessionDives, id: \.number) { dive in
                        Text(DiveSessionSplitter.title(of: dive)).tag(dive.number)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 5) {
                    Text(sessionDives.first { $0.number == selectedDiveNumber }.map(DiveSessionSplitter.title) ?? "")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(DepthStudioColors.cyan)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(DepthStudioColors.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityIdentifier("dive.select")
            .accessibilityLabel("選擇潛水")
            .accessibilityValue(sessionDives.first { $0.number == selectedDiveNumber }.map(DiveSessionSplitter.title) ?? "")
        }
    }

    private func selectDive(_ number: Int) {
        guard number != selectedDiveNumber, let dive = sessionDives.first(where: { $0.number == number }) else { return }
        selectedDiveNumber = number
        diveRecord = dive.record
        // The sync of the previous dive does not apply to this one, nor its declared depth
        // and Early Turn (1.8.1).
        syncState.reset()
        watchTurn = WatchTurnInputs()
        statusMessage = "已切換到第 \(dive.number) 潛（最大 \(String(format: "%.1f", dive.maximumDepth)) m）。請重新設定時間同步。"
    }

    /// 「最大深度 30.0 m｜潛水時間 01:05」
    private func summaryLine(_ record: DiveRecord) -> String {
        let depth = record.maximumDepthMeters ?? record.samples.map(\.depthMeters).max() ?? 0
        let duration = record.durationSeconds ?? record.samples.map(\.elapsedSeconds).max() ?? 0
        return "潛水紀錄摘要：最大深度 \(String(format: "%.1f m", depth))｜潛水時間 \(timeLabel(duration))"
    }

    private var exportSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("06 / 輸出影片", subtitle: "依來源影片的畫質輸出新的 MP4，依選擇的版型裁切，保留來源影像與音訊。")
            Text(outputSpecText)
                .font(.caption.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                .accessibilityIdentifier("export.spec")
            Button(action: exportVideo) {
                HStack {
                    if isExporting { ProgressView().tint(.black) }
                    Image(systemName: "square.and.arrow.down.on.square")
                    Text(isExporting ? "正在輸出影片…" : "輸出影片（另存新檔）")
                }
                .font(.headline.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(canExport ? DepthStudioColors.cyan : Color.gray.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(canExport ? .black : .white.opacity(0.55))
            }
            .buttonStyle(.plain)
            .disabled(!canExport)
            .accessibilityIdentifier("export.start")
            Label("輸出影片不會覆蓋原始影片。", systemImage: "checkmark.shield")
                .font(.caption2.weight(.semibold)).foregroundStyle(DepthStudioColors.muted)
                .accessibilityIdentifier("export.keepsOriginal")
                .helpText()

            if exportJob != nil {
                ExportJobStatusView(mode: .dive)
            } else {
                Text(exportJobs.isBusy ? ExportHelp.otherModeBusy : ExportHelp.defaultInfo)
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("export.progressText")
                    .helpText(!exportJobs.isBusy)
            }
        }
        .padding(14)
        .background(DepthStudioColors.card, in: RoundedRectangle(cornerRadius: 18))
        .onChange(of: exportJob?.phase) { _, phase in
            if let phase, let line = ExportHelp.statusLine(for: phase) { statusMessage = line }
        }
    }

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
            Text(statusMessage).font(.footnote).foregroundStyle(DepthStudioColors.muted)
        }
    }

    /// 「輸出規格：9:16・1080 × 1920（1080P，依來源畫質）」
    private var outputSpecText: String {
        guard playback.hasVideo else { return "輸出規格：匯入影片後依來源畫質決定（最高 4K）" }
        guard let source = playback.videoSize else { return "輸出規格：\(outputAspect.title)・正在讀取來源畫質…" }
        let size = ExportSizing.renderSize(aspect: stageRatio, sourceSize: source)
        return "輸出規格：\(outputAspect.title)・\(Int(size.width)) × \(Int(size.height))（\(ExportSizing.qualityLabel(for: size))，依來源畫質）"
    }

    private var selectedStyleBinding: Binding<HUDItemStyle> {
        Binding(get: { hudSettings.style(for: selectedHUDItem) },
                set: { hudSettings.setStyle($0, for: selectedHUDItem) })
    }

    private func applySelectedStyleToAll() {
        let style = hudSettings.style(for: selectedHUDItem)
        for item in HUDItemDefinition.all { hudSettings.setStyle(style, for: item.id) }
        statusMessage = "已將「\(HUDItemDefinition.all.first { $0.id == selectedHUDItem }?.title ?? "")」的字體顏色、陰影與對比套用到所有欄位。"
    }

    private var currentRotation: Double { hudSettings.transforms[selectedHUDItem]?.rotation ?? 0 }
    private var selectedScaleBinding: Binding<Double> {
        Binding(get: { hudSettings.transforms[selectedHUDItem]?.scale ?? 1 }, set: { value in
            var transform = hudSettings.transforms[selectedHUDItem] ?? HUDTransform()
            transform.scale = value; hudSettings.transforms[selectedHUDItem] = transform
        })
    }
    private var selectedRotationBinding: Binding<Double> {
        Binding(get: { currentRotation }, set: { setSelectedRotation($0, snap: false) })
    }

    /// Section title with the 「預覽影像」 button that shows the floating preview.
    private func sectionHeader(_ title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            sectionTitle(title, subtitle: subtitle)
            Spacer(minLength: 4)
            FloatingPreviewButton(isShowing: $showingFloatingPreview)
        }
    }

    private func savePreset(_ slot: Int) {
        if slot == 1 { hudSettings.saveLayoutAsDefault() } else { hudSettings.savePreset(slot) }
        savedPresetSlots = HUDSettings.savedPresetSlots()
        statusMessage = slot == 1
            ? "已將目前排版設為預設1；之後按「預設1」或「恢復預設位置」會回到這個排版，重新啟動 App 也一樣。"
            : "已將目前排版設為預設2；之後按「預設2」會套用這個排版，重新啟動 App 也一樣。"
    }

    private func applyPreset(_ slot: Int) {
        if hudSettings.applyPreset(slot) {
            hudSettings.save()
            statusMessage = "已套用預設\(slot)。"
        } else {
            statusMessage = "預設\(slot) 尚未設定；請先按「將目前排版設為預設\(slot)」。"
        }
    }

    private func sectionTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline.weight(.bold)).foregroundStyle(Color(red: 0.67, green: 0.91, blue: 0.98))
            Text(subtitle).font(.caption2).foregroundStyle(DepthStudioColors.muted)
                .helpText()
        }
    }

    private func importCard(title: String, subtitle: String, subtitleIsHelp: Bool = false, icon: String,
                            loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            importCardLabel(title: title, subtitle: subtitle, subtitleIsHelp: subtitleIsHelp, icon: icon, loading: loading)
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    /// `subtitleIsHelp`: the subtitle is the default description (hidden unless 「?」 is on),
    /// not a file name or loading state.
    private func importCardLabel(title: String, subtitle: String, subtitleIsHelp: Bool = false, icon: String,
                                 loading: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon).font(.title2).foregroundStyle(DepthStudioColors.cyan)
                Spacer(minLength: 0)
                if loading { ProgressView().tint(DepthStudioColors.cyan) }
            }
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
            Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
                .helpText(subtitleIsHelp)
        }
        // Both cards take the height of the taller one (the row is fixed to its ideal height).
        .frame(maxWidth: .infinity, minHeight: 82, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .background(DepthStudioColors.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(DepthStudioColors.cyan.opacity(0.22), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 14))
    }

    /// 1.9 (V2 items 02 and 03): the global switches of 03.
    private var surfacingAndReelsSwitches: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $hudSettings.hidesAfterSurfacing) {
                Label(DiveSurfacing.switchTitle, systemImage: "eye.slash")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(DepthStudioColors.cyan)
            .accessibilityIdentifier("hud.hideAfterSurfacing")
            Text("開啟後，從出水時間起整組 HUD 立即消失，影片與原音繼續播放；各欄位的顯示勾選不變。")
                .font(.caption2).foregroundStyle(.secondary)
                .helpText()
            if hudSettings.hidesAfterSurfacing {
                if let time = surfacingVideoTime {
                    Text("出水時間：影片 \(DiveSurfacing.clock(time))")
                        .font(.caption.monospacedDigit()).foregroundStyle(DepthStudioColors.muted)
                        .accessibilityIdentifier("hud.surfacingTime")
                } else {
                    Label(DiveSurfacing.unknownMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                        .accessibilityIdentifier("hud.surfacingUnknown")
                }
            }

            Toggle(isOn: $hudSettings.showsReelsSafeArea) {
                Label(ReelsSafeArea.title, systemImage: "rectangle.dashed")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(DepthStudioColors.cyan)
            .accessibilityIdentifier("hud.reelsSafeArea")
            Text("依 Instagram Reels 一般貼文的 9:16 畫面標示不會被介面遮住的範圍：避開頂部標題、底部帳號與說明文字，以及右下方的按讚、留言、分享按鈕（所以是 L 形）。超出的欄位以橘色外框提醒，仍可自由拖曳。只在編輯時顯示，不會輸出到影片。")
                .font(.caption2).foregroundStyle(.secondary)
                .helpText()
            if hudSettings.showsReelsSafeArea && !ReelsSafeArea.applies(toRatio: stageRatio) {
                Text(ReelsSafeArea.otherRatioHint)
                    .font(.caption).foregroundStyle(.orange)
                    .accessibilityIdentifier("hud.reelsRatioHint")
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                           suffix: String, multiplier: Double = 1, id: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text("\(Int((value.wrappedValue * multiplier).rounded()))\(suffix)")
                    .font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(DepthStudioColors.cyan)
            }
            Slider(value: value, in: range).tint(DepthStudioColors.cyan)
                .accessibilityIdentifier(id ?? title)
        }
    }

    private func visibilityBinding(for id: String) -> Binding<Bool> {
        Binding(get: { hudSettings.visibility[id] ?? true }, set: { hudSettings.visibility[id] = $0 })
    }

    private func setSelectedRotation(_ value: Double, snap: Bool = true) {
        var transform = hudSettings.transforms[selectedHUDItem] ?? HUDTransform()
        var degree = (value.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        if snap {
            let nearest = (degree / 90).rounded() * 90
            let delta = min(abs(degree - nearest), 360 - abs(degree - nearest))
            if delta <= 7 { degree = nearest.truncatingRemainder(dividingBy: 360) }
        }
        transform.rotation = degree
        hudSettings.transforms[selectedHUDItem] = transform
    }

    private func diveSummary(_ record: DiveRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("潛水紀錄摘要").font(.subheadline.weight(.bold))
            HStack(spacing: 8) {
                summaryValue("最大深度", value: record.maximumDepthMeters.map { String(format: "%.1f m", $0) } ?? "—")
                summaryValue("平均深度", value: record.averageDepthMeters.map { String(format: "%.1f m", $0) } ?? "—")
                summaryValue("紀錄時間", value: record.durationSeconds.map(timeLabel) ?? "—")
            }
            // 1.8: from the log's start of descent, first arrival at the real maximum and return
            // to the surface; 「—」 where the log has no trustworthy time.
            AverageSpeedsRow(speeds: DiveAverageSpeeds(landmarks: DiveLogLandmarks(samples: record.samples)))
            if let model = record.computerModel { Text("裝置：\(model)").font(.caption2).foregroundStyle(.secondary) }
            if let serial = record.serialNumber { Text("序號：\(serial)").font(.caption2).foregroundStyle(.secondary) }
            if let date = record.dateTime { Text("紀錄時間：\(date)").font(.caption2).foregroundStyle(.secondary) }
            if let fileName = diveLogFileName { Text("來源：\(fileName)").font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DepthStudioColors.background, in: RoundedRectangle(cornerRadius: 12))
    }

    private func summaryValue(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(DepthStudioColors.cyan)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func beginFileImport(_ kind: FileImportKind) {
        errorMessage = nil
        fileImportKind = kind
        showingFileImporter = true
    }

    private func copyToTemporaryDirectory(_ sourceURL: URL) throws -> URL {
        let ext = sourceURL.pathExtension.isEmpty ? "dat" : sourceURL.pathExtension
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("DepthStudio-\(UUID().uuidString)")
            .appendingPathExtension(ext)
        try FileManager.default.copyItem(at: sourceURL, to: destination)
        return destination
    }

    private func loadDiveLog(_ result: Result<URL, Error>) {
        let selectedURL: URL
        do { selectedURL = try result.get() }
        catch { errorMessage = "潛水紀錄選取失敗：\(error.localizedDescription)"; return }

        let ext = selectedURL.pathExtension.lowercased()
        guard ["fit", "uddf", "xml"].contains(ext) else {
            errorMessage = "不支援的潛水紀錄格式。請選擇 FIT、UDDF 或 XML。"
            statusMessage = "請確認你選取的是單筆潛水紀錄原始檔。"
            return
        }
        let access = selectedURL.startAccessingSecurityScopedResource()
        let localURL: URL
        do {
            localURL = try copyToTemporaryDirectory(selectedURL)
            if access { selectedURL.stopAccessingSecurityScopedResource() }
        } catch {
            if access { selectedURL.stopAccessingSecurityScopedResource() }
            errorMessage = "無法複製潛水紀錄：\(error.localizedDescription)"
            return
        }

        isImportingDiveLog = true
        errorMessage = nil
        statusMessage = "正在讀取 \(selectedURL.lastPathComponent)…"
        DispatchQueue.global(qos: .userInitiated).async {
            defer { try? FileManager.default.removeItem(at: localURL) }
            do {
                let record: DiveRecord
                let format: String
                switch ext {
                case "fit": record = try GarminFITParser().parse(fileURL: localURL); format = "Garmin FIT"
                default:
                    record = try AtmosUDDFParser().parse(data: Data(contentsOf: localURL, options: .mappedIfSafe))
                    format = "ATMOS UDDF"
                }
                // A whole session (several dives) is split; the deepest dive is shown first.
                let dives = DiveSessionSplitter.dives(in: record)
                DispatchQueue.main.async {
                    sessionDives = dives
                    if dives.isEmpty {
                        diveRecord = record
                        statusMessage = "\(format) 匯入成功：\(record.samples.count) 筆深度樣本。"
                    } else {
                        let dive = dives[DiveSessionSplitter.defaultIndex(of: dives)]
                        selectedDiveNumber = dive.number
                        diveRecord = dive.record
                        statusMessage = "\(format) 匯入成功：這個紀錄含 \(dives.count) 次潛水，已顯示最深的第 \(dive.number) 潛（\(String(format: "%.1f", dive.maximumDepth)) m）；可在 02 選擇其他潛水。"
                    }
                    // The previous log's sync, declared depth and Early Turn do not apply to this one.
                    syncState.reset()
                    watchTurn = WatchTurnInputs()
                    diveLogFileName = selectedURL.lastPathComponent
                    diveLogFormat = format
                    isImportingDiveLog = false
                    errorMessage = nil
                }
            } catch {
                DispatchQueue.main.async {
                    isImportingDiveLog = false
                    errorMessage = "\(ext.uppercased()) 匯入失敗：\(error.localizedDescription)"
                    statusMessage = "原有潛水資料保持不變；請確認檔案完整且屬於單筆潛水紀錄。"
                }
            }
        }
    }

    @MainActor
    private func importVideoFromPhotos(_ item: PhotosPickerItem) async {
        isImportingVideo = true
        errorMessage = nil
        statusMessage = "正在從 iPhone 照片載入影片…"
        defer { isImportingVideo = false; selectedPhotoVideo = nil }
        do {
            guard let imported = try await item.loadTransferable(type: ImportedMovie.self) else {
                throw VideoImportError.transferUnavailable
            }
            applyImportedVideo(imported.url, displayName: imported.originalName ?? imported.url.lastPathComponent)
        } catch {
            errorMessage = "照片影片匯入失敗：\(error.localizedDescription)"
            statusMessage = "請重新選取影片，或改用「從檔案 App 選取影片」。"
        }
    }

    private func loadVideo(_ result: Result<URL, Error>) {
        let selectedURL: URL
        do { selectedURL = try result.get() }
        catch { errorMessage = "影片選取失敗：\(error.localizedDescription)"; return }
        let access = selectedURL.startAccessingSecurityScopedResource()
        do {
            let localURL = try copyToTemporaryDirectory(selectedURL)
            if access { selectedURL.stopAccessingSecurityScopedResource() }
            applyImportedVideo(localURL, displayName: selectedURL.lastPathComponent)
        } catch {
            if access { selectedURL.stopAccessingSecurityScopedResource() }
            errorMessage = "影片匯入失敗：\(error.localizedDescription)"
        }
    }

    private func applyImportedVideo(_ url: URL, displayName: String) {
        videoURL = url
        videoOriginalName = displayName
        playback.load(url: url)
        exportJobs.forgetFinished(mode: .dive)
        // The previous video's sync does not apply to this one.
        syncState.reset()
        statusMessage = "影片匯入成功（\(displayName)）。請確認與手錶紀錄相同一趟潛水，再到 02 設定時間同步。"
        errorMessage = nil
    }

    private func loadDemoData() {
        sessionDives = []
        diveRecord = Self.demoDiveRecord
        syncState.reset()
        watchTurn = WatchTurnInputs()
        diveLogFileName = "V8.18 示範資料"
        diveLogFormat = "示範潛水紀錄"
        statusMessage = "已載入 ATMOS Mission2 示範紀錄：37 個 waypoint，最大深度 11.9 m。"
        errorMessage = nil
    }

    private func exportVideo() {
        guard let videoURL, let record = hudRecord, !exportJobs.isBusy else { return }
        // The same sync as the preview, applied once.
        let sync = currentSync
        // Always a new file; the imported video is never written to.
        let originalName = videoOriginalName ?? videoURL.lastPathComponent
        let destination = ExportNaming.nextOutputURL(originalName: originalName, sourceURL: videoURL)
        playback.pause()
        errorMessage = nil
        statusMessage = "開始輸出影片。"
        // Everything the export uses is fixed now (video, dive, sync, HUD, shape, file name):
        // later changes on this screen do not reach a running export.
        var exported = hudSettings
        for id in hiddenHUDIDs { exported.visibility[id] = false }
        var settings = DiveExportSettings(hudSettings: exported, deviceName: record.computerModel ?? "DEPTH STUDIO")
        settings.turnPlan = turnPlan
        // 1.9: the same surfacing time as the preview (fixed for this export).
        settings.hideHUDFrom = hudHideTime
        let samples = record.samples
        let maximumDepth = self.maximumDepth
        exportJobs.start(mode: .dive, outputURL: destination, originalName: originalName,
                         specText: outputSpecText.replacingOccurrences(of: "輸出規格：", with: "")) { control, progress, completion in
            DiveVideoExporter().export(videoURL: videoURL, samples: samples, maximumDepth: maximumDepth, sync: sync,
                                       settings: settings, aspect: outputAspect, outputURL: destination, control: control,
                                       progress: progress, completion: completion)
        }
    }

    private func timeLabel(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    static let demoDiveRecord: DiveRecord = {
        let depths: [Double] = [0, 2.3, 3, 3.3, 3.4, 3.9, 5, 5.7, 6.5, 7.7, 8.3, 8.8, 9.1, 9.9, 10.5, 11.2, 11.5, 11.9, 11.9, 11.9, 11.9, 11.2, 10.8, 10.1, 9.5, 8.8, 8.2, 7.5, 6.8, 5.9, 5.2, 4.3, 3.5, 2.7, 1.8, 0.9, 0]
        let samples = depths.enumerated().map { index, depth in
            DiveSample(id: index, elapsedSeconds: Double(index), depthMeters: depth, temperatureCelsius: 29.4)
        }
        return DiveRecord(manufacturer: "ATMOS", computerModel: "ATMOS MISSION 2", serialNumber: nil,
                          dateTime: nil, durationSeconds: 36, maximumDepthMeters: 11.9,
                          averageDepthMeters: 6.9, samples: samples)
    }()
}

private enum VideoImportError: LocalizedError {
    case transferUnavailable
    var errorDescription: String? {
        "照片 App 沒有提供可讀取的影片檔案，請重新選擇或使用檔案 App 匯入。"
    }
}

/// App root: launch animation → choose 深度潛水 or 泳池平潛 → that mode's screen.
struct DepthStudioRootView: View {
    @State private var showingLaunchAnimation = true
    @State private var mode: DiveMode?
    /// Helper texts: hidden at every launch (not saved), shown with the 「?」 button.
    @State private var help = HelpTextState()

    var body: some View {
        ZStack {
            DepthStudioColors.background.ignoresSafeArea()

            switch mode {
            case .depth:
                ContentView(onSwitchMode: { switchMode(to: nil) })
                    .transition(.opacity)
            case .pool:
                PoolModeView(onSwitchMode: { switchMode(to: nil) })
                    .transition(.opacity)
            case nil:
                ModeSelectionView { switchMode(to: $0) }
                    .transition(.opacity)
            }

            if showingLaunchAnimation {
                DepthStudioLaunchAnimation()
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DepthStudioColors.background.ignoresSafeArea())
        .environment(\.helpText, help)
        .preferredColorScheme(.dark)
        .statusBarHidden(showingLaunchAnimation)
        .task {
            try? await Task.sleep(nanoseconds: 2_700_000_000)
            withAnimation(.easeInOut(duration: 0.55)) { showingLaunchAnimation = false }
        }
    }

    private func switchMode(to newMode: DiveMode?) {
        withAnimation(.easeInOut(duration: 0.3)) { mode = newMode }
    }
}

private struct DepthStudioLaunchAnimation: View {
    @State private var ringProgress: CGFloat = 0
    @State private var wavePhase: CGFloat = 0
    @State private var glow = false
    @State private var titleVisible = false

    var body: some View {
        ZStack {
            DepthStudioColors.background.ignoresSafeArea()
            RadialGradient(colors: [DepthStudioColors.cyan.opacity(0.16), .clear], center: .center,
                           startRadius: 20, endRadius: 320).ignoresSafeArea()
            VStack(spacing: 15) {
                // The white/silver logo variant is used because it remains legible on the dark ocean background.
                Image("JiaoliuLogo")
                    .resizable().scaledToFit().frame(width: 56, height: 46)
                    .opacity(titleVisible ? 1 : 0.15)
                    .shadow(color: DepthStudioColors.cyan.opacity(0.3), radius: 8)

                ZStack {
                    Circle().stroke(DepthStudioColors.cyan.opacity(0.10), lineWidth: 1).frame(width: 156, height: 156)
                    Circle().trim(from: 0, to: ringProgress)
                        .stroke(AngularGradient(colors: [.white.opacity(0.9), DepthStudioColors.cyan, .white.opacity(0.25)], center: .center),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 156, height: 156)
                    Circle().fill(DepthStudioColors.cyan.opacity(glow ? 0.12 : 0.04))
                        .frame(width: 116, height: 116).blur(radius: glow ? 20 : 10)
                    Image(systemName: "figure.pool.swim")
                        .font(.system(size: 68, weight: .light)).symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.white).shadow(color: DepthStudioColors.cyan.opacity(0.75), radius: glow ? 20 : 6)
                    Circle().fill(DepthStudioColors.cyan).frame(width: 6, height: 6)
                        .offset(x: 71, y: -31).shadow(color: DepthStudioColors.cyan, radius: 8)
                }

                VStack(spacing: 7) {
                    Text("DEPTH STUDIO")
                        .font(.system(size: 15, weight: .heavy, design: .rounded)).tracking(4.5)
                        .foregroundStyle(DepthStudioColors.cyan)
                    Text("DIVE DATA · VIDEO STUDIO")
                        .font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2.4)
                        .foregroundStyle(DepthStudioColors.muted)
                }
                .opacity(titleVisible ? 1 : 0).offset(y: titleVisible ? 0 : 10)

                ZStack {
                    AnimatedOceanWave(phase: wavePhase, amplitude: 6).fill(DepthStudioColors.cyan.opacity(0.16)).frame(height: 38)
                    AnimatedOceanWave(phase: wavePhase + 1.1, amplitude: 4.5).stroke(DepthStudioColors.cyan.opacity(0.75), lineWidth: 1.4).frame(height: 38)
                }
                .frame(maxWidth: 215).padding(.top, 4)
            }
            .padding(.horizontal, 28)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 1.15)) { ringProgress = 1 }
            withAnimation(.easeInOut(duration: 1.0).delay(0.25)) { titleVisible = true }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) { glow = true }
            withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) { wavePhase = .pi * 2 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("蕉流自潛 Depth Studio 啟動畫面")
        .accessibilityIdentifier("launchAnimation")
    }
}

private struct AnimatedOceanWave: Shape {
    var phase: CGFloat
    var amplitude: CGFloat
    var animatableData: CGFloat { get { phase } set { phase = newValue } }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 64
        for step in 0...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            let x = progress * rect.width
            let y = rect.midY + sin(progress * .pi * 2 + phase) * amplitude
            if step == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
