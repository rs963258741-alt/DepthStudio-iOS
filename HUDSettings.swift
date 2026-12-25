import Foundation

struct HUDPoint: Codable, Equatable {
    var x: Double
    var y: Double
}

struct HUDTransform: Codable, Equatable {
    var scale: Double = 1.0
    var rotation: Double = 0.0
    /// 1.9 (V2 item 01): the depth chart's own width and height, as fractions of the frame's
    /// width and height before 字體大小 × 大小 (`DepthProfileBox`). nil (every setting and
    /// preset saved before 1.9, and every other field) = the chart's original size.
    var width: Double? = nil
    var height: Double? = nil
}

struct HUDItemDefinition: Identifiable, Hashable {
    let id: String
    let title: String

    /// 1.7: each value and its label are one block (they move together); the brand text,
    /// video time, chart title, device name and maximum depth fields were removed.
    static let all: [HUDItemDefinition] = [
        .init(id: "identityGroup", title: "姓名、國旗與潛水種類"),
        .init(id: "depthValue", title: "即時深度（數值、單位與標籤）"),
        .init(id: "elapsedValue", title: "潛水時間（數值與標籤）"),
        .init(id: "tempValue", title: "水溫（數值與標籤）"),
        .init(id: "speedValue", title: "深度變化速度（數值與標籤）"),
        .init(id: "profileBlock", title: "深度曲線圖"),
        .init(id: "depthGauge", title: "垂直深度指示計")
    ]

    /// Items shown only while the recorded dive covers the current video time. (The depth
    /// unit is part of the depth value since 1.4, fixed at its bottom right; the labels are
    /// part of their values since 1.7.)
    static let liveIDs: Set<String> = ["depthValue", "elapsedValue", "tempValue", "speedValue"]

    /// Drawing (and touch) order, bottom to top (1.7): the large graphics first, so a text
    /// field that overlaps them stays readable and can still be picked up (in 16:9 the depth
    /// gauge covered the lower half of 水溫 and took its touches). The preview and the
    /// export use the same order.
    static var drawOrder: [HUDItemDefinition] {
        all.filter { HUDDragTuning.largeIDs.contains($0.id) } + all.filter { !HUDDragTuning.largeIDs.contains($0.id) }
    }
}

struct HUDCountryOption: Identifiable, Hashable {
    let id: String
    let title: String
    let assetName: String

    /// 1.7.1: 「中華民國」 was removed (for the App Store in mainland China); a saved "roc"
    /// falls back to 中華台北 in `mergingDefaults`.
    static let all: [HUDCountryOption] = [
        .init(id: "hongkong", title: "香港 Hong Kong", assetName: "FlagHongKong"),
        .init(id: "china", title: "中國 China", assetName: "FlagChina"),
        .init(id: "southkorea", title: "韓國 South Korea", assetName: "FlagSouthKorea"),
        .init(id: "malaysia", title: "馬來西亞 Malaysia", assetName: "FlagMalaysia"),
        .init(id: "japan", title: "日本 Japan", assetName: "FlagJapan"),
        .init(id: "chinesetaipei", title: "中華台北 Chinese Taipei", assetName: "FlagChineseTaipei")
    ]

    static func assetName(for id: String) -> String? {
        all.first(where: { $0.id == id })?.assetName
    }
}

struct HUDSettings: Codable, Equatable, HUDPresetSettings {
    static let storageKey = "depthstudio.native.hud-settings.v1"
    static let diveTypes = ["CWTB", "CNF", "CWT", "FIM", "VWT", "DPV"]

    var positions: [String: HUDPoint]
    var transforms: [String: HUDTransform]
    var visibility: [String: Bool]
    var opacity: Double
    var fontScale: Double
    var verticalOffset: Double
    var syncOffset: Double
    var displayName: String
    var country: String
    var identityScale: Double
    var divingType: String
    /// 字體顏色、陰影、對比 of each field; fields without an entry keep their original look.
    var styles: [String: HUDItemStyle]
    /// 1.8: the depth gauge drawn mirrored left-right (scale on the left, badges on the right).
    var gaugeMirrored: Bool
    /// 1.8 kept the Early Turn depth with the HUD's look. 1.8.1 moved it to 02 (it belongs to
    /// a dive); an old saved value is still read but, since it cannot be tied to a dive, it is
    /// never applied (cleared by `mergingDefaults`).
    var earlyTurnDepth: Double?
    /// 1.9 (V2 item 02): 「出水後隱藏所有數據」 — the whole HUD disappears from the dive's
    /// surfacing on (`DiveSurfacing`). Off by default and for settings saved before 1.9.
    var hidesAfterSurfacing: Bool
    /// 1.9 (V2 item 03): 「顯示 Reels 安全區」 on the editing stage (never in the export).
    var showsReelsSafeArea: Bool

    init() {
        // A value with its label is placed by the block's centre (between the old label
        // and value positions).
        positions = [
            "identityGroup": HUDPoint(x: 25, y: 76),
            "depthValue": HUDPoint(x: 20, y: 18),
            "elapsedValue": HUDPoint(x: 55, y: 18),
            "tempValue": HUDPoint(x: 82, y: 18),
            "speedValue": HUDPoint(x: 82, y: 74),
            "profileBlock": HUDPoint(x: 50, y: 89),
            "depthGauge": HUDPoint(x: 86, y: 46)
        ]
        transforms = Dictionary(uniqueKeysWithValues: HUDItemDefinition.all.map { ($0.id, HUDTransform()) })
        visibility = [
            "identityGroup": true, "depthValue": true, "elapsedValue": true, "tempValue": true,
            "speedValue": true, "profileBlock": true, "depthGauge": true
        ]
        opacity = 0.90
        fontScale = 0.90
        verticalOffset = 0
        syncOffset = 0
        displayName = "name"
        country = "chinesetaipei"
        identityScale = 0.80
        divingType = "CWTB"
        styles = [:]
        gaugeMirrored = false
        earlyTurnDepth = nil
        hidesAfterSurfacing = false
        showsReelsSafeArea = false
    }

    /// Settings saved by older versions have no `styles` (and could lack other keys):
    /// missing values fall back to the defaults instead of discarding the whole settings.
    init(from decoder: Decoder) throws {
        let defaults = HUDSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        positions = try c.decodeIfPresent([String: HUDPoint].self, forKey: .positions) ?? defaults.positions
        transforms = try c.decodeIfPresent([String: HUDTransform].self, forKey: .transforms) ?? defaults.transforms
        visibility = try c.decodeIfPresent([String: Bool].self, forKey: .visibility) ?? defaults.visibility
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? defaults.opacity
        fontScale = try c.decodeIfPresent(Double.self, forKey: .fontScale) ?? defaults.fontScale
        verticalOffset = try c.decodeIfPresent(Double.self, forKey: .verticalOffset) ?? defaults.verticalOffset
        syncOffset = try c.decodeIfPresent(Double.self, forKey: .syncOffset) ?? defaults.syncOffset
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? defaults.displayName
        country = try c.decodeIfPresent(String.self, forKey: .country) ?? defaults.country
        identityScale = try c.decodeIfPresent(Double.self, forKey: .identityScale) ?? defaults.identityScale
        divingType = try c.decodeIfPresent(String.self, forKey: .divingType) ?? defaults.divingType
        styles = (try? c.decodeIfPresent([String: HUDItemStyle].self, forKey: .styles)) ?? [:]
        // Older settings have neither: not mirrored, no Early Turn mark.
        gaugeMirrored = (try? c.decodeIfPresent(Bool.self, forKey: .gaugeMirrored)) ?? false
        earlyTurnDepth = (try? c.decodeIfPresent(Double.self, forKey: .earlyTurnDepth)) ?? nil
        // 1.9: older settings have neither switch: both off (the HUD shows as before).
        hidesAfterSurfacing = (try? c.decodeIfPresent(Bool.self, forKey: .hidesAfterSurfacing)) ?? false
        showsReelsSafeArea = (try? c.decodeIfPresent(Bool.self, forKey: .showsReelsSafeArea)) ?? false
    }

    static func load() -> HUDSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(HUDSettings.self, from: data) else {
            return HUDSettings()
        }
        return decoded.mergingDefaults()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    func mergingDefaults() -> HUDSettings {
        var result = self
        let defaults = HUDSettings()
        // Fields that no longer exist (the separate 深度單位 of 1.3; the separate labels, brand
        // text, video time, chart title, device name and maximum depth of 1.6) are dropped.
        let known = Set(HUDItemDefinition.all.map(\.id))
        result.positions = result.positions.filter { known.contains($0.key) }
        result.transforms = result.transforms.filter { known.contains($0.key) }
        result.visibility = result.visibility.filter { known.contains($0.key) }
        result.styles = result.styles.filter { known.contains($0.key) }
        for item in HUDItemDefinition.all {
            if result.positions[item.id] == nil { result.positions[item.id] = defaults.positions[item.id] }
            if result.transforms[item.id] == nil { result.transforms[item.id] = HUDTransform() }
            if result.visibility[item.id] == nil { result.visibility[item.id] = defaults.visibility[item.id] ?? true }
        }
        result.opacity = min(1, max(0.2, result.opacity))
        result.fontScale = min(1.4, max(0.7, result.fontScale))
        result.verticalOffset = min(25, max(-15, result.verticalOffset))
        result.syncOffset = min(120, max(-120, result.syncOffset))
        result.identityScale = min(1.8, max(0.6, result.identityScale))
        if !Self.diveTypes.contains(result.divingType) { result.divingType = "CWTB" }
        if HUDCountryOption.assetName(for: result.country) == nil { result.country = "chinesetaipei" }
        result.styles = result.styles.mapValues(\.sanitized).filter { !$0.value.isDefault }
        result.earlyTurnDepth = nil
        // 1.9: only the depth chart has its own width and height; they stay within range.
        for (id, transform) in result.transforms {
            var cleaned = transform
            if id == "profileBlock" {
                cleaned.width = transform.width.map(DepthProfileBox.clampedWidth)
                cleaned.height = transform.height.map(DepthProfileBox.clampedHeight)
            } else {
                cleaned.width = nil
                cleaned.height = nil
            }
            if cleaned != transform { result.transforms[id] = cleaned }
        }
        return result
    }

    static var builtIn: HUDSettings { HUDSettings() }

    /// Key of preset 1 (「將目前排版設為預設1」), which 「恢復預設位置」 restores. It is the
    /// key the single 「將目前排版設為預設」 of version 1.2 used, so that layout becomes preset 1.
    static let customDefaultLayoutKey = "depthstudio.native.hud-default-layout.v1"
    static let presetKeys = [1: customDefaultLayoutKey, 2: "depthstudio.native.hud-layout-preset2.v1"]

    /// The user's saved default layout (preset 1), if they have set one.
    static func customDefaultLayout(in store: UserDefaults = .standard) -> HUDLayoutPreset? {
        preset(1, in: store)
    }

    /// Saves the current layout and look as preset 1, the default that 「恢復預設位置」
    /// restores, including after the app restarts.
    func saveLayoutAsDefault(in store: UserDefaults = .standard) {
        savePreset(1, in: store)
    }

    static func clearCustomDefaultLayout(in store: UserDefaults = .standard) {
        clearPreset(1, in: store)
    }

    /// Restores the positions and per-item size/rotation of preset 1 if it is saved,
    /// otherwise the built-in layout.
    mutating func resetLayout(using store: UserDefaults = .standard) {
        restoreDefaultPositions(using: store)
    }

    mutating func setAllVisible(_ visible: Bool) {
        for item in HUDItemDefinition.all { visibility[item.id] = visible }
    }

    func style(for id: String) -> HUDItemStyle { styles[id] ?? HUDItemStyle() }

    mutating func setStyle(_ style: HUDItemStyle, for id: String) {
        styles[id] = style.isDefault ? nil : style.sanitized
    }

    /// The colour a field's 「原色」 refers to.
    /// (A value block's label keeps its own muted colour until a colour is chosen.)
    static func originalColor(for id: String) -> HUDColor { .white }
}
