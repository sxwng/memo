// What changed between two versions of a note, shown in the formatted note itself.
import { renderPieces } from "./render.js";
import { parseTable } from "./syntax.js";

const CELLS = 4_000_000; // more pairs than this between two fixed points aren't compared one by one

/** The shortest way from a to b, as [[kind, i, j], …] in order: "=" for a[i] and b[j], "-" for a[i], "+" for b[j]. */
export function diff(a, b) {
  const out = [];
  between(a, b, 0, a.length, 0, b.length, out);
  return out;
}
function between(a, b, a0, a1, b0, b1, out) {
  while (a0 < a1 && b0 < b1 && a[a0] === b[b0]) out.push(["=", a0++, b0++]);
  let tail = 0;
  while (a1 > a0 && b1 > b0 && a[a1 - 1] === b[b1 - 1]) { a1--; b1--; tail++; }
  const n = a1 - a0, m = b1 - b0;
  if (n && m && n * m > CELLS) {
    // Too much to compare outright: what appears once in each, in the same order, splits it into smaller parts.
    let i = a0, j = b0;
    const fixed = anchors(a, b, a0, a1, b0, b1);
    for (const [x, y] of fixed) { between(a, b, i, x, j, y, out); out.push(["=", x, y]); i = x + 1; j = y + 1; }
    if (fixed.length) between(a, b, i, a1, j, b1, out);
    else { while (i < a1) out.push(["-", i++, j]); while (j < b1) out.push(["+", i, j++]); }
  } else if (n && m) {
    // Longest common subsequence, from the end, so that it can be read off from the start.
    const w = m + 1, best = new Uint32Array((n + 1) * w);
    for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--)
      best[i * w + j] = a[a0 + i] === b[b0 + j] ? best[(i + 1) * w + j + 1] + 1 : Math.max(best[(i + 1) * w + j], best[i * w + j + 1]);
    let i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[a0 + i] === b[b0 + j]) out.push(["=", a0 + i++, b0 + j++]);
      else if (i < n && (j == m || best[(i + 1) * w + j] >= best[i * w + j + 1])) out.push(["-", a0 + i++, b0 + j]);
      else out.push(["+", a0 + i, b0 + j++]);
    }
  } else {
    for (let i = a0; i < a1; i++) out.push(["-", i, b0]);
    for (let j = b0; j < b1; j++) out.push(["+", a1, j]);
  }
  for (let k = 0; k < tail; k++) out.push(["=", a1 + k, b1 + k]);
}
function anchors(a, b, a0, a1, b0, b1) {
  const seen = new Map();
  for (let i = a0; i < a1; i++) { const s = seen.get(a[i]) || { n: 0, m: 0 }; s.n++; s.i = i; seen.set(a[i], s); }
  for (let j = b0; j < b1; j++) { const s = seen.get(b[j]); if (s) { s.m++; s.j = j; } }
  const pairs = [...seen.values()].filter((s) => s.n == 1 && s.m == 1); // in a's order
  // The longest run of them that is in b's order too.
  const ends = [];
  for (const p of pairs) {
    let lo = 0, hi = ends.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (ends[mid].j < p.j) lo = mid + 1; else hi = mid; }
    p.before = ends[lo - 1];
    ends[lo] = p;
  }
  const out = [];
  for (let p = ends[ends.length - 1]; p; p = p.before) out.push([p.i, p.j]);
  return out.reverse();
}

const PARTS = /<[^>]*>|&[#\w]+;|[\p{L}\p{M}\p{N}_]+|\s+|[^]/gu;
/** Splits rendered HTML into tags, which are only carried along, and words. An equation or picture counts as one word. */
function words(html) {
  const out = [];
  for (let at = 0; at < html.length;) {
    if (html.startsWith('<span class="katex', at)) {
      const tags = /<(\/?)span\b[^>]*>/g;
      tags.lastIndex = at;
      let depth = 0, m;
      while ((m = tags.exec(html)) && (depth += m[1] ? -1 : 1)); // to the tag that closes the first
      const end = m ? tags.lastIndex : html.length;
      out.push({ text: html.slice(at, end), tag: false });
      at = end;
      continue;
    }
    PARTS.lastIndex = at;
    const part = PARTS.exec(html)[0];
    out.push({ text: part, tag: part.length > 1 && part[0] == "<" && !part.startsWith("<img") });
    at += part.length;
  }
  return out;
}

/** The new HTML of a line, with what it lost and gained marked. */
export function compareInline(before, after) {
  const old = words(before).filter((w) => !w.tag).map((w) => w.text), now = words(after);
  const steps = diff(old, now.filter((w) => !w.tag).map((w) => w.text));
  // A space that stayed between two changed words is part of the change: "one two" reads better than word by word.
  const kinds = steps.map(([kind]) => kind);
  for (let k = 0; k < steps.length;) {
    if (kinds[k] != "=") { k++; continue; }
    let end = k, blank = true;
    while (end < steps.length && kinds[end] == "=") { blank &&= /^\s+$/.test(old[steps[end][1]]); end++; }
    if (blank && k > 0 && end < steps.length) for (let i = k; i < end; i++) kinds[i] = "~";
    k = end;
  }
  const cut = new Map(), added = new Set(); // removed words by the new word they come before
  for (let k = 0; k < steps.length;) {
    const start = steps[k][2];
    let removed = "", end = k;
    for (; end < steps.length && kinds[end] != "="; end++) {
      if (steps[end][0] != "+") removed += old[steps[end][1]];
      if (steps[end][0] != "-") added.add(steps[end][2]);
    }
    if (removed) cut.set(start, removed);
    k = Math.max(end, k + 1);
  }
  let out = "", open = false, index = 0;
  const gone = () => { if (cut.has(index)) out += `<del>${cut.get(index)}</del>`; };
  gone();
  for (const word of now) {
    if (word.tag) { if (open) { out += "</ins>"; open = false; } out += word.text; continue; }
    if (added.has(index) != open) { out += open ? "</ins>" : "<ins>"; open = !open; }
    out += word.text;
    index++;
    if (cut.has(index)) { if (open) { out += "</ins>"; open = false; } gone(); }
  }
  return out + (open ? "</ins>" : "");
}

function compareCode(before, after) {
  const a = before.split("\n"), b = after.split("\n");
  return diff(a, b).map(([kind, i, j]) => `<span class="v-code${kind == "+" ? " add" : kind == "-" ? " cut" : ""}">${(kind == "-" ? a[i] : b[j]) || "&#8203;"}</span>`).join("");
}

/** Tables of the same size are compared cell by cell. */
function compareTable(before, after) {
  const cells = /(<t[hd][^>]*>)(.*?)(<\/t[hd]>)/gs, old = [...before.html.matchAll(cells)];
  let k = 0;
  return after.html.replace(cells, (_, open, body, close) => open + compareInline(old[k++][2], body) + close);
}
const size = (piece) => { const { rows, columns } = parseTable(piece.source); return rows.length + "×" + columns; };

/** How much two lines have in common, from 0 to 1. */
function alike(a, b) {
  const split = (s) => s.toLowerCase().match(/[\p{L}\p{M}\p{N}]+|[^\s]/gu) || [];
  const x = split(a), y = split(b), count = new Map();
  for (const w of x) count.set(w, (count.get(w) || 0) + 1);
  let same = 0;
  for (const w of y) if (count.get(w)) { same++; count.set(w, count.get(w) - 1); }
  return x.length + y.length ? 2 * same / (x.length + y.length) : 1;
}

const mark = (cls, html) => `<div class="${cls}">${html}</div>`;
const blank = (piece) => piece.kind == "Line" && !piece.source.trim();

/** One piece that became another, or null if they are better shown as one removed and one added. */
function changed(before, after) {
  if (before.kind != after.kind) return null;
  if (before.kind == "Table") return size(before) == size(after) ? mark("v-changed", compareTable(before, after)) : null;
  if (before.kind == "FencedCode") return before.open == after.open && alike(before.source, after.source) > 0.3 ? mark("v-changed", after.open + compareCode(before.body, after.body) + after.close) : null;
  if (before.kind != "Line" || blank(before) || blank(after) || alike(before.source, after.source) < 0.45) return null;
  return mark("v-changed", after.open + compareInline(before.body, after.body) + after.close);
}

/** `text` as HTML. With `other`, what only `text` has is marked as added and what only `other` has as removed. */
export function compareNotes(text, other, context, figures) {
  const now = renderPieces(text, context, undefined, figures);
  if (other == null) return { html: now.map((p) => p.html).join(""), changes: 0 };
  const old = renderPieces(other, context, undefined, figures);
  const key = (p) => p.kind + " " + p.source;
  const steps = diff(old.map(key), now.map(key));
  let html = "", changes = 0;
  for (let k = 0; k < steps.length;) {
    if (steps[k][0] == "=") { html += now[steps[k++][2]].html; continue; }
    const removed = [], added = [];
    for (; k < steps.length && steps[k][0] != "="; k++) { if (steps[k][0] == "-") removed.push(old[steps[k][1]]); else added.push(now[steps[k][2]]); }
    // Lines that were edited, in order; what is between two of them shows as first removed, then added.
    const edited = [];
    let next = 0;
    added.forEach((piece, j) => {
      for (let i = next; i < removed.length && i < next + 50; i++) {
        const shown = changed(removed[i], piece);
        if (shown) { edited.push([i, j, shown]); next = i + 1; return; }
      }
    });
    let i = 0, j = 0;
    for (const [ri, aj, shown] of [...edited, [removed.length, added.length, ""]]) {
      // Empty lines that came or went are only space.
      for (; i < ri; i++) if (!blank(removed[i])) { html += mark("v-removed", removed[i].html); changes++; }
      for (; j < aj; j++) if (blank(added[j])) html += added[j].html; else { html += mark("v-added", added[j].html); changes++; }
      if (shown) { html += shown; changes++; }
      i = ri + 1; j = aj + 1;
    }
  }
  return { html, changes };
}
