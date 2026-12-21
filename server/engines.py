"""Video engines for the HuaiNian AI server.

LTXEngine runs the open-source LTX-Video image-to-video model (Lightricks) on an NVIDIA GPU.
GentleMotionEngine needs no GPU: it turns the photo into a slow, looping zoom so the
server always works, even on a laptop without a graphics card.
"""
from __future__ import annotations

import math
import random
from typing import Callable, List, Tuple

import numpy as np
from PIL import Image

Progress = Callable[[float, str], None]
Frames = Tuple[List[np.ndarray], int]  # RGB uint8 frames, fps

STYLE_SUFFIX = (
    "Gentle, natural motion. The camera stays completely still on a tripod. "
    "Faces and people keep their identity. Warm, nostalgic, high quality, smooth."
)
NEGATIVE = (
    "camera movement, zoom, pan, shaky, distorted faces, morphing, extra limbs, "
    "worst quality, blurry, jittery, inconsistent motion, text, watermark"
)


def fit_size(image: Image.Image, long_side: int, multiple: int) -> Tuple[int, int]:
    """Scale the image so the long side is about `long_side`, both sides a multiple of `multiple`."""
    w, h = image.size
    scale = long_side / max(w, h)
    nw = max(multiple, int(round(w * scale / multiple)) * multiple)
    nh = max(multiple, int(round(h * scale / multiple)) * multiple)
    return nw, nh


class GentleMotionEngine:
    name = "Gentle motion (no GPU)"
    is_ai = False

    def generate(self, image: Image.Image, prompt: str, seconds: float, progress: Progress) -> Frames:
        import cv2

        fps = 24
        w, h = fit_size(image, 720, 16)
        base = np.array(image.convert("RGB").resize((w, h), Image.LANCZOS))
        total = max(fps * 2, int(seconds * fps))
        frames: List[np.ndarray] = []
        zoom = 0.07
        dx, dy = random.choice([(0.02, 0.01), (-0.02, 0.01), (0.015, -0.01)])
        for i in range(total):
            # Ping-pong timing so the clip loops without a jump.
            t = (1 - math.cos(2 * math.pi * i / total)) / 2
            s = 1 + zoom * t
            tx = (1 - s) * w / 2 + dx * w * t
            ty = (1 - s) * h / 2 + dy * h * t
            m = np.float32([[s, 0, tx], [0, s, ty]])
            frame = cv2.warpAffine(base, m, (w, h), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REFLECT)
            # Soft warm light that breathes with the zoom.
            frame = cv2.addWeighted(frame, 1.0, np.full_like(frame, (255, 236, 210)), 0.06 * t, 0)
            frames.append(frame)
            if i % 12 == 0:
                progress(i / total, f"Animating frame {i + 1} of {total}")
        return frames, fps


class LTXEngine:
    """LTX-Video image-to-video through Hugging Face diffusers."""

    is_ai = True
    MODEL_ID = "Lightricks/LTX-Video"

    def __init__(self, vram_gb: float, status: Callable[[str], None]):
        import torch
        from diffusers import LTXImageToVideoPipeline

        self.torch = torch
        self.vram_gb = vram_gb
        status("Downloading / loading the LTX-Video model (first time is about 15 GB, be patient)…")
        pipe = None
        if vram_gb >= 11:
            pipe = LTXImageToVideoPipeline.from_pretrained(self.MODEL_ID, torch_dtype=torch.bfloat16)
        if vram_gb >= 20:
            pipe.to("cuda")
            self.mode = "full"
        elif vram_gb >= 11:
            # Keeps only the model part in use on the GPU.
            pipe.enable_model_cpu_offload()
            self.mode = "offload"
        else:
            # Laptop GPUs (6-10 GB) usually come with 16 GB of RAM. Compressing the model cuts it
            # from about 14 GB to about 5 GB, so it fits the graphics card and normal memory
            # without swapping.
            pipe = None
            from diffusers import BitsAndBytesConfig as DiffusersBnb
            from diffusers.quantizers import PipelineQuantizationConfig
            from transformers import BitsAndBytesConfig as TransformersBnb

            status("Loading the AI in compact mode for a 6-10 GB graphics card…")
            # The text encoder only reads the prompt, so 4-bit barely changes the video.
            # The transformer draws every frame, so it keeps 8-bit for quality.
            quant = PipelineQuantizationConfig(
                quant_mapping={
                    "transformer": DiffusersBnb(load_in_8bit=True),
                    "text_encoder": TransformersBnb(
                        load_in_4bit=True,
                        bnb_4bit_quant_type="nf4",
                        bnb_4bit_compute_dtype=torch.bfloat16,
                    ),
                }
            )
            pipe = LTXImageToVideoPipeline.from_pretrained(
                self.MODEL_ID, quantization_config=quant, torch_dtype=torch.bfloat16
            )
            pipe.enable_model_cpu_offload()
            self.mode = "compact: video 8-bit, text 4-bit"
        pipe.vae.enable_tiling()
        self.pipe = pipe
        if vram_gb >= 12:
            self.long_side, self.max_seconds = 768, 8.0
        elif vram_gb >= 8:
            self.long_side, self.max_seconds = 640, 6.0
        else:
            self.long_side, self.max_seconds = 512, 4.0
        self.steps = 30
        self.name = f"LTX-Video on GPU ({vram_gb:.0f} GB, {self.mode})"

    def generate(self, image: Image.Image, prompt: str, seconds: float, progress: Progress) -> Frames:
        torch = self.torch
        fps = 24
        w, h = fit_size(image, self.long_side, 32)
        frames_wanted = int(min(seconds, self.max_seconds) * fps)
        num_frames = max(25, (frames_wanted // 8) * 8 + 1)  # LTX needs 8k+1 frames
        full_prompt = f"{prompt.strip().rstrip('.')}. {STYLE_SUFFIX}" if prompt.strip() else STYLE_SUFFIX
        steps = self.steps

        def on_step(pipe, step, timestep, kwargs):
            progress(0.05 + 0.85 * (step + 1) / steps, f"Dreaming step {step + 1} of {steps}")
            return kwargs

        progress(0.03, "Preparing the photo")
        result = self.pipe(
            image=image.convert("RGB").resize((w, h), Image.LANCZOS),
            prompt=full_prompt,
            negative_prompt=NEGATIVE,
            width=w,
            height=h,
            num_frames=num_frames,
            num_inference_steps=steps,
            generator=torch.Generator(device="cpu").manual_seed(random.randint(0, 2**31 - 1)),
            callback_on_step_end=on_step,
        )
        progress(0.95, "Finishing the video")
        frames = [np.array(f.convert("RGB")) for f in result.frames[0]]
        torch.cuda.empty_cache()
        return frames, fps


def detect_gpu() -> Tuple[bool, float, str]:
    """Returns (usable, vram_gb, description)."""
    try:
        import torch
    except Exception:
        return False, 0.0, "AI packages not installed (no NVIDIA GPU found during setup)"
    if not torch.cuda.is_available():
        return False, 0.0, "No CUDA GPU available"
    props = torch.cuda.get_device_properties(0)
    vram = props.total_memory / 1024**3
    # A "6 GB" card reports slightly under 6 GiB, so the cut-off sits a little lower.
    return vram >= 5.5, vram, f"{props.name}, {vram:.1f} GB"


def load_engine(force: str | None, status: Callable[[str], None]):
    if force == "gentle":
        return GentleMotionEngine(), "Forced gentle mode"
    usable, vram, desc = detect_gpu()
    if not usable:
        return GentleMotionEngine(), desc
    try:
        return LTXEngine(vram, status), desc
    except Exception as exc:  # out of memory, download failure, etc.
        return GentleMotionEngine(), f"AI model failed to load, using gentle motion: {exc}"
