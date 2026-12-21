import { decode, encode } from "@msgpack/msgpack";

/** Builds the MindAR tracking data for one photo (a few seconds on a phone). */
export async function compileTarget(img: HTMLImageElement, onProgress?: (p: number) => void): Promise<Uint8Array> {
  const { Compiler } = await import("mind-ar/dist/mindar-image.prod.js");
  const compiler = new Compiler();
  await compiler.compileImageTargets([img], (p) => onProgress?.(p));
  return compiler.exportData();
}

/** MindAR reads one file with every target; each memory stores its own, so join them. */
export function mergeTargets(buffers: ArrayBuffer[]): Uint8Array {
  let version = 2;
  const dataList: unknown[] = [];
  for (const buf of buffers) {
    const content = decode(new Uint8Array(buf)) as { v: number; dataList: unknown[] };
    version = content.v;
    dataList.push(content.dataList[0]);
  }
  return encode({ v: version, dataList });
}
