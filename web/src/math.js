import katex from "katex";

const cache = new Map(), problems = new Map();
const OPTIONS = { strict: false, trust: false, errorColor: "var(--error)" };

/** What KaTeX is given, and how far its positions are from the typed text's. */
function prepare(tex, display) {
  // KaTeX has no labels (see equations.js). Spaces in their place keep every position the same.
  let source = tex.trim().replace(/\\label\s*\{[^{}]*\}/g, (label) => " ".repeat(label.length)), shift = tex.length - tex.trimStart().length;
  // Multi-line math with & alignment or \\ breaks works without typing \begin{aligned}.
  if (display && !/\\begin\s*\{/.test(source) && (/(^|[^\\])&/.test(source) || /\\\\/.test(source))) {
    const open = "\\begin{aligned}";
    source = `${open}${source}\\end{aligned}`;
    shift -= open.length;
  }
  return { source, shift };
}

export function renderMath(tex, display) {
  const key = (display ? "D" : "I") + tex;
  let html = cache.get(key);
  if (html == null) {
    html = katex.renderToString(prepare(tex, display).source, { ...OPTIONS, displayMode: display, throwOnError: false });
    if (cache.size > 2000) cache.clear();
    cache.set(key, html);
  }
  return html;
}

/** Where `tex` goes wrong, as {from, to, message}, or null if it is fine. Without a clear place it is all of it. */
export function mathProblem(tex, display) {
  const key = (display ? "D" : "I") + tex;
  if (problems.has(key)) return problems.get(key);
  const { source, shift } = prepare(tex, display);
  let problem = null;
  try { katex.renderToString(source, { ...OPTIONS, displayMode: display, throwOnError: true }); } catch (e) {
    const start = tex.length - tex.trimStart().length, end = tex.trimEnd().length;
    const from = (e.position ?? -1) + shift, to = from + (e.length || 0);
    const exact = e.length > 0 && from >= start && from < end;
    problem = { from: exact ? from : start, to: exact ? from + (tex.slice(from, Math.min(to, end)).trimEnd().length || 1) : end, message: (e.rawMessage || e.message || "This isn't valid LaTeX").replace(/ in a macro argument/, "") };
  }
  if (problems.size > 2000) problems.clear();
  problems.set(key, problem);
  return problem;
}

/** Where an equation that is still being typed starts in `before` (the line up to the cursor), or -1. */
export function unfinishedMath(before) {
  let open = -1, code = false;
  for (let i = 0; i < before.length; i++) {
    const c = before[i];
    if (c == "\\") i++;
    else if (c == "`" && open < 0) code = !code;
    else if (c == "$" && !code) {
      const width = before[i + 1] == "$" ? 2 : 1;
      if (open >= 0) open = -1;
      else if (i + width < before.length && (width == 2 || !/[\s\d]/.test(before[i + 1]))) open = i;
      i += width - 1;
    }
  }
  return code ? -1 : open;
}
