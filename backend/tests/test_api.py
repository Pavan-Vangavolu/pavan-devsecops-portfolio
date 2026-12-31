import os

os.environ.setdefault("SERVICE_ROLE", "profile")

from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402

client = TestClient(app)


def test_healthz():
    r = client.get("/healthz")
    assert r.status_code == 200 and r.json()["service"] == "profile"


def test_profile_section_from_seed_fallback():
    r = client.get("/api/profile")
    assert r.status_code == 200
    assert r.json()["data"]["name"] == "Pavan Kumar"


def test_other_roles_not_served_by_this_pod():
    # Each pod serves only its own section; routing is the Ingress's job.
    assert client.get("/api/skills").status_code == 404


def test_security_headers():
    r = client.get("/healthz")
    assert r.headers["x-content-type-options"] == "nosniff"
    assert r.headers["x-frame-options"] == "DENY"
