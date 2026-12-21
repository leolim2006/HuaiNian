"""CI smoke test: load LTX-Video 0.9.8 distilled on CPU (no quantization) and make a tiny clip."""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import numpy as np  # noqa: E402
from PIL import Image  # noqa: E402

from engines import LTXDistilledEngine  # noqa: E402
from server import write_mp4  # noqa: E402

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
t = time.time()
engine = LTXDistilledEngine(6, lambda s: print("STATUS", s, flush=True), device="cpu", quantize=False)
print(f"loaded in {time.time() - t:.0f}s: {engine.name}", flush=True)
photo = Path(__file__).resolve().parents[2] / "HuaiNian" / "Resources" / "Sample" / "sample_photo.jpg"
t = time.time()
frames, fps = engine.generate(Image.open(photo), "everyone laughs together", 1,
                              lambda p, m: print(f"  {p:.2f} {m}", flush=True), width=320, num_frames=17)
print(f"generated {len(frames)} frames {frames[0].shape} in {time.time() - t:.0f}s", flush=True)
write_mp4(frames, fps, out / "ltx.mp4")
sheet = np.concatenate([frames[0], frames[len(frames) // 2], frames[-1]], axis=1)
Image.fromarray(sheet).save(out / "ltx_sheet.jpg", quality=85)
print("LTX DISTILLED SMOKE OK")
