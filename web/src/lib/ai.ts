/** Talks to the HuaiNian AI Server on the laptop through its public tunnel address. */
export interface AIConfig {
  url: string;
  token: string;
}

const KEY = "huainian.ai";

export function loadAI(): AIConfig | null {
  try {
    const v = JSON.parse(localStorage.getItem(KEY) || "null");
    return v && v.url && v.token ? v : null;
  } catch {
    return null;
  }
}

export function saveAI(c: AIConfig | null) {
  if (c) localStorage.setItem(KEY, JSON.stringify(c));
  else localStorage.removeItem(KEY);
}

export interface AIHealth {
  ready: boolean;
  engine: string;
  isAI: boolean;
  gpu: string;
  queue: number;
}

export interface AIJob {
  id: string;
  status: "queued" | "running" | "done" | "failed";
  progress: number;
  message: string;
  position: number;
  width: number;
  height: number;
}

function base(c: AIConfig) {
  return c.url.replace(/\/+$/, "");
}

function headers(c: AIConfig): Record<string, string> {
  return {
    "X-HuaiNian-Token": c.token,
    // VS Code dev tunnels show a warning page to browsers unless this is set.
    "X-Tunnel-Skip-AntiPhishing-Page": "true",
  };
}

async function call<T>(c: AIConfig, path: string, init: RequestInit = {}): Promise<T> {
  let res: Response;
  try {
    res = await fetch(base(c) + path, { ...init, headers: { ...headers(c), ...(init.headers || {}) } });
  } catch {
    throw new Error("Can't reach the AI server. Check that the laptop is on, the server is running and the port is forwarded as Public.");
  }
  if (res.status === 401) throw new Error("The AI pairing code is wrong.");
  if (!res.ok) {
    let msg = `The AI server returned error ${res.status}.`;
    try {
      msg = (await res.json()).detail || msg;
    } catch {
      /* not JSON */
    }
    throw new Error(msg);
  }
  return res.json() as Promise<T>;
}

export const aiHealth = (c: AIConfig) => call<AIHealth>(c, "/health");

export function aiSubmit(c: AIConfig, photo: Blob, prompt: string, seconds: number) {
  const form = new FormData();
  form.append("image", photo, "photo.jpg");
  form.append("prompt", prompt);
  form.append("seconds", String(seconds));
  return call<AIJob>(c, "/generate", { method: "POST", body: form });
}

export const aiJob = (c: AIConfig, id: string) => call<AIJob>(c, `/jobs/${id}`);

export async function aiVideo(c: AIConfig, id: string): Promise<Blob> {
  const res = await fetch(`${base(c)}/jobs/${id}/video`, { headers: headers(c) });
  if (!res.ok) throw new Error("The video couldn't be downloaded.");
  return new Blob([await res.arrayBuffer()], { type: "video/mp4" });
}
