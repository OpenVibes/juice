"""Accounts, CSRF, rate limiting, key scopes, per-user isolation and static endpoints."""

from __future__ import annotations

import sqlite3
from pathlib import Path

from fastapi.testclient import TestClient

from .conftest import CSRF, Clock, bearer, make_app, make_key, post_report, register


def test_public_endpoints(client: TestClient) -> None:
    r = client.get("/api/v1/health")
    assert r.status_code == 200
    assert r.json() == {"app": "juice", "version": "0.2.0", "ok": True}

    assert client.get("/").status_code == 200
    assert "Every limit" in client.get("/").text
    assert client.get("/icon.png").status_code == 200
    assert client.get("/icon.png").headers["content-type"].startswith("image/png")
    rep = client.get("/reporter.py")
    assert rep.status_code == 200
    assert "def collect_report" in rep.text
    assert client.get("/app/").status_code == 200
    assert client.get("/app", follow_redirects=False).status_code == 307


def test_auth_lifecycle_and_password_rules(client: TestClient) -> None:
    st = client.get("/api/v1/auth/state").json()
    assert st == {"has_owner": False, "registration_open": True, "signed_in": False}

    # Too short password
    r = client.post("/api/v1/auth/register", json={"email": "a@example.com", "password": "short"})
    assert r.status_code == 400
    assert "10" in r.json()["detail"]

    # First user becomes owner
    reg = register(client, "owner@example.com", "owner-pass-1", "Owner")
    assert reg["user"]["role"] == "owner"
    assert reg["token"].startswith("jus_")

    # Second registration closed
    r2 = client.post("/api/v1/auth/register", json={"email": "b@example.com", "password": "other-pass-1"})
    assert r2.status_code == 403

    # Cookie auth state
    assert client.get("/api/v1/auth/state").json()["signed_in"] is True
    assert client.get("/api/v1/auth/state").json()["has_owner"] is True
    assert client.get("/api/v1/auth/state").json()["registration_open"] is False

    # CSRF header required on cookie writes
    r_nocsrf = client.patch("/api/v1/me", json={"name": "Nope"})
    assert r_nocsrf.status_code == 403
    assert "X-Juice" in r_nocsrf.json()["detail"]

    r_csrf = client.patch("/api/v1/me", json={"name": "Owner Two"}, headers=CSRF)
    assert r_csrf.status_code == 200
    assert r_csrf.json()["name"] == "Owner Two"

    # Bearer doesn't need CSRF
    r_bearer = client.patch("/api/v1/me", json={"name": "Owner Three"}, headers=bearer(reg["token"]))
    assert r_bearer.status_code == 200
    assert r_bearer.json()["name"] == "Owner Three"

    # Password change keeps current session, revokes others
    other = client.post("/api/v1/auth/login", json={"email": "owner@example.com", "password": "owner-pass-1"}).json()
    r_pw = client.patch(
        "/api/v1/me",
        json={"current_password": "owner-pass-1", "password": "new-strong-pass"},
        headers=bearer(reg["token"]),
    )
    assert r_pw.status_code == 200
    assert client.get("/api/v1/me", headers=bearer(reg["token"])).status_code == 200
    assert client.get("/api/v1/me", headers=bearer(other["token"])).status_code == 401

    # Logout-all voids sessions and keys
    k = make_key(client, reg["token"], "k1", "full")
    assert client.post("/api/v1/auth/logout-all", headers=bearer(reg["token"])).status_code == 200
    assert client.get("/api/v1/me", headers=bearer(reg["token"])).status_code == 401
    assert client.get("/api/v1/me", headers=bearer(k["token"])).status_code == 401


def test_login_rate_limit(client: TestClient, clock: Clock) -> None:
    register(client, "user@example.com", "correct-pass-1")
    for _ in range(10):
        r = client.post("/api/v1/auth/login", json={"email": "user@example.com", "password": "wrong-pass-1"})
        assert r.status_code == 401
    r_limited = client.post("/api/v1/auth/login", json={"email": "user@example.com", "password": "correct-pass-1"})
    assert r_limited.status_code == 429

    # Different email still works
    assert client.post("/api/v1/auth/login", json={"email": "other@example.com", "password": "wrong"}).status_code == 401

    # After 5 minutes, allowed again
    clock.advance(301)
    r_ok = client.post("/api/v1/auth/login", json={"email": "user@example.com", "password": "correct-pass-1"})
    assert r_ok.status_code == 200


def test_keys_stored_hashed_and_scopes_enforced(client: TestClient, tmp_path: Path) -> None:
    owner = register(client, "owner@example.com", "owner-pass-1")
    tok = owner["token"]
    k_read = make_key(client, tok, "reader", "read")
    k_rep = make_key(client, tok, "reporter", "reporter")
    k_full = make_key(client, tok, "full", "full")
    assert k_read["token"].startswith("juk_")

    # Stored only as hash
    db_path = tmp_path / "data" / "juice.sqlite"
    con = sqlite3.connect(db_path)
    hashes = [r[0] for r in con.execute("SELECT hash FROM tokens").fetchall()]
    con.close()
    assert k_read["token"] not in hashes
    assert k_rep["token"] not in hashes
    assert k_full["token"] not in hashes

    # Create a computer + glass via reporter key
    rep_res = post_report(client, k_rep["token"], "Box", [{
        "provider": {"id": "claude", "kind": "claude", "name": "Claude Code", "colors": ["#D97757"], "garnish": "citrusWheel"},
        "reading": {"windows": [{"id": "short", "title": "5 hours", "used_percent": 30, "resets_at": None, "window_minutes": 300}], "installed": True},
    }])
    cid = rep_res["computer_id"]
    gid = f"{cid}:claude"

    # Unauthenticated: 401 on protected routes (clear cookie jar so we don't send the owner session)
    client.cookies.clear()
    for method, path in [
        ("GET", "/api/v1/me"),
        ("GET", "/api/v1/keys"),
        ("GET", "/api/v1/shelf"),
        ("GET", f"/api/v1/glasses/{gid}"),
        ("GET", f"/api/v1/glasses/{gid}/history"),
        ("GET", "/api/v1/feed"),
        ("GET", "/api/v1/settings"),
        ("GET", "/api/v1/activity"),
        ("GET", "/api/v1/reporter/wait?computer=Box&timeout=0"),
        ("POST", "/api/v1/report"),
        ("POST", "/api/v1/refresh"),
        ("PATCH", f"/api/v1/glasses/{gid}"),
        ("PATCH", f"/api/v1/computers/{cid}"),
        ("DELETE", f"/api/v1/computers/{cid}"),
        ("PATCH", "/api/v1/settings"),
        ("POST", "/api/v1/keys"),
        ("DELETE", f"/api/v1/keys/{k_read['key']['id']}"),
        ("POST", "/api/v1/activity/1/undo"),
        ("POST", "/api/v1/auth/logout"),
        ("POST", "/api/v1/auth/logout-all"),
    ]:
        assert client.request(method, path).status_code == 401, (method, path)

    # Read key: GETs ok, writes 403, report/wait 403
    hr = bearer(k_read["token"])
    for path in ["/api/v1/me", "/api/v1/keys", "/api/v1/shelf", f"/api/v1/glasses/{gid}",
                 f"/api/v1/glasses/{gid}/history", "/api/v1/feed", "/api/v1/settings", "/api/v1/activity"]:
        assert client.get(path, headers=hr).status_code == 200, path
    assert client.get("/api/v1/reporter/wait?computer=Box&timeout=0", headers=hr).status_code == 403
    for method, path, body in [
        ("POST", "/api/v1/report", {"computer": {"name": "Box"}, "readings": []}),
        ("POST", "/api/v1/refresh", {}),
        ("PATCH", f"/api/v1/glasses/{gid}", {"hidden": True}),
        ("PATCH", f"/api/v1/computers/{cid}", {"name": "X"}),
        ("DELETE", f"/api/v1/computers/{cid}", None),
        ("PATCH", "/api/v1/settings", {"low_percent": 15}),
        ("POST", "/api/v1/keys", {"name": "x", "scope": "read"}),
        ("DELETE", f"/api/v1/keys/{k_full['key']['id']}", None),
    ]:
        assert client.request(method, path, json=body, headers=hr).status_code == 403, (method, path)

    # Reporter key: ONLY health, report, reporter/wait
    hp = bearer(k_rep["token"])
    assert client.get("/api/v1/health", headers=hp).status_code == 200
    assert client.get("/api/v1/reporter/wait?computer=Box&timeout=0", headers=hp).status_code == 200
    assert client.post("/api/v1/report", json={"computer": {"name": "Box"}, "readings": []}, headers=hp).status_code == 200
    for path in ["/api/v1/me", "/api/v1/keys", "/api/v1/shelf", f"/api/v1/glasses/{gid}",
                 f"/api/v1/glasses/{gid}/history", "/api/v1/feed", "/api/v1/settings", "/api/v1/activity"]:
        assert client.get(path, headers=hp).status_code == 403, path
    for method, path in [("POST", "/api/v1/refresh"), ("PATCH", f"/api/v1/glasses/{gid}"),
                         ("PATCH", "/api/v1/settings"), ("POST", "/api/v1/keys"), ("POST", "/api/v1/auth/logout")]:
        assert client.request(method, path, json={}, headers=hp).status_code == 403, (method, path)

    # Full key: everything works
    hf = bearer(k_full["token"])
    assert client.get("/api/v1/shelf", headers=hf).status_code == 200
    assert client.post("/api/v1/refresh", json={"computer_id": cid}, headers=hf).status_code == 200
    assert client.patch(f"/api/v1/glasses/{gid}", json={"hidden": True}, headers=hf).status_code == 200
    assert client.delete(f"/api/v1/keys/{k_read['key']['id']}", headers=hf).status_code == 200


def test_per_user_isolation(tmp_path: Path, clock: Clock) -> None:
    app = make_app(tmp_path, clock, registration="open")
    with TestClient(app) as c:
        a = register(c, "a@example.com", "alpha-pass-1", "Alice")
        b = register(c, "b@example.com", "beta-pass-12", "Bob")
        assert a["user"]["role"] == "owner"
        assert b["user"]["role"] == "member"

        ka = make_key(c, a["token"], "alice-box", "reporter")["token"]
        kb = make_key(c, b["token"], "bob-box", "reporter")["token"]
        ca = post_report(c, ka, "AlicePC", [{
            "provider": {"id": "claude", "kind": "claude", "name": "Claude", "colors": ["#D97757"], "garnish": "citrusWheel"},
            "reading": {"windows": [{"id": "short", "title": "5 hours", "used_percent": 20, "resets_at": None, "window_minutes": 300}]},
        }])["computer_id"]
        cb = post_report(c, kb, "BobPC", [{
            "provider": {"id": "codex", "kind": "codex", "name": "Codex", "colors": ["#10A37F"], "garnish": "mint"},
            "reading": {"windows": [{"id": "short", "title": "5 hours", "used_percent": 50, "resets_at": None, "window_minutes": 300}]},
        }])["computer_id"]

        sa = c.get("/api/v1/shelf", headers=bearer(a["token"])).json()
        sb = c.get("/api/v1/shelf", headers=bearer(b["token"])).json()
        assert [x["name"] for x in sa["computers"]] == ["AlicePC"]
        assert [x["name"] for x in sb["computers"]] == ["BobPC"]

        # Cross-user access denied
        assert c.get(f"/api/v1/glasses/{ca}:claude", headers=bearer(b["token"])).status_code == 404
        assert c.get(f"/api/v1/glasses/{ca}:claude/history", headers=bearer(b["token"])).status_code == 404
        assert c.patch(f"/api/v1/glasses/{ca}:claude", json={"hidden": True}, headers=bearer(b["token"])).status_code == 404
        assert c.patch(f"/api/v1/computers/{ca}", json={"name": "Stolen"}, headers=bearer(b["token"])).status_code == 404
        assert c.delete(f"/api/v1/computers/{ca}", headers=bearer(b["token"])).status_code == 404
        assert c.post("/api/v1/refresh", json={"computer_id": ca}, headers=bearer(b["token"])).status_code == 404
        assert c.get("/api/v1/feed", headers=bearer(b["token"])).json()["events"] == []
        assert cb != ca


def test_report_limits(client: TestClient) -> None:
    u = register(client)
    rk = make_key(client, u["token"], "rep", "reporter")["token"]
    too_many = [
        {"provider": {"id": f"p{i}", "kind": "custom", "name": f"P{i}", "colors": ["#FF6F91"], "garnish": "none"},
         "reading": {"windows": []}}
        for i in range(41)
    ]
    r = client.post("/api/v1/report", json={"computer": {"name": "Big"}, "readings": too_many}, headers=bearer(rk))
    assert r.status_code == 400

    big = b'{"pad":"' + b"x" * (4 * 1024 * 1024 + 100) + b'"}'
    r2 = client.post(
        "/api/v1/report",
        content=big,
        headers={**bearer(rk), "Content-Type": "application/json"},
    )
    assert r2.status_code == 413
