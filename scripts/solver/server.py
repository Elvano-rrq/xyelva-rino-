#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Solver Server — kerangka server solver sendiri (stdlib only, tanpa pip).

Jalankan:
    python server.py            # port default 8787, atau env SOLVER_PORT
    python server.py 9000

Endpoint:
    GET  /         -> halaman status sederhana
    GET  /health   -> {"status":"ok", ...}  (tanpa auth, buat keepalive)
    POST /solve    -> {"type":"echo","input":"..."} -> {"id":..., "result":...}
    GET  /jobs     -> 20 job terakhir
    GET  /jobs?id=<id>

Cara pakai sebagai solver sendiri:
    Edit solver_impl.py di folder yang sama, isi fungsi solve(task).
    Kalau solver_impl.py tidak ada / tidak punya solve(), server memakai
    mode demo (echo saja) supaya kamu bisa tes koneksi dulu.

Penyimpanan (PENTING — ini yang bikin file tidak hilang):
    Server ini tinggal di C:\\Persist\\Solver\\app\\
    - data/jobs.jsonl  -> semua job + hasil, ikut ter-backup tiap 4 menit
    - logs/server.log  -> log, dirotasi max ~5 MB
    - config/token.txt -> (opsional) token auth, kalau file ini ada isinya
    Jangan taruh model / dataset besar di C:\\Persist\\Solver\\ — total
    C:\\Persist dibatasi 1200 MB oleh persist-state.ps1, kalau lewat dari
    itu SELURUH folder Persist dilewati saat backup!
"""
import hashlib
import json
import os
import sys
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

APP_DIR = Path(__file__).resolve().parent
# Di VM: server.py tinggal di C:\Persist\Solver\app\ -> SOLVER_DIR = parent-nya.
# Di repo: server.py tinggal di scripts/solver/ -> SOLVER_DIR = folder itu sendiri.
SOLVER_DIR = APP_DIR.parent if APP_DIR.name.lower() == "app" else APP_DIR
DATA_DIR = SOLVER_DIR / "data"
LOG_DIR = SOLVER_DIR / "logs"
CONFIG_DIR = SOLVER_DIR / "config"
JOBS_FILE = DATA_DIR / "jobs.jsonl"
LOG_FILE = LOG_DIR / "server.log"

HOST = os.environ.get("SOLVER_HOST", "0.0.0.0")
PORT = int(os.environ.get("SOLVER_PORT", "8787"))
STARTED_AT = time.time()
_lock = threading.Lock()


def log(msg):
    try:
        LOG_DIR.mkdir(parents=True, exist_ok=True)
        if LOG_FILE.exists() and LOG_FILE.stat().st_size > 5 * 1024 * 1024:
            LOG_FILE.rename(LOG_DIR / "server.log.1")
        ts = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M:%S")
        with open(LOG_FILE, "a", encoding="utf-8") as f:
            f.write(f"[{ts}] {msg}\n")
    except Exception:
        pass
    print(msg, flush=True)


def load_token():
    tok = os.environ.get("SOLVER_TOKEN", "").strip()
    if tok:
        return tok
    try:
        p = CONFIG_DIR / "token.txt"
        if p.exists():
            return p.read_text(encoding="utf-8").strip()
    except Exception:
        pass
    return ""


TOKEN = load_token()


def demo_solve(task):
    """Fallback kalau solver_impl.py belum diisi: hanya echo + hash."""
    t = task.get("type", "echo")
    inp = task.get("input", "")
    if t == "echo":
        return {"echo": inp}
    return {
        "note": "solver_impl.py belum diisi — ini jawaban demo, bukan hasil solver asli.",
        "type": t,
        "input_sha256": hashlib.sha256(str(inp).encode()).hexdigest(),
    }


def solve_task(task):
    try:
        sys.path.insert(0, str(APP_DIR))
        import solver_impl  # type: ignore

        fn = getattr(solver_impl, "solve", None)
        if callable(fn):
            return fn(task)
    except Exception as e:
        log(f"solver_impl error, pakai demo: {e}")
    return demo_solve(task)


def save_job(job):
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        with _lock:
            with open(JOBS_FILE, "a", encoding="utf-8") as f:
                f.write(json.dumps(job, ensure_ascii=False) + "\n")
            # Rotasi sederhana: simpan max ~1000 baris terakhir
            lines = JOBS_FILE.read_text(encoding="utf-8").splitlines()
            if len(lines) > 1000:
                JOBS_FILE.write_text("\n".join(lines[-1000:]) + "\n", encoding="utf-8")
    except Exception as e:
        log(f"save_job gagal: {e}")


def read_jobs(limit=20, job_id=None):
    try:
        if not JOBS_FILE.exists():
            return []
        lines = JOBS_FILE.read_text(encoding="utf-8").splitlines()
        jobs = [json.loads(x) for x in lines if x.strip()]
        if job_id:
            return [j for j in jobs if str(j.get("id")) == str(job_id)]
        return jobs[-limit:]
    except Exception:
        return []


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, obj, ctype="application/json"):
        body = obj if isinstance(obj, bytes) else json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype + "; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _auth_ok(self):
        if not TOKEN:
            return True
        return self.headers.get("X-Solver-Token", "") == TOKEN

    def do_GET(self):
        if self.path == "/" or self.path.startswith("/?"):
            html = (
                "<h1>Solver Server jalan</h1>"
                "<p>GET /health &nbsp;|&nbsp; POST /solve &nbsp;|&nbsp; GET /jobs</p>"
                "<p>Isi logikamu di <code>solver_impl.py</code> (fungsi <code>solve(task)</code>).</p>"
            )
            return self._send(200, html.encode(), "text/html")
        if self.path.startswith("/health"):
            return self._send(200, {
                "status": "ok",
                "port": PORT,
                "uptime_sec": int(time.time() - STARTED_AT),
                "jobs": len(read_jobs(limit=10000)),
                "auth": bool(TOKEN),
                "persist_dir": str(SOLVER_DIR),
            })
        if self.path.startswith("/jobs"):
            if not self._auth_ok():
                return self._send(401, {"error": "unauthorized, kirim header X-Solver-Token"})
            from urllib.parse import urlparse, parse_qs
            q = parse_qs(urlparse(self.path).query)
            jid = (q.get("id") or [None])[0]
            return self._send(200, {"jobs": read_jobs(limit=20, job_id=jid)})
        return self._send(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/solve":
            return self._send(404, {"error": "not found"})
        if not self._auth_ok():
            return self._send(401, {"error": "unauthorized, kirim header X-Solver-Token"})
        try:
            n = int(self.headers.get("Content-Length") or 0)
            raw = self.rfile.read(n) if n else b"{}"
            task = json.loads(raw.decode("utf-8") or "{}")
        except Exception:
            return self._send(400, {"error": "body harus JSON"})
        job_id = hashlib.sha256(f"{time.time()}-{raw!r}".encode()).hexdigest()[:12]
        t0 = time.time()
        try:
            result = solve_task(task if isinstance(task, dict) else {"input": task})
            status = "done"
        except Exception as e:
            result = {"error": str(e)}
            status = "error"
        job = {
            "id": job_id,
            "at": datetime.now(timezone.utc).isoformat(),
            "task": task,
            "result": result,
            "status": status,
            "ms": int((time.time() - t0) * 1000),
        }
        save_job(job)
        log(f"solve {job_id} status={status} ms={job['ms']}")
        self._send(200, job)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    if len(sys.argv) > 1:
        try:
            PORT = int(sys.argv[1])
        except ValueError:
            pass
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    log(f"Solver Server jalan di {HOST}:{PORT} | dir={SOLVER_DIR} | auth={'on' if TOKEN else 'off'}")
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
