# -*- coding: utf-8 -*-
"""
Logika solver-mu sendiri — EDIT FILE INI.

server.py akan memanggil solve(task) untuk setiap POST /solve.
`task` adalah dict JSON yang dikirim client, contoh:
    {"type": "echo", "input": "halo"}

Contoh di bawah ini hanya demo. Ganti isi fungsi ini dengan logika
solver aslimu (misalnya: panggil API solver lain, jalankan model lokal,
baca file di C:\\Persist\\Solver\\data\\, dll).

Aturan file:
- File ini tinggal di C:\\Persist\\Solver\\app\\, jadi editanmu ikut
  ter-backup tiap 4 menit + saat sesi berakhir, dan dipulihkan di sesi
  berikutnya. Jangan edit copy di folder repo/checkout — itu akan
  tertimpa oleh restore.
- Jangan simpan API key / password langsung di file ini kalau repo-nya
  publik. Taruh di C:\\Persist\\Solver\\config\\ (ikut ter-backup, tapi
  tidak ada di repo) atau pakai env.
- Kalau solve() raise exception, server mencatat job sebagai error
  dan tetap jalan (tidak crash).
"""


def solve(task):
    t = task.get("type", "echo")
    inp = task.get("input", "")

    if t == "echo":
        return {"echo": inp}

    # --- CONTOH: ganti blok ini dengan solver aslimu ---
    # if t == "captcha":
    #     return {"token": panggil_solver_lain(task)}
    # ---------------------------------------------------

    return {
        "note": "solver_impl.py masih contoh — isi fungsi solve() dengan logika solvermu.",
        "type": t,
        "input": inp,
    }
