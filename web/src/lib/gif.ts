import { decompressFrames, parseGIF } from "gifuct-js";

export interface DecodedGif {
  frames: HTMLCanvasElement[];
  delays: number[]; // seconds
  total: number;
  width: number;
  height: number;
}

/** Decodes every GIF frame (with disposal) so it can be shown as a texture in AR. */
export async function decodeGif(url: string, maxSide = 640): Promise<DecodedGif> {
  const buf = await (await fetch(url)).arrayBuffer();
  const gif = parseGIF(buf);
  const raw = decompressFrames(gif, true);
  const W = gif.lsd.width;
  const H = gif.lsd.height;
  const scale = Math.min(1, maxSide / Math.max(W, H));

  const full = document.createElement("canvas");
  full.width = W;
  full.height = H;
  const fctx = full.getContext("2d", { willReadFrequently: true })!;
  const patch = document.createElement("canvas");
  const pctx = patch.getContext("2d")!;

  const frames: HTMLCanvasElement[] = [];
  const delays: number[] = [];
  for (const f of raw) {
    let restore: ImageData | null = null;
    if (f.disposalType === 3) restore = fctx.getImageData(0, 0, W, H);
    patch.width = f.dims.width;
    patch.height = f.dims.height;
    const data = new ImageData(new Uint8ClampedArray(f.patch), f.dims.width, f.dims.height);
    pctx.putImageData(data, 0, 0);
    fctx.drawImage(patch, f.dims.left, f.dims.top);

    const out = document.createElement("canvas");
    out.width = Math.round(W * scale);
    out.height = Math.round(H * scale);
    out.getContext("2d")!.drawImage(full, 0, 0, out.width, out.height);
    frames.push(out);
    delays.push(f.delay && f.delay > 10 ? f.delay / 1000 : 0.1);

    if (f.disposalType === 2) fctx.clearRect(f.dims.left, f.dims.top, f.dims.width, f.dims.height);
    else if (restore) fctx.putImageData(restore, 0, 0);
  }
  return { frames, delays, total: delays.reduce((a, b) => a + b, 0), width: W, height: H };
}

export function gifFrameAt(gif: DecodedGif, t: number): number {
  if (gif.frames.length < 2 || gif.total <= 0) return 0;
  let x = t % gif.total;
  for (let i = 0; i < gif.delays.length; i++) {
    if (x < gif.delays[i]) return i;
    x -= gif.delays[i];
  }
  return gif.frames.length - 1;
}
