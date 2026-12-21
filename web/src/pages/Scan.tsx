import { useEffect, useRef, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import * as THREE from "three";
import { decodeGif, gifFrameAt, type DecodedGif } from "../lib/gif";
import { animUrl, displayTitle, listMemories, type Memory } from "../lib/memories";
import { publicUrl } from "../lib/supabase";
import { mergeTargets } from "../lib/targets";
import { useOwner } from "../lib/owner";

type Status =
  | { kind: "preparing"; text: string }
  | { kind: "searching" }
  | { kind: "loading"; title: string }
  | { kind: "found"; title: string }
  | { kind: "lost"; title: string }
  | { kind: "error"; text: string };

/** One memory's animation pinned to its photo. It keeps its place when tracking drops, so it never restarts. */
class Overlay {
  mesh: THREE.Mesh;
  material: THREE.MeshBasicMaterial;
  ready = false;
  private gif?: DecodedGif;
  private gifTexture?: THREE.CanvasTexture;
  private video?: HTMLVideoElement;
  private playhead = 0;
  private last?: number;
  private frame = -1;
  playing = false;

  constructor(public memory: Memory) {
    const photoH = 1 / memory.photo_aspect; // MindAR: the photo is 1 unit wide
    let w = 1;
    let h = photoH;
    if (memory.fit === "fit") {
      if (memory.anim_aspect >= memory.photo_aspect) h = 1 / memory.anim_aspect;
      else { h = photoH; w = photoH * memory.anim_aspect; }
    }
    this.material = new THREE.MeshBasicMaterial({ transparent: true, opacity: 0, depthWrite: false });
    this.mesh = new THREE.Mesh(new THREE.PlaneGeometry(w, h), this.material);
  }

  async load() {
    const url = animUrl(this.memory);
    let texture: THREE.Texture;
    if (this.memory.anim_kind === "video") {
      const v = document.createElement("video");
      v.src = url;
      v.crossOrigin = "anonymous";
      v.muted = true;
      v.loop = true;
      v.playsInline = true;
      v.setAttribute("playsinline", "");
      await v.play().catch(() => undefined);
      this.video = v;
      texture = new THREE.VideoTexture(v);
    } else {
      this.gif = await decodeGif(url);
      this.gifTexture = new THREE.CanvasTexture(this.gif.frames[0]);
      texture = this.gifTexture;
    }
    texture.colorSpace = THREE.SRGBColorSpace;
    if (this.memory.fit === "fill") {
      const target = this.memory.photo_aspect;
      const a = this.memory.anim_aspect;
      if (a > target) { texture.repeat.set(target / a, 1); texture.offset.set((1 - target / a) / 2, 0); }
      else { texture.repeat.set(1, a / target); texture.offset.set(0, (1 - a / target) / 2); }
    }
    this.material.map = texture;
    this.material.needsUpdate = true;
    this.ready = true;
  }

  show() {
    this.playing = true;
    this.last = undefined;
    this.video?.play().catch(() => undefined);
  }

  hide() {
    this.playing = false;
    this.video?.pause();
  }

  update(now: number) {
    const target = this.playing && this.ready ? 1 : 0;
    this.material.opacity += (target - this.material.opacity) * 0.15;
    if (!this.playing || !this.gif || !this.gifTexture) return;
    if (this.last !== undefined) this.playhead += Math.min(0.1, (now - this.last) / 1000);
    this.last = now;
    const i = gifFrameAt(this.gif, this.playhead);
    if (i !== this.frame) {
      this.frame = i;
      this.gifTexture.image = this.gif.frames[i];
      this.gifTexture.needsUpdate = true;
    }
  }

  dispose() {
    this.video?.pause();
    this.material.map?.dispose();
    this.material.dispose();
    this.mesh.geometry.dispose();
  }
}

export default function Scan() {
  const container = useRef<HTMLDivElement>(null);
  const [params] = useSearchParams();
  const focus = params.get("focus");
  const nav = useNavigate();
  const { isOwner } = useOwner();
  const [status, setStatus] = useState<Status>({ kind: "preparing", text: "Getting the camera ready…" });
  const [focusTitle, setFocusTitle] = useState<string | null>(null);
  const [hint, setHint] = useState(false);
  const [empty, setEmpty] = useState(false);

  useEffect(() => {
    let cancelled = false;
    let stop: (() => void) | null = null;

    (async () => {
      try {
        if (!window.isSecureContext || !navigator.mediaDevices?.getUserMedia) {
          throw new Error("The camera needs a secure (https) link. Open the app from its https address.");
        }
        let memories = (await listMemories()).filter((m) => m.target_path);
        if (focus) {
          const only = memories.filter((m) => m.id === focus);
          if (only.length) { memories = only; setFocusTitle(displayTitle(only[0])); }
        }
        if (!memories.length) { setEmpty(true); setStatus({ kind: "searching" }); return; }

        setStatus({ kind: "preparing", text: "Loading your memories…" });
        const buffers = await Promise.all(
          memories.map((m) => fetch(publicUrl(m.target_path!)).then((r) => r.arrayBuffer())),
        );
        const targets = URL.createObjectURL(new Blob([mergeTargets(buffers) as unknown as BlobPart]));
        if (cancelled) return;

        setStatus({ kind: "preparing", text: "Getting the camera ready…" });
        const { MindARThree } = await import("mind-ar/dist/mindar-image-three.prod.js");
        const mindar = new MindARThree({
          container: container.current!,
          imageTargetSrc: targets,
          maxTrack: 1,
          uiLoading: "no",
          uiScanning: "no",
          uiError: "no",
          filterMinCF: 0.0001,
          filterBeta: 0.001,
          missTolerance: 8,
        });
        const { renderer, scene, camera } = mindar;
        const overlays = memories.map((m, i) => {
          const o = new Overlay(m);
          const anchor = mindar.addAnchor(i);
          anchor.group.add(o.mesh);
          let loading: Promise<void> | null = null;
          anchor.onTargetFound = () => {
            setHint(false);
            navigator.vibrate?.(30);
            if (!o.ready) {
              setStatus({ kind: "loading", title: displayTitle(m) });
              loading ??= o.load().catch(() => setStatus({ kind: "error", text: "The animation couldn't be loaded." }));
              loading.then(() => { if (o.playing) setStatus({ kind: "found", title: displayTitle(m) }); });
            } else {
              setStatus({ kind: "found", title: displayTitle(m) });
            }
            o.show();
          };
          anchor.onTargetLost = () => {
            o.hide();
            setStatus({ kind: "lost", title: displayTitle(m) });
          };
          return o;
        });

        await mindar.start();
        if (cancelled) { mindar.stop(); return; }
        setStatus({ kind: "searching" });
        renderer.setAnimationLoop((t: number) => {
          overlays.forEach((o) => o.update(t));
          renderer.render(scene, camera);
        });
        const hintTimer = window.setTimeout(() => setHint(true), 9000);
        stop = () => {
          window.clearTimeout(hintTimer);
          renderer.setAnimationLoop(null);
          mindar.stop();
          overlays.forEach((o) => o.dispose());
          renderer.dispose();
          URL.revokeObjectURL(targets);
        };
      } catch (e) {
        const msg = (e as Error).message || String(e);
        setStatus({
          kind: "error",
          text: /permission|denied|NotAllowed/i.test(msg)
            ? "Camera access is off. Allow the camera for this site in your browser settings, then try again."
            : msg,
        });
      }
    })();

    return () => {
      cancelled = true;
      stop?.();
    };
  }, [focus]);

  return (
    <div className="scan-root">
      <div className="scan-ar" ref={container} />
      <div className="scan-ui">
        <div className="scan-top">
          <button className="glass pill" onClick={() => nav(-1)} aria-label="Back">✕</button>
          {focusTitle && <span className="glass pill">⌖ {focusTitle}</span>}
        </div>

        <div className="grow center">
          {status.kind === "preparing" && <span className="glass pill"><span className="spinner" />{status.text}</span>}
          {status.kind === "searching" && !empty && (
            <div style={{ textAlign: "center" }}>
              <div className="frame"><i /><i /><i /><i /><div className="line" /></div>
              <div className="glass pill" style={{ marginTop: 22 }}>Point at a printed memory</div>
            </div>
          )}
          {status.kind === "loading" && (
            <div className="stack" style={{ alignItems: "center" }}>
              <div className="found glass"><div className="k">✦ Memory Found</div><div className="n">{status.title}</div></div>
              <span className="glass pill"><span className="spinner" />Bringing it to life…</span>
            </div>
          )}
          {status.kind === "found" && (
            <div style={{ alignSelf: "start" }}>
              <div className="found glass"><div className="k">✦ Memory Found</div><div className="n">{status.title}</div></div>
            </div>
          )}
          {status.kind === "lost" && <span className="glass pill">✋ Keep the photo in view</span>}
          {status.kind === "error" && (
            <div className="glass" style={{ borderRadius: 22, padding: 20, maxWidth: 320, textAlign: "center" }}>
              <div style={{ fontSize: 30 }}>📷</div>
              <div style={{ margin: "8px 0 14px" }}>{status.text}</div>
              <button className="btn btn-glass" onClick={() => location.reload()}>Try again</button>
            </div>
          )}
        </div>

        {(empty || hint) && status.kind !== "error" && (
          <div className="glass" style={{ borderRadius: 22, padding: 18 }}>
            <div style={{ fontWeight: 700 }}>{empty ? "No memories to look for yet" : "This memory hasn't been added yet?"}</div>
            <div style={{ fontSize: 14, opacity: 0.8, margin: "4px 0 12px" }}>
              {empty
                ? "Add a photo with its animation first, then scan the print."
                : "If nothing appears, this photo may not be in the album. Hold it flat, in good light, with the whole picture in view."}
            </div>
            <div className="row">
              {isOwner && <Link to="/add" className="btn btn-primary grow">＋ Add this photo</Link>}
              {!empty && <button className="btn btn-glass grow" onClick={() => setHint(false)}>Keep scanning</button>}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
