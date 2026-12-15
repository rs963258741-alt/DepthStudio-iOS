import SwiftUI

@main
struct DepthStudioApp: App {
    init() {
        // UI tests start from the built-in layouts so their drag checks are repeatable.
        if ProcessInfo.processInfo.arguments.contains("-uitest-reset") {
            let keys = [HUDSettings.storageKey, PoolHUDSettings.storageKey]
                + Array(HUDSettings.presetKeys.values) + Array(PoolHUDSettings.presetKeys.values)
                + [ExportJobManager.recordKey]
            for key in keys { UserDefaults.standard.removeObject(forKey: key) }
        }
        // 1.8.3: 「加速輸出（實驗）」 was removed (no gain on the iPhone); forget its setting.
        UserDefaults.standard.removeObject(forKey: ExportTuning.retiredFastExportKey)
        // 1.8.2: the export job manager follows the app's lifecycle from launch (GPU or CPU
        // drawing, Photos after a background export) and tells what an earlier launch left.
        _ = ExportJobManager.shared
    }

    var body: some Scene {
        WindowGroup {
            DepthStudioRootView()
                .preferredColorScheme(.dark)
        }
    }
}
