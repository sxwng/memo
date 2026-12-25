// Definitions, as in "Eigenvalue, $\lambda$:: a number …" or "One-to-one|Injective:: …", and where the terms they define are used.
// Everything here works on text; preview.js marks the uses in the editor and card.js shows the definition.
import katex from "katex";
import { parseLine } from "./syntax.js";
import { renderMath } from "./math.js";
import { withoutDots } from "./highlight.js";

// MARK: reading definitions

const COVER = "\uFFFC";
const cover = (s) => COVER.repeat(s.length);
const CODE = /`+[^`]*`+/g, MATH = /\$\$?(?!\s)(?:\\[^]|[^$\\])*?(?:\\[^]|[^\s$\\])\$\$?(?!\d)/g;
const FENCE = /^\s*(`{3,}(?!.*`)|~{3,})/;
const MAX_NAMES = 10, MAX_LENGTH = 80, MAX_WORDS = 8;

/**
 * The parts of a line that defines something, or null: where its names start and end, and where the meaning starts.
 * The :: needs a space or the end of the line after it, so std::vector is only text. Mirrored loosely by NoteScan in
 * NoteLinks.swift, which finds the lines that may be definitions. `terms` holds the names of each term: more than one term
 * when a | separates words that share the meaning.
 */
export function splitDefinition(line) {
  if (!line.includes("::") || /^\s*\|/.test(line)) return null;
  const info = parseLine(line);
  if (info.kind && info.kind != "bullet" && info.kind != "number") return null;
  const at = line.replace(CODE, cover).replace(MATH, cover).search(/(?<!:)::(?=\s|$)/);
  if (at < 0) return null;
  const to = info.markTo + line.slice(info.markTo, at).trimEnd().length;
  const terms = readTerms(line.slice(info.markTo, to));
  return terms && { from: info.markTo, to, at, body: at + 2 + /^\s*/.exec(line.slice(at + 2))[0].length, columns: info.columns, terms, names: terms.flat() };
}

/**
 * The names of each term. A | separates terms, and commas the names of one, except inside an equation or parentheses, and for
 * the | in code. Null when it reads as a sentence, not names.
 */
function readTerms(text, bars = true) {
  text = withoutDots(text);
  const terms = [[""]];
  let parts = terms[0], math = false, code = false, depth = 0;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (c == "\\") { parts[parts.length - 1] += c + (text[++i] ?? ""); continue; }
    if (c == "$") math = !math;
    else if (!math && c == "(") depth++;
    else if (!math && c == ")") depth--;
    if (c == "`") code = !code;
    if (c == "," && !math && depth <= 0) parts.push("");
    else if (c == "|" && bars && !math && !code && depth <= 0) terms.push((parts = [""]));
    else parts[parts.length - 1] += c;
  }
  const read = terms.map((t) => t.map((p) => p.trim()).filter(Boolean).map((p) => p.replace(/^(?:\*\*|__|==|`|\*)+|(?:\*\*|__|==|`|\*)+$/g, "").trim()));
  if (read.length > 1 && read.some((t) => !t.length)) return readTerms(text, false); // "Norm |x|" and "a || b" are one name
  const names = read.flat();
  const fine = (n) => n.length <= MAX_LENGTH && n.split(/\s+/).length <= MAX_WORDS && /[\p{L}\p{N}$]/u.test(n) && !/[[\]]/.test(n.replace(MATH, ""));
  return names.length && names.length <= MAX_NAMES && names.every(fine) ? read : null;
}

/** Settings → Editor → Definitions. Off, :: is only text and nothing has a meaning. */
export const defining = { on: true };
/** The definition a line of the note being shown starts, or null. */
export const definitionAt = (line) => (defining.on ? splitDefinition(line) : null);

const columnsOf = (line) => parseLine(line).columns ?? 0;

/**
 * A note's definitions, as {names, line (from 1), last, body}. What is indented under the line belongs to the meaning, and
 * so does an equation, code, a graph, a table or an image right below it. Terms separated by a | are a definition each.
 */
export function definitionsIn(text) {
  if (!text.includes("::")) return [];
  const lines = text.split("\n"), out = [];
  /** The last line of the code or equation that starts on line i, or null. */
  const blockEnd = (i) => {
    const mark = FENCE.exec(lines[i])?.[1], first = lines[i].trim();
    if (mark) {
      for (let j = i + 1; j < lines.length; j++) { const t = lines[j].trim(); if (t.startsWith(mark) && [...t].every((c) => c == mark[0])) return j; }
      return lines.length - 1;
    }
    if (!first.startsWith("$$") || first.slice(2).includes("$$")) return null;
    for (let j = i + 1; j < lines.length; j++) if (lines[j].trimEnd().endsWith("$$")) return j;
    return null;
  };
  const isPicture = (line) => /^\s*!\[(?:[^\]]*\]\([^)]*\)|\[[^[\]]*\]\])\s*$/.test(line), isBlock = (line) => FENCE.test(line) || /^\s*(?:\$\$|\|)/.test(line) || isPicture(line);
  for (let i = 0; i < lines.length; i++) {
    const skip = blockEnd(i);
    if (skip != null) { i = skip; continue; }
    const head = splitDefinition(lines[i]);
    if (!head) continue;
    let last = i;
    for (let j = i + 1; j < lines.length; j++) {
      if (!lines[j].trim()) continue;
      const inside = columnsOf(lines[j]) >= head.columns + 2 && !/^#/.test(lines[j]);
      if (!inside && !(last == j - 1 && isBlock(lines[j]))) break;
      last = blockEnd(j) ?? j;
      j = last;
    }
    const under = lines.slice(i + 1, last + 1), indents = under.filter((l) => l.trim()).map((l) => /^\s*/.exec(l)[0].length);
    const cut = Math.min(...indents, 99);
    const body = [lines[i].slice(head.body), ...under.map((l) => l.slice(Math.min(cut, /^\s*/.exec(l)[0].length)))];
    if (!body[0]) body.shift();
    for (const names of head.terms) out.push({ names, line: i + 1, last: last + 1, body: body.join("\n").trimEnd() });
  }
  return out;
}

// MARK: words

const WORDS = /[\p{L}\p{M}\p{N}]+|[^\s\p{L}\p{M}\p{N}]/gu;
const IRREGULAR = { matrices: "matrix", vertices: "vertex", indices: "index", axes: "axis", bases: "basis", hypotheses: "hypothesis", analyses: "analysis", criteria: "criterion", phenomena: "phenomenon", nuclei: "nucleus", radii: "radius", foci: "focus", loci: "locus", stimuli: "stimulus", bacteria: "bacterium", mitochondria: "mitochondrion", spectra: "spectrum", maxima: "maximum", minima: "minimum", extrema: "extremum", quanta: "quantum", data: "datum" };
/** Capitals only matter inside a word, as in SET, DNA and pH. */
const plainWord = (w) => { const n = w.normalize("NFC"); return /.\p{Lu}/u.test(n) ? n : n.toLowerCase(); };
const MARKS = { "’": "'", "‘": "'", "–": "-", "—": "-", "‑": "-" };
const known = new Map();
/** A word as it is, and what it may be the plural of. */
function forms(word) {
  let out = known.get(word);
  if (out) return out;
  const w = MARKS[word] || plainWord(word);
  out = [w];
  if (IRREGULAR[w]) out.push(IRREGULAR[w]);
  if (w.length > 3 && w.endsWith("ies")) out.push(w.slice(0, -3) + "y");
  if (w.length > 4 && /(?:s|x|z|ch|sh)es$/.test(w)) out.push(w.slice(0, -2));
  if (w.length > 2 && /[^su\s]s$/.test(w) && !w.endsWith("is")) out.push(w.slice(0, -1));
  if (known.size > 20000) known.clear();
  known.set(word, out);
  return out;
}

// MARK: equations

const SAME = { dfrac: "frac", tfrac: "frac", ne: "neq", le: "leq", ge: "geq", to: "rightarrow", bm: "boldsymbol", lbrace: "{", rbrace: "}", land: "wedge", lor: "vee", star: "ast" };
const SPACING = /^\\(?:[,;:! ]|quad|qquad|displaystyle|textstyle|limits|nolimits|[bB]ig+[lrm]?|thinspace|enspace)$/;
/** What these are put on makes a symbol of its own: x̄ isn't x, and a bold F isn't F. */
const MODIFIER = /^\\(?:bar|hat|tilde|vec|dot|ddot|dddot|overline|underline|widehat|widetilde|overrightarrow|overleftarrow|breve|check|acute|grave|mathring|math(?:bf|bb|cal|frak|scr|sf|it|rm|tt|normal)|boldsymbol|pmb)$/;
const WORDY = /^\\(?:text(?:rm|bf|it|sf|tt|normal)?|mbox|operatorname\*?|begin|end|hspace\*?|vspace|tag\*?|label|mathop)$/;
const ARGUMENTS = { frac: 2, binom: 2, dbinom: 2, tbinom: 2, overset: 2, underset: 2, stackrel: 2, sqrt: 1, substack: 1, overbrace: 1, underbrace: 1, phantom: 1, boxed: 1, cancel: 1, pmod: 1, not: 1 };

/**
 * An equation as symbols: {t, from, to, argument, raw}. `t` is the same however the symbol was typed, so \mathbf F is
 * \mathbf{F} and x_{i} is x_i. `raw` ones can't be marked by themselves. Null if its braces don't match.
 */
function symbols(tex) {
  let pos = 0;
  const unit = () => /\\[a-zA-Z]+\*?|\\[^]|\d+(?:\.\d+)?|\s+|[^]/y;
  const next = () => { const r = unit(); r.lastIndex = pos; return r.exec(tex)?.[0]; };
  const braceEnd = (at) => { for (let i = at, depth = 0; i < tex.length; i++) { if (tex[i] == "\\") i++; else if (tex[i] == "{") depth++; else if (tex[i] == "}" && !--depth) return i + 1; } return -1; };
  const spaces = () => { while (/\s/.test(tex[pos] ?? "")) pos++; };
  /** The symbols up to a closing brace or the end. */
  function sequence(inside) {
    const out = [];
    let due = 0;
    const push = (token) => { out.push({ ...token, argument: due > 0 || /^[\^_]$/.test(out[out.length - 1]?.t ?? "") }); if (due) due--; };
    while (pos < tex.length) {
      const from = pos, t = next();
      if (t == "}") { if (!inside) return null; return out; }
      pos += t.length;
      if (!t.trim() || t == "~" || SPACING.test(t)) continue;
      if (t == "{") {
        const inner = sequence(true);
        if (!inner || tex[pos] != "}") return null;
        pos++;
        if (inner.length == 1) push({ ...inner[0], from, to: pos, inner: [inner[0].from, inner[0].to] });
        else { push({ t: "{", from, to: from + 1, raw: true }); inner.forEach((i) => out.push(i)); out.push({ t: "}", from: pos - 1, to: pos, raw: true }); }
        continue;
      }
      const name = t[0] == "\\" ? SAME[t.slice(1)] ? (SAME[t.slice(1)].length > 1 ? "\\" : "") + SAME[t.slice(1)] : t : t;
      if (t == "\\left" || t == "\\right" || t == "\\middle") { spaces(); const d = next() || ""; pos += d.length; push({ t: d, from, to: pos, raw: true }); continue; }
      if (WORDY.test(t)) {
        spaces();
        if (tex[pos] == "{") { const end = braceEnd(pos); if (end < 0) return null; push({ t: /begin|end/.test(t) ? t + tex.slice(pos, end).replace("*", "") : t + tex.slice(pos, end), from, to: end, raw: /begin|end|space|tag|label/.test(t) }); pos = end; } else push({ t, from, to: pos, raw: true });
        continue;
      }
      if (MODIFIER.test(t)) {
        spaces();
        const start = pos, arg = tex[pos] == "{" ? tex.slice(pos, (pos = braceEnd(pos))) : next() || "";
        if (pos < 0) return null;
        if (pos == start) pos += arg.length;
        push({ t: name + "{" + arg.replace(/^\{|\}$/g, "").replace(/\s+/g, "") + "}", from, to: pos });
        continue;
      }
      const count = ARGUMENTS[name.slice(1)];
      push({ t: name, from, to: pos, raw: !!count || /^[\^_'&]$|^\\\\$/.test(t) });
      if (name[0] == "\\" && count) {
        if (t == "\\sqrt") { spaces(); if (tex[pos] == "[") { const end = tex.indexOf("]", pos); if (end < 0) return null; pos = end + 1; } }
        due = count;
      }
    }
    return inside ? null : out;
  }
  return sequence(false);
}
/** The symbols of an equation without its number and label, and the full stop or comma that ends a sentence. */
function readMath(tex) {
  const all = symbols(tex)?.filter((s) => !/^\\(?:label|tag\*?|notag|nonumber)(?![a-zA-Z])/.test(s.t));
  while (all?.length > 1 && /^[.,;]$/.test(all[all.length - 1].t)) all.pop();
  return all;
}
const kinds = new Map();
/** "op" for ∑, ∫, sin and the like, which are marked in what KaTeX draws instead of in what it is given. */
function isOperator(t) {
  if (!/^\\[a-zA-Z]+$/.test(t)) return false;
  if (!kinds.has(t)) { let op = false; try { op = katex.__parse(t)[0]?.type == "op"; } catch { /* not a symbol by itself */ } kinds.set(t, op); }
  return kinds.get(t);
}
const drawn = (html) => html.replace(/<span class="katex-mathml">[^]*?<\/math><\/span>/g, "");
/** Everything that decides where things are, to be sure that marking an equation moved nothing. */
const layout = (html) => (html.match(/(?:margin-(?:left|right)|height|vertical-align|top|width|min-width):[^;"]+/g) || []).join();
const signs = new Map();
function signOf(t) {
  if (!signs.has(t)) signs.set(t, /<span class="mop[^"]*"[^>]*>([^<]+)<\/span>/.exec(drawn(renderMath(t, false)))?.[1] ?? null);
  return signs.get(t);
}

// MARK: finding uses

const top = (path) => (path.includes("/") ? path.slice(0, path.indexOf("/")) : "");
const folderOf = (path) => path.slice(0, Math.max(0, path.lastIndexOf("/")));
/** How far away a definition is: this note, then its folder, then the rest of the course, then everything else. */
function distance(from, to) {
  if (from == to) return 0;
  const a = folderOf(from).split("/").filter(Boolean), b = folderOf(to).split("/").filter(Boolean);
  let same = 0;
  while (same < a.length && same < b.length && a[same] == b[same]) same++;
  return 1 + a.length - same + b.length - same + (top(from) == top(to) ? 0 : 1000);
}

let lastID = 0;
/**
 * The definitions a note can see. Words are looked up in every note's definitions, nearest first; symbols only in those of
 * the note's own course (its top folder), since σ means different things in different ones.
 */
export class Terms {
  /** `definitions` are {path, names, line, last, body, created}. */
  constructor(definitions, path) {
    this.words = new Map(); this.symbols = new Map(); this.equations = new Map();
    this.ids = new Map(); this.found = new Map(); this.lines = new Map(); this.maths = new Map();
    this.path = path;
    const near = new Map(), rank = (d) => { if (!near.has(d.path)) near.set(d.path, distance(path, d.path)); return near.get(d.path); };
    this.definitions = [...definitions].sort((a, b) => rank(a) - rank(b) || a.created - b.created || (a.path < b.path ? -1 : a.path > b.path ? 1 : a.line - b.line));
    this.definitions.forEach((d, i) => {
      const near = top(d.path) == top(path);
      for (const name of d.names) {
        const math = /^\$+([^$]+)\$+$/.exec(name)?.[1] ?? ([...name].length == 1 ? name : null); // a letter alone is a symbol, not the word "a"
        if (math != null) { if (near) this.addMath(math, i); } else if (!name.includes("$")) this.addWords(name, i);
      }
      // Something defined as an equation is what that equation is, too.
      const only = /^\$\$?([^$]+)\$\$?[.,;]?$/.exec(d.body.trim())?.[1];
      if (only && near) { const all = readMath(only); if (all?.length >= 5) this.put(this.equations, all.map((s) => s.t).join(" "), i); }
    });
  }
  get empty() { return !this.definitions.length; }
  put(map, key, i) { const list = map.get(key); if (!list) map.set(key, [i]); else if (!list.includes(i)) list.push(i); }
  addWords(name, i) {
    const all = (name.match(WORDS) || []).map((w) => MARKS[w] || plainWord(w)), last = all.pop();
    if (!last) return;
    for (const form of forms(last)) {
      const words = [...all, form], key = words.join(" ");
      let list = this.words.get(words[0]);
      if (!list) this.words.set(words[0], (list = []));
      let entry = list.find((e) => e.key == key);
      if (!entry) { list.push((entry = { key, words, at: [] })); list.sort((a, b) => b.words.length - a.words.length); }
      if (!entry.at.includes(i)) entry.at.push(i);
    }
  }
  addMath(tex, i) {
    const all = readMath(tex);
    if (!all?.length) return;
    const names = all.map((s) => s.t), key = names.join(" ");
    let list = this.symbols.get(names[0]);
    if (!list) this.symbols.set(names[0], (list = []));
    let entry = list.find((e) => e.key == key);
    if (!entry) { list.push((entry = { key, names, at: [] })); list.sort((a, b) => b.names.length - a.names.length); }
    if (!entry.at.includes(i)) entry.at.push(i);
    if (names.length > 1) this.put(this.equations, key, i);
  }
  /** A number that stands for these definitions, for as long as the page is open. Words and symbols count apart. */
  id(kind, at) {
    const key = kind + [...at].sort((a, b) => a - b);
    if (!this.ids.has(key)) { this.ids.set(key, ++lastID); this.found.set(lastID, this.places(key.slice(1).split(",").map((i) => this.definitions[i]))); }
    return this.ids.get(key);
  }
  /** The definitions without those that share a line with an earlier one, as in vertex|vertices, and so say the same. */
  places(list) { return list.filter((d, i) => !list.slice(0, i).some((e) => e.line == d.line && e.path == d.path)); }
  /** The definitions an id stands for, nearest first. */
  get(id) { return this.found.get(Number(id)) || []; }

  /** Uses in plain text, as {from, to, id}. The longest term wins. */
  inText(text) {
    if (!this.words.size) return [];
    const out = [], all = [...text.matchAll(WORDS)];
    for (let i = 0; i < all.length; i++) {
      const [first, ...plurals] = forms(all[i][0]);
      let best = null;
      const consider = (entry) => {
        const n = entry.words.length;
        if (best && best.n > n) return;
        if (n > 1) {
          if (i + n > all.length) return;
          for (let k = 1; k < n - 1; k++) if (forms(all[i + k][0])[0] != entry.words[k]) return;
          if (!forms(all[i + n - 1][0]).includes(entry.words[n - 1])) return;
        }
        if (best?.n == n) best.at = [...new Set([...best.at, ...entry.at])]; else best = { n, at: entry.at };
      };
      for (const entry of this.words.get(first) || []) consider(entry);
      for (const p of plurals) for (const entry of this.words.get(p) || []) if (entry.words.length == 1) consider(entry);
      if (!best) continue;
      const end = all[i + best.n - 1];
      out.push({ from: all[i].index, to: end.index + end[0].length, id: this.id("w", best.at) });
      i += best.n - 1;
    }
    return out;
  }

  /** Uses in an equation: {parts: [{from, to, id}], whole}, where `whole` is the id of the equation itself, or 0. */
  inMath(tex) {
    if (!this.symbols.size && !this.equations.size) return { parts: [], whole: 0 };
    const all = readMath(tex), parts = [];
    if (!all) return { parts, whole: 0 };
    const same = this.equations.get(all.map((s) => s.t).join(" "));
    for (let i = 0; i < all.length; i++) {
      const hit = (this.symbols.get(all[i].t) || []).find((e) => e.names.length <= all.length - i && e.names.every((n, k) => n == all[i + k].t));
      if (!hit) continue;
      const n = hit.names.length;
      if (n == 1 && ((all[i].t == "T" && all[i - 1]?.t == "^") // a transpose
        || (all[i].t == "d" && /^(?:[a-zA-Z]|\\[a-zA-Z]+)$/.test(all[i + 1]?.t ?? "") && !all[i + 1].argument))) continue; // dx
      if (n == all.length && n > 1) break; // the whole equation, which `whole` says
      parts.push({ from: all[i].from, to: all[i + n - 1].to, id: this.id("m", hit.at), symbols: all.slice(i, i + n) });
      i += n - 1;
    }
    return { parts, whole: same ? this.id("e", same) : 0 };
  }

  /**
   * An equation with its uses marked by data-term, as {html, ids, whole}. Each symbol is given to KaTeX in a color of its own,
   * which moves nothing, and the color is then swapped for the mark.
   */
  drawMath(tex, display) {
    const key = (display ? "D" : "I") + tex;
    let out = this.maths.get(key);
    if (out) return out;
    const plain = renderMath(tex, display) || "", { parts, whole } = this.inMath(tex);
    out = { html: plain, ids: [], whole };
    if (parts.length && !/\\(?:text|f|def)?color|\\html|\\(?:def|newcommand|gdef)/.test(tex)) {
      const operators = new Map(), ids = new Map();
      for (const { id, symbols } of parts) for (const s of symbols) if (!s.raw) { if (isOperator(s.t)) operators.set(signOf(s.t), id); else ids.set(s.from, id); }
      const colors = new Map([...new Set(ids.values())].map((id) => [colorOf(id), id]));
      let html = drawn(renderMath(colorSymbols(tex, readMath(tex), ids), display) || "").replace(/<(\w+)([^>]*?) style="([^"]*?)color:(#[0-9a-f]{6});([^"]*)"([^>]*>)(?=(<?))/g, (all, tag, before, a, color, b, rest, nested) =>
        // Only the letters themselves are marked, not what holds them together with their exponents.
        (color == PLAIN || colors.has(color) ? `<${tag}${before}${a + b ? ` style="${a + b}"` : ""}${color == PLAIN || nested ? "" : ` data-term="${colors.get(color)}"`}${rest}` : all));
      html = html.replace(/<span class="(mop[^"]*)"([^>]*)>([^<]+)<\/span>/g, (all, name, rest, sign) => (operators.has(sign) ? `<span class="${name}"${rest} data-term="${operators.get(sign)}">${sign}</span>` : all));
      if (!html.includes("katex-error") && layout(html) == layout(drawn(plain))) out = { html: withMathML(plain, html), ids: [...new Set(parts.map((p) => p.id))], whole };
    }
    if (this.maths.size > 2000) this.maths.clear();
    this.maths.set(key, out);
    return out;
  }

  /** What one line uses: {words: [{from, to, id}], math: [{from, tex, ids}], brackets}. Kept, as most lines stay the same. */
  line(text) {
    let out = this.lines.get(text);
    if (out) return out;
    const math = [], brackets = [];
    let rest = text.includes("`") ? text.replace(CODE, cover) : text;
    if (rest.includes("$")) rest = rest.replace(MATH, (m, at) => {
      const { parts, whole } = this.inMath(m.replace(/^\$+|\$+$/g, ""));
      math.push({ from: at, ids: [...parts.map((p) => p.id), ...(whole ? [whole] : [])] });
      return cover(m);
    });
    if (rest.includes("[")) rest = rest.replace(/!?\[[^[\]\n]*\]\([^()\n]+\)|!\[\[[^[\]\n]*\]\]/g, cover);
    if (rest.includes("[")) for (const m of rest.matchAll(/\[([^[\]\n]+)\]/g)) brackets.push({ from: m.index, to: m.index + m[0].length, text: m[1], double: rest[m.index - 1] == "[" && rest[m.index + m[0].length] == "]" });
    if (/[#/.]/.test(rest)) rest = rest.replace(/(?:https?:\/\/|www\.)\S+|(?<![\p{L}\p{N}_/#&\\])#[\p{L}\p{N}_/-]+/gu, cover);
    out = { words: this.inText(rest), math, brackets };
    out.ids = [...out.words.map((w) => w.id), ...math.flatMap((m) => m.ids)];
    // What usesIn answers for the line when nothing in it is used for the first time, as for most lines.
    out.again = { words: out.words.map((w) => ({ ...w, first: false })), math: new Map(math.map((m) => [m.from, new Set()])), ids: out.ids };
    if (this.lines.size > 20000) this.lines.clear();
    this.lines.set(text, out);
    return out;
  }
}
const PLAIN = "#effffe", colorOf = (id) => "#" + (0xf00000 + (id % 0xfffff)).toString(16);
/**
 * `tex` with a color around each symbol that has an id, by where it starts. KaTeX places a subscript by the letter it is
 * on, which it has to see: so that letter's color goes around the scripts too, and those are set back to PLAIN.
 */
function colorSymbols(tex, all, ids) {
  const color = (c, text) => `\\textcolor{${c}}{${text}}`;
  const groupEnd = (k) => { for (let depth = 0; k < all.length; k++) { if (all[k].t == "{" && all[k].raw) depth++; else if (all[k].t == "}" && all[k].raw && !--depth) return k; } return all.length - 1; };
  function run(k, end, at, to) {
    let out = "";
    while (k < end) {
      const s = all[k], id = ids.get(s.from);
      out += tex.slice(at, s.from);
      at = s.to;
      k++;
      if (id == null) { out += tex.slice(s.from, s.to); continue; }
      let text = tex.slice(...(s.inner || [s.from, s.to]));
      while (!s.inner && k < end && /^[\^_']$/.test(all[k].t)) {
        text += tex.slice(at, all[k].to);
        at = all[k].to;
        if (all[k++].t == "'" || k >= end) continue;
        const last = all[k].t == "{" && all[k].raw ? groupEnd(k) : k;
        text += `{${color(PLAIN, last > k ? run(k + 1, last, all[k].to, all[last].from) : run(k, k + 1, all[k].from, all[k].to))}}`;
        at = all[last].to;
        k = last + 1;
      }
      out += s.argument || s.inner ? `{${color(colorOf(id), text)}}` : color(colorOf(id), text);
    }
    return out + tex.slice(at, to);
  }
  return run(0, all.length, 0, tex.length);
}
/** The screen-reader's version of an equation stays the plain one, without the colors. */
function withMathML(plain, html) {
  const math = /<span class="katex-mathml">[^]*?<\/math><\/span>/.exec(plain)?.[0] || "";
  return html.replace(/<span class="katex">/, (m) => m + math);
}

/**
 * Every use in a note, by line number: {words: [{from, to, id, first}], math: {column: ids seen first there}, ids}. `first` is the
 * first use under each heading, which is underlined. `isLink` says whether [text], or [[text]] for true, is a link; nothing in a link counts.
 */
export function usesIn(lines, terms, own, isLink) {
  const out = new Map();
  if (terms.empty) return out;
  const heads = new Map();
  for (const d of own) if (heads.has(d.line)) heads.get(d.line).push(d); else heads.set(d.line, [d]);
  let seen = new Set(), fence = null, equation = null, inside = [], n = 0;
  const isOwn = (id) => { const d = terms.get(id)[0]; return d && inside.includes(d); };
  const first = (ids) => { const fresh = new Set(); for (const id of ids) if (!seen.has(id) && !isOwn(id)) { seen.add(id); fresh.add(id); } return fresh; };
  for (const text of lines) {
    n++;
    inside = inside.filter((d) => d.last >= n);
    if (fence) { if (text.trim().startsWith(fence) && !text.trim().replaceAll(fence[0], "")) fence = null; continue; }
    if (equation) {
      equation.text += "\n" + text;
      if (text.trimEnd().endsWith("$$")) {
        const { parts, whole } = terms.inMath(equation.text.trim().replace(/^\$\$|\$\$$/g, ""));
        const ids = [...parts.map((p) => p.id), ...(whole ? [whole] : [])];
        out.set(equation.line, { words: [], math: new Map([[0, first(ids)]]), ids });
        equation = null;
      }
      continue;
    }
    if (!text) continue;
    const mark = FENCE.exec(text)?.[1];
    if (mark) { fence = mark; continue; }
    if (/^\s*\$\$/.test(text) && !text.trim().slice(2).includes("$$")) { equation = { line: n, text }; continue; }
    if (/^\s*\|/.test(text)) { const { ids } = terms.line(text); if (ids.length) out.set(n, { words: [], math: new Map(), ids }); continue; } // tables mark their own
    const heading = /^#{1,6}[ \t]/.test(text);
    if (heading) seen = new Set();
    const head = heads.get(n), start = head ? splitDefinition(text)?.body ?? 0 : 0;
    if (head) inside.push(...head);
    const found = terms.line(text);
    if (!found.ids.length) continue;
    if (!start && !inside.length && !found.brackets.length && (heading || found.ids.every((id) => seen.has(id)))) { out.set(n, found.again); continue; }
    const links = found.brackets.filter((b) => isLink(b.text, b.double)), words = [], math = new Map(), order = [];
    for (const w of found.words) if (w.from >= start && !isOwn(w.id) && !links.some((l) => w.from < l.to && w.to > l.from)) order.push(w);
    for (const m of found.math) if (m.from >= start) order.push(m);
    order.sort((a, b) => a.from - b.from);
    for (const o of order) {
      if (o.ids) math.set(o.from, heading ? new Set() : first(o.ids));
      else words.push({ ...o, first: !heading && first([o.id]).size > 0 });
    }
    out.set(n, { words, math, ids: order.flatMap((o) => o.ids || [o.id]) });
  }
  return out;
}
