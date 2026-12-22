// Decides what a [bracketed] or (address) link points at: a note, a heading or equation in one, a website or a file.
import { withoutDots } from "./highlight.js";
import { labelKey } from "./equations.js";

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
function findNote(target, folder, index) {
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

/**
 * [[Note|words]], as Obsidian writes a link with words of its own: {target, from}, with where the words start. null if it
 * has none, or if a note is really called that. In a table the | is written \|. Mirrored by NoteIndex.labelled in Links.swift.
 */
export function splitLabel(text, folder, index) {
  const bar = text.indexOf("|");
  if (bar < 1 || !text.slice(bar + 1).trim() || findNote(text, folder, index)) return null;
  return { target: text.slice(0, bar).replace(/\\$/, ""), from: bar + 1 };
}

// MARK: headings

/** What two spellings of a heading have in common: capitals, spacing and formatting symbols don't matter. */
export const headingKey = (text) => fold(withoutDots(text).replace(/[*_=~`$[\]\\]/g, "").replace(/\s+/g, " ").trim());
/** A heading as it is written in a link, which can't have brackets or show formatting. */
export const headingText = (text) => withoutDots(text).replace(/\[([^\]\n]*)\]\([^)\n]*\)/g, "$1").replace(/\*\*|__|==|~~|[`[\]]/g, "").replace(/\*(\S[^*]*)\*/g, "$1").replace(/\s+/g, " ").trim();

/** A note's headings in order, as {text, from, depth}. Lines in code blocks aren't headings. Mirrored by NoteScan in NoteLinks.swift. */
export function headingsOf(note) {
  const out = [];
  let fence = null, from = 0;
  for (const line of note.split("\n")) {
    const mark = /^\s*(`{3,}(?!.*`)|~{3,})/.exec(line)?.[1];
    if (fence) { if (mark?.startsWith(fence) && line.trim() == mark) fence = null; }
    else if (mark) fence = mark;
    else {
      const [, signs, rest] = /^(#{1,6})[ \t]+(.*)$/.exec(line) || [], text = rest?.replace(/(^|\s+)#+\s*$/, "").trim();
      if (text) out.push({ text, from, depth: signs.length });
    }
    from += line.length + 1;
  }
  return out;
}

/** An address with %20 and the like as the characters they stand for. */
export function decode(text) {
  try { return decodeURIComponent(text); } catch { return text; } // a stray % is part of the name
}

/**
 * Looks for a note, or for Note#Heading: {target, heading?}. Names may have a # too, so the longest name that is a
 * note's wins. A space beside the # means it isn't one of these: [Alpha #tag].
 */
export function findPlace(text, folder, index) {
  const whole = findNote(text, folder, index);
  if (whole) return { target: whole };
  for (let at = text.lastIndexOf("#"); at > 0; at = text.lastIndexOf("#", at - 1)) {
    const heading = text.slice(at + 1);
    if (!/^\S/.test(heading) || /\s/.test(text[at - 1])) continue;
    const target = findNote(text.slice(0, at), folder, index);
    if (target) return { target, heading };
  }
  return null;
}

/**
 * → {kind: "web"|"note"|"file", target}, with `heading` for one in a note; {kind: "heading", heading} for one in this
 * note; {kind: "equation", row} for one of its equations; or null when the text isn't a link to anything. `own` gives the
 * keys of this note's headings, and `equations` its equations.
 */
export function resolveLink(text, folder, index, own = null, equations = null) {
  const t = text.trim();
  if (WEB.test(t)) return { kind: "web", target: t };
  const decoded = decode(t);
  if (t[0] == "#") {
    const heading = [t, decoded].map((s) => s.slice(1)).find((s) => own?.().has(headingKey(s)));
    if (heading) return { kind: "heading", heading };
    const row = equations && [t, decoded].map((s) => equations().labels.get(labelKey(s.slice(1)))).find(Boolean);
    if (row) return { kind: "equation", row };
  }
  const place = findPlace(t, folder, index) || findPlace(decoded, folder, index);
  if (place) return { kind: "note", ...place };
  if (BARE_WEB.test(t)) return { kind: "web", target: "https://" + t };
  if (/^(~\/|\/(Users|Volumes|Applications|tmp|opt)\/)./.test(t)) return { kind: "file", target: t };
  return null;
}
