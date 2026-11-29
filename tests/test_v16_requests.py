"""Static checks for the 1.6 update request (2026-11-29): help texts hidden by default with a
「?」 button, the high frame rate export, and the reference-style font editor. Behaviour is
covered by AppTests/FontEffectTests.swift, AppTests/HighFrameRateExportTests.swift,
AppUITests/HelpTextUITests.swift and AppUITests/FontEffectUITests.swift."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
read = lambda name: (ROOT / name).read_text(encoding="utf-8")
DEPTH, POOL, SYNC = read("ContentView.swift"), read("PoolModeView.swift"), read("DiveSyncPanel.swift")
MODE, PROJECT = read("ModeSelectionView.swift"), read("project.yml")


class HelpTextTests(unittest.TestCase):
    def test_question_mark_next_to_the_mode_switch_in_both_modes(self):
        self.assertIn("struct HelpToggleButton", MODE)
        self.assertIn('accessibilityIdentifier("help.toggle")', MODE)
        for view, title in ((DEPTH, "深度潛水"), (POOL, "泳池平潛")):
            switch = f'ModeSwitchButton(title: "{title}")'
            self.assertIn(switch, view)
            after = view[view.index(switch):view.index(switch) + 200]
            self.assertIn("HelpToggleButton()", after, "the 「?」 sits right after the mode switch")

    def test_hidden_at_every_launch_and_not_saved(self):
        self.assertIn("@State private var help = HelpTextState()", DEPTH)
        self.assertIn(".environment(\\.helpText, help)", DEPTH)
        self.assertIn("var isShown = false", MODE)
        help_section = MODE[MODE.index("// MARK: - Help texts"):]
        self.assertNotIn("UserDefaults", help_section)
        self.assertNotIn("@AppStorage", help_section)

    def test_descriptions_are_kept_but_hidden(self):
        # The original texts are still in the code (not deleted), marked as help.
        for view in (DEPTH, POOL):
            self.assertIn("Text(subtitle).font(.caption2).foregroundStyle(DepthStudioColors.muted)\n                .helpText()", view)
            self.assertIn("輸出影片不會覆蓋原始影片。", view)
        self.assertIn("支援 iPhone 照片影片、MP4／MOV、ATMOS UDDF 及 Garmin FIT。", DEPTH)
        self.assertIn("最後一趟不一定游完整個泳池（例如 137.5 m），轉身節點會依泳池長度自動產生。", POOL)
        for text in ("數據顯示太快：將數據延後（＋）。", "滑桿範圍 −120 至 +120 秒"):
            self.assertIn(text, SYNC)
        self.assertGreaterEqual(SYNC.count(".helpText("), 8)

    def test_errors_and_warnings_stay_visible(self):
        # Error / warning texts are not marked as help.
        warning = SYNC[SYNC.index("誤差超過 3 秒"):SYNC.index("誤差超過 3 秒") + 200]
        self.assertNotIn("helpText", warning)
        for view in (DEPTH, POOL):
            status = view[view.index("private var statusSection"):view.index("private var statusSection") + 500]
            self.assertNotIn("helpText", status)
        pool_warning = POOL[POOL.index('accessibilityIdentifier("timeline.warning")') - 300:POOL.index('accessibilityIdentifier("timeline.warning")')]
        self.assertNotIn("helpText", pool_warning)


class FontEditorTests(unittest.TestCase):
    def test_effect_file_is_compiled_and_shared_by_preview_and_export(self):
        self.assertIn("- path: HUDTextEffect.swift", PROJECT)
        effect, factory, style = read("HUDTextEffect.swift"), read("HUDLayerFactory.swift"), read("HUDStyle.swift")
        self.assertIn("final class HUDEffectTextLayer: CATextLayer", effect)
        self.assertIn("HUDEffectTextLayer()", factory)
        self.assertIn("effect: style.effect", factory)
        self.assertIn("HUDEffectTextImage(", style)
        self.assertIn("HUDTextEffectDrawer.draw(", effect)
        self.assertIn("effect = (try? container.decodeIfPresent(HUDTextEffect.self, forKey: .effect)) ?? .none", style)

    def test_reference_tiles_and_controls(self):
        effect = read("HUDTextEffect.swift")
        for title in ("描邊粗細", "距離", "角度", "模糊化", "透明度", "陰影大小", "加框", "外邊粗細", "內邊粗細",
                      "前外框顏色", "外邊顏色", "重置效果"):
            self.assertIn(f'"{title}"', effect)


class FrameRateTests(unittest.TestCase):
    def test_frame_rate_tests_exist(self):
        tests = read("AppTests/HighFrameRateExportTests.swift")
        for rate in ("timescale: 30", "timescale: 50", "value: 1001, timescale: 60000", "timescale: 60", "timescale: 120"):
            self.assertIn(rate, tests)


if __name__ == "__main__":
    unittest.main()
