"""One codebase, four independently deployed portfolio services.

SERVICE_ROLE decides which section this pod serves (profile | skills |
experience | projects). Each role is its own Deployment/Service in
Kubernetes, so every icon on the frontend is backed by a separate pod,
exactly like a small microservices system. Data lives in PostgreSQL;
the bundled seed.json is only a local-dev/test fallback.
"""
import json
import os
import time
from pathlib import Path

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import JSONResponse, PlainTextResponse
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

ROLE = os.getenv("SERVICE_ROLE", "profile")
ENV = os.getenv("ENV", "dev")
REQUIRE_DB = os.getenv("REQUIRE_DB", "false").lower() == "true"
DATABASE_URL = os.getenv("DATABASE_URL", "")
SEED = json.loads((Path(__file__).parent / "seed.json").read_text())

REQUESTS = Counter("http_requests_total", "HTTP requests", ["service", "path", "status"])
LATENCY = Histogram("http_request_seconds", "HTTP latency", ["service", "path"])

app = FastAPI(title=f"portfolio-{ROLE}-service", docs_url=None if ENV == "prod" else "/docs",
              redoc_url=None, openapi_url=None if ENV == "prod" else "/openapi.json")


@app.middleware("http")
async def security_and_metrics(request: Request, call_next):
    start = time.time()
    response = await call_next(request)
    response.headers.update({
        "X-Content-Type-Options": "nosniff",
        "X-Frame-Options": "DENY",
        "Referrer-Policy": "no-referrer",
        "Content-Security-Policy": "default-src 'none'; frame-ancestors 'none'",
        "Cache-Control": "no-store",
    })
    REQUESTS.labels(ROLE, request.url.path, response.status_code).inc()
    LATENCY.labels(ROLE, request.url.path).observe(time.time() - start)
    return response


def fetch_section(key: str) -> dict:
    """Read one section from PostgreSQL; fall back to seed only in dev."""
    if DATABASE_URL:
        import psycopg
        with psycopg.connect(DATABASE_URL, connect_timeout=3) as conn:
            row = conn.execute(
                "SELECT payload FROM portfolio_sections WHERE section_key = %s", (key,)
            ).fetchone()
        if row is None:
            raise HTTPException(404, f"section '{key}' not seeded yet")
        return row[0]
    if REQUIRE_DB:
        raise HTTPException(503, "database not configured")
    return SEED[key]


@app.get("/healthz")
def healthz():
    return {"status": "ok", "service": ROLE}


@app.get("/readyz")
def readyz():
    if DATABASE_URL:
        try:
            import psycopg
            with psycopg.connect(DATABASE_URL, connect_timeout=3) as conn:
                conn.execute("SELECT 1")
        except Exception:
            return JSONResponse({"status": "db-unreachable", "service": ROLE}, status_code=503)
    elif REQUIRE_DB:
        return JSONResponse({"status": "db-not-configured", "service": ROLE}, status_code=503)
    return {"status": "ready", "service": ROLE}


@app.get("/metrics")
def metrics():
    return PlainTextResponse(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get(f"/api/{ROLE}")
def section():
    return {"service": ROLE, "pod": os.getenv("HOSTNAME", "local"), "data": fetch_section(ROLE)}
