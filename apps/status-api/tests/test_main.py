from app.main import app
from fastapi.testclient import TestClient

client = TestClient(app)


def test_root():
    r = client.get("/")
    assert r.status_code == 200
    assert r.json()["service"] == "status-api"


def test_probes():
    assert client.get("/healthz").status_code == 200
    assert client.get("/readyz").status_code == 200
    client.post("/admin/ready/false")
    assert client.get("/readyz").status_code == 503
    client.post("/admin/ready/true")


def test_fail_always():
    assert client.get("/fail?rate=1").status_code == 500


def test_metrics_exposed():
    client.get("/work?ms=1")
    body = client.get("/metrics").text
    assert "http_requests_total" in body
    assert "http_request_duration_seconds_bucket" in body
