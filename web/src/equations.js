// Numbered equations. \label{name} gives an equation on lines of its own a number, and [#name] refers to it. The rows of
// align, gather and the like have numbers without a label too, as in LaTeX. KaTeX knows no labels, and would count only
// the equations that are on the page at the moment, so all of it is worked out here, from the note's text.

const LABEL = /\\label\s*\{([^{}\n]*)\}/g, TAG = /\\tag(\*?)\s*\{((?:[^{}]|\{[^{}]*\})*)\}/, NONE = /\\(?:notag|nonumber)(?![a-zA-Z])/g;
const FENCE = /^\s*(`{3,}(?!.*`)|~{3,})/, INSIDE = /^(?:[ \t]*(?:>|[-*+][ \t]+|\d{1,9}[.)][ \t]+))*[ \t]*/;
const NUMBERED = /^\s*\\begin\s*\{(equation|align|alignat|gather)\}([^]*)\\end\s*\{\1\}\s*$/;

/** What two spellings of a label have in common. Mirrored by NoteScan in NoteLinks.swift. */
export const labelKey = (label) => label.normalize("NFC").replace(/\s+/g, " ").trim().toLowerCase();

/** Where the $$ blocks of a note are, as the parser in syntax.js finds them: {from, to, line, last}, lines from 1. */
function blocksOf(text) {
  const lines = text.split("\n"), out = [];
  let fence = null;
  for (let i = 0, from = 0; i < lines.length; from += lines[i].length + 1, i++) {
    const line = lines[i], mark = FENCE.exec(line)?.[1];
    if (fence) { if (mark?.startsWith(fence) && line.trim() == mark) fence = null; continue; }
    if (mark) { fence = mark; continue; }
    if (!line.includes("$$")) continue;
    const start = INSIDE.exec(line)[0].length, first = line.slice(start);
    if (!first.startsWith("$$")) continue;
    if (/^\$\$.+?\$\$\s*$/.test(first)) { out.push({ from: from + start, to: from + line.trimEnd().length, line: i + 1, last: i + 1 }); continue; }
    if (first.slice(2).includes("$$")) continue;
    let end = i + 1, at = from + line.length + 1;
    while (end < lines.length && !lines[end].trimEnd().endsWith("$$")) at += lines[end++].length + 1;
    if (end == lines.length) continue; // only an equation once it is closed
    out.push({ from: from + start, to: at + lines[end].trimEnd().length, line: i + 1, last: end + 1 });
    from = at;
    i = end;
  }
  return out;
}

/** Splits at each \\ that ends a row, not one inside braces or a matrix: {text, at, end}, where `end` is the \\. */
function rowsOf(body) {
  const rows = [], unit = /\\(?:begin|end)\s*\{[^{}]*\}|\\\\|\\[^]|[{}]/g;
  let depth = 0, start = 0, m;
  while ((m = unit.exec(body))) {
    if (m[0] == "{" || m[0].startsWith("\\begin")) depth++;
    else if (m[0] == "}" || m[0].startsWith("\\end")) depth--;
    else if (m[0] == "\\\\" && !depth) { rows.push({ text: body.slice(start, m.index), at: start, end: "\\\\" }); start = m.index + 2; }
  }
  rows.push({ text: body.slice(start), at: start, end: "" });
  return rows;
}

const without = (text) => text.replace(LABEL, "").replace(NONE, "");
/** A \tag's words as they are shown, without the LaTeX around them. */
const tagText = ([, star, text]) => { const plain = text.replace(/\\text\s*\{([^{}]*)\}/g, "$1").replace(/\$/g, ""); return star ? plain : `(${plain})`; };

/**
 * A note's equations: {list, starts, labels}. `starts` finds one by where its $$ is, and `labels` a row by its label.
 * An equation is {from, to, line, last, rows, shown, plain}: `shown` is what to draw, with its numbers, and `plain` the same
 * without those Memo gave. A row, the only one in most equations, is {labels, number, tex, at}: `at` is where a label could go.
 */
export function equationsIn(text) {
  const list = [], starts = new Map(), labels = new Map();
  let count = 0;
  for (const block of text.includes("$$") ? blocksOf(text) : []) {
    const tex = text.slice(block.from + 2, block.to - 2), env = NUMBERED.exec(tex);
    const offset = env ? tex.indexOf("}") + 1 : 0, parts = env && env[1] != "equation" ? rowsOf(env[2]) : [{ text: env ? env[2] : tex, at: 0, end: "" }];
    const eq = { ...block, rows: [], shown: "", plain: "" };
    parts.forEach((part, i) => {
      const names = [...part.text.matchAll(LABEL)].map((m) => m[1].trim()).filter(Boolean), tag = TAG.exec(part.text), body = without(part.text);
      const empty = !body.replace(/^\s*\[[^\]]*\]/, "").trim() && (parts.length > 1 || !tex.trim()); // such as after the last \\
      const counts = !tag && !empty && (names.length > 0 || (env && part.text.search(NONE) < 0));
      const number = tag ? tagText(tag) : counts ? `(${++count})` : null;
      eq.plain += body + part.end;
      eq.shown += body + (counts ? `\\tag{${count}}` : "") + part.end;
      if (empty) return;
      const row = { eq, labels: names, number, tex: env && env[1] != "equation" ? `\\begin{aligned}${body.replace(TAG, "").replace(i ? /^\s*\[[^\]]*\]/ : env[1] == "alignat" ? /^\s*\{\d*\}/ : /^/, "")}\\end{aligned}` : body.replace(TAG, ""),
        at: block.from + 2 + offset + part.at + part.text.trimEnd().length };
      eq.rows.push(row);
      for (const name of names) if (!labels.has(labelKey(name))) labels.set(labelKey(name), row);
    });
    if (env) for (const key of ["shown", "plain"]) eq[key] = `\\begin{${env[1]}*}${eq[key]}\\end{${env[1]}*}`;
    list.push(eq);
    starts.set(eq.from, eq);
  }
  return { list, starts, labels };
}

/** The equations of a text, worked out when first asked for. */
export function lazyEquations(text) {
  let found = null;
  return () => (found ||= equationsIn(text()));
}

/** A label that `taken` (a function of its key) says is free: eq1, eq2 and so on. */
export function freshLabel(taken) {
  for (let n = 1; ; n++) if (!taken(`eq${n}`)) return `eq${n}`;
}
