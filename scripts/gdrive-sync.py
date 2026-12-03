#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Cadangan state XyRDP ke Google Drive (pakai rclone + service account).

Dipanggil dari PowerShell (gdrive-sync.ps1), yang dipanggil dari:
  - persist-state.ps1  : setelah upload GitHub Release berhasil
  - restore-state.ps1  : kalau GitHub Release kosong / tidak bisa diakses

Kenapa ini ada: kalau akun GitHub ke-suspend, Release 'xyrdp-state-latest'
ikut tidak bisa diakses. Salinan terenkripsi yang sama juga disimpan di
folder Google Drive pribadi — jadi dengan akun GitHub BARU (repo baru dari
template ini + RDP_PASSWORD yang SAMA + secret Drive yang sama), restore
bisa ambil data terakhir dari Drive.

Yang di-upload HANYA arsip terenkripsi xyrdp-state.*.enc (AES-256, kunci
dari RDP_PASSWORD). Google tidak bisa membaca isinya, dan script ini TIDAK
pernah mencetak isi service-account JSON ke log.

Setup (sekali saja, lihat README-GDRIVE.md):
  1. Service account Google Cloud + Drive API, key JSON.
  2. Folder Drive dishare ke email service account (Editor).
  3. GitHub Secrets di repo: GDRIVE_SA_JSON_B64, GDRIVE_FOLDER_ID.
     (Opsional: GDRIVE_SA_JSON mentah, GDRIVE_ENABLED=tidak untuk mematikan.)

Pemakaian:
    python gdrive-sync.py upload   --files <enc> [--force]
    python gdrive-sync.py download --workdir <dir>

Exit code: 0 = OK, 2 = dilewati (belum dikonfigurasi / throttle 60 menit),
           1 = gagal.
"""
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile
from datetime import datetime, timezone
from pathlib import Path

RCLONE_URL = "https://downloads.rclone.org/rclone-current-windows-amd64.zip"
THROTTLE_MINUTES = 60


def out(msg):
    print(msg, flush=True)


def _env(name):
    v = os.environ.get(name, "")
    return v.strip() if isinstance(v, str) else ""


def get_sa():
    """Kembalikan dict service-account JSON, atau None kalau tidak ada."""
    b64 = _env("GDRIVE_SA_JSON_B64")
    raw = _env("GDRIVE_SA_JSON")
    text = ""
    if b64:
        try:
            text = base64.b64decode(b64, validate=False).decode("utf-8")
        except Exception:
            out("GDRIVE_FAIL: GDRIVE_SA_JSON_B64 bukan base64 yang valid")
            return False
    elif raw:
        if raw.startswith("{"):
            text = raw
        else:
            try:
                text = base64.b64decode(raw).decode("utf-8")
            except Exception:
                text = raw
    if not text:
        return None
    try:
        data = json.loads(text)
    except Exception:
        out("GDRIVE_FAIL: service-account JSON tidak bisa di-parse")
        return False
    if not isinstance(data, dict) or "private_key" not in data or "client_email" not in data:
        out("GDRIVE_FAIL: service-account JSON tidak lengkap (butuh private_key + client_email)")
        return False
    return data


def throttle_path():
    override = _env("GDRIVE_THROTTLE_FILE")
    if override:
        return Path(override)
    if os.name == "nt":
        return Path(r"C:\Persist\System\last-gdrive-backup.json")
    return Path.home() / ".cache" / "xyrdp-last-gdrive-backup.json"


def throttled():
    try:
        p = throttle_path()
        if not p.exists():
            return False
        last = json.loads(p.read_text(encoding="utf-8")).get("last_backup_utc", "")
        dt = datetime.fromisoformat(last.replace("Z", "+00:00"))
        return (datetime.now(timezone.utc) - dt).total_seconds() < THROTTLE_MINUTES * 60
    except Exception:
        return False


def mark_backed_up(size_mb, count):
    try:
        p = throttle_path()
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(json.dumps({
            "last_backup_utc": datetime.now(timezone.utc).isoformat(),
            "size_mb": size_mb,
            "file_count": count,
        }), encoding="utf-8")
    except Exception:
        pass


def find_rclone():
    override = _env("GDRIVE_RCLONE_EXE")
    if override and Path(override).exists():
        return str(Path(override))
    found = shutil.which("rclone")
    if found:
        return found
    if os.name == "nt":
        cand = Path(r"C:\XyRDP\tools\rclone\rclone.exe")
        if cand.exists():
            return str(cand)
        return download_rclone(cand)
    return None


def download_rclone(dest):
    """Unduh rclone Windows portable (sekali per sesi, ~20 MB)."""
    out("GDRIVE: rclone belum ada, mengunduh dari downloads.rclone.org ...")
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.gettempdir()) / "rclone-dl.zip"
    try:
        req = urllib.request.Request(RCLONE_URL, headers={"User-Agent": "XyRDP-gdrive-sync"})
        with urllib.request.urlopen(req, timeout=120) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f)
        with zipfile.ZipFile(tmp) as z:
            names = [n for n in z.namelist() if n.endswith("rclone.exe")]
            if not names:
                raise RuntimeError("rclone.exe tidak ada di zip")
            with z.open(names[0]) as src, open(dest, "wb") as dst:
                shutil.copyfileobj(src, dst)
        tmp.unlink(missing_ok=True)
        return str(dest)
    except Exception as e:
        out(f"GDRIVE_FAIL: unduh rclone gagal: {e}")
        return None


def run_rclone(exe, conf, args, timeout=600):
    cmd = [exe, "--config", str(conf)] + args
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return 1, "", "timeout"
    tail = (r.stdout + r.stderr)[-2000:]
    return r.returncode, r.stdout, tail


def main(argv):
    if len(argv) < 2 or argv[1] not in ("upload", "download"):
        out("Pakai: gdrive-sync.py upload --files <f> [--force] | download --workdir <dir>")
        return 2
    mode = argv[1]
    files = []
    workdir = None
    force = False
    i = 2
    while i < len(argv):
        if argv[i] == "--files":
            i += 1
            while i < len(argv) and not argv[i].startswith("--"):
                files.append(argv[i])
                i += 1
        elif argv[i] == "--workdir":
            i += 1
            workdir = argv[i]
            i += 1
        elif argv[i] == "--force":
            force = True
            i += 1
        else:
            i += 1

    if _env("GDRIVE_ENABLED").lower() in ("tidak", "0", "false", "no", "off"):
        out("GDRIVE_SKIP: dimatikan (GDRIVE_ENABLED=tidak)")
        return 2
    folder = _env("GDRIVE_FOLDER_ID")
    if not folder:
        out("GDRIVE_SKIP: GDRIVE_FOLDER_ID belum diisi")
        return 2
    sa = get_sa()
    if sa is None:
        out("GDRIVE_SKIP: service-account belum dikonfigurasi (GDRIVE_SA_JSON_B64 kosong)")
        return 2
    if sa is False:
        return 1

    if mode == "upload":
        files = [f for f in files if f and Path(f).exists()]
        if not files:
            out("GDRIVE_SKIP: tidak ada file arsip untuk di-upload")
            return 2
        if not force and throttled():
            out(f"GDRIVE_SKIP: backup Drive terakhir < {THROTTLE_MINUTES} menit lalu (pakai --force untuk memaksa)")
            return 2

    exe = find_rclone()
    if not exe:
        out("GDRIVE_FAIL: rclone tidak ditemukan dan tidak bisa diunduh")
        return 1

    with tempfile.TemporaryDirectory(prefix="xyrdp-gdrive-") as td:
        td = Path(td)
        sa_path = td / "sa.json"
        sa_path.write_text(json.dumps(sa), encoding="utf-8")
        try:
            os.chmod(sa_path, 0o600)
        except Exception:
            pass
        conf = td / "rclone.conf"
        conf.write_text(
            "[gdrive]\ntype = drive\nscope = drive\n"
            f"service_account_file = {str(sa_path).replace(chr(92), '/')}\n"
            f"root_folder_id = {folder}\n",
            encoding="utf-8",
        )

        rc, listing, tail = run_rclone(exe, conf, ["lsf", "gdrive:"], timeout=120)
        if rc != 0:
            out(f"GDRIVE_FAIL: tidak bisa membaca folder Drive (cek share + folder ID). {tail.strip()[-500:]}")
            return 1
        remote = [x.strip() for x in listing.splitlines() if x.strip()]
        ours = [n for n in remote if n.startswith("xyrdp-state.")]

        if mode == "upload":
            for old in ours:
                rc, _, tail = run_rclone(exe, conf, ["deletefile", f"gdrive:{old}"], timeout=120)
                if rc != 0:
                    out(f"GDRIVE_FAIL: hapus file lama {old} gagal. {tail.strip()[-300:]}")
                    return 1
            total_mb = 0.0
            for f in files:
                name = Path(f).name
                total_mb += Path(f).stat().st_size / 1024 / 1024
                rc, _, tail = run_rclone(
                    exe, conf,
                    ["copyto", str(f), f"gdrive:{name}",
                     "--drive-chunk-size", "64M", "--timeout", "300s",
                     "--retries", "2", "--low-level-retries", "3"],
                    timeout=900,
                )
                if rc != 0:
                    out(f"GDRIVE_FAIL: upload {name} gagal. {tail.strip()[-500:]}")
                    return 1
                out(f"GDRIVE: {name} ({total_mb:.1f} MB total) ter-upload ke Drive.")
            mark_backed_up(round(total_mb, 1), len(files))
            out(f"GDRIVE_OK: {len(files)} file, {total_mb:.1f} MB")
            return 0

        # download
        if workdir is None:
            out("GDRIVE_FAIL: download butuh --workdir")
            return 1
        wd = Path(workdir)
        wd.mkdir(parents=True, exist_ok=True)
        targets = [n for n in ours if ".enc" in n]
        if not targets:
            out("GDRIVE_SKIP: tidak ada arsip xyrdp-state.*.enc di Drive")
            return 2
        for name in sorted(targets):
            rc, _, tail = run_rclone(
                exe, conf,
                ["copyto", f"gdrive:{name}", str(wd / name), "--timeout", "300s", "--retries", "2"],
                timeout=900,
            )
            if rc != 0:
                out(f"GDRIVE_FAIL: download {name} gagal. {tail.strip()[-500:]}")
                return 1
            out(f"GDRIVE: {name} terunduh dari Drive.")
        out(f"GDRIVE_OK: {len(targets)} file dari Drive")
        return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
