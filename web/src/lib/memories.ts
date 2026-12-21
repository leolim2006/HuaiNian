import { BUCKET } from "../config";
import { publicUrl, supabase } from "./supabase";

export type Fit = "fit" | "fill" | "stretch";

export interface Memory {
  id: string;
  title: string;
  notes: string;
  capture_date: string | null; // yyyy-mm-dd, null = Date Unknown
  created_at: string;
  photo_path: string;
  thumb_path: string;
  anim_path: string;
  anim_kind: "gif" | "video";
  anim_aspect: number;
  photo_aspect: number;
  fit: Fit;
  target_path: string | null;
}

export const displayTitle = (m: Memory) => m.title.trim() || "Untitled memory";

export function dateText(m: Memory): string {
  if (!m.capture_date) return "Date Unknown";
  const [y, mo, d] = m.capture_date.split("-").map(Number);
  return new Date(y, mo - 1, d).toLocaleDateString(undefined, { day: "numeric", month: "long", year: "numeric" });
}

export const photoUrl = (m: Memory) => publicUrl(m.photo_path);
export const thumbUrl = (m: Memory) => publicUrl(m.thumb_path);
export const animUrl = (m: Memory) => publicUrl(m.anim_path);

export async function listMemories(): Promise<Memory[]> {
  const { data, error } = await supabase.from("memories").select("*").order("created_at", { ascending: false });
  if (error) throw new Error(error.message);
  return (data ?? []) as Memory[];
}

export async function getMemory(id: string): Promise<Memory | null> {
  const { data, error } = await supabase.from("memories").select("*").eq("id", id).maybeSingle();
  if (error) throw new Error(error.message);
  return data as Memory | null;
}

const short = () => Math.random().toString(36).slice(2, 10);

async function upload(path: string, blob: Blob, contentType: string) {
  const { error } = await supabase.storage.from(BUCKET).upload(path, blob, { contentType, upsert: true, cacheControl: "31536000" });
  if (error) throw new Error(`Upload failed: ${error.message}`);
}

export interface NewAnimation {
  blob: Blob;
  kind: "gif" | "video";
  aspect: number;
}

export interface NewMemory {
  photo: Blob;
  thumb: Blob;
  photoAspect: number;
  target: Uint8Array;
  animation: NewAnimation;
  title: string;
  notes: string;
  captureDate: string | null;
  fit: Fit;
}

function animPath(id: string, a: NewAnimation) {
  const ext = a.kind === "gif" ? "gif" : a.blob.type.includes("quicktime") ? "mov" : "mp4";
  return `${id}/anim-${short()}.${ext}`;
}

export async function createMemory(n: NewMemory, onStep?: (text: string) => void): Promise<string> {
  const id = crypto.randomUUID();
  onStep?.("Uploading the photo…");
  await upload(`${id}/photo.jpg`, n.photo, "image/jpeg");
  await upload(`${id}/thumb.jpg`, n.thumb, "image/jpeg");
  onStep?.("Uploading the animation…");
  const anim = animPath(id, n.animation);
  await upload(anim, n.animation.blob, n.animation.blob.type || (n.animation.kind === "gif" ? "image/gif" : "video/mp4"));
  const target = `${id}/target-${short()}.mind`;
  await upload(target, new Blob([n.target as unknown as BlobPart]), "application/octet-stream");
  onStep?.("Saving…");
  const { error } = await supabase.from("memories").insert({
    id,
    title: n.title,
    notes: n.notes,
    capture_date: n.captureDate,
    photo_path: `${id}/photo.jpg`,
    thumb_path: `${id}/thumb.jpg`,
    anim_path: anim,
    anim_kind: n.animation.kind,
    anim_aspect: n.animation.aspect,
    photo_aspect: n.photoAspect,
    fit: n.fit,
    target_path: target,
  });
  if (error) {
    await supabase.storage.from(BUCKET).remove([`${id}/photo.jpg`, `${id}/thumb.jpg`, anim, target]);
    throw new Error(error.message);
  }
  return id;
}

export async function updateMemory(
  m: Memory,
  fields: { title: string; notes: string; captureDate: string | null; fit: Fit },
  animation?: NewAnimation,
) {
  const update: Record<string, unknown> = {
    title: fields.title,
    notes: fields.notes,
    capture_date: fields.captureDate,
    fit: fields.fit,
  };
  let oldAnim: string | null = null;
  if (animation) {
    const path = animPath(m.id, animation);
    await upload(path, animation.blob, animation.blob.type || (animation.kind === "gif" ? "image/gif" : "video/mp4"));
    update.anim_path = path;
    update.anim_kind = animation.kind;
    update.anim_aspect = animation.aspect;
    oldAnim = m.anim_path;
  }
  const { error } = await supabase.from("memories").update(update).eq("id", m.id);
  if (error) throw new Error(error.message);
  if (oldAnim) await supabase.storage.from(BUCKET).remove([oldAnim]);
}

export async function deleteMemory(m: Memory) {
  const { error } = await supabase.from("memories").delete().eq("id", m.id);
  if (error) throw new Error(error.message);
  const files = [m.photo_path, m.thumb_path, m.anim_path, m.target_path].filter(Boolean) as string[];
  await supabase.storage.from(BUCKET).remove(files);
}
