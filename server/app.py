"""FastAPI app: REST API, the live WebSocket and the built React frontend (web/dist)."""
from __future__ import annotations

from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles

from .api import router
from .labels import router as labels_router
from .core import REPO
from .live import hub

DIST = REPO / "web" / "dist"


@asynccontextmanager
async def lifespan(_: FastAPI):
    hub.start()
    yield
    await hub.stop()


app = FastAPI(title="Traffic Density Estimation", lifespan=lifespan, docs_url="/api/docs",
              openapi_url="/api/openapi.json", redoc_url=None)
app.include_router(router)
app.include_router(labels_router)


@app.websocket("/api/live")
async def live(ws: WebSocket):
    await hub.connect(ws)
    try:
        while True:
            await ws.receive_text()            # clients only listen; this detects closing
    except WebSocketDisconnect:
        pass
    finally:
        hub.disconnect(ws)


if (DIST / "assets").is_dir():
    app.mount("/assets", StaticFiles(directory=DIST / "assets"), name="assets")


@app.get("/{path:path}", include_in_schema=False)
def spa(path: str):
    """The React app: real files from web/dist, index.html for its page routes."""
    if path.startswith("api/"):
        return JSONResponse({"detail": "Not found."}, status_code=404)
    target = (DIST / path).resolve()
    if path and target.is_file() and DIST.resolve() in target.parents:
        return FileResponse(target)
    index = DIST / "index.html"
    if index.is_file():
        return FileResponse(index, headers={"Cache-Control": "no-cache"})
    return JSONResponse({"detail": "The web frontend is not built yet: run `npm run build` in web/."},
                        status_code=503)
