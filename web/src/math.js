import katex from "katex";

const cache = new Map();

export function renderMath(tex, display) {
  const key = (display ? "D" : "I") + tex;
  let html = cache.get(key);
  if (html == null) {
    let source = tex.trim();
    // Multi-line math with & alignment or \\ breaks works without typing \begin{aligned}.
    if (display && !/\\begin\s*\{/.test(source) && (/(^|[^\\])&/.test(source) || /\\\\/.test(source))) {
      source = `\\begin{aligned}${source}\\end{aligned}`;
    }
    html = katex.renderToString(source, { displayMode: display, throwOnError: false, strict: false, trust: false });
    if (cache.size > 2000) cache.clear();
    cache.set(key, html);
  }
  return html;
}
