import exifr from "exifr";

export function loadImage(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.crossOrigin = "anonymous";
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error("The image couldn't be opened."));
    img.src = src;
  });
}

/** Draws an image (already upright: browsers apply EXIF rotation) with its long side capped. */
export function resizeToCanvas(img: HTMLImageElement, maxSide: number): HTMLCanvasElement {
  const scale = Math.min(1, maxSide / Math.max(img.naturalWidth, img.naturalHeight));
  const canvas = document.createElement("canvas");
  canvas.width = Math.max(1, Math.round(img.naturalWidth * scale));
  canvas.height = Math.max(1, Math.round(img.naturalHeight * scale));
  const ctx = canvas.getContext("2d")!;
  ctx.fillStyle = "#fff";
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  ctx.drawImage(img, 0, 0, canvas.width, canvas.height);
  return canvas;
}

export function canvasToJpeg(canvas: HTMLCanvasElement, quality = 0.9): Promise<Blob> {
  return new Promise((resolve, reject) =>
    canvas.toBlob((b) => (b ? resolve(b) : reject(new Error("Couldn't encode the photo."))), "image/jpeg", quality),
  );
}

/** Original capture date from EXIF only. The file's own date is the import date, so it's never used. */
export async function readCaptureDate(file: Blob): Promise<string | null> {
  try {
    const data = await exifr.parse(file, ["DateTimeOriginal", "CreateDate", "DateTimeDigitized"]);
    const d: unknown = data?.DateTimeOriginal ?? data?.CreateDate ?? data?.DateTimeDigitized;
    if (d instanceof Date && !isNaN(d.getTime()) && d.getFullYear() > 1900) {
      const pad = (n: number) => String(n).padStart(2, "0");
      return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
    }
  } catch {
    /* no EXIF */
  }
  return null;
}

export function videoAspect(blob: Blob): Promise<number> {
  return new Promise((resolve, reject) => {
    const v = document.createElement("video");
    v.preload = "metadata";
    v.muted = true;
    v.playsInline = true;
    v.onloadedmetadata = () => {
      resolve(v.videoHeight ? v.videoWidth / v.videoHeight : 16 / 9);
      URL.revokeObjectURL(v.src);
    };
    v.onerror = () => reject(new Error("That video couldn't be read."));
    v.src = URL.createObjectURL(blob);
  });
}

export async function imageAspect(blob: Blob): Promise<number> {
  const url = URL.createObjectURL(blob);
  try {
    const img = await loadImage(url);
    return img.naturalWidth / img.naturalHeight;
  } finally {
    URL.revokeObjectURL(url);
  }
}
