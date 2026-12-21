import { useEffect, useState } from "react";
import { Link, useNavigate, useParams } from "react-router-dom";
import Anim from "../components/Anim";
import { animUrl, dateText, deleteMemory, displayTitle, getMemory, photoUrl, type Memory } from "../lib/memories";
import { useOwner } from "../lib/owner";

export default function Detail() {
  const { id } = useParams();
  const nav = useNavigate();
  const { isOwner } = useOwner();
  const [m, setM] = useState<Memory | null | undefined>(undefined);
  const [error, setError] = useState<string | null>(null);
  const [full, setFull] = useState(false);
  const [deleting, setDeleting] = useState(false);

  useEffect(() => {
    getMemory(id!).then(setM).catch((e) => setError(e.message));
  }, [id]);

  async function remove() {
    if (!m || !confirm("Delete this memory? The photo and its animation will be removed. This can't be undone.")) return;
    setDeleting(true);
    try {
      await deleteMemory(m);
      nav("/memories", { replace: true });
    } catch (e) {
      setError((e as Error).message);
      setDeleting(false);
    }
  }

  if (error) return <div className="page"><div className="notice err">{error}</div></div>;
  if (m === undefined) return <div className="page center"><div className="spinner dark" /></div>;
  if (m === null) return <div className="page"><div className="notice warn">This memory no longer exists.</div></div>;

  return (
    <div className="page stack" style={{ gap: 24 }}>
      <div className="topbar" style={{ marginBottom: 0 }}>
        <button className="icon-btn" onClick={() => nav(-1)} aria-label="Back">‹</button>
        {isOwner && <Link className="btn btn-secondary" to={`/edit/${m.id}`}>Edit</Link>}
      </div>

      <button className="print" onClick={() => setFull(true)} aria-label="View photo full screen">
        <img src={photoUrl(m)} alt="" />
        <div className="cap">{displayTitle(m)}</div>
      </button>

      <div style={{ textAlign: "center" }}>
        <h1 style={{ fontSize: 30 }}>{displayTitle(m)}</h1>
        <div className="muted">📅 {dateText(m)}</div>
      </div>

      <Link to={`/scan?focus=${m.id}`} className="btn btn-primary btn-block">⌖ Scan this memory</Link>

      <div>
        <div className="card-title">✦ Comes alive as</div>
        <div className="media-frame"><Anim src={animUrl(m)} kind={m.anim_kind} /></div>
      </div>

      {m.notes.trim() && <div className="card serif" style={{ fontSize: 17, whiteSpace: "pre-wrap" }}>{m.notes}</div>}

      <div className="muted small" style={{ textAlign: "center" }}>
        Added {new Date(m.created_at).toLocaleDateString(undefined, { day: "numeric", month: "short", year: "numeric" })}
        {" · "}
        <a href={photoUrl(m)} target="_blank" rel="noreferrer" style={{ textDecoration: "underline" }}>Open photo for printing</a>
      </div>

      {isOwner && (
        <button className="btn btn-secondary btn-danger btn-block" onClick={remove} disabled={deleting}>
          {deleting ? "Deleting…" : "Delete memory"}
        </button>
      )}

      {full && (
        <div className="modal-bg" style={{ alignItems: "center", background: "#000" }} onClick={() => setFull(false)}>
          <img src={photoUrl(m)} alt="" style={{ maxWidth: "100%", maxHeight: "100%", touchAction: "pinch-zoom" }} />
        </div>
      )}
    </div>
  );
}
