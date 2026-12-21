import { useMemo, useState } from "react";
import { Link } from "react-router-dom";
import { dateText, displayTitle, thumbUrl, type Memory } from "../lib/memories";
import { useMemories } from "../lib/useMemories";
import { useOwner } from "../lib/owner";

export default function Gallery() {
  const { memories, error } = useMemories();
  const { isOwner } = useOwner();
  const [search, setSearch] = useState("");
  const [year, setYear] = useState("all");

  const years = useMemo(() => {
    const set = new Set((memories ?? []).filter((m) => m.capture_date).map((m) => m.capture_date!.slice(0, 4)));
    return [...set].sort().reverse();
  }, [memories]);

  const sections = useMemo(() => {
    const list = (memories ?? []).filter((m) => {
      const s = !search || displayTitle(m).toLowerCase().includes(search.toLowerCase());
      const y = year === "all" || (year === "unknown" ? !m.capture_date : m.capture_date?.startsWith(year));
      return s && y;
    });
    const dated = list.filter((m) => m.capture_date).sort((a, b) => b.capture_date!.localeCompare(a.capture_date!));
    const out: { key: string; title: string; items: Memory[] }[] = [];
    for (const m of dated) {
      const key = m.capture_date!.slice(0, 7);
      if (out.at(-1)?.key !== key) {
        const [y, mo] = key.split("-").map(Number);
        out.push({ key, title: new Date(y, mo - 1, 1).toLocaleDateString(undefined, { month: "long", year: "numeric" }), items: [] });
      }
      out.at(-1)!.items.push(m);
    }
    const unknown = list.filter((m) => !m.capture_date);
    if (unknown.length) out.push({ key: "unknown", title: "Date Unknown", items: unknown });
    return out;
  }, [memories, search, year]);

  return (
    <div className="page">
      <div className="topbar">
        <h1 style={{ fontSize: 32 }}>Memories</h1>
        {isOwner && <Link to="/add" className="icon-btn plus" aria-label="Add memory">＋</Link>}
      </div>
      <div className="row" style={{ marginBottom: 10 }}>
        <input className="field grow" placeholder="Search by title" value={search} onChange={(e) => setSearch(e.target.value)} />
        <select className="field" style={{ width: 130 }} value={year} onChange={(e) => setYear(e.target.value)} aria-label="Filter by date">
          <option value="all">All dates</option>
          {years.map((y) => <option key={y} value={y}>{y}</option>)}
          <option value="unknown">Date Unknown</option>
        </select>
      </div>
      {error && <div className="notice err">{error}</div>}
      {memories === null && !error && <div className="center" style={{ padding: 40 }}><div className="spinner dark" /></div>}
      {memories && sections.length === 0 && (
        <div className="muted" style={{ textAlign: "center", padding: 40 }}>{memories.length ? "No memories match." : "No memories yet."}</div>
      )}
      {sections.map((s) => (
        <section key={s.key}>
          <div className="section-head">
            <h2 style={{ fontSize: 20 }}>{s.title}</h2>
            <span className="muted small">{s.items.length}</span>
          </div>
          <div className="grid">
            {s.items.map((m) => (
              <Link key={m.id} to={`/m/${m.id}`} className="mcard">
                <div className="thumb">
                  <img src={thumbUrl(m)} alt="" loading="lazy" />
                  <span className="badge">✦</span>
                </div>
                <div className="t">{displayTitle(m)}</div>
                <div className="d">{dateText(m)}</div>
              </Link>
            ))}
          </div>
        </section>
      ))}
    </div>
  );
}
