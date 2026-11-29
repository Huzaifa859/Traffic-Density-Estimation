"""Labelling API: video streaming, saving labels, agreement between two labellers."""
import shutil
import unittest

import cv2
import numpy as np

from server.tests import TEST_ROOT
from server.core import io
from fastapi.testclient import TestClient
from server.app import app

VIDEO = "data/videos/labelclip.mp4"
GT = TEST_ROOT / "data" / "groundtruth"


def windows(labels, length=5):
    return [{"start_s": i * length, "end_s": (i + 1) * length, "label": lab} for i, lab in enumerate(labels)]


class LabelsApiTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        vw = cv2.VideoWriter(str(TEST_ROOT / VIDEO), cv2.VideoWriter_fourcc(*"mp4v"), 10, (160, 120))
        for k in range(30):
            vw.write(np.full((120, 160, 3), 8 * k, np.uint8))
        vw.release()
        cls.client = TestClient(app)

    def setUp(self):
        shutil.rmtree(GT, ignore_errors=True)
        GT.mkdir(parents=True)

    def test_video_is_streamed_with_range_support(self):
        full = self.client.get("/api/videos/file", params={"path": VIDEO})
        self.assertEqual(full.status_code, 200)
        self.assertEqual(full.headers["content-type"], "video/mp4")
        part = self.client.get("/api/videos/file", params={"path": VIDEO}, headers={"Range": "bytes=0-99"})
        self.assertEqual(part.status_code, 206)
        self.assertEqual(len(part.content), 100)
        self.assertEqual(part.content, full.content[:100])
        self.assertEqual(self.client.get("/api/videos/file", params={"path": "nope.mp4"}).status_code, 404)

    def test_save_and_load_final_labels(self):
        r = self.client.put("/api/labels", json={"video": VIDEO, "windows": windows(["low", "MEDIUM", "HIGH"])})
        self.assertEqual(r.status_code, 200, r.text)
        self.assertEqual(r.json()["file"], "labelclip.csv")
        text = (GT / "labelclip.csv").read_text()
        self.assertEqual(text.splitlines(), ["start_s,end_s,label", "0,5,LOW", "5,10,MEDIUM", "10,15,HIGH"])
        g = self.client.get("/api/labels", params={"video": VIDEO}).json()
        self.assertTrue(g["exists"])
        self.assertEqual([w["label"] for w in g["windows"]], ["LOW", "MEDIUM", "HIGH"])
        self.assertEqual(io.list_ground_truth()[0].name, "labelclip.csv", "the Evaluation page sees it")

    def test_bad_labels_and_overlaps_are_rejected(self):
        bad = self.client.put("/api/labels", json={"video": VIDEO, "windows": windows(["LOW", "JAM"])})
        self.assertEqual(bad.status_code, 400)
        self.assertIn("Unknown label", bad.json()["detail"])
        overlap = [{"start_s": 0, "end_s": 6, "label": "LOW"}, {"start_s": 5, "end_s": 10, "label": "LOW"}]
        self.assertEqual(self.client.put("/api/labels", json={"video": VIDEO, "windows": overlap}).status_code, 400)
        name = self.client.put("/api/labels", json={"video": VIDEO, "labeller": "../x", "windows": []})
        self.assertEqual(name.status_code, 400)

    def test_two_labellers_agreement(self):
        self.client.put("/api/labels", json={"video": VIDEO, "labeller": "Ali", "windows": windows(["LOW", "LOW", "MEDIUM", "HIGH"])})
        self.client.put("/api/labels", json={"video": VIDEO, "labeller": "Sara", "windows": windows(["LOW", "MEDIUM", "MEDIUM", "HIGH"])})
        g = self.client.get("/api/labels", params={"video": VIDEO, "labeller": "Ali"}).json()
        self.assertEqual(g["file"], "labelclip__Ali.csv")
        self.assertEqual(g["labellers"], ["Ali", "Sara"])
        a = self.client.get("/api/labels/agreement", params={"video": VIDEO}).json()
        self.assertTrue(a["ready"])
        self.assertEqual(a["common"], 4)
        self.assertEqual(a["agreement"], 0.75)
        self.assertEqual(a["disagreements"], [{"start_s": 5.0, "end_s": 10.0, "a": "LOW", "b": "MEDIUM"}])
        self.assertGreater(a["kappa"], 0.5)
        self.assertEqual(len(a["agreed"]), 3)

    def test_agreement_needs_two_labellers(self):
        self.client.put("/api/labels", json={"video": VIDEO, "labeller": "Ali", "windows": windows(["LOW"])})
        self.assertFalse(self.client.get("/api/labels/agreement", params={"video": VIDEO}).json()["ready"])


if __name__ == "__main__":
    unittest.main()
