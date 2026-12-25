import Foundation

/// HUD fields for 泳池平潛 mode. Same editing model as the depth HUD (position,
/// scale, rotation, visibility), with depth fields replaced by distance, lap and speed.
struct PoolHUDItemDefinition: Identifiable, Hashable {
    let id: String
    let title: String

    /// 1.7: each value and its label are one block (they move together); the brand text,
    /// 「蕉流自潛設計」 and total distance fields were removed.
    static let all: [PoolHUDItemDefinition] = [
        .init(id: "hudClock", title: "影片時間"),
        .init(id: "identityGroup", title: "姓名、國旗與項目"),
        .init(id: "distanceValue", title: "累積距離（數值、單位與標籤）"),
        .init(id: "elapsedValue", title: "閉氣時間（數值與標籤）"),
        .init(id: "lapValue", title: "目前趟次（數值與標籤）"),
        .init(id: "speedValue", title: "估算速率（數值與標籤）"),
        .init(id: "profileTitle", title: "距離／速率曲線標題"),
        .init(id: "profileBlock", title: "距離／速率雙曲線圖"),
        .init(id: "averageSpeed", title: "平均速率")
    ]

    /// Fields whose text changes with the video time. (The distance unit is part of the
    /// distance value since 1.4, fixed at its bottom right.)
    static let liveIDs: Set<String> = ["hudClock", "distanceValue", "elapsedValue", "lapValue", "speedValue"]

    /// Drawing (and touch) order, bottom to top (1.7): the large graphics first, so a text
    /// field that overlaps them stays readable and can still be picked up (in 16:9 the depth
    /// gauge covered the lower half of 水溫 and took its touches). The preview and the
    /// export use the same order.
    static var drawOrder: [PoolHUDItemDefinition] {
        all.filter { HUDDragTuning.largeIDs.contains($0.id) } + all.filter { !HUDDragTuning.largeIDs.contains($0.id) }
    }
}

struct PoolHUDSettings: Codable, Equatable, HUDPresetSettings {
    static let storageKey = "depthstudio.native.pool-hud-settings.v1"
    /// Pool freediving disciplines: dynamic with fins, with bi-fins, and no fins.
    static let disciplines = ["DYN", "DYNB", "DNF"]

    var positions: [String: HUDPoint]
    var transforms: [String: HUDTransform]
    var visibility: [String: Bool]
    var opacity: Double
    var fontScale: Double
    var verticalOffset: Double
    var displayName: String
    var country: String
    var identityScale: Double
    var discipline: String
    /// 字體顏色、陰影、對比 of each field; fields without an entry keep their original look.
    var styles: [String: HUDItemStyle]
    /// 1.9 (V2 item 03): 「顯示 Reels 安全區」 on the editing stage (never in the export).
    var showsReelsSafeArea: Bool

    init() {
        // A value with its label is placed by the block's centre.
        positions = [
            "hudClock": HUDPoint(x: 88, y: 3),
            "identityGroup": HUDPoint(x: 27, y: 76),
            "distanceValue": HUDPoint(x: 24, y: 18),
            "elapsedValue": HUDPoint(x: 62, y: 18),
            "lapValue": HUDPoint(x: 85, y: 18),
            "speedValue": HUDPoint(x: 82, y: 68.5),
            "profileTitle": HUDPoint(x: 30, y: 82),
            "profileBlock": HUDPoint(x: 50, y: 89),
            "averageSpeed": HUDPoint(x: 82, y: 60)
        ]
        transforms = Dictionary(uniqueKeysWithValues: PoolHUDItemDefinition.all.map { ($0.id, HUDTransform()) })
        visibility = [
            "hudClock": false, "identityGroup": true, "distanceValue": true, "elapsedValue": true,
            "lapValue": true, "speedValue": true, "profileTitle": false, "profileBlock": true,
            "averageSpeed": false
        ]
        opacity = 0.90
        fontScale = 0.90
        verticalOffset = 0
        displayName = "name"
        country = "chinesetaipei"
        identityScale = 0.80
        discipline = "DYNB"
        styles = [:]
        showsReelsSafeArea = false
    }

    /// Settings saved by older versions have no `styles`: missing values fall back to the
    /// defaults instead of discarding the whole settings.
    init(from decoder: Decoder) throws {
        let defaults = PoolHUDSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        positions = try c.decodeIfPresent([String: HUDPoint].self, forKey: .positions) ?? defaults.positions
        transforms = try c.decodeIfPresent([String: HUDTransform].self, forKey: .transforms) ?? defaults.transforms
        visibility = try c.decodeIfPresent([String: Bool].self, forKey: .visibility) ?? defaults.visibility
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? defaults.opacity
        fontScale = try c.decodeIfPresent(Double.self, forKey: .fontScale) ?? defaults.fontScale
        verticalOffset = try c.decodeIfPresent(Double.self, forKey: .verticalOffset) ?? defaults.verticalOffset
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? defaults.displayName
        country = try c.decodeIfPresent(String.self, forKey: .country) ?? defaults.country
        identityScale = try c.decodeIfPresent(Double.self, forKey: .identityScale) ?? defaults.identityScale
        discipline = try c.decodeIfPresent(String.self, forKey: .discipline) ?? defaults.discipline
        styles = (try? c.decodeIfPresent([String: HUDItemStyle].self, forKey: .styles)) ?? [:]
        // 1.9: older settings have no Reels switch: off.
        showsReelsSafeArea = (try? c.decodeIfPresent(Bool.self, forKey: .showsReelsSafeArea)) ?? false
    }

    /// Loads saved pool settings. On first use the athlete name and flag are taken
    /// from the depth-mode settings so they do not have to be entered twice.
    static func load() -> PoolHUDSettings {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(PoolHUDSettings.self, from: data) {
            return decoded.mergingDefaults()
        }
        var settings = PoolHUDSettings()
        let depth = HUDSettings.load()
        settings.displayName = depth.displayName
        settings.country = depth.country
        settings.identityScale = depth.identityScale
        return settings.mergingDefaults()
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }

    func mergingDefaults() -> PoolHUDSettings {
        var result = self
        let defaults = PoolHUDSettings()
        // Fields that no longer exist (the separate 距離單位 of 1.3; the separate labels, brand
        // text, 蕉流自潛設計 and total distance of 1.6) are dropped.
        let known = Set(PoolHUDItemDefinition.all.map(\.id))
        result.positions = result.positions.filter { known.contains($0.key) }
        result.transforms = result.transforms.filter { known.contains($0.key) }
        result.visibility = result.visibility.filter { known.contains($0.key) }
        result.styles = result.styles.filter { known.contains($0.key) }
        for item in PoolHUDItemDefinition.all {
            if result.positions[item.id] == nil { result.positions[item.id] = defaults.positions[item.id] }
            if result.transforms[item.id] == nil { result.transforms[item.id] = HUDTransform() }
            if result.visibility[item.id] == nil { result.visibility[item.id] = defaults.visibility[item.id] ?? true }
        }
        result.opacity = min(1, max(0.2, result.opacity))
        result.fontScale = min(1.4, max(0.7, result.fontScale))
        result.verticalOffset = min(25, max(-15, result.verticalOffset))
        result.identityScale = min(1.8, max(0.6, result.identityScale))
        if result.displayName.count > 30 { result.displayName = String(result.displayName.prefix(30)) }
        if !Self.disciplines.contains(result.discipline) { result.discipline = "DYNB" }
        if HUDCountryOption.assetName(for: result.country) == nil { result.country = "chinesetaipei" }
        result.styles = result.styles.mapValues(\.sanitized).filter { !$0.value.isDefault }
        return result
    }

    static var builtIn: PoolHUDSettings { PoolHUDSettings() }

    /// Key of preset 1 (「將目前排版設為預設1」), which 「恢復預設位置」 restores. It is the
    /// key the single 「將目前排版設為預設」 of version 1.2 used, so that layout becomes preset 1.
    static let customDefaultLayoutKey = "depthstudio.native.pool-hud-default-layout.v1"
    static let presetKeys = [1: customDefaultLayoutKey, 2: "depthstudio.native.pool-hud-layout-preset2.v1"]

    static func customDefaultLayout(in store: UserDefaults = .standard) -> HUDLayoutPreset? {
        preset(1, in: store)
    }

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
        for item in PoolHUDItemDefinition.all { visibility[item.id] = visible }
    }

    func style(for id: String) -> HUDItemStyle { styles[id] ?? HUDItemStyle() }

    mutating func setStyle(_ style: HUDItemStyle, for id: String) {
        styles[id] = style.isDefault ? nil : style.sanitized
    }

    /// The colour a field's 「原色」 refers to.
    static func originalColor(for id: String) -> HUDColor {
        switch id {
        case "profileTitle", "averageSpeed": return .muted
        default: return .white
        }
    }
}
