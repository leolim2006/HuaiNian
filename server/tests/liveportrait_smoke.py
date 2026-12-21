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
DRAWING_FACES = [[0.04, 0.51, 0.25, 0.30], [0.293, 0.414, 0.176, 0.22],
                 [0.469, 0.297, 0.176, 0.19], [0.684, 0.352, 0.29, 0.35]]
import numpy as np  # noqa: E402

for name, path, prompt, boxes in [("photo", photo, "everyone smiles", None),
                                  ("drawing", drawing, "laughing together", DRAWING_FACES)]:
    img = Image.open(path)
    faces = engine.find_faces(np.array(img.convert("RGB")))
    print(f"{name}: {len(faces)} faces found automatically", flush=True)
    t = time.time()
    frames, fps = wrapped.generate(img, prompt, 3, lambda p, m: print(f"  {p:.2f} {m}", flush=True), faces=boxes)
    write_mp4(frames, fps, out / f"{name}.mp4")
    diff = np.abs(frames[0].astype(int) - frames[len(frames) // 4].astype(int)).mean()
    print(f"{name}: {len(frames)} frames at {fps} fps, {frames[0].shape}, change {diff:.2f}, {time.time() - t:.0f}s", flush=True)
    picks = [frames[i] for i in (0, len(frames) // 8, len(frames) // 4)]
    sheet = np.concatenate(picks, axis=1)
    im = Image.fromarray(sheet)
    im.thumbnail((2400, 2400))
    im.save(out / f"{name}_sheet.jpg", quality=85)
print("LIVEPORTRAIT SMOKE OK")
