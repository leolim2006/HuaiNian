/** Plays a memory's animation: GIFs animate natively in <img>, videos loop silently. */
export default function Anim({ src, kind, className }: { src: string; kind: "gif" | "video"; className?: string }) {
  if (kind === "gif") return <img src={src} className={className} alt="" />;
  return <video src={src} className={className} autoPlay muted loop playsInline />;
}
