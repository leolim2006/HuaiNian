declare module "mind-ar/dist/mindar-image.prod.js" {
  export class Compiler {
    compileImageTargets(images: HTMLImageElement[], progress: (percent: number) => void): Promise<unknown[]>;
    exportData(): Uint8Array;
  }
}
declare module "mind-ar/dist/mindar-image-three.prod.js" {
  import type { Camera, Group, Scene, WebGLRenderer } from "three";
  export interface MindARAnchor {
    group: Group;
    targetIndex: number;
    onTargetFound: (() => void) | null;
    onTargetLost: (() => void) | null;
  }
  export class MindARThree {
    constructor(options: {
      container: HTMLElement;
      imageTargetSrc: string;
      maxTrack?: number;
      uiLoading?: string;
      uiScanning?: string;
      uiError?: string;
      filterMinCF?: number;
      filterBeta?: number;
      missTolerance?: number;
      warmupTolerance?: number;
    });
    renderer: WebGLRenderer;
    scene: Scene;
    camera: Camera;
    addAnchor(index: number): MindARAnchor;
    start(): Promise<void>;
    stop(): void;
  }
}
