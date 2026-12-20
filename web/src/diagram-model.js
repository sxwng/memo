// What a diagram is made of, how it is written in a note, and the shapes it is drawn with. No page needed here;
// diagram.js lets it be worked on.
//
//   start: Open the app @ 40,40 {round, green}
//   check: Signed in? @ 240,40 160x90 {diamond}
//   start -> check: first {dashed}
import { escapeHTML } from "./html.js";

export const SHAPES = [["box", "Box"], ["round", "Rounded"], ["oval", "Oval"], ["diamond", "Diamond"], ["note", "Note"], ["text", "Text only"]];
export const COLORS = ["gray", "blue", "green", "yellow", "red", "purple"];
const ARROWS = ["->", "<->", "--"];
const ID = "[\\p{L}\\p{N}_]+", TRAITS = "(?:\\s*\\{([^{}]*)\\})?\\s*$";
const EDGE = new RegExp(`^\\s*(${ID})\\s*(<->|-->|->|--|<-)\\s*(${ID})\\s*(?::\\s*(.*?))?${TRAITS}`, "u");
const NODE = new RegExp(`^\\s*(${ID})\\s*(?::\\s*(.*?))?(?:\\s*@\\s*(-?\\d+(?:\\.\\d+)?)\\s*,\\s*(-?\\d+(?:\\.\\d+)?)(?:\\s+(\\d+)x(\\d+))?)?${TRAITS}`, "u");
const LIMIT = 100_000;

const escape = (s) => s.replace(/\\/g, "\\\\").replace(/\r?\n/g, "\\n").trim();
const unescape = (s) => s.replace(/\\(n|\\)/g, (_, c) => (c == "n" ? "\n" : "\\"));

export function parseDiagram(source) {
  const nodes = new Map(), edges = [], extra = [];
  let height = null, m;
  const traits = (text) => (text || "").split(/[\s,]+/).filter(Boolean).map((t) => t.toLowerCase());
  const node = (id) => { if (!nodes.has(id)) nodes.set(id, { id, text: id, x: null, y: null, w: null, h: null, shape: "box", color: "gray" }); return nodes.get(id); };
  for (const line of source.split("\n")) {
    if (!line.trim()) continue;
    if (/^\s*(\/\/|%%)/.test(line)) { extra.push(line); continue; }
    if ((m = /^\s*height\s*:\s*(\d+)\s*$/i.exec(line))) { height = Math.max(160, Math.min(900, Number(m[1]))); continue; }
    if ((m = EDGE.exec(line))) {
      const words = traits(m[5]), back = m[2] == "<-";
      node(m[1]); node(m[3]);
      edges.push({ from: back ? m[3] : m[1], to: back ? m[1] : m[3], arrow: back || m[2] == "-->" ? "->" : m[2], text: unescape(m[4] || ""), dashed: words.includes("dashed") || m[2] == "-->", color: words.find((w) => COLORS.includes(w)) || "gray" });
    } else if ((m = NODE.exec(line))) {
      const n = node(m[1]), words = traits(m[7]), far = (v) => Math.max(-LIMIT, Math.min(LIMIT, Number(v)));
      if (m[2] != null) n.text = unescape(m[2]);
      if (m[3] != null) { n.x = far(m[3]); n.y = far(m[4]); }
      if (m[5] != null) { n.w = Math.max(30, Math.min(2000, Number(m[5]))); n.h = Math.max(24, Math.min(2000, Number(m[6]))); }
      n.shape = words.find((w) => SHAPES.some(([s]) => s == w)) || "box";
      n.color = words.find((w) => COLORS.includes(w)) || "gray";
    } else extra.push(line); // kept, so nothing typed is lost
  }
  return { nodes: [...nodes.values()], edges, extra, height };
}

export function writeDiagram({ nodes, edges, extra, height }) {
  const traits = (...words) => { const some = words.filter(Boolean); return some.length ? ` {${some.join(", ")}}` : ""; };
  const round = (v) => String(Math.round(v * 10) / 10);
  const out = [...extra];
  for (const n of nodes) {
    const place = n.x == null ? "" : ` @ ${round(n.x)},${round(n.y)}${n.w ? ` ${Math.round(n.w)}x${Math.round(n.h)}` : ""}`;
    const t = traits(n.shape != "box" && n.shape, n.color != "gray" && n.color), text = escape(n.text);
    out.push(`${n.id}:${text ? " " + text : ""}${place}${t || (!place && /\{[^{}]*\}$/.test(text) ? " {}" : "")}`);
  }
  for (const e of edges) {
    const t = traits(e.dashed && "dashed", e.color != "gray" && e.color), text = escape(e.text);
    out.push(`${e.from} ${e.arrow} ${e.to}${text ? ": " + text : ""}${t || (/\{[^{}]*\}$/.test(text) ? " {}" : "")}`);
  }
  if (height) out.push(`height: ${height}`);
  return out.join("\n");
}

export function newID(model) {
  const taken = new Set(model.nodes.map((n) => n.id));
  for (let n = model.nodes.length + 1; ; n++) if (!taken.has("n" + n)) return "n" + n;
}

// MARK: text and sizes

let canvas = null;
/** How wide text is, in the diagram's font. Guessed where there is no page (in the tests). */
export function measure(text) {
  if (typeof document == "undefined" || !document.createElement("canvas").getContext) return text.length * 7.4;
  canvas ||= document.createElement("canvas").getContext("2d");
  if (!canvas) return text.length * 7.4;
  canvas.font = FONT;
  return canvas.measureText(text).width;
}
const FONT = "14px -apple-system, BlinkMacSystemFont, sans-serif", LINE = 19;

export function wrapText(text, width) {
  const out = [];
  for (const paragraph of text.split("\n")) {
    let line = "";
    for (let word of paragraph.split(/(?<=\s)/)) {
      if (line && measure((line + word).trimEnd()) > width) { out.push(line.trimEnd()); line = ""; }
      while (measure(word.trimEnd()) > width && [...word].length > 1) { // one long word
        let n = [...word].length - 1;
        while (n > 1 && measure([...word].slice(0, n).join("")) > width) n--;
        out.push([...word].slice(0, n).join(""));
        word = [...word].slice(n).join("");
      }
      line += word;
    }
    out.push(line.trimEnd());
  }
  return out;
}

/** How much wider and taller a shape is than the text it holds. */
const ROOM = { diamond: [1.75, 1.75], oval: [1.3, 1.35] };
export function sizeOf(node) {
  if (node.w) return { w: node.w, h: node.h };
  const [wide, tall] = ROOM[node.shape] || [1, 1], lines = wrapText(node.text, 200), text = Math.max(...lines.map(measure));
  return { w: Math.ceil(Math.max(node.shape == "text" ? 30 : 90, (text + 30) * wide) / 10) * 10, h: Math.ceil(Math.max(node.shape == "text" ? 30 : 50, (lines.length * LINE + 22) * tall) / 10) * 10 };
}
const linesIn = (node, { w }) => wrapText(node.text, Math.max(20, (w - 18) / (ROOM[node.shape]?.[0] || 1)));

/** Gives nodes without a place one: in columns, following the connections, below what is already placed. */
export function placeNodes(model) {
  const loose = model.nodes.filter((n) => n.x == null);
  if (!loose.length) return false;
  const ids = new Set(loose.map((n) => n.id)), level = new Map(loose.map((n) => [n.id, 0]));
  const next = new Map(loose.map((n) => [n.id, model.edges.filter((e) => e.from == n.id && ids.has(e.to) && e.to != n.id).map((e) => e.to)]));
  // Arrows that lead back to where a path came from don't push anything further along.
  const order = [], state = new Map(), forward = [];
  const visit = (id) => {
    state.set(id, "open");
    for (const to of next.get(id)) if (state.get(to) != "open") { forward.push([id, to]); if (!state.has(to)) visit(to); }
    state.set(id, "done");
    order.unshift(id);
  };
  for (const n of loose) if (!model.edges.some((e) => e.to == n.id && e.from != n.id) && !state.has(n.id)) visit(n.id);
  for (const n of loose) if (!state.has(n.id)) visit(n.id);
  for (const id of order) for (const [from, to] of forward) if (from == id) level.set(to, Math.max(level.get(to), level.get(from) + 1));
  let top = 40;
  for (const n of model.nodes) if (n.x != null) top = Math.max(top, n.y + sizeOf(n).h + 50);
  const columns = [];
  for (const n of loose) (columns[level.get(n.id)] ||= []).push(n);
  let x = 40;
  for (const column of columns) {
    if (!column) continue;
    const sizes = column.map(sizeOf), wide = Math.max(...sizes.map((s) => s.w));
    let y = top;
    column.forEach((n, i) => { n.x = x + Math.round((wide - sizes[i].w) / 20) * 10; n.y = y; y += sizes[i].h + 40; });
    x += wide + 90;
  }
  return true;
}
// MARK: shapes

export const boxOf = (node) => ({ x: node.x, y: node.y, ...sizeOf(node) });
const centerOf = (b) => ({ x: b.x + b.w / 2, y: b.y + b.h / 2 });

/** Where a line from a shape's middle toward a point leaves the shape. */
export function borderPoint(shape, box, toward) {
  const c = centerOf(box), dx = toward.x - c.x, dy = toward.y - c.y;
  if (!dx && !dy) return { x: c.x, y: box.y };
  const a = box.w / 2, b = box.h / 2;
  const t = shape == "oval" ? 1 / Math.hypot(dx / a, dy / b) : shape == "diamond" ? 1 / (Math.abs(dx) / a + Math.abs(dy) / b) : Math.min(dx ? a / Math.abs(dx) : Infinity, dy ? b / Math.abs(dy) : Infinity);
  return { x: c.x + dx * t, y: c.y + dy * t };
}

/** Every connection's line: {d, start, end, middle, into, out}. Ones between the same two nodes bend apart. */
export function edgeLines(model) {
  const byID = new Map(model.nodes.map((n) => [n.id, n])), groups = new Map();
  model.edges.forEach((e, i) => { const key = [e.from, e.to].sort().join(" "); if (!groups.has(key)) groups.set(key, []); groups.get(key).push(i); });
  return model.edges.map((edge, i) => {
    const a = byID.get(edge.from), b = byID.get(edge.to), A = boxOf(a), B = boxOf(b), group = groups.get([edge.from, edge.to].sort().join(" ")), place = group.indexOf(i);
    if (a == b) {
      const x = A.x + A.w / 2, y = A.y, size = 34 + place * 18, start = { x: x - 14, y }, end = { x: x + 14, y };
      return { d: `M${xy(start)} C${xy({ x: x - size, y: y - size * 1.5 })} ${xy({ x: x + size, y: y - size * 1.5 })} ${xy(end)}`, start, end, middle: { x, y: y - size * 1.12 }, into: angle({ x: x + size, y: y - size * 1.5 }, end), out: angle({ x: x - size, y: y - size * 1.5 }, start) };
    }
    const from = centerOf(A), to = centerOf(B), long = Math.hypot(to.x - from.x, to.y - from.y) || 1;
    // The same side is "left" for both directions, so two opposite arrows don't lie on each other.
    const turned = edge.from > edge.to ? -1 : 1, bend = (place - (group.length - 1) / 2) * 46 * turned;
    const control = { x: (from.x + to.x) / 2 - ((to.y - from.y) / long) * bend, y: (from.y + to.y) / 2 + ((to.x - from.x) / long) * bend };
    const start = borderPoint(a.shape, A, bend ? control : to), end = borderPoint(b.shape, B, bend ? control : from);
    if (!bend) return { d: `M${xy(start)} L${xy(end)}`, start, end, middle: { x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 }, into: angle(start, end), out: angle(end, start) };
    const c = { x: control.x * 2 - (start.x + end.x) / 2, y: control.y * 2 - (start.y + end.y) / 2 };
    return { d: `M${xy(start)} Q${xy(c)} ${xy(end)}`, start, end, middle: control, into: angle(c, end), out: angle(c, start) };
  });
}
const xy = (p) => `${Math.round(p.x * 10) / 10} ${Math.round(p.y * 10) / 10}`;
const angle = (a, b) => Math.atan2(b.y - a.y, b.x - a.x);

export function bounds(model) {
  const boxes = model.nodes.map(boxOf);
  if (!boxes.length) return null;
  let x = Math.min(...boxes.map((b) => b.x)), y = Math.min(...boxes.map((b) => b.y)), right = Math.max(...boxes.map((b) => b.x + b.w)), bottom = Math.max(...boxes.map((b) => b.y + b.h));
  edgeLines(model).forEach((l, i) => {
    const half = model.edges[i].text ? Math.min(200, measure(model.edges[i].text)) / 2 + 6 : 4;
    x = Math.min(x, l.middle.x - half); right = Math.max(right, l.middle.x + half); y = Math.min(y, l.middle.y - 14); bottom = Math.max(bottom, l.middle.y + 14);
  });
  return { x, y, w: right - x, h: bottom - y };
}

function outline(shape, { x, y, w, h }) {
  if (shape == "oval") return `<ellipse cx="${x + w / 2}" cy="${y + h / 2}" rx="${w / 2}" ry="${h / 2}"/>`;
  if (shape == "diamond") return `<path d="M${x + w / 2} ${y} L${x + w} ${y + h / 2} L${x + w / 2} ${y + h} L${x} ${y + h / 2} Z"/>`;
  if (shape == "note") { const f = Math.min(16, w / 4, h / 4); return `<path d="M${x} ${y} H${x + w - f} L${x + w} ${y + f} V${y + h} H${x} Z"/><path class="dg-fold" d="M${x + w - f} ${y} V${y + f} H${x + w}"/>`; }
  return `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${shape == "round" ? Math.min(h / 2, 22) : 5}"/>`;
}
const textAt = (lines, x, y) => `<text text-anchor="middle">${lines.map((l, i) => `<tspan x="${x}" y="${y + (i - (lines.length - 1) / 2) * LINE}" dy="0.35em">${escapeHTML(l) || " "}</tspan>`).join("")}</text>`;
const arrowhead = (p, a) => { const at = (r, t) => `${Math.round((p.x - Math.cos(a + t) * r) * 10) / 10} ${Math.round((p.y - Math.sin(a + t) * r) * 10) / 10}`; return `<path class="dg-head" d="M${xy(p)} L${at(11, 0.42)} L${at(11, -0.42)} Z"/>`; };

/** The diagram as SVG shapes. `selected` holds "n:id" and "e:number"; `editing` is the one whose text is being typed. */
export function drawDiagram(model, { selected = new Set(), editing = null } = {}) {
  const lines = edgeLines(model);
  const edges = model.edges.map((e, i) => {
    const l = lines[i], label = e.text && editing != "e:" + i ? wrapText(e.text, 200) : null, wide = label ? Math.max(...label.map(measure)) + 10 : 0, tall = label ? label.length * LINE + 2 : 0;
    return `<g class="dg-edge ${e.color}${selected.has("e:" + i) ? " on" : ""}" data-edge="${i}"><path class="dg-grab" d="${l.d}"/><path class="dg-line" d="${l.d}"${e.dashed ? ' stroke-dasharray="6 5"' : ""}/>${e.arrow != "--" ? arrowhead(l.end, l.into) : ""}${e.arrow == "<->" ? arrowhead(l.start, l.out) : ""}${label ? `<rect class="dg-back" x="${l.middle.x - wide / 2}" y="${l.middle.y - tall / 2}" width="${wide}" height="${tall}" rx="4"/>${textAt(label, l.middle.x, l.middle.y)}` : ""}</g>`;
  });
  const nodes = model.nodes.map((n) => {
    const box = boxOf(n), key = "n:" + n.id;
    return `<g class="dg-node ${n.shape} ${n.color}${selected.has(key) ? " on" : ""}" data-node="${escapeHTML(n.id)}">${outline(n.shape, box)}${editing == key ? "" : textAt(linesIn(n, box), box.x + box.w / 2, box.y + box.h / 2)}</g>`;
  });
  return edges.join("") + nodes.join("");
}

/** For the PDF. */
export function diagramHTML(source) {
  const model = parseDiagram(source);
  placeNodes(model);
  const b = bounds(model);
  if (!b) return "";
  const pad = 12, w = b.w + pad * 2, h = b.h + pad * 2, scale = Math.min(1, 500 / w, 640 / h);
  return `<div class="memo-embed memo-diagram"><svg class="dg" width="${Math.round(w * scale)}" height="${Math.round(h * scale)}" viewBox="${b.x - pad} ${b.y - pad} ${w} ${h}">${drawDiagram(model)}</svg></div>`;
}

/** The diagram's own styles, light, for a picture that stands alone. */
const PICTURE_STYLE = `.dg { --ink: #7c7c88; --fill: #f7f7f9; font: 14px -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; }
.dg .blue { --ink: #3d7bd9; --fill: #e8f0fd; } .dg .green { --ink: #35955a; --fill: #e5f5ea; } .dg .yellow { --ink: #b98a10; --fill: #fdf4d4; } .dg .red { --ink: #cf4a4a; --fill: #fdeaea; } .dg .purple { --ink: #8a63d8; --fill: #f1eafd; }
.dg-node rect, .dg-node ellipse, .dg-node path { fill: var(--fill); stroke: var(--ink); stroke-width: 1.5; }
.dg-node.text rect { fill: transparent; stroke: transparent; } .dg-node .dg-fold { fill: none; }
.dg text { fill: #1f1f23; } .dg-line { fill: none; stroke: var(--ink); stroke-width: 1.7; } .dg-grab { fill: none; stroke: none; }
.dg-head { fill: var(--ink); stroke: none; } .dg-back { fill: #ffffff; }`;

/** The diagram as an SVG file of its own, on white, and its size: {svg, width, height}, or null if it is empty. */
export function diagramSVG(source) {
  const model = parseDiagram(source);
  placeNodes(model);
  const b = bounds(model);
  if (!b) return null;
  const pad = 16, w = Math.ceil(b.w + pad * 2), h = Math.ceil(b.h + pad * 2), x = b.x - pad, y = b.y - pad;
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="${x} ${y} ${w} ${h}"><style>${PICTURE_STYLE}</style>`
    + `<rect x="${x}" y="${y}" width="${w}" height="${h}" fill="#ffffff"/><g class="dg">${drawDiagram(model)}</g></svg>`;
  return { svg, width: w, height: h };
}

/** The diagram drawn on a canvas, twice as sharp as on screen. */
export function diagramPicture(source, scale = 2) {
  const made = diagramSVG(source);
  if (!made) return Promise.resolve(null);
  return new Promise((resolve, reject) => {
    const image = new Image();
    image.onload = () => {
      const canvas = document.createElement("canvas");
      canvas.width = Math.round(made.width * scale); canvas.height = Math.round(made.height * scale);
      canvas.getContext("2d").drawImage(image, 0, 0, canvas.width, canvas.height);
      resolve(canvas);
    };
    image.onerror = () => reject(new Error("the diagram's picture couldn't be drawn"));
    image.src = "data:image/svg+xml;charset=utf-8," + encodeURIComponent(made.svg);
  });
}
