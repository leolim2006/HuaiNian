import { Link } from "react-router-dom";
import { dateText, displayTitle, thumbUrl } from "../lib/memories";
import { useMemories } from "../lib/useMemories";
import { useOwner } from "../lib/owner";

function greeting() {
  const h = new Date().getHours();
  return h >= 5 && h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening";
}

export default function Home() {
  const { memories, error } = useMemories();
  const { isOwner } = useOwner();
  const count = memories?.length ?? 0;

  return (
    <div className="page stack" style={{ gap: 26 }}>
      <div className="topbar" style={{ marginBottom: 0 }}>
        <Link to="/settings" className="icon-btn" aria-label="Settings">⚙︎</Link>
        {isOwner && <Link to="/add" className="icon-btn plus" aria-label="Add memory">＋</Link>}
      </div>
      <div>
        <div className="eyebrow">{greeting()}</div>
        <div className="row" style={{ alignItems: "baseline", gap: 10 }}>
          <h1 style={{ fontSize: 40 }}>HuaiNian</h1>
          <span className="serif" style={{ fontSize: 24, color: "var(--accent)" }}>怀念</span>
        </div>
        <div className="muted">
          {count === 0 ? "Every photograph keeps a moment." : `${count} ${count === 1 ? "memory" : "memories"} waiting to come alive.`}
        </div>
      </div>

      <Link to="/scan" className="hero">
        <div className="prints">
          <div style={{ background: "rgba(255,255,255,.18)", transform: "rotate(-12deg)", left: -10, top: 6 }} />
          <div style={{ background: "rgba(255,255,255,.28)", transform: "rotate(8deg)" }} />
          <div style={{ fontSize: 30, position: "absolute", right: 8, top: 18 }}>✦</div>
        </div>
        <div className="bottom">
          <div style={{ fontSize: 28 }}>⌖</div>
          <h2>Scan a photo</h2>
          <div style={{ opacity: 0.85, fontSize: 15 }}>Point your camera at a printed memory and watch it move again.</div>
        </div>
      </Link>

      {error && <div className="notice err">{error}</div>}
      {memories && memories.length > 0 && (
        <div>
          <h2 style={{ fontSize: 22 }}>Recently added</h2>
          <div className="hscroll">
            {memories.slice(0, 10).map((m) => (
              <Link key={m.id} to={`/m/${m.id}`} className="polaroid">
                <img src={thumbUrl(m)} alt="" loading="lazy" />
                <div className="t">{displayTitle(m)}</div>
                <div className="d">{dateText(m)}</div>
              </Link>
            ))}
          </div>
        </div>
      )}
      {memories && memories.length === 0 && (
        <div className="card stack" style={{ alignItems: "center", textAlign: "center" }}>
          <div style={{ fontSize: 36 }}>🖼️</div>
          <h2 style={{ fontSize: 22 }}>The album is empty</h2>
          <div className="muted">
            {isOwner ? "Add a photo, attach a GIF or video, then scan the print." : "Memories will appear here once they're added."}
          </div>
          {isOwner && <Link to="/add" className="btn btn-primary btn-block">＋ Add a memory</Link>}
        </div>
      )}
      {memories === null && !error && <div className="center"><div className="spinner dark" /></div>}
    </div>
  );
}
