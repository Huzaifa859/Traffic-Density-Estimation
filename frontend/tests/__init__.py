"""Frontend tests. Run from the repository root:

    .venv\\Scripts\\python -m unittest discover -s frontend/tests -t .

Importing this package points lib.io at a temporary project root (with
data/videos and shared/) through TRAFFIC_ROOT, so the tests never touch the
real shared/ folder or videos.
"""
import atexit
import os
import shutil
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
FRONTEND = REPO / "frontend"
TEST_ROOT = Path(tempfile.mkdtemp(prefix="traffic_ui_test_"))
(TEST_ROOT / "data" / "videos").mkdir(parents=True)
(TEST_ROOT / "shared").mkdir()
os.environ["TRAFFIC_ROOT"] = str(TEST_ROOT)
if str(FRONTEND) not in sys.path:
    sys.path.insert(0, str(FRONTEND))
atexit.register(shutil.rmtree, TEST_ROOT, ignore_errors=True)
