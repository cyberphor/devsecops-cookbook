"""Expose only Harbor's job and trial browsing routes on the tenant gateway."""

from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.routing import APIRoute
from harbor.viewer import server
from starlette.routing import Mount

JOBS = Path("/home/harbor/jobs")
STATIC = Path(server.__file__).with_name("static")
JOB = "/api/jobs/{job_name}"
TRIAL = JOB + "/trials/{trial_name}"
READ_ROUTES = {
    "/favicon.ico",
    "/favicon.svg",
    "/api/health",
    "/api/jobs",
    "/api/jobs/filters",
    "/api/rollouts",
    "/api/rollouts/filters",
    "/api/compare",
    JOB,
    JOB + "/analysis",
    JOB + "/tasks",
    JOB + "/tasks/filters",
    JOB + "/chart-trials",
    JOB + "/trials",
    TRIAL,
    TRIAL + "/navigation",
    TRIAL + "/trajectory",
    TRIAL + "/interaction",
    TRIAL + "/verifier-output",
}

app = FastAPI(openapi_url=None)
viewer = server.create_app(JOBS, static_dir=STATIC)
for route in viewer.routes:
    if (
        isinstance(route, Mount)
        and route.path in {"/assets", "/fonts"}
        or (
            isinstance(route, APIRoute)
            and route.methods == {"GET"}
            and route.path in READ_ROUTES
        )
    ):
        app.router.routes.append(route)


@app.get("/api/config")
def config() -> dict:
    return {
        "folder": str(JOBS),
        "mode": "jobs",
        "source": "folder",
        "server_url": None,
        "environments": ["ack"],
        "capabilities": {
            "analysis": True,
            "controls": False,
            "launch": False,
            "upload": False,
            "workspace": False,
            "pages": False,
        },
    }


@app.get("/api/auth/status")
def auth_status() -> dict:
    return {"authenticated": False, "username": None}


@app.get("/{path:path}")
def frontend(path: str) -> FileResponse:
    if path.startswith("api/"):
        raise HTTPException(status_code=404)
    return FileResponse(STATIC / "index.html")
