"""HuaiNian AI tray app for Windows.

Packaged as HuaiNian-AI-Server.exe. It:
- installs its own Python runtime and AI packages on first run (using the bundled uv.exe),
- runs the AI server in the background and shows a tray icon,
- can start with Windows, and can share the server over the internet with Tailscale Funnel.
"""
from __future__ import annotations

import ctypes
import hashlib
import json
import os
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import webbrowser
from pathlib import Path

APP_NAME = "HuaiNian AI"
PORT = 8765
CREATE_NO_WINDOW = 0x08000000
RUN_KEY = r"Software\Microsoft\Windows\CurrentVersion\Run"

BUNDLE = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent.parent))
APP_DIR = Path(os.environ.get("LOCALAPPDATA", str(Path.home()))) / "HuaiNian"
SERVER_DIR = APP_DIR / "server"
VENV_DIR = APP_DIR / "runtime"
DATA_DIR = APP_DIR / "data"
LOG_FILE = APP_DIR / "server.log"
SETUP_LOG = APP_DIR / "setup.log"
STATE_FILE = APP_DIR / "setup.json"
TORCH_INDEX = "https://download.pytorch.org/whl/cu128"


def bundled(name: str) -> Path:
    """Files shipped inside the exe (or next to this script when run from source)."""
    for base in (BUNDLE, BUNDLE / "server", Path(__file__).resolve().parent.parent):
        p = base / name
        if p.exists():
            return p
    return BUNDLE / name


def venv_python() -> Path:
    return VENV_DIR / ("Scripts/python.exe" if os.name == "nt" else "bin/python")


def has_nvidia_gpu() -> bool:
    exe = shutil.which("nvidia-smi") or r"C:\Windows\System32\nvidia-smi.exe"
    try:
        out = subprocess.run([exe, "-L"], capture_output=True, text=True, timeout=15,
                             creationflags=CREATE_NO_WINDOW if os.name == "nt" else 0)
        return out.returncode == 0 and "GPU" in out.stdout
    except Exception:
        return False


def requirements_hash() -> str:
    h = hashlib.sha256()
    for name in ("requirements-base.txt", "requirements-gpu.txt"):
        h.update(bundled(name).read_bytes())
    return h.hexdigest()[:16]


class Runtime:
    def __init__(self, on_status):
        self.on_status = on_status
        self.proc: subprocess.Popen | None = None
        self.status = "Starting"
        self.ready = False
        self.crashes = 0
        self.lock = threading.Lock()

    def set_status(self, text: str):
        self.status = text
        self.on_status(text)

    def log(self, text: str):
        APP_DIR.mkdir(parents=True, exist_ok=True)
        with SETUP_LOG.open("a", encoding="utf-8") as f:
            f.write(time.strftime("[%Y-%m-%d %H:%M:%S] ") + text + "\n")

    def run(self, args: list[str], what: str):
        self.log("$ " + " ".join(map(str, args)))
        with SETUP_LOG.open("a", encoding="utf-8") as f:
            result = subprocess.run(args, stdout=f, stderr=subprocess.STDOUT,
                                    creationflags=CREATE_NO_WINDOW if os.name == "nt" else 0)
        if result.returncode != 0:
            raise RuntimeError(f"{what} failed (see setup.log)")

    def prepare(self, force_cpu: bool = False):
        """Copy server files and install packages. Fast after the first run."""
        APP_DIR.mkdir(parents=True, exist_ok=True)
        SERVER_DIR.mkdir(parents=True, exist_ok=True)
        for name in ("server.py", "engines.py", "requirements-base.txt", "requirements-gpu.txt"):
            shutil.copy2(bundled(name), SERVER_DIR / name)

        gpu = has_nvidia_gpu() and not force_cpu
        wanted = {"hash": requirements_hash(), "gpu": gpu}
        state = {}
        if STATE_FILE.exists():
            try:
                state = json.loads(STATE_FILE.read_text("utf-8"))
            except Exception:
                state = {}
        if state == wanted and venv_python().exists():
            return gpu

        uv = str(bundled("uv.exe" if os.name == "nt" else "uv"))
        env_note = "with NVIDIA GPU" if gpu else "without GPU"
        self.set_status(f"First-time setup ({env_note})… installing Python")
        if not venv_python().exists():
            self.run([uv, "venv", "--python", "3.12", str(VENV_DIR)], "Creating Python runtime")
        self.set_status("First-time setup… installing server packages")
        self.run([uv, "pip", "install", "--python", str(venv_python()), "-r",
                  str(SERVER_DIR / "requirements-base.txt")], "Installing server packages")
        if gpu:
            self.set_status("First-time setup… installing AI packages (about 3 GB)")
            self.run([uv, "pip", "install", "--python", str(venv_python()), "torch",
                      "--index-url", TORCH_INDEX], "Installing PyTorch")
            self.run([uv, "pip", "install", "--python", str(venv_python()), "-r",
                      str(SERVER_DIR / "requirements-gpu.txt")], "Installing AI packages")
        STATE_FILE.write_text(json.dumps(wanted), "utf-8")
        return gpu

    def start(self):
        with self.lock:
            if self.proc and self.proc.poll() is None:
                return
            try:
                self.prepare()
            except Exception as exc:
                self.set_status(f"Setup problem: {exc}")
                return
            env = dict(os.environ)
            env["HF_HOME"] = str(APP_DIR / "models")
            env["PYTHONUNBUFFERED"] = "1"
            log = LOG_FILE.open("a", encoding="utf-8")
            self.proc = subprocess.Popen(
                [str(venv_python()), str(SERVER_DIR / "server.py"), "--data", str(DATA_DIR), "--port", str(PORT)],
                cwd=str(SERVER_DIR), stdout=log, stderr=subprocess.STDOUT, env=env,
                creationflags=CREATE_NO_WINDOW if os.name == "nt" else 0,
            )
            self.set_status("Server starting…")
        threading.Thread(target=self._watch, daemon=True).start()

    def _watch(self):
        """Polls /health so the tray shows when the model is ready."""
        while self.proc and self.proc.poll() is None:
            info = self.health()
            if info:
                self.ready = bool(info.get("ready"))
                self.set_status(("Running · " if self.ready else "Loading · ") + str(info.get("engine")))
            time.sleep(3)
        if self.proc is not None:
            # The server stopped without being asked to: restart it, a few times at most.
            self.ready = False
            self.crashes += 1
            if self.crashes <= 3:
                self.set_status("Server stopped unexpectedly, restarting…")
                with self.lock:
                    self.proc = None
                time.sleep(5)
                self.start()
            else:
                self.set_status("Server keeps stopping. See server.log in the logs folder.")

    def health(self) -> dict | None:
        try:
            token = json.loads((DATA_DIR / "config.json").read_text("utf-8"))["token"]
            req = urllib.request.Request(f"http://127.0.0.1:{PORT}/health", headers={"X-HuaiNian-Token": token})
            with urllib.request.urlopen(req, timeout=3) as r:
                return json.loads(r.read())
        except Exception:
            return None

    def stop(self):
        self.crashes = 0
        with self.lock:
            proc, self.proc = self.proc, None
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(8)
            except subprocess.TimeoutExpired:
                proc.kill()
        self.ready = False
        self.set_status("Stopped")

    @property
    def running(self) -> bool:
        return bool(self.proc and self.proc.poll() is None)


# ---------------------------------------------------------------- Windows helpers

def autostart_enabled() -> bool:
    if os.name != "nt":
        return False
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY) as k:
            winreg.QueryValueEx(k, APP_NAME)
            return True
    except OSError:
        return False


def set_autostart(enabled: bool):
    import winreg
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RUN_KEY, 0, winreg.KEY_SET_VALUE) as k:
        if enabled:
            winreg.SetValueEx(k, APP_NAME, 0, winreg.REG_SZ, f'"{sys.executable}" --autostart')
        else:
            try:
                winreg.DeleteValue(k, APP_NAME)
            except OSError:
                pass


def tailscale_exe() -> str | None:
    for p in (shutil.which("tailscale"), r"C:\Program Files\Tailscale\tailscale.exe"):
        if p and Path(p).exists():
            return p
    return None


def enable_internet_sharing() -> str:
    exe = tailscale_exe()
    if not exe:
        webbrowser.open("https://tailscale.com/download/windows")
        return "Install Tailscale and sign in, then choose this option again."
    flags = CREATE_NO_WINDOW
    status = subprocess.run([exe, "status", "--json"], capture_output=True, text=True, creationflags=flags)
    try:
        dns = json.loads(status.stdout)["Self"]["DNSName"].rstrip(".")
    except Exception:
        return "Open Tailscale and sign in first."
    result = subprocess.run([exe, "funnel", "--bg", str(PORT)], capture_output=True, text=True,
                            creationflags=flags, timeout=60)
    if result.returncode != 0:
        msg = (result.stdout + result.stderr).strip()
        # Tailscale prints a link when Funnel must be enabled for the account.
        for word in msg.split():
            if word.startswith("https://login.tailscale.com"):
                webbrowser.open(word)
                return "Allow Funnel in the Tailscale page that opened, then choose this option again."
        return f"Tailscale Funnel failed: {msg[:150]}"
    url = f"https://{dns}"
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    (DATA_DIR / "public_url.txt").write_text(url, "utf-8")
    return f"Shared at {url}. Pair phones again so they learn this address."


def disable_internet_sharing() -> str:
    exe = tailscale_exe()
    if exe:
        subprocess.run([exe, "funnel", "--bg", "off"], capture_output=True, creationflags=CREATE_NO_WINDOW)
        subprocess.run([exe, "funnel", "reset"], capture_output=True, creationflags=CREATE_NO_WINDOW)
    (DATA_DIR / "public_url.txt").unlink(missing_ok=True)
    return "Internet sharing is off. Only phones on this Wi-Fi can connect."


def internet_shared() -> bool:
    return (DATA_DIR / "public_url.txt").exists()


def open_pairing_page():
    try:
        key = json.loads((DATA_DIR / "config.json").read_text("utf-8"))["admin_key"]
        webbrowser.open(f"http://127.0.0.1:{PORT}/pair?key={key}")
    except Exception:
        pass


def single_instance() -> bool:
    if os.name != "nt":
        return True
    ctypes.windll.kernel32.CreateMutexW(None, False, "HuaiNianAITrayMutex")
    return ctypes.windll.kernel32.GetLastError() != 183  # ERROR_ALREADY_EXISTS


# ---------------------------------------------------------------- tray

def make_icon_image():
    from PIL import Image
    path = bundled("tray.png")
    if path.exists():
        return Image.open(path)
    return Image.new("RGBA", (64, 64), (204, 107, 69, 255))


def run_tray(autostart: bool):
    import pystray
    from pystray import Menu, MenuItem as Item

    icon_ref = {}

    def on_status(text):
        icon = icon_ref.get("icon")
        if icon:
            icon.title = f"{APP_NAME}: {text}"[:120]
            icon.update_menu()

    runtime = Runtime(on_status)

    def notify(msg):
        icon = icon_ref.get("icon")
        if icon:
            try:
                icon.notify(msg, APP_NAME)
            except Exception:
                pass

    def start(_=None):
        threading.Thread(target=runtime.start, daemon=True).start()

    def stop(_=None):
        threading.Thread(target=runtime.stop, daemon=True).start()

    def toggle_autostart(_icon, _item):
        set_autostart(not autostart_enabled())

    def toggle_sharing(_icon, _item):
        def work():
            notify(disable_internet_sharing() if internet_shared() else enable_internet_sharing())
            icon_ref["icon"].update_menu()
        threading.Thread(target=work, daemon=True).start()

    def open_folder(_=None):
        os.startfile(str(APP_DIR))  # noqa: S606

    def quit_app(icon, _item):
        runtime.stop()
        icon.stop()

    menu = Menu(
        Item(lambda _: runtime.status, None, enabled=False),
        Menu.SEPARATOR,
        Item("Pair a phone…", lambda: open_pairing_page(), default=True, enabled=lambda _: runtime.running),
        Item("Start server", start, enabled=lambda _: not runtime.running),
        Item("Stop server", stop, enabled=lambda _: runtime.running),
        Menu.SEPARATOR,
        Item("Start with Windows", toggle_autostart, checked=lambda _: autostart_enabled()),
        Item("Share over internet (Tailscale)", toggle_sharing, checked=lambda _: internet_shared()),
        Item("Open logs folder", open_folder),
        Menu.SEPARATOR,
        Item("Quit", quit_app),
    )
    icon = pystray.Icon("HuaiNianAI", make_icon_image(), f"{APP_NAME}: starting", menu)
    icon_ref["icon"] = icon

    def first_run(_icon):
        _icon.visible = True
        if not autostart and not autostart_enabled():
            set_autostart(True)  # on by default; untick in the menu to turn it off
            notify("HuaiNian AI will start with Windows. Right-click the tray icon to change this.")
        start()

        def pair_when_ready():
            if autostart:
                return
            for _ in range(600):
                if runtime.running and runtime.health():
                    open_pairing_page()
                    return
                time.sleep(2)
        threading.Thread(target=pair_when_ready, daemon=True).start()

    icon.run(setup=first_run)


def self_test() -> int:
    """Used by CI: set up without GPU, start the server, and check /health."""
    statuses = []
    runtime = Runtime(lambda s: statuses.append(s))
    runtime.prepare(force_cpu=True)
    runtime.start()
    for _ in range(90):
        info = runtime.health()
        if info and info.get("ready"):
            print("SELFTEST OK", info)
            runtime.stop()
            return 0
        time.sleep(2)
    print("SELFTEST FAILED", statuses)
    print(LOG_FILE.read_text("utf-8") if LOG_FILE.exists() else "no server log")
    print(SETUP_LOG.read_text("utf-8") if SETUP_LOG.exists() else "no setup log")
    runtime.stop()
    return 1


def main():
    if "--selftest" in sys.argv:
        sys.exit(self_test())
    if not single_instance():
        open_pairing_page()
        return
    run_tray(autostart="--autostart" in sys.argv)


if __name__ == "__main__":
    main()
