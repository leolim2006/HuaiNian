import { useEffect, useState } from "react";
import { useNavigate } from "react-router-dom";
import { aiHealth, loadAI, saveAI, type AIHealth } from "../lib/ai";
import { OWNER_EMAIL } from "../config";
import { useOwner } from "../lib/owner";
import { supabase } from "../lib/supabase";

export default function Settings() {
  const nav = useNavigate();
  const { email, isOwner } = useOwner();
  const [loginEmail, setLoginEmail] = useState(OWNER_EMAIL);
  const [password, setPassword] = useState("");
  const [mode, setMode] = useState<"signin" | "signup">("signin");
  const [authMsg, setAuthMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [authBusy, setAuthBusy] = useState(false);

  const saved = loadAI();
  const [aiUrl, setAiUrl] = useState(saved?.url ?? "");
  const [aiToken, setAiToken] = useState(saved?.token ?? "");
  const [health, setHealth] = useState<AIHealth | null>(null);
  const [aiMsg, setAiMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const standalone = typeof window !== "undefined" && (window.matchMedia("(display-mode: standalone)").matches || (navigator as { standalone?: boolean }).standalone);

  useEffect(() => {
    if (saved) aiHealth(saved).then(setHealth).catch(() => undefined);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  async function submitAuth() {
    setAuthBusy(true);
    setAuthMsg(null);
    const creds = { email: loginEmail.trim(), password };
    if (mode === "signup") {
      const { data, error } = await supabase.auth.signUp({
        ...creds,
        options: { emailRedirectTo: window.location.origin + "/" },
      });
      if (error) setAuthMsg({ ok: false, text: error.message });
      else if (!data.session) {
        setAuthMsg({ ok: true, text: "Account created. Open the confirmation email, tap the link, then come back here and sign in." });
        setMode("signin");
      }
    } else {
      const { error } = await supabase.auth.signInWithPassword(creds);
      if (error) {
        setAuthMsg({
          ok: false,
          text: /confirm/i.test(error.message)
            ? "Confirm your email first: tap the link in the email from Supabase, then sign in again."
            : error.message,
        });
      } else {
        setAuthMsg({ ok: true, text: "Signed in." });
        setPassword("");
      }
    }
    setAuthBusy(false);
  }

  async function testAI() {
    const cfg = { url: aiUrl.trim(), token: aiToken.trim() };
    if (!cfg.url || !cfg.token) { setAiMsg({ ok: false, text: "Enter both the address and the pairing code." }); return; }
    if (!/^https:\/\//.test(cfg.url)) { setAiMsg({ ok: false, text: "Use the https:// address from the forwarded port." }); return; }
    setAiMsg(null);
    try {
      const h = await aiHealth(cfg);
      saveAI(cfg);
      setHealth(h);
      setAiMsg({ ok: true, text: `Connected · ${h.engine}` });
    } catch (e) {
      setHealth(null);
      setAiMsg({ ok: false, text: (e as Error).message });
    }
  }

  return (
    <div className="page stack" style={{ gap: 18 }}>
      <div className="topbar" style={{ marginBottom: 0 }}>
        <button className="icon-btn" onClick={() => nav(-1)} aria-label="Back">‹</button>
        <h1 style={{ fontSize: 26 }}>Settings</h1>
        <span style={{ width: 40 }} />
      </div>

      {!standalone && (
        <div className="card stack">
          <div className="card-title" style={{ marginBottom: 0 }}>📲 Add to Home Screen</div>
          <div className="small">
            <b>iPhone (Safari):</b> tap the Share button, then <b>Add to Home Screen</b>.<br />
            <b>Android (Chrome):</b> tap ⋮, then <b>Add to Home screen</b> or <b>Install app</b>.
          </div>
        </div>
      )}

      <div className="card stack">
        <div className="card-title" style={{ marginBottom: 0 }}>🔑 Album owner</div>
        {email ? (
          <>
            <div>Signed in as <b>{email}</b> {isOwner ? "· you can add and edit memories" : "· view only"}</div>
            <button className="btn btn-secondary" onClick={() => supabase.auth.signOut()}>Sign out</button>
          </>
        ) : (
          <>
            <div className="muted small">Anyone with the link can view and scan memories. Only the owner can add, edit or delete them.</div>
            <div className="segmented">
              <button className={mode === "signin" ? "on" : ""} onClick={() => setMode("signin")}>Sign in</button>
              <button className={mode === "signup" ? "on" : ""} onClick={() => setMode("signup")}>First time: create account</button>
            </div>
            <input className="field" type="email" autoComplete="email" value={loginEmail} onChange={(e) => setLoginEmail(e.target.value)} />
            <input
              className="field"
              type="password"
              autoComplete={mode === "signup" ? "new-password" : "current-password"}
              placeholder={mode === "signup" ? "Choose a password (8+ characters)" : "Password"}
              value={password}
              onChange={(e) => setPassword(e.target.value)}
            />
            <button className="btn btn-primary" onClick={submitAuth} disabled={authBusy || password.length < 6 || !loginEmail.includes("@")}>
              {mode === "signup" ? "Create owner account" : "Sign in"}
            </button>
          </>
        )}
        {authMsg && <div className={`notice ${authMsg.ok ? "ok" : "err"}`}>{authMsg.text}</div>}
      </div>

      <div className="card stack">
        <div className="card-title" style={{ marginBottom: 0 }}>🪄 Your AI (laptop)</div>
        <div className="muted small">
          The AI runs on your laptop. Start the HuaiNian AI tray app, forward port 8765 in VS Code (Ports tab → Port Visibility → Public), then paste that https address here with the pairing code from “Pair a phone…”.
        </div>
        <input className="field" placeholder="https://xxxx-8765.asse.devtunnels.ms" value={aiUrl} onChange={(e) => setAiUrl(e.target.value)} autoCapitalize="off" autoCorrect="off" />
        <input className="field" placeholder="Pairing code" value={aiToken} onChange={(e) => setAiToken(e.target.value)} autoCapitalize="off" autoCorrect="off" />
        <div className="row">
          <button className="btn btn-primary grow" onClick={testAI}>Connect</button>
          {saved && <button className="btn btn-secondary" onClick={() => { saveAI(null); setHealth(null); setAiUrl(""); setAiToken(""); }}>Forget</button>}
        </div>
        {health && !aiMsg && <div className="notice ok">Connected · {health.engine}</div>}
        {aiMsg && <div className={`notice ${aiMsg.ok ? "ok" : "err"}`}>{aiMsg.text}</div>}
      </div>

      <div className="muted small" style={{ textAlign: "center" }}>HuaiNian 怀念 · every photograph keeps a moment</div>
    </div>
  );
}
