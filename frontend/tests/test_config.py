import copy
import json
import re
import unittest

from frontend.tests import REPO, TEST_ROOT
from lib import config as C


def spec_example() -> dict:
    """The config.json example in docs/SPEC.md section 4.1."""
    text = (REPO / "docs" / "SPEC.md").read_text(encoding="utf-8")
    section = text.split("### 4.1", 1)[1]
    block = section.split("```", 2)[1]
    return json.loads(block)


class DefaultsTest(unittest.TestCase):
    def test_defaults_match_spec_4_1(self):
        # backend/tests checks the MATLAB defaults against the same example.
        # Documented extensions are the only additions, with SPEC-neutral defaults.
        # The one deliberate change is the default video: the SPEC's clip1.mp4 was
        # removed from the project (README).
        expected = spec_example()
        self.assertEqual(expected["source"]["path"], "data/videos/clip1.mp4")
        expected["source"]["path"] = "data/videos/Road traffic video for object recognition.mp4"
        for (section, key), value in C.EXTENSIONS.items():
            self.assertNotIn(key, expected.get(section, {}), "an extension must not shadow a SPEC key")
            expected.setdefault(section, {})[key] = value
        self.assertEqual(C.DEFAULTS, expected)

    def test_calibration_rules_match_the_backend(self):
        cfg = C.defaults()
        self.assertEqual(C.calibration_problems(cfg["calibration"]), [])
        c = cfg["calibration"]
        self.assertIn("in order", " ".join(C.calibration_problems(dict(c, x=[0.4, 0.6, 0.45, 0.55]))))
        self.assertIn("near edge", " ".join(C.calibration_problems(dict(c, y=[0.65, 0.65, 0.9, 0.9]))))
        self.assertIn("no area", " ".join(C.calibration_problems(dict(c, y=[0.9] * 4))))
        self.assertIn("4 points", " ".join(C.calibration_problems(dict(c, x=[0.4, 0.6, 0.5]))))
        self.assertIn("width", " ".join(C.calibration_problems(dict(c, width_m=0))))
        self.assertEqual(C.calibration_problems(dict(c, max_distance_m=0)), [], "0 = no limit")

    def test_alpha_fg_rule(self):
        cfg = C.defaults()
        cfg["background"].update(alpha=0.005, alpha_fg=0.01)
        self.assertTrue(any("under detections" in p for p in C.validate(cfg)))

    def test_every_tunable_has_a_widget(self):
        # source, roi, zones and calibration are edited on the frame in Setup, run is set by the app
        on_frame = ("source", "roi", "zones", "calibration", "counting", "run")
        tunables = {(s, k) for s, d in C.DEFAULTS.items() if s not in on_frame for k in d}
        widgets = {(p.section, p.key) for p in C.PARAMS}
        self.assertEqual(widgets, tunables)

    def test_defaults_are_valid_and_inside_widget_ranges(self):
        self.assertEqual(C.validate(C.defaults()), [])
        for p in C.PARAMS:
            v = C.DEFAULTS[p.section][p.key]
            if p.kind in ("int", "float"):
                self.assertTrue(p.lo <= v <= p.hi, f"{p.section}.{p.key}")
            elif p.kind == "choice":
                self.assertIn(v, p.choices)

    def test_widget_ranges_stay_inside_backend_rules(self):
        # Same limits as backend/loadConfig.m (or narrower).
        r = {(p.section, p.key): p for p in C.PARAMS}
        self.assertGreaterEqual(r["proc", "width"].lo, 32)
        self.assertGreaterEqual(r["proc", "frame_step"].lo, 1)
        self.assertGreaterEqual(r["background", "alpha"].lo, 0)     # 0 = fixed background (ablation)
        self.assertGreater(r["background", "reset_roi_frac"].lo, 0)
        self.assertGreater(r["density", "smooth_window_s"].lo, 0)
        self.assertGreater(r["output", "history_every_s"].lo, 0)
        self.assertGreaterEqual(r["perspective", "far_weight"].lo, 1)
        self.assertLess(r["blobs", "min_area_frac"].hi, 1)
        self.assertLessEqual(r["foreground", "thresh_floor"].hi, 255)
        self.assertTrue(all(k % 2 == 1 for k in r["preprocess", "median_k"].choices))
        self.assertEqual(set(r["blobs", "connectivity"].choices), {4, 8})


class ValidateTest(unittest.TestCase):
    def check(self, mutate, fragment):
        cfg = C.defaults()
        mutate(cfg)
        problems = C.validate(cfg)
        self.assertTrue(any(fragment in p for p in problems), problems)

    def test_cross_field_rules(self):
        self.check(lambda c: c["density"].update(low_max=30, high_min=30), "low_max")
        self.check(lambda c: c["background"].update(alpha=0.005, alpha_slow=0.01), "learning rate")
        self.check(lambda c: c["foreground"].update(shadow_v_lo=0.9, shadow_v_hi=0.5), "Shadow brightness")

    def test_roi_rules(self):
        self.check(lambda c: c.update(roi={"x": [0.1, 0.9], "y": [0.5, 0.5]}), "at least 3")
        self.check(lambda c: c.update(roi={"x": [0.1, 0.5, 0.9], "y": [0.1, 0.5, 0.9]}), "no area")
        self.check(lambda c: c.update(roi={"x": [0.1, 1.5, 0.5], "y": [0.1, 0.1, 0.9]}), "inside the image")

    def test_value_rules(self):
        self.check(lambda c: c["proc"].update(width="640"), "proc.width")
        self.check(lambda c: c["proc"].update(width=5000), "proc.width")
        self.check(lambda c: c["proc"].update(frame_step=1.5), "whole number")
        self.check(lambda c: c["preprocess"].update(median_k=4), "preprocess.median_k")
        self.check(lambda c: c["foreground"].update(use_otsu=1), "foreground.use_otsu")
        self.check(lambda c: c["source"].update(mode="stream"), "source.mode")
        self.check(lambda c: c["source"].update(path=" "), "video file")
        self.check(lambda c: c["source"].update(mode="live", path=""), "live source")

    def test_live_config_is_valid(self):
        cfg = C.defaults()
        cfg["source"] = {"mode": "live", "path": "http://192.168.1.20:8080/video", "loop": False}
        self.assertEqual(C.validate(cfg), [])


class SaveLoadTest(unittest.TestCase):
    def setUp(self):
        self.path = TEST_ROOT / "shared" / "cfg_test.json"

    def tearDown(self):
        self.path.unlink(missing_ok=True)

    def test_round_trip_and_exact_keys(self):
        cfg = C.defaults()
        cfg["density"]["low_max"] = 12.5
        cfg["extra"] = {"x": 1}                       # never written
        cfg["proc"]["bogus"] = 3
        C.save(cfg, self.path)
        raw = json.loads(self.path.read_text(encoding="utf-8"))
        self.assertEqual(list(raw), list(C.DEFAULTS))
        self.assertEqual({s: set(v) for s, v in raw.items()}, {s: set(v) for s, v in C.DEFAULTS.items()})
        loaded, problems = C.load(self.path)
        self.assertEqual(problems, [])
        self.assertEqual(loaded["density"]["low_max"], 12.5)

    def test_invalid_config_is_not_saved(self):
        cfg = C.defaults()
        cfg["density"]["low_max"] = 50
        with self.assertRaises(ValueError):
            C.save(cfg, self.path)
        self.assertFalse(self.path.exists())

    def test_missing_file_gives_defaults(self):
        cfg, problems = C.load(TEST_ROOT / "shared" / "nope.json")
        self.assertEqual(cfg, C.defaults())
        self.assertEqual(problems, [])

    def test_merge_drops_unknown_keys(self):
        cfg = C.merge_defaults({"density": {"low_max": 9, "lowmax": 1}, "junk": {}})
        self.assertEqual(cfg["density"]["low_max"], 9)
        self.assertNotIn("lowmax", cfg["density"])
        self.assertNotIn("junk", cfg)


class RoiPerVideoTest(unittest.TestCase):
    def setUp(self):
        C.ROI_PRESETS_PATH.unlink(missing_ok=True)
        C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)

    def tearDown(self):
        C.ROI_PRESETS_PATH.unlink(missing_ok=True)
        C.VIDEO_SETTINGS_PATH.unlink(missing_ok=True)

    def test_settings_follow_the_video(self):
        a = C.defaults()
        a["source"]["path"] = "data/videos/a.mp4"
        a["density"].update(low_max=6.0, high_min=14.0)
        a["foreground"]["hysteresis_threshold"] = True
        C.save(a, TEST_ROOT / "shared" / "cfg_s.json", remember=True)
        b, _ = C.switch_video(a, "data/videos/b.mp4")
        b["density"].update(low_max=10.0, high_min=20.0)
        b["foreground"]["hysteresis_threshold"] = False
        b["roi"] = {"x": [0.2, 0.8, 0.5], "y": [0.3, 0.3, 0.9]}
        C.save(b, TEST_ROOT / "shared" / "cfg_s.json", remember=True)
        back, found = C.switch_video(b, "data/videos/a.mp4")
        self.assertTrue(found)
        self.assertEqual((back["density"]["low_max"], back["density"]["high_min"]), (6.0, 14.0))
        self.assertTrue(back["foreground"]["hysteresis_threshold"])
        self.assertEqual(back["roi"], a["roi"])
        again, _ = C.switch_video(back, "data/videos/b.mp4")
        self.assertEqual(again["density"]["low_max"], 10.0)
        self.assertFalse(again["foreground"]["hysteresis_threshold"])
        self.assertEqual(again["roi"]["x"], [0.2, 0.8, 0.5])
        (TEST_ROOT / "shared" / "cfg_s.json").unlink(missing_ok=True)

    def test_unknown_or_missing_keys_in_saved_settings(self):
        import json as _json
        C.VIDEO_SETTINGS_PATH.write_text(_json.dumps({"data/videos/old.mp4": {
            "density": {"low_max": 9, "bogus": 1}, "nonsense": {}}}), encoding="utf-8")
        s = C.settings_for("data/videos/old.mp4")
        self.assertEqual(s, {"density": {"low_max": 9}})
        cfg, found = C.switch_video(C.defaults(), "data/videos/old.mp4")
        self.assertEqual(cfg["density"]["low_max"], 9)
        self.assertEqual(cfg["density"]["high_min"], 30, "missing keys keep the current value")
        self.assertFalse(found, "no road area saved for it")

    def test_legacy_roi_presets_still_read(self):
        import json as _json
        C.ROI_PRESETS_PATH.write_text(_json.dumps({"data/videos/c.mp4": {"x": [0, 1, 0.5], "y": [0, 0, 1]}}),
                                      encoding="utf-8")
        self.assertEqual(C.roi_for("data/videos/c.mp4"), {"x": [0, 1, 0.5], "y": [0, 0, 1]})

    def test_remember_and_switch(self):
        cfg = C.defaults()
        cfg["source"]["path"] = "data/videos/a.mp4"
        roi_a = {"x": [0, 1, 1, 0], "y": [0.5, 0.5, 1, 1]}
        cfg["roi"] = roi_a
        # switching to a video without a saved road area keeps the ROI, but remembers A's first
        new, found = C.switch_video(cfg, "data/videos/b.mp4")
        self.assertFalse(found)
        self.assertEqual(new["source"], {"mode": "file", "path": "data/videos/b.mp4", "loop": True})
        self.assertEqual(new["roi"], roi_a)
        self.assertEqual(C.roi_for("data/videos/a.mp4"), roi_a)
        self.assertIsNone(C.roi_for("data/videos/b.mp4"), "nothing saved for b yet")
        # the user draws b's road area in Setup and saves (remember=True)
        roi_b = {"x": [0.2, 0.8, 0.5], "y": [0.3, 0.3, 0.9]}
        new["roi"] = roi_b
        C.save(new, TEST_ROOT / "shared" / "cfg_roi.json", remember=True)
        # switching back and forth restores each video's own road area
        back, found = C.switch_video(new, "data/videos/a.mp4")
        self.assertTrue(found)
        self.assertEqual(back["roi"], roi_a)
        again, found = C.switch_video(back, "data/videos/b.mp4")
        self.assertTrue(found)
        self.assertEqual(again["roi"], roi_b)
        (TEST_ROOT / "shared" / "cfg_roi.json").unlink(missing_ok=True)

    def test_save_does_not_remember_by_default(self):
        cfg = C.defaults()
        C.save(cfg, TEST_ROOT / "shared" / "cfg_roi2.json")
        self.assertIsNone(C.roi_for(cfg["source"]["path"]))
        (TEST_ROOT / "shared" / "cfg_roi2.json").unlink(missing_ok=True)

    def test_paths_with_backslashes_match(self):
        C.remember_roi(r"data\videos\c.mp4", {"x": [0, 1, 0.5], "y": [0, 0, 1]})
        self.assertIsNotNone(C.roi_for("data/videos/c.mp4"))


class HelpersTest(unittest.TestCase):
    def test_clean_number(self):
        p = {(q.section, q.key): q for q in C.PARAMS}
        self.assertEqual(C.clean_number(p["density", "low_max"], 0.1 + 0.2), 0.3)
        self.assertEqual(C.clean_number(p["background", "alpha"], 0.010000000000000002), 0.01)
        self.assertEqual(C.clean_number(p["proc", "width"], 640.0), 640)
        self.assertIsInstance(C.clean_number(p["proc", "width"], 640.0), int)

    def test_run_id_is_folder_safe(self):
        self.assertRegex(C.new_run_id(), r"^\d{8}_\d{6}$")

    def test_roi_area(self):
        self.assertAlmostEqual(C.roi_area([0, 1, 1, 0], [0, 0, 1, 1]), 1.0)


if __name__ == "__main__":
    unittest.main()
