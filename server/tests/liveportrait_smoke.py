"""CI smoke test: run LivePortrait on CPU on a real photo and on the sample drawing."""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from PIL import Image  # noqa: E402

from engines import FaceOrGentleEngine, LivePortraitEngine  # noqa: E402
from server import write_mp4  # noqa: E402

home = Path(sys.argv[1])
out = Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)
engine = LivePortraitEngine(home, lambda s: print("STATUS", s, flush=True), force_cpu=True)
wrapped = FaceOrGentleEngine(engine)
photo = engine.repo / "assets" / "examples" / "source" / "s0.jpg"
drawing = Path(__file__).resolve().parents[2] / "HuaiNian" / "Resources" / "Sample" / "sample_photo.jpg"
for name, path, prompt in [("photo", photo, "everyone smiles"), ("drawing", drawing, "laughing together")]:
    img = Image.open(path)
    faces = engine.find_faces(__import__("numpy").array(img.convert("RGB")))
    print(f"{name}: {len(faces)} faces found", flush=True)
    t = time.time()
    frames, fps = wrapped.generate(img, prompt, 3, lambda p, m: print(f"  {p:.2f} {m}", flush=True))
    write_mp4(frames, fps, out / f"{name}.mp4")
    print(f"{name}: {len(frames)} frames at {fps} fps, {frames[0].shape}, {time.time() - t:.0f}s", flush=True)
    Image.fromarray(frames[len(frames) // 3]).save(out / f"{name}_frame.jpg")
print("LIVEPORTRAIT SMOKE OK")
