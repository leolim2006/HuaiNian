"""Video engines for the HuaiNian AI server.

LivePortraitEngine (default) uses the open-source LivePortrait model (Kuaishou) to make the
faces in a photo smile, laugh, wink or talk. Everything else in the photo stays still, which
keeps faces sharp and lines up perfectly with the printed photo in AR.
LTXEngine (optional, --engine ltx) is a general image-to-video model; it struggles on small GPUs.
GentleMotionEngine needs no GPU: it turns the photo into a slow, looping zoom.
"""
from __future__ import annotations

import math
import os
import random
import sys
import tempfile
import zipfile
from pathlib import Path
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


class LTXDistilledEngine:
    """LTX-Video 2B 0.9.8 distilled: about 8 steps instead of 30, so roughly 3-4x faster.
    Text encoder and VAE come from the base repo already downloaded; the new transformer
    and VAE weights come from the single 0.9.8 distilled file."""

    is_ai = True
    BASE = "Lightricks/LTX-Video"
    FILE = "https://huggingface.co/Lightricks/LTX-Video/blob/main/ltxv-2b-0.9.8-distilled.safetensors"
    SCHEDULER_REPO = "Lightricks/LTX-Video-0.9.7-distilled"
    TIMESTEPS = [1000, 993, 987, 981, 975, 909, 725, 0.03]

    def __init__(self, vram_gb: float, status: Callable[[str], None], device: str = "cuda", quantize: bool = True):
        import torch
        from diffusers import AutoencoderKLLTXVideo, LTXConditionPipeline, LTXVideoTransformer3DModel
        from transformers import T5EncoderModel

        self.torch = torch
        self.device = device
        dtype = torch.bfloat16
        status("Downloading / loading LTX-Video 0.9.8 distilled (first time about 6 GB)…")
        if quantize:
            from diffusers import BitsAndBytesConfig as DiffusersBnb
            from transformers import BitsAndBytesConfig as TransformersBnb

            transformer = LTXVideoTransformer3DModel.from_single_file(
                self.FILE, torch_dtype=dtype, quantization_config=DiffusersBnb(load_in_8bit=True))
            text_encoder = T5EncoderModel.from_pretrained(
                self.BASE, subfolder="text_encoder", torch_dtype=dtype,
                quantization_config=TransformersBnb(load_in_4bit=True, bnb_4bit_quant_type="nf4",
                                                    bnb_4bit_compute_dtype=dtype))
            self.mode = "distilled, video 8-bit, text 4-bit"
        else:
            transformer = LTXVideoTransformer3DModel.from_single_file(self.FILE, torch_dtype=dtype)
            text_encoder = T5EncoderModel.from_pretrained(self.BASE, subfolder="text_encoder", torch_dtype=dtype)
            self.mode = "distilled"
        vae = AutoencoderKLLTXVideo.from_single_file(self.FILE, torch_dtype=dtype)
        from diffusers import FlowMatchEulerDiscreteScheduler

        # The base repo's scheduler expects 30+ shifted steps; the distilled model needs the
        # scheduler settings Lightricks ships with its distilled releases (a small config file).
        scheduler = FlowMatchEulerDiscreteScheduler.from_pretrained(self.SCHEDULER_REPO, subfolder="scheduler")
        pipe = LTXConditionPipeline.from_pretrained(
            self.BASE, transformer=transformer, text_encoder=text_encoder, vae=vae,
            scheduler=scheduler, torch_dtype=dtype)
        if device == "cuda":
            pipe.enable_model_cpu_offload()
        pipe.vae.enable_tiling()
        self.pipe = pipe
        if vram_gb >= 12:
            self.long_side, self.max_seconds = 768, 8.0
        elif vram_gb >= 8:
            self.long_side, self.max_seconds = 704, 6.0
        else:
            self.long_side, self.max_seconds = 640, 5.0
        self.name = f"LTX-Video 0.9.8 fast ({self.mode})"

    def generate(self, image: Image.Image, prompt: str, seconds: float, progress: Progress,
                 width: int | None = None, num_frames: int | None = None) -> Frames:
        from diffusers.pipelines.ltx.pipeline_ltx_condition import LTXVideoCondition

        torch = self.torch
        fps = 24
        w, h = fit_size(image, width or self.long_side, 32)
        frames_wanted = int(min(seconds, self.max_seconds) * fps)
        n = num_frames or max(25, (frames_wanted // 8) * 8 + 1)
        full_prompt = f"{prompt.strip().rstrip('.')}. {STYLE_SUFFIX}" if prompt.strip() else STYLE_SUFFIX
        steps = len(self.TIMESTEPS)

        def on_step(pipe, step, timestep, kwargs):
            progress(0.05 + 0.85 * (step + 1) / steps, f"Dreaming step {step + 1} of {steps}")
            return kwargs

        progress(0.03, "Preparing the photo")
        picture = image.convert("RGB").resize((w, h), Image.LANCZOS)
        result = self.pipe(
            conditions=[LTXVideoCondition(image=picture, frame_index=0)],
            prompt=full_prompt,
            negative_prompt=NEGATIVE,
            width=w,
            height=h,
            num_frames=n,
            timesteps=self.TIMESTEPS,
            guidance_scale=1.0,
            decode_timestep=0.05,
            decode_noise_scale=0.025,
            image_cond_noise_scale=0.0,
            generator=torch.Generator(device="cpu").manual_seed(random.randint(0, 2**31 - 1)),
            callback_on_step_end=on_step,
        )
        progress(0.95, "Finishing the video")
        frames = [np.array(f.convert("RGB")) for f in result.frames[0]]
        if self.device == "cuda":
            torch.cuda.empty_cache()
        return frames, fps


class NoFacesFound(Exception):
    pass


class LivePortraitEngine:
    """Animates every face in the photo with LivePortrait, then blends them back into the still photo."""

    is_ai = True
    COMMIT = "9b294b3d0536135442ea73cb01e6cb3ca7029dd3"
    # Motion templates shipped with LivePortrait, picked from words in the prompt.
    TEMPLATES = [
        (("wink", "blink"), "wink.pkl"),
        (("talk", "speak", "sing", "say", "chat"), "talking.pkl"),
        (("shy", "cute", "blush", "sweet"), "shy.pkl"),
        (("shake", "no ", "disagree"), "shake_face.pkl"),
        (("sad", "cry", "upset", "pout"), "aggrieved.pkl"),
        (("surprise", "wow", "shock", "open mouth", "amazed"), "open_lip.pkl"),
        (("laugh", "haha", "happy", "smile", "wave", "fun", "joy"), "laugh.pkl"),
    ]
    DEFAULT_TEMPLATE = "laugh.pkl"
    MAX_FACES = 8

    def __init__(self, home: Path, status: Callable[[str], None], force_cpu: bool = False):
        import torch

        self.repo = self._ensure_repo(home, status)
        self._ensure_weights(self.repo, status)
        status("Loading LivePortrait…")
        if str(self.repo) not in sys.path:
            sys.path.insert(0, str(self.repo))
        try:
            import onnxruntime

            if hasattr(onnxruntime, "preload_dlls"):
                onnxruntime.preload_dlls()  # use the CUDA libraries that came with PyTorch
        except Exception:
            pass

        from src.config.crop_config import CropConfig
        from src.config.inference_config import InferenceConfig
        from src.live_portrait_pipeline import LivePortraitPipeline

        gpu = torch.cuda.is_available() and not force_cpu
        inference = InferenceConfig(
            flag_use_half_precision=gpu,
            flag_force_cpu=not gpu,
            flag_pasteback=True,
            flag_do_crop=True,
            flag_stitching=True,
            flag_relative_motion=True,
            animation_region="all",
            driving_option="expression-friendly",
            driving_multiplier=1.0,
        )
        crop = CropConfig(flag_force_cpu=not gpu, det_thresh=0.15)
        self.pipe = LivePortraitPipeline(inference_cfg=inference, crop_cfg=crop)
        self.templates = self._prepare_templates(home, self.repo / "assets" / "examples" / "driving")
        if gpu:
            name = torch.cuda.get_device_properties(0).name
            self.name = f"LivePortrait faces on {name}"
        else:
            self.name = "LivePortrait faces on CPU (slow)"

    # ---- setup

    @classmethod
    def _ensure_repo(cls, home: Path, status) -> Path:
        repo = home / f"LivePortrait-{cls.COMMIT}"
        if (repo / "src" / "live_portrait_pipeline.py").exists():
            return repo
        import requests

        home.mkdir(parents=True, exist_ok=True)
        status("Downloading LivePortrait code…")
        url = f"https://github.com/KwaiVGI/LivePortrait/archive/{cls.COMMIT}.zip"
        zip_path = home / "liveportrait.zip"
        with requests.get(url, stream=True, timeout=120) as r:
            r.raise_for_status()
            with open(zip_path, "wb") as f:
                for chunk in r.iter_content(1 << 20):
                    f.write(chunk)
        with zipfile.ZipFile(zip_path) as z:
            z.extractall(home)
        zip_path.unlink(missing_ok=True)
        return repo

    @staticmethod
    def _ensure_weights(repo: Path, status):
        weights = repo / "pretrained_weights"
        needed = [
            weights / "liveportrait" / "base_models" / "spade_generator.pth",
            weights / "liveportrait" / "landmark.onnx",
            weights / "insightface" / "models" / "buffalo_l" / "det_10g.onnx",
        ]
        if all(p.exists() for p in needed):
            return
        from huggingface_hub import snapshot_download

        status("Downloading LivePortrait model (about 500 MB)…")
        snapshot_download(
            repo_id="KwaiVGI/LivePortrait",
            local_dir=str(weights),
            allow_patterns=["insightface/*", "liveportrait/*"],
        )

    @staticmethod
    def _prepare_templates(home: Path, source: Path) -> Path:
        """The bundled .pkl templates use an older format. Add the eye/lip lists the pipeline expects."""
        import pickle

        target = home / "templates"
        target.mkdir(parents=True, exist_ok=True)
        for pkl in source.glob("*.pkl"):
            out = target / pkl.name
            if out.exists():
                continue
            with open(pkl, "rb") as f:
                data = pickle.load(f)
            n = int(data.get("n_frames", len(data.get("motion", []))))
            data.setdefault("c_eyes_lst", [None] * n)
            data.setdefault("c_lip_lst", [None] * n)
            with open(out, "wb") as f:
                pickle.dump(data, f)
        return target

    # ---- generation

    def pick_template(self, prompt: str) -> Path:
        text = f" {prompt.lower()} "
        for words, name in self.TEMPLATES:
            if any(w in text for w in words):
                return self.templates / name
        return self.templates / self.DEFAULT_TEMPLATE

    def find_faces(self, rgb: np.ndarray):
        bgr = np.ascontiguousarray(rgb[..., ::-1])
        faces = self.pipe.cropper.face_analysis_wrapper.get(bgr, flag_do_landmark_2d_106=False, direction="large-small")
        h, w = rgb.shape[:2]
        min_side = 0.035 * min(h, w)
        boxes = []
        for face in faces:
            x1, y1, x2, y2 = [float(v) for v in face.bbox[:4]]
            if (x2 - x1) >= min_side and (y2 - y1) >= min_side:
                boxes.append((x1, y1, x2, y2))
        return boxes[: self.MAX_FACES]

    def generate(self, image: Image.Image, prompt: str, seconds: float, progress: Progress,
                 faces: list | None = None) -> Frames:
        """faces: optional boxes tapped in the app, each [x, y, w, h] as fractions of the photo."""
        import cv2

        rgb = np.array(image.convert("RGB"))
        h0, w0 = rgb.shape[:2]
        scale = min(1.0, 1280 / max(h0, w0))
        if scale < 1:
            rgb = cv2.resize(rgb, (int(w0 * scale) // 2 * 2, int(h0 * scale) // 2 * 2), interpolation=cv2.INTER_AREA)
        h, w = rgb.shape[:2]

        if faces:
            boxes = []
            for fx, fy, fw, fh in faces[: self.MAX_FACES]:
                boxes.append((fx * w, fy * h, (fx + fw) * w, (fy + fh) * h))
        else:
            progress(0.05, "Looking for faces")
            boxes = self.find_faces(rgb)
        if not boxes:
            raise NoFacesFound()

        template = self.pick_template(prompt)
        import pickle

        with open(template, "rb") as f:
            fps = int(round(pickle.load(f).get("output_fps", 25)))

        base = None
        with tempfile.TemporaryDirectory() as tmp:
            for k, box in enumerate(boxes):
                progress(0.1 + 0.8 * k / len(boxes), f"Animating face {k + 1} of {len(boxes)}")
                try:
                    region, face_frames, mask = self._animate_photo_face(rgb, box, template, tmp, k)
                except Exception as photo_error:
                    # Drawings and cartoons: the face finder can't see them, so animate the
                    # tapped square directly without LivePortrait's own cropping.
                    try:
                        region, face_frames, mask = self._animate_drawn_face(rgb, box, template, tmp, k)
                    except Exception as exc:
                        print(f"Face {k + 1} skipped: {photo_error!r} / {exc!r}", flush=True)
                        continue
                if not face_frames:
                    continue
                if base is None:
                    base = [rgb.copy() for _ in range(len(face_frames))]
                # Offset each face a little so a group doesn't move in perfect sync.
                shift = (k * 7) % len(face_frames)
                face_frames = face_frames[shift:] + face_frames[:shift]
                self._blend(base, face_frames, region, mask)

        if base is None:
            raise NoFacesFound()

        # Play forward then backward so the loop never jumps, then fit the requested length.
        loop = base + base[-2:0:-1]
        wanted = max(len(loop), int(seconds * fps))
        frames = [loop[i % len(loop)] for i in range(wanted)]
        frames = [f[: f.shape[0] // 2 * 2, : f.shape[1] // 2 * 2] for f in frames]  # H.264 needs even sizes
        progress(0.95, "Finishing the video")
        return frames, fps

    def _run(self, source_rgb: np.ndarray, template: Path, tmp: str, tag: str, do_crop: bool):
        import cv2
        import imageio_ffmpeg
        from src.config.argument_config import ArgumentConfig

        src = os.path.join(tmp, f"{tag}.png")
        cv2.imwrite(src, source_rgb[..., ::-1])
        cfg = self.pipe.live_portrait_wrapper.inference_cfg
        old = (cfg.flag_do_crop, cfg.flag_pasteback)
        cfg.flag_do_crop, cfg.flag_pasteback = do_crop, do_crop
        try:
            wfp, _ = self.pipe.execute(ArgumentConfig(source=src, driving=str(template),
                                                      output_dir=os.path.join(tmp, f"out-{tag}")))
        finally:
            cfg.flag_do_crop, cfg.flag_pasteback = old
        reader = imageio_ffmpeg.read_frames(wfp)
        meta = next(reader)
        fw, fh = meta["size"]
        return [np.frombuffer(b, dtype=np.uint8).reshape(fh, fw, 3) for b in reader]

    @staticmethod
    def _ellipse_mask(rh: int, rw: int, fcx: float, fcy: float, fw: float, fh: float):
        import cv2

        mask = np.zeros((rh, rw), np.float32)
        axes = (max(4, int(fw * 0.62)), max(4, int(fh * 0.72)))
        cv2.ellipse(mask, (int(fcx), int(fcy)), axes, 0, 0, 360, 1.0, -1)
        blur = max(3, int(min(axes) * 0.5) // 2 * 2 + 1)
        return cv2.GaussianBlur(mask, (blur, blur), 0)[..., None]

    def _animate_photo_face(self, rgb, box, template, tmp, k):
        """Real photos: LivePortrait finds the face in a region around the box and pastes it back."""
        h, w = rgb.shape[:2]
        x1, y1, x2, y2 = box
        cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
        side = max(x2 - x1, y2 - y1) * 2.8
        rx1, ry1 = int(max(0, cx - side / 2)), int(max(0, cy - side / 2.2))
        rx2, ry2 = int(min(w, cx + side / 2)), int(min(h, cy + side / 1.8))
        frames = self._run(rgb[ry1:ry2, rx1:rx2], template, tmp, f"photo{k}", do_crop=True)
        mask = self._ellipse_mask(ry2 - ry1, rx2 - rx1, cx - rx1, cy - ry1, x2 - x1, y2 - y1)
        return (rx1, ry1, rx2, ry2), frames, mask

    def _animate_drawn_face(self, rgb, box, template, tmp, k):
        """Drawings: crop a square around the face the way LivePortrait expects and animate it as is."""
        import cv2

        h, w = rgb.shape[:2]
        x1, y1, x2, y2 = box
        size = max(x2 - x1, y2 - y1)
        side = int(size * 2.0) // 2 * 2
        cx, cy = (x1 + x2) / 2, (y1 + y2) / 2 + size * 0.08
        sx1, sy1 = int(cx - side / 2), int(cy - side / 2)
        pad = side
        padded = cv2.copyMakeBorder(rgb, pad, pad, pad, pad, cv2.BORDER_REPLICATE)
        square = padded[sy1 + pad: sy1 + pad + side, sx1 + pad: sx1 + pad + side]
        frames = self._run(square, template, tmp, f"drawn{k}", do_crop=False)
        frames = [cv2.resize(f, (side, side), interpolation=cv2.INTER_CUBIC) for f in frames]
        frames = [self._restore_drawing(f, square) for f in frames]
        # Keep only the part inside the photo.
        rx1, ry1 = max(0, sx1), max(0, sy1)
        rx2, ry2 = min(w, sx1 + side), min(h, sy1 + side)
        ox, oy = rx1 - sx1, ry1 - sy1
        frames = [f[oy: oy + (ry2 - ry1), ox: ox + (rx2 - rx1)] for f in frames]
        mask = self._ellipse_mask(ry2 - ry1, rx2 - rx1, (x1 + x2) / 2 - rx1, (y1 + y2) / 2 - ry1, x2 - x1, y2 - y1)
        return (rx1, ry1, rx2, ry2), frames, mask

    @staticmethod
    def _restore_drawing(frame: np.ndarray, source: np.ndarray) -> np.ndarray:
        """The face model was trained on photos, so on line art it softens lines and adds grey.
        Match the original drawing's tones and sharpen the lines back."""
        import cv2
        from skimage.exposure import match_histograms

        matched = match_histograms(frame, source, channel_axis=-1)
        matched = np.clip(matched, 0, 255).astype(np.uint8)
        soft = cv2.GaussianBlur(matched, (0, 0), 1.2)
        return cv2.addWeighted(matched, 1.6, soft, -0.6, 0)

    @staticmethod
    def _blend(base, face_frames, region, mask):
        import cv2

        rx1, ry1, rx2, ry2 = region
        rh, rw = ry2 - ry1, rx2 - rx1
        for i in range(len(base)):
            frame = face_frames[i % len(face_frames)]
            if frame.shape[:2] != (rh, rw):
                frame = cv2.resize(frame, (rw, rh), interpolation=cv2.INTER_LINEAR)
            area = base[i][ry1:ry2, rx1:rx2].astype(np.float32)
            base[i][ry1:ry2, rx1:rx2] = (frame.astype(np.float32) * mask + area * (1 - mask)).astype(np.uint8)


class FaceOrGentleEngine:
    """Uses LivePortrait when the photo has faces, and gentle motion when it has none."""

    is_ai = True

    def __init__(self, faces: LivePortraitEngine):
        self.faces = faces
        self.gentle = GentleMotionEngine()
        self.name = faces.name

    def generate(self, image, prompt, seconds, progress, faces=None):
        try:
            return self.faces.generate(image, prompt, seconds, progress, faces=faces)
        except NoFacesFound:
            progress(0.1, "No faces found, adding gentle motion instead")
            return self.gentle.generate(image, prompt, seconds, progress)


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


def load_engine(force: str | None, status: Callable[[str], None], home: Path | None = None):
    """Default: LTX-Video 0.9.8 distilled (fast), falling back to the original LTX-Video.
    LivePortrait is kept as an option: --engine liveportrait."""
    home = home or Path(__file__).with_name("models")
    if force == "gentle":
        return GentleMotionEngine(), "Forced gentle mode"
    usable, vram, desc = detect_gpu()
    if force == "liveportrait-cpu":
        return FaceOrGentleEngine(LivePortraitEngine(home, status, force_cpu=True)), "CPU test"
    if not usable:
        return GentleMotionEngine(), desc
    if force == "liveportrait":
        try:
            return FaceOrGentleEngine(LivePortraitEngine(home, status)), desc
        except Exception as exc:
            print(f"LivePortrait failed to load: {exc!r}", flush=True)
            return GentleMotionEngine(), f"LivePortrait failed to load, using gentle motion: {exc}"
    if force != "ltx":
        try:
            return LTXDistilledEngine(vram, status), desc
        except Exception as exc:
            print(f"LTX-Video distilled failed to load, trying the original: {exc!r}", flush=True)
    try:
        return LTXEngine(vram, status), desc
    except Exception as exc:  # out of memory, download failure, etc.
        print(f"LTX-Video failed to load: {exc!r}", flush=True)
        return GentleMotionEngine(), f"AI model failed to load, using gentle motion: {exc}"
