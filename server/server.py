"""HuaiNian AI server.

Turns a photo into a short looping video for the HuaiNian iPhone app.
The phone sends a photo and a prompt, the server queues the job, and the phone
polls until the MP4 is ready. Every API call needs the pairing token.
"""
from __future__ import annotations

import argparse
import io
import json
import os
import queue
import secrets
import socket
import threading
import time
import uuid
from pathlib import Path
from typing import Dict, Optional

import uvicorn
from fastapi import FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.responses import FileResponse, HTMLResponse, Response
from PIL import Image, ImageOps

from engines import GentleMotionEngine, load_engine

VERSION = "1.0"
MAX_QUEUE = 6


# ---------------------------------------------------------------- config

class Config:
    def __init__(self, data_dir: Path, port: int):
        self.data_dir = data_dir
        self.port = port
        self.jobs_dir = data_dir / "jobs"
        self.jobs_dir.mkdir(parents=True, exist_ok=True)
        self.path = data_dir / "config.json"
        values = {}
        if self.path.exists():
            try:
                values = json.loads(self.path.read_text("utf-8"))
            except Exception:
                values = {}
        # The token lets phones use the server. The admin key only opens the pairing page locally.
        self.token = values.get("token") or secrets.token_urlsafe(9)
        self.admin_key = values.get("admin_key") or secrets.token_urlsafe(16)
        self.path.write_text(json.dumps({"token": self.token, "admin_key": self.admin_key}, indent=2), "utf-8")

    @property
    def public_url(self) -> Optional[str]:
        f = self.data_dir / "public_url.txt"
        if f.exists():
            url = f.read_text("utf-8").strip()
            return url or None
        return None


def lan_ip() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("10.255.255.255", 1))  # no packet is sent
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        return "127.0.0.1"


# ---------------------------------------------------------------- jobs

class Job:
    def __init__(self, job_id: str, prompt: str, seconds: float, faces: Optional[list] = None):
        self.id = job_id
        self.faces = faces
        self.prompt = prompt
        self.seconds = seconds
        self.status = "queued"  # queued, running, done, failed
        self.progress = 0.0
        self.message = "Waiting in line"
        self.created = time.time()
        self.video: Optional[Path] = None
        self.width = 0
        self.height = 0

    def to_dict(self, position: int = 0) -> dict:
        return {
            "id": self.id,
            "status": self.status,
            "progress": round(self.progress, 3),
            "message": self.message,
            "position": position,
            "width": self.width,
            "height": self.height,
        }


class Worker:
    def __init__(self, cfg: Config, force_engine: Optional[str]):
        self.cfg = cfg
        self.force_engine = force_engine
        self.engine = None
        self.engine_status = "Starting"
        self.gpu = ""
        self.jobs: Dict[str, Job] = {}
        self.queue: "queue.Queue[str]" = queue.Queue()
        self.lock = threading.Lock()
        threading.Thread(target=self._load, daemon=True).start()
        threading.Thread(target=self._run, daemon=True).start()
        threading.Thread(target=self._cleanup, daemon=True).start()

    def _load(self):
        def status(text: str):
            self.engine_status = text
            print(text, flush=True)

        engine, gpu = load_engine(self.force_engine, status, self.cfg.data_dir.parent / "models")
        self.gpu = gpu
        self.engine = engine
        self.engine_status = "Ready"
        print(f"Engine ready: {engine.name} ({gpu})", flush=True)

    def submit(self, image_bytes: bytes, prompt: str, seconds: float, faces: Optional[list] = None) -> Job:
        with self.lock:
            waiting = sum(1 for j in self.jobs.values() if j.status in ("queued", "running"))
            if waiting >= MAX_QUEUE:
                raise HTTPException(429, "The server is busy. Try again in a few minutes.")
            job = Job(uuid.uuid4().hex[:12], prompt, seconds, faces)
            folder = self.cfg.jobs_dir / job.id
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "input.jpg").write_bytes(image_bytes)
            self.jobs[job.id] = job
        self.queue.put(job.id)
        return job

    def position(self, job: Job) -> int:
        if job.status != "queued":
            return 0
        with self.lock:
            ahead = [j for j in self.jobs.values() if j.status in ("queued", "running") and j.created < job.created]
        return len(ahead)

    def _run(self):
        while True:
            job_id = self.queue.get()
            job = self.jobs.get(job_id)
            if job is None:
                continue
            while self.engine is None:
                job.message = self.engine_status
                time.sleep(1)
            job.status = "running"
            job.message = "Starting"
            folder = self.cfg.jobs_dir / job.id

            def progress(value: float, text: str):
                job.progress = max(job.progress, min(value, 0.99))
                job.message = text

            try:
                image = Image.open(folder / "input.jpg")
                image = ImageOps.exif_transpose(image).convert("RGB")
                if job.faces and hasattr(self.engine, "faces"):
                    frames, fps = self.engine.generate(image, job.prompt, job.seconds, progress, faces=job.faces)
                else:
                    frames, fps = self.engine.generate(image, job.prompt, job.seconds, progress)
                out = folder / "video.mp4"
                write_mp4(frames, fps, out)
                job.height, job.width = frames[0].shape[:2]
                job.video = out
                job.progress = 1.0
                job.status = "done"
                job.message = "Ready"
            except Exception as exc:  # noqa: BLE001
                print(f"Job {job.id} failed: {exc}", flush=True)
                job.status = "failed"
                job.message = friendly_error(exc)
                if "out of memory" in str(exc).lower() and not isinstance(self.engine, GentleMotionEngine):
                    try:
                        import torch
                        torch.cuda.empty_cache()
                    except Exception:
                        pass

    def _cleanup(self):
        # Finished videos are kept for a day; the phone saves its own copy.
        while True:
            time.sleep(600)
            cutoff = time.time() - 86400
            with self.lock:
                old = [j for j in self.jobs.values() if j.created < cutoff and j.status in ("done", "failed")]
                for j in old:
                    self.jobs.pop(j.id, None)
            for j in old:
                folder = self.cfg.jobs_dir / j.id
                for f in folder.glob("*"):
                    f.unlink(missing_ok=True)
                folder.rmdir() if folder.exists() else None


def friendly_error(exc: Exception) -> str:
    text = str(exc)
    if "out of memory" in text.lower():
        return "The graphics card ran out of memory. Try a shorter clip."
    return f"Generation failed: {text[:160]}"


def write_mp4(frames, fps: int, path: Path):
    """H.264 + yuv420p so iPhones play it everywhere, including in AR."""
    import imageio_ffmpeg

    h, w = frames[0].shape[:2]
    writer = imageio_ffmpeg.write_frames(
        str(path),
        (w, h),
        fps=fps,
        codec="libx264",
        pix_fmt_in="rgb24",
        pix_fmt_out="yuv420p",
        quality=8,
        macro_block_size=16,
        output_params=["-movflags", "+faststart"],
    )
    writer.send(None)
    for frame in frames:
        writer.send(frame.tobytes() if hasattr(frame, "tobytes") else frame)
    writer.close()


# ---------------------------------------------------------------- app

def create_app(cfg: Config, worker: Worker) -> FastAPI:
    app = FastAPI(title="HuaiNian AI", version=VERSION, docs_url=None, redoc_url=None)
    # The HuaiNian website (Cloudflare Pages or npm run dev) calls this server from the browser.
    # Every API call still needs the pairing code, so allowing any origin is safe here.
    from fastapi.middleware.cors import CORSMiddleware

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["GET", "POST", "OPTIONS"],
        allow_headers=["*"],
        max_age=86400,
    )

    def check(token: Optional[str]):
        if not token or not secrets.compare_digest(token, cfg.token):
            raise HTTPException(401, "Wrong or missing pairing code.")

    @app.get("/health")
    def health(x_huainian_token: Optional[str] = Header(None)):
        check(x_huainian_token)
        engine = worker.engine
        return {
            "name": "HuaiNian AI",
            "version": VERSION,
            "ready": engine is not None,
            "engine": engine.name if engine else worker.engine_status,
            "isAI": bool(getattr(engine, "is_ai", False)),
            "gpu": worker.gpu,
            "queue": sum(1 for j in worker.jobs.values() if j.status in ("queued", "running")),
        }

    @app.post("/generate")
    async def generate(
        image: UploadFile = File(...),
        prompt: str = Form(""),
        seconds: float = Form(4.0),
        faces: str = Form(""),
        x_huainian_token: Optional[str] = Header(None),
    ):
        check(x_huainian_token)
        data = await image.read()
        if len(data) > 25 * 1024 * 1024:
            raise HTTPException(413, "Photo is too large.")
        try:
            Image.open(io.BytesIO(data)).verify()
        except Exception:
            raise HTTPException(400, "That file isn't a photo.")
        seconds = max(2.0, min(float(seconds), 8.0))
        boxes = None
        if faces:
            try:
                parsed = json.loads(faces)
                boxes = [[float(v) for v in b[:4]] for b in parsed if len(b) >= 4][:8]
            except Exception:
                raise HTTPException(400, "Face positions are not valid.")
        job = worker.submit(data, prompt[:500], seconds, boxes)
        return job.to_dict(worker.position(job))

    @app.get("/jobs/{job_id}")
    def job_status(job_id: str, x_huainian_token: Optional[str] = Header(None)):
        check(x_huainian_token)
        job = worker.jobs.get(job_id)
        if not job:
            raise HTTPException(404, "Job not found. The server may have restarted.")
        return job.to_dict(worker.position(job))

    @app.get("/jobs/{job_id}/video")
    def job_video(job_id: str, x_huainian_token: Optional[str] = Header(None)):
        check(x_huainian_token)
        job = worker.jobs.get(job_id)
        if not job or job.status != "done" or not job.video:
            raise HTTPException(404, "Video not ready.")
        return FileResponse(job.video, media_type="video/mp4", filename="huainian.mp4")

    @app.get("/pair", response_class=HTMLResponse)
    def pair(key: str = ""):
        # Only the tray app on this laptop knows the admin key.
        if not key or not secrets.compare_digest(key, cfg.admin_key):
            raise HTTPException(404)
        return pairing_page(cfg, worker)

    @app.get("/pair/qr.png")
    def pair_qr(key: str = ""):
        if not key or not secrets.compare_digest(key, cfg.admin_key):
            raise HTTPException(404)
        import qrcode

        img = qrcode.make(pairing_payload(cfg), box_size=10, border=2)
        buf = io.BytesIO()
        img.save(buf, format="PNG")
        return Response(buf.getvalue(), media_type="image/png")

    @app.get("/")
    def root():
        return {"name": "HuaiNian AI"}

    return app


def pairing_payload(cfg: Config) -> str:
    payload = {"huainian": 1, "lan": f"http://{lan_ip()}:{cfg.port}", "token": cfg.token}
    if cfg.public_url:
        payload["web"] = cfg.public_url
    return json.dumps(payload, separators=(",", ":"))


def pairing_page(cfg: Config, worker: Worker) -> str:
    engine = worker.engine.name if worker.engine else worker.engine_status
    web = cfg.public_url or "Not shared over the internet (only phones on this Wi-Fi can connect)"
    return f"""<!doctype html><html><head><meta charset="utf-8"><title>HuaiNian AI · Pair a phone</title>
<style>
body{{font-family:Georgia,serif;background:#f9f4ec;color:#2b231f;display:flex;justify-content:center;padding:40px}}
.card{{background:#fff;border-radius:24px;padding:36px 44px;box-shadow:0 10px 30px #0001;max-width:560px;text-align:center}}
h1{{margin:0 0 4px;font-size:34px}} .zh{{color:#cc6b45}} img{{width:300px;height:300px;margin:18px 0}}
code{{background:#f3ebe0;padding:3px 8px;border-radius:8px;font-size:18px}} p{{color:#6f6158;font-family:system-ui,sans-serif}}
.row{{font-family:system-ui,sans-serif;text-align:left;margin:8px 0}}
</style></head><body><div class="card">
<h1>HuaiNian <span class="zh">怀念</span> AI</h1>
<p>In the app, open <b>AI Studio</b> and tap <b>Scan pairing code</b>.</p>
<img src="/pair/qr.png?key={cfg.admin_key}" alt="Pairing QR code">
<div class="row">Wi-Fi address: <code>http://{lan_ip()}:{cfg.port}</code></div>
<div class="row">Internet address: <code>{web}</code></div>
<div class="row">Pairing code: <code>{cfg.token}</code></div>
<div class="row">Engine: {engine} · {worker.gpu}</div>
<p>Keep this code private. Anyone with it can make videos on this laptop.</p>
</div></body></html>"""


def main():
    if os.name == "nt":
        # If the process ever crashes, exit quietly instead of showing a Windows error box.
        # The tray app notices and restarts the server.
        import ctypes
        ctypes.windll.kernel32.SetErrorMode(0x0001 | 0x0002 | 0x8000)
        # The default Windows event loop logs harmless "connection reset" tracebacks when a phone disconnects.
        import asyncio
        asyncio.set_event_loop_policy(asyncio.WindowsSelectorEventLoopPolicy())
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", default=str(Path(__file__).with_name("data")))
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--engine", choices=["auto", "gentle", "ltx", "liveportrait", "liveportrait-cpu"],
                        default=os.environ.get("HUAINIAN_ENGINE", "auto"))
    args = parser.parse_args()

    cfg = Config(Path(args.data), args.port)
    worker = Worker(cfg, None if args.engine == "auto" else args.engine)
    app = create_app(cfg, worker)
    print(f"HuaiNian AI server on http://{lan_ip()}:{args.port}", flush=True)
    uvicorn.run(app, host="0.0.0.0", port=args.port, log_level="warning")


if __name__ == "__main__":
    main()
