import unittest

import numpy as np
import pandas as pd

from lib import metrics as M


def preds(occ, labels=None, start=0):
    occ = list(occ)
    if labels is None:
        labels = [M.LABELS[i] for i in M.plain_labels(occ, 15, 30)]
    return pd.DataFrame({"t_s": range(start, start + len(occ)), "occupancy_smooth": occ, "label": labels})


def gt(rows):
    return pd.DataFrame(rows, columns=["start_s", "end_s", "label"])


class GroundTruthTest(unittest.TestCase):
    def test_valid_file(self):
        df, problems = M.read_ground_truth("start_s,end_s,label\n5,10,medium\n0,5,LOW\n")
        self.assertEqual(problems, [])
        self.assertEqual(df["start_s"].tolist(), [0, 5], "sorted by start")
        self.assertEqual(df["label"].tolist(), ["LOW", "MEDIUM"], "labels upper-cased")

    def test_problems(self):
        cases = {
            "a,b\n1,2\n": "Missing column",
            "start_s,end_s,label\n0,5,JAM\n": "Unknown label",
            "start_s,end_s,label\n5,5,LOW\n": "end_s must be after",
            "start_s,end_s,label\n0,6,LOW\n5,10,LOW\n": "overlap",
            "start_s,end_s,label\nx,5,LOW\n": "must be numbers",
            "start_s,end_s,label\n-5,0,LOW\n": "negative",
        }
        for text, fragment in cases.items():
            df, problems = M.read_ground_truth(text)
            self.assertIsNone(df, text)
            self.assertTrue(any(fragment in p for p in problems), (text, problems))

    def test_header_case_and_spaces(self):
        df, problems = M.read_ground_truth(" Start_s , END_S ,Label\n0,5,low\n")
        self.assertEqual(problems, [])


class WindowTest(unittest.TestCase):
    def test_majority_vote(self):
        p = preds([1] * 5 + [20] * 5, labels=["LOW"] * 3 + ["MEDIUM"] * 2 + ["MEDIUM"] * 4 + ["HIGH"])
        w = M.window_table(p, gt([(0, 5, "LOW"), (5, 10, "MEDIUM")]), 15, 30)
        self.assertEqual(w["predicted"].tolist(), ["LOW", "MEDIUM"])
        self.assertEqual(w["seconds"].tolist(), [5, 5])

    def test_tie_goes_to_mean_occupancy(self):
        # 2 LOW + 2 HIGH seconds: mean occupancy 20 is MEDIUM under 15/30.
        p = preds([5, 5, 35, 35], labels=["LOW", "LOW", "HIGH", "HIGH"])
        w = M.window_table(p, gt([(0, 4, "MEDIUM")]), 15, 30)
        self.assertEqual(w["predicted"].tolist(), ["MEDIUM"])

    def test_window_bounds_half_open_and_missing_data(self):
        p = preds([1, 1, 1, 50, 50])                     # t = 0..4
        w = M.window_table(p, gt([(0, 3, "LOW"), (3, 5, "HIGH"), (20, 25, "LOW")]), 15, 30)
        self.assertEqual(w["seconds"].tolist(), [3, 2, 0], "t=3 belongs to the second window only")
        self.assertEqual(w["predicted"].tolist()[:2], ["LOW", "HIGH"])
        self.assertTrue(pd.isna(w["predicted"].iloc[2]), "no predictions in that window")


class ScoreTest(unittest.TestCase):
    def test_known_example(self):
        windows = pd.DataFrame({"truth": ["LOW", "LOW", "MEDIUM", "HIGH", "HIGH", "HIGH"],
                                "predicted": ["LOW", "MEDIUM", "MEDIUM", "HIGH", "MEDIUM", None]})
        s = M.score(windows)
        self.assertEqual(s.windows_used, 5)
        self.assertEqual(s.windows_skipped, 1)
        self.assertAlmostEqual(s.accuracy, 3 / 5)
        self.assertEqual(s.confusion.loc["LOW"].tolist(), [1, 1, 0])
        self.assertEqual(s.confusion.loc["HIGH"].tolist(), [0, 1, 1])
        pc = s.per_class.set_index("label")
        self.assertAlmostEqual(pc.loc["MEDIUM", "precision"], round(1 / 3, 3))   # 1 of 3 MEDIUM predictions right
        self.assertAlmostEqual(pc.loc["HIGH", "recall"], 0.5)                     # 1 of 2 HIGH windows found
        self.assertEqual(pc.loc["LOW", "support"], 2)

    def test_empty(self):
        s = M.score(pd.DataFrame({"truth": ["LOW"], "predicted": [None]}))
        self.assertEqual(s.windows_used, 0)
        self.assertTrue(np.isnan(s.accuracy))


class SweepTest(unittest.TestCase):
    def test_recovers_true_thresholds(self):
        # Ground truth made with thresholds 10 / 25 on 5-second windows of constant occupancy.
        levels = [3, 12, 18, 27, 40, 8, 22, 33, 5, 26]
        occ = np.repeat(levels, 5)
        truth = [M.LABELS[i] for i in M.plain_labels(levels, 10, 25)]
        g = gt([(5 * i, 5 * i + 5, lab) for i, lab in enumerate(truth)])
        sweep = M.threshold_sweep(preds(occ), g, lows=range(2, 20), highs=range(15, 40))
        best = sweep.iloc[0]
        self.assertEqual(best.accuracy, 1.0)
        row = sweep[(sweep.low_max == 10) & (sweep.high_min == 25)]
        self.assertEqual(row.iloc[0].accuracy, 1.0)
        self.assertTrue((sweep.low_max < sweep.high_min).all())
        self.assertTrue(sweep.accuracy.is_monotonic_decreasing)
        wrong = sweep[(sweep.low_max == 2) & (sweep.high_min == 15)].iloc[0]
        self.assertLess(wrong.accuracy, 1.0)

    def test_default_grid(self):
        g = gt([(0, 5, "LOW")])
        sweep = M.threshold_sweep(preds([1] * 5), g)
        expected = sum(1 for lo in M.SWEEP_LOWS for hi in M.SWEEP_HIGHS if lo < hi)
        self.assertEqual(len(sweep), expected)


class SummaryTest(unittest.TestCase):
    def test_history_summary(self):
        df = pd.DataFrame({"timestamp": pd.date_range("2026-11-28 10:00:00", periods=5, freq="1s"),
                           "occupancy_smooth": [5, 10, 20, 35, 30],
                           "label": ["LOW", "LOW", "MEDIUM", "HIGH", "HIGH"]})
        s = M.summarize(df, "timestamp")
        self.assertEqual(s["duration_s"], 4.0)
        self.assertEqual(s["mean_occupancy"], 20.0)
        self.assertEqual(s["peak_occupancy"], 35.0)
        self.assertEqual(s["share"], {"LOW": 40.0, "MEDIUM": 20.0, "HIGH": 40.0})

    def test_eval_summary_and_history_conversion(self):
        s = M.summarize(preds([1, 2, 3, 4]), "t_s")
        self.assertEqual(s["duration_s"], 3.0)
        hist = pd.DataFrame({"timestamp": ["2026-11-28T10:00:05", "2026-11-28T10:00:06", "2026-11-28T10:00:08"],
                             "occupancy_smooth": [1, 2, 3], "label": ["low", "LOW", "LOW"]})
        p = M.history_as_predictions(hist)
        self.assertEqual(p["t_s"].tolist(), [0.0, 1.0, 3.0])
        self.assertEqual(p["label"].tolist(), ["LOW", "LOW", "LOW"])



class AblationTableTest(unittest.TestCase):
    def setUp(self):
        import tempfile
        from pathlib import Path
        self.dir = Path(tempfile.mkdtemp())
        good = preds([5] * 10 + [20] * 5 + [40] * 5)           # matches the labels below
        flat = preds([20] * 20)                                  # always MEDIUM
        good.to_csv(self.dir / "full.csv", index=False)
        flat.to_csv(self.dir / "flat.csv", index=False)
        self.variants = [
            {"name": "full", "description": "All stages", "data": self.dir / "full.csv"},
            {"name": "no_shadow", "description": "No shadow suppression", "data": self.dir / "flat.csv"},
            {"name": "no_smoothing", "description": "Not finished", "data": None},
        ]
        self.gt = gt([(0, 5, "LOW"), (5, 10, "LOW"), (10, 15, "MEDIUM"), (15, 20, "HIGH")])

    def test_statistics_without_labels(self):
        t = M.ablation_table(self.variants, None, 15, 30)
        self.assertEqual(list(t["variant"]), ["All stages", "No shadow suppression"], "unfinished skipped")
        self.assertEqual(t.loc[0, "LOW (% of time)"], 50.0)
        self.assertEqual(t.loc[1, "MEDIUM (% of time)"], 100.0)
        self.assertEqual(t.loc[1, "label changes / min"], 0.0)
        self.assertNotIn("accuracy (%)", t.columns)

    def test_accuracy_with_labels(self):
        t = M.ablation_table(self.variants, self.gt, 15, 30)
        self.assertEqual(t.loc[0, "accuracy (%)"], 100.0)
        self.assertEqual(t.loc[1, "accuracy (%)"], 25.0)
        self.assertIn("best sweep accuracy (%)", t.columns)
        self.assertEqual(t.loc[0, "best sweep accuracy (%)"], 100.0)


if __name__ == "__main__":
    unittest.main()
