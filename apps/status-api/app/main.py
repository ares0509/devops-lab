"""status-api: a tiny service built to be observed and broken on purpose.

Endpoints
  GET /            hello + version
  GET /healthz     liveness (process is alive; never checks dependencies)
  GET /readyz      readiness (can I take traffic right now?)
  GET /metrics     Prometheus metrics (RED: Rate, Errors, Duration)
  GET /work?ms=N   simulate N ms of work            -> latency alert
  GET /fail?rate=R fail with probability R (0..1)    -> error-rate alert
  GET /leak?mb=N   retain N MB per call              -> memory growth, OOMKilled
"""
import json
import logging
import os
import random
import sys
import time

from fastapi import FastAPI, HTTPException, Request, Response
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

VERSION = os.getenv("APP_VERSION", "dev")


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload = {"ts": round(record.created, 3), "level": record.levelname, "msg": record.getMessage()}
        payload.update(getattr(record, "extra_fields", {}))
        return json.dumps(payload)


handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(JsonFormatter())
log = logging.getLogger("status-api")
log.addHandler(handler)
log.setLevel(logging.INFO)

REQUESTS = Counter("http_requests_total", "HTTP requests", ["method", "path", "status"])
LATENCY = Histogram(
    "http_request_duration_seconds",
    "HTTP request latency",
    ["method", "path"],
    buckets=(0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5),
)

app = FastAPI(title="status-api", version=VERSION)
_leak: list[bytearray] = []
_ready = {"value": True}


@app.middleware("http")
async def observe(request: Request, call_next):
    path = request.url.path
    start = time.perf_counter()
    status = 500
    try:
        response = await call_next(request)
        status = response.status_code
        return response
    finally:
        elapsed = time.perf_counter() - start
        if path != "/metrics":
            REQUESTS.labels(request.method, path, str(status)).inc()
            LATENCY.labels(request.method, path).observe(elapsed)
            level = logging.ERROR if status >= 500 else logging.INFO
            log.log(level, "request", extra={"extra_fields": {
                "method": request.method, "path": path, "status": status, "duration_ms": round(elapsed * 1000, 1)}})


@app.get("/")
def root():
    return {"service": "status-api", "version": VERSION}


@app.get("/healthz")
def healthz():
    return {"status": "alive"}


@app.get("/readyz")
def readyz(response: Response):
    if not _ready["value"]:
        response.status_code = 503
        return {"status": "not ready"}
    return {"status": "ready"}


@app.post("/admin/ready/{value}")
def set_ready(value: bool):
    """Flip readiness to watch the pod drop out of the Service endpoints without restarting."""
    _ready["value"] = value
    return {"ready": value}


@app.get("/metrics")
def metrics():
    return Response(generate_latest(), media_type=CONTENT_TYPE_LATEST)


@app.get("/work")
def work(ms: int = 50):
    time.sleep(min(ms, 10_000) / 1000)
    return {"slept_ms": ms}


@app.get("/fail")
def fail(rate: float = 0.5):
    if random.random() < rate:
        raise HTTPException(status_code=500, detail="injected failure")
    return {"ok": True}


@app.get("/leak")
def leak(mb: int = 10):
    _leak.append(bytearray(mb * 1024 * 1024))
    return {"retained_mb": sum(len(b) for b in _leak) // (1024 * 1024)}
