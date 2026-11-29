"""Web server tests. Run from the repository root:

    .venv\Scripts\python -m unittest discover -s server/tests -t .

Importing this package points the shared lib at a temporary project root
(TRAFFIC_ROOT, as in frontend/tests), so the tests never touch the real
shared/ folder or videos.
"""
import atexit
import os
import shutil
import tempfile
from pathlib import Path

TEST_ROOT = Path(tempfile.mkdtemp(prefix="traffic_api_test_"))
(TEST_ROOT / "data" / "videos").mkdir(parents=True)
(TEST_ROOT / "data" / "groundtruth").mkdir(parents=True)
(TEST_ROOT / "shared" / "runs").mkdir(parents=True)
os.environ["TRAFFIC_ROOT"] = str(TEST_ROOT)
atexit.register(shutil.rmtree, TEST_ROOT, ignore_errors=True)
