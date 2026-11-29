"""Start the web app: `python -m server` (listens on this computer only)."""
import argparse
import webbrowser
import threading

import uvicorn


def main() -> None:
    p = argparse.ArgumentParser(description="Traffic Density Estimation web app")
    p.add_argument("--port", type=int, default=8000)
    p.add_argument("--no-browser", action="store_true", help="do not open the browser")
    a = p.parse_args()
    url = f"http://localhost:{a.port}"
    if not a.no_browser:
        threading.Timer(1.5, lambda: webbrowser.open(url)).start()
    print(f"Traffic Density Estimation: {url}  (Ctrl+C to stop)")
    # 127.0.0.1 only: the app starts and stops MATLAB and shows stream URLs.
    uvicorn.run("server.app:app", host="127.0.0.1", port=a.port, log_level="warning")


if __name__ == "__main__":
    main()
