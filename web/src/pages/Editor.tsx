import { useEffect, useRef, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import Anim from "../components/Anim";
import { aiHealth, aiJob, aiSubmit, aiVideo, loadAI, type AIHealth } from "../lib/ai";
import { canvasToJpeg, imageAspect, loadImage, readCaptureDate, resizeToCanvas, videoAspect } from "../lib/media";
import {
  animUrl, createMemory, getMemory, photoUrl, updateMemory,
  type Fit, type Memory, type NewAnimation,
} from "../lib/memories";
import { useOwner } from "../lib/owner";
import { compileTarget } from "../lib/targets";

interface PickedPhoto {
  file: Blob;
  url: string;
  aspect: number;
}

const FIT_TEXT: Record<Fit, string> = {
  fit: "Whole animation shown inside the photo.",
  fill: "Covers the photo, trimming the edges.",
  stretch: "Matches the photo edges exactly.",
};

export default function Editor() {
  const { id } = useParams();
  const editing = !!id;
  const nav = useNavigate();
  const { isOwner, email } = useOwner();

  const [existing, setExisting] = useState<Memory | null>(null);
  const [photo, setPhoto] = useState<PickedPhoto | null>(null);
  const [anim, setAnim] = useState<(NewAnimation & { url: string }) | null>(null);
  const [title, setTitle] = useState("");
  const [notes, setNotes] = useState("");
  const [hasDate, setHasDate] = useState(false);
  const [date, setDate] = useState(new Date().toISOString().slice(0, 10));
  const [dateNote, setDateNote] = useState<string | null>(null);
  const [fit, setFit] = useState<Fit>("fit");
  const [busy, setBusy] = useState<string | null>(null);
  const [progress, setProgress] = useState(0);
  const [error, setError] = useState<string | null>(null);
  const [showAI, setShowAI] = useState(false);
  const photoInput = useRef<HTMLInputElement>(null);
  const cameraInput = useRef<HTMLInputElement>(null);
  const animInput = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (!id) return;
    getMemory(id).then((m) => {
      if (!m) return;
      setExisting(m);
      setTitle(m.title);
      setNotes(m.notes);
      setHasDate(!!m.capture_date);
      if (m.capture_date) setDate(m.capture_date);
      setFit(m.fit);
    });
  }, [id]);

  async function pickPhoto(file: File | undefined, fromCamera: boolean) {
    if (!file) return;
    setError(null);
    try {
      const aspect = await imageAspect(file);
      setPhoto({ file, url: URL.createObjectURL(file), aspect });
      const d = fromCamera ? null : await readCaptureDate(file);
      setHasDate(!!d);
      if (d) setDate(d);
      setDateNote(
        fromCamera
          ? "New camera shot. Add the date the original was taken if you know it."
          : d ? "Read from the photo's EXIF data." : "No original date found in this photo.",
      );
    } catch (e) {
      setError((e as Error).message);
    }
  }

  async function pickAnimation(file: File | undefined) {
    if (!file) return;
    setError(null);
    try {
      if (file.type === "image/gif" || file.name.toLowerCase().endsWith(".gif")) {
        setAnim({ blob: file, kind: "gif", aspect: await imageAspect(file), url: URL.createObjectURL(file) });
      } else if (file.type.startsWith("video/")) {
        setAnim({ blob: file, kind: "video", aspect: await videoAspect(file), url: URL.createObjectURL(file) });
      } else {
        setError("Pick an animated GIF or a video.");
      }
    } catch (e) {
      setError((e as Error).message);
    }
  }

  async function save() {
    setError(null);
    try {
      if (editing && existing) {
        setBusy("Saving…");
        await updateMemory(existing, { title, notes, captureDate: hasDate ? date : null, fit }, anim ?? undefined);
        nav(`/m/${existing.id}`, { replace: true });
        return;
      }
      if (!photo || !anim) return;
      setBusy("Preparing the photo…");
      const img = await loadImage(photo.url);
      const full = resizeToCanvas(img, 2048);
      const [photoBlob, thumbBlob] = await Promise.all([canvasToJpeg(full, 0.9), canvasToJpeg(resizeToCanvas(img, 640), 0.85)]);
      setBusy("Teaching the scanner this photo…");
      const targetImg = await loadImage(resizeToCanvas(img, 1024).toDataURL("image/jpeg", 0.92));
      const target = await compileTarget(targetImg, (p) => setProgress(p / 100));
      const newId = await createMemory(
        {
          photo: photoBlob,
          thumb: thumbBlob,
          photoAspect: full.width / full.height,
          target,
          animation: anim,
          title,
          notes,
          captureDate: hasDate ? date : null,
          fit,
        },
        setBusy,
      );
      nav(`/m/${newId}`, { replace: true });
    } catch (e) {
      setError((e as Error).message);
      setBusy(null);
    }
  }

  if (!isOwner) {
    return (
      <div className="page stack">
        <h1>{editing ? "Edit Memory" : "New Memory"}</h1>
        <div className="notice warn">
          Only the album owner can add or change memories. {email ? `You're signed in as ${email}.` : ""}
        </div>
        <Link to="/settings" className="btn btn-primary">Sign in as the owner</Link>
      </div>
    );
  }

  const photoSrc = photo?.url ?? (existing ? photoUrl(existing) : null);
  const animSrc = anim?.url ?? (existing ? animUrl(existing) : null);
  const animKind = anim?.kind ?? existing?.anim_kind;
  const animAspect = anim?.aspect ?? existing?.anim_aspect ?? 1.5;
  const canSave = !busy && (editing ? !!existing : !!photo && !!anim);

  return (
    <div className="page stack" style={{ gap: 18 }}>
      <div className="topbar" style={{ marginBottom: 0 }}>
        <button className="btn btn-secondary" onClick={() => nav(-1)} disabled={!!busy}>Cancel</button>
        <h2 style={{ fontSize: 18 }}>{editing ? "Edit Memory" : "New Memory"}</h2>
        <button className="btn btn-primary" style={{ padding: "10px 18px" }} onClick={save} disabled={!canSave}>Save</button>
      </div>

      {busy && (
        <div className="card stack">
          <div className="row"><span className="spinner dark" /><b>{busy}</b></div>
          {busy.startsWith("Teaching") && <div className="progress"><div style={{ width: `${Math.round(progress * 100)}%` }} /></div>}
          <div className="muted small">Keep this page open.</div>
        </div>
      )}
      {error && <div className="notice err">{error}</div>}

      <div className="card">
        <div className="card-title">🖼️ 1 · The photograph</div>
        {photoSrc ? (
          <img src={photoSrc} alt="" style={{ width: "100%", maxHeight: 300, objectFit: "contain", borderRadius: 14 }} />
        ) : (
          <div className="muted">Pick the photo you'll print or already have printed.</div>
        )}
        {!editing && (
          <div className="row wrap" style={{ marginTop: 12 }}>
            <button className="btn btn-secondary" onClick={() => photoInput.current?.click()}>🖼️ {photo ? "Change" : "Choose photo"}</button>
            <button className="btn btn-secondary" onClick={() => cameraInput.current?.click()}>📷 Camera</button>
          </div>
        )}
        {editing && <div className="muted small" style={{ marginTop: 8 }}>To use a different photo, add it as a new memory.</div>}
        <input ref={photoInput} type="file" accept="image/*" hidden onChange={(e) => pickPhoto(e.target.files?.[0], false)} />
        <input ref={cameraInput} type="file" accept="image/*" capture="environment" hidden onChange={(e) => pickPhoto(e.target.files?.[0], true)} />
      </div>

      <div className="card">
        <div className="card-title">✦ 2 · The animation</div>
        {animSrc && animKind ? (
          <div className="media-frame" style={{ aspectRatio: String(animAspect) }}><Anim src={animSrc} kind={animKind} /></div>
        ) : (
          <div className="muted">Choose a GIF or video that plays on top of the photo, or let your AI create one.</div>
        )}
        <div className="stack" style={{ marginTop: 12, gap: 10 }}>
          {(photoSrc) && (
            <button className="btn btn-primary btn-block" onClick={() => setShowAI(true)}>🪄 {animSrc ? "Create a new one with AI" : "Create with AI"}</button>
          )}
          <button className="btn btn-secondary" onClick={() => animInput.current?.click()}>📁 {animSrc ? "Replace with GIF or video" : "Choose GIF or video"}</button>
          <input ref={animInput} type="file" accept="image/gif,video/*" hidden onChange={(e) => pickAnimation(e.target.files?.[0])} />
          {animSrc && (
            <>
              <div className="segmented">
                {(["fit", "fill", "stretch"] as Fit[]).map((f) => (
                  <button key={f} className={fit === f ? "on" : ""} onClick={() => setFit(f)}>{f[0].toUpperCase() + f.slice(1)}</button>
                ))}
              </div>
              <div className="muted small">{FIT_TEXT[fit]}</div>
            </>
          )}
        </div>
      </div>

      <div className="card stack">
        <div className="card-title" style={{ marginBottom: 0 }}>📖 3 · About this memory</div>
        <input className="field field-title" placeholder="Title (optional)" value={title} onChange={(e) => setTitle(e.target.value)} />
        <label className="check"><input type="checkbox" checked={hasDate} onChange={(e) => setHasDate(e.target.checked)} /> I know when it was taken</label>
        {hasDate ? (
          <input className="field" type="date" value={date} max={new Date().toISOString().slice(0, 10)} onChange={(e) => setDate(e.target.value)} />
        ) : (
          <div className="muted">📅 Date Unknown</div>
        )}
        {dateNote && <div className="muted small">{dateNote}</div>}
        <textarea className="field" rows={3} placeholder="Notes (optional)" value={notes} onChange={(e) => setNotes(e.target.value)} />
      </div>

      {showAI && photoSrc && (
        <AIModal
          photoSrc={photoSrc}
          onClose={() => setShowAI(false)}
          onUse={(blob, aspect) => {
            setAnim({ blob, kind: "video", aspect, url: URL.createObjectURL(blob) });
            setShowAI(false);
          }}
        />
      )}
    </div>
  );
}

const IDEAS = ["Laughing together", "Everyone smiles and waves", "Gentle breeze, hair moving", "Wink and smile", "Talking happily"];

function AIModal({ photoSrc, onClose, onUse }: { photoSrc: string; onClose: () => void; onUse: (blob: Blob, aspect: number) => void }) {
  const cfg = loadAI();
  const [prompt, setPrompt] = useState("");
  const [seconds, setSeconds] = useState(4);
  const [health, setHealth] = useState<AIHealth | null>(null);
  const [state, setState] = useState<"idle" | "working" | "done" | "failed">("idle");
  const [msg, setMsg] = useState("");
  const [prog, setProg] = useState(0);
  const [result, setResult] = useState<{ blob: Blob; url: string; aspect: number } | null>(null);
  const alive = useRef(true);

  useEffect(() => {
    alive.current = true;
    if (cfg) aiHealth(cfg).then(setHealth).catch((e) => setMsg(e.message));
    return () => { alive.current = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function generate() {
    if (!cfg) return;
    setState("working");
    setMsg("Sending the photo to your laptop…");
    setProg(0);
    try {
      const img = await loadImage(photoSrc);
      const blob = await canvasToJpeg(resizeToCanvas(img, 1280), 0.9);
      let job = await aiSubmit(cfg, blob, prompt, seconds);
      while (job.status === "queued" || job.status === "running") {
        if (!alive.current) return;
        setProg(job.progress);
        setMsg(job.position > 0 ? `${job.position} ahead in line · ${job.message}` : job.message);
        await new Promise((r) => setTimeout(r, 2000));
        job = await aiJob(cfg, job.id);
      }
      if (job.status !== "done") throw new Error(job.message);
      setMsg("Bringing the clip back…");
      const video = await aiVideo(cfg, job.id);
      const aspect = job.height ? job.width / job.height : 1.5;
      setResult({ blob: video, url: URL.createObjectURL(video), aspect });
      setState("done");
    } catch (e) {
      setState("failed");
      setMsg((e as Error).message);
    }
  }

  return (
    <div className="modal-bg">
      <div className="modal stack">
        <div className="topbar" style={{ marginBottom: 0 }}>
          <h2 style={{ fontSize: 20 }}>🪄 Create with AI</h2>
          <button className="btn btn-secondary" onClick={onClose}>{state === "working" ? "Close" : "Cancel"}</button>
        </div>
        {!cfg ? (
          <div className="stack">
            <div className="notice warn">Connect your laptop's AI server first.</div>
            <Link to="/settings" className="btn btn-primary">Open AI settings</Link>
          </div>
        ) : (
          <>
            {result ? (
              <div className="media-frame"><video src={result.url} autoPlay muted loop playsInline /></div>
            ) : (
              <img src={photoSrc} alt="" style={{ width: "100%", maxHeight: 260, objectFit: "contain", borderRadius: 14, opacity: state === "working" ? 0.6 : 1 }} />
            )}
            {health && (
              <div className="muted small">
                {health.ready ? "✓ Connected" : "⏳ Loading the model"} · {health.engine}
                {!health.isAI && " (no NVIDIA GPU: gentle zoom instead of AI)"}
              </div>
            )}
            {state !== "done" && (
              <>
                <input className="field" placeholder="What should happen? e.g. laughing together" value={prompt} onChange={(e) => setPrompt(e.target.value)} disabled={state === "working"} />
                <div className="chips">
                  {IDEAS.map((i) => <button key={i} className="chip" onClick={() => setPrompt(i)} disabled={state === "working"}>{i}</button>)}
                </div>
                <div className="segmented">
                  {[3, 4, 5].map((s) => <button key={s} className={seconds === s ? "on" : ""} onClick={() => setSeconds(s)} disabled={state === "working"}>{s} s</button>)}
                </div>
              </>
            )}
            {state === "working" && (
              <div className="stack" style={{ gap: 8 }}>
                <div className="progress"><div style={{ width: `${Math.round(prog * 100)}%` }} /></div>
                <div className="muted small">{msg} · keep this page open</div>
              </div>
            )}
            {state === "failed" && <div className="notice err">{msg}</div>}
            {state === "idle" && msg && <div className="notice err">{msg}</div>}
            {state === "done" && result ? (
              <div className="stack">
                <button className="btn btn-primary" onClick={() => onUse(result.blob, result.aspect)}>✓ Use this animation</button>
                <button className="btn btn-secondary" onClick={() => { setResult(null); setState("idle"); }}>↻ Try again</button>
              </div>
            ) : (
              <button className="btn btn-primary" onClick={generate} disabled={state === "working"}>
                {state === "working" ? "Working…" : "✦ Bring it to life"}
              </button>
            )}
          </>
        )}
      </div>
    </div>
  );
}
