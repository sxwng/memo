// Decides what a [bracketed] or (address) link points at.

const WEB = /^(?:https?:\/\/|mailto:)\S+$/i;
const BARE_WEB = /^(?:www\.|[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|org|net|edu|gov|io|dev|app|ai|co|uk|ca|de|fr|jp|cn|info|me|us|eu)(?=[/?#:]|$))\S*$/i;

const clean = (path) => {
  const out = [];
  for (const part of path.split("/")) {
    if (!part || part == ".") continue;
    if (part == "..") { if (!out.length) return null; out.pop(); } else out.push(part);
  }
  return out.join("/");
};
const fold = (s) => s.normalize("NFC").toLowerCase();

/** `notes` are paths like "Classes/Math/Week 1" (no .md); the index finds one by path or by name. */
export function makeIndex(notes) {
  const byPath = new Map(), byName = new Map();
  for (const note of notes) {
    byPath.set(fold(note), note);
    const name = fold(note.split("/").pop());
    if (!byName.has(name)) byName.set(name, []);
    byName.get(name).push(note);
  }
  return { notes, byPath, byName };
}

/** Looks for a note: next to the current one first, then from the top of Memos, then by a unique path ending. */
export function findNote(target, folder, index) {
  let t = target.trim().replace(/\.md$/i, "").replace(/^\/?Memos\//, "");
  if (!t) return null;
  const fromTop = t.startsWith("/");
  for (const base of fromTop ? [""] : [folder ? folder + "/" : "", ""]) {
    const path = clean(base + t);
    const hit = path && index.byPath.get(fold(path));
    if (hit) return hit;
  }
  const path = clean(t);
  if (!path) return null;
  const tail = fold(path);
  const named = index.byName.get(tail.split("/").pop()) || [];
  const hits = named.filter((n) => fold(n) == tail || fold(n).endsWith("/" + tail));
  return hits.length == 1 ? hits[0] : null;
}

/** → {kind: "web"|"note"|"file", target} or null when the text isn't a link to anything. */
export function resolveLink(text, folder, index) {
  const t = text.trim();
  if (WEB.test(t)) return { kind: "web", target: t };
  let decoded = t;
  try { decoded = decodeURI(t); } catch { /* a stray % is part of the name */ }
  const note = findNote(t, folder, index) || findNote(decoded, folder, index);
  if (note) return { kind: "note", target: note };
  if (BARE_WEB.test(t)) return { kind: "web", target: "https://" + t };
  if (/^(~\/|\/(Users|Volumes|Applications|tmp|opt)\/)./.test(t)) return { kind: "file", target: t };
  return null;
}
