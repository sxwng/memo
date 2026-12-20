// Draws graphs: 2D on a canvas, 3D with WebGL. What to draw comes from graph-math.js.
import { sampleCurve, samplePath, sampleZero, surfaceMesh, patchMesh, zeroMesh, tubeMesh, ballMesh, tickStep, ticks, tickLabel, COLORS } from "./graph-math.js";

const INK = {
  light: { blue: "#2f6fd0", red: "#cf3f3f", green: "#2f8f4e", purple: "#8250d6", orange: "#d0741a", teal: "#1b8f96", gray: "#5f5f68", page: "#ffffff", line: "#ececf0", strong: "#d8d8de", axis: "#8a8a92", text: "#6c6c74" },
  dark: { blue: "#6ea8ff", red: "#ff7d7d", green: "#6fcf8c", purple: "#b998ff", orange: "#f5a85a", teal: "#5cccd2", gray: "#b4b4bc", page: "#1c1c1e", line: "#2a2a2d", strong: "#37373b", axis: "#77777f", text: "#98989f" },
};
export const ink = (dark) => INK[dark ? "dark" : "light"];
/** The color of a line: its own, or the next one in turn. */
export const colorOf = (item) => item.color || COLORS[item.index % (COLORS.length - 1)];
const FONT = "11px -apple-system, BlinkMacSystemFont, sans-serif";

// MARK: 2D

/** Where the view's units are on a canvas of this size. Both axes have the same scale unless the view is `free`. */
export function frame(view, width, height) {
  let sx = width / (view.x[1] - view.x[0]), sy = height / (view.y[1] - view.y[0]);
  if (!view.free) sx = sy = Math.min(sx, sy);
  const cx = (view.x[0] + view.x[1]) / 2, cy = (view.y[0] + view.y[1]) / 2;
  return {
    sx, sy, width, height,
    px: (x) => width / 2 + (x - cx) * sx, py: (y) => height / 2 - (y - cy) * sy,
    x: (px) => cx + (px - width / 2) / sx, y: (py) => cy - (py - height / 2) / sy,
    xs: [cx - width / 2 / sx, cx + width / 2 / sx], ys: [cy - height / 2 / sy, cy + height / 2 / sy],
  };
}

const visible = (graph) => graph.items.filter((i) => i.draws && !i.error && !i.hidden && !i.elsewhere);

/** The lines of everything in a 2D graph, in its own units: [{item, lines}]. */
export function trace2D(graph, f) {
  const out = [], { xs, ys, width, height } = f, tall = ys[1] - ys[0], wide = xs[1] - xs[0];
  for (const item of visible(graph)) {
    const { test } = item, keep = (p) => !test || test({ x: p[0], y: p[1] });
    let lines = [];
    if (item.draws == "curve") {
      const along = item.over == "x", range = along ? xs : ys;
      const value = (v) => { const s = along ? { x: v } : { y: v }, w = item.run(s); if (test && !test(along ? { x: v, y: w } : { x: w, y: v })) return NaN; return w; };
      lines = sampleCurve(value, range[0], range[1], Math.ceil(along ? width : height), along ? tall : wide);
      if (!along) lines = lines.map((l) => l.map(([a, b]) => [b, a]));
    } else if (item.draws == "path") lines = samplePath((t) => { const p = item.at({ t }); return keep(p) ? p : [NaN, NaN]; }, item.t.from({}), item.t.to({}), 1500);
    else if (item.draws == "polar") {
      const from = item.theta.from({}), to = item.theta.to({});
      lines = samplePath((a) => { const r = item.run({ theta: a }), p = [r * Math.cos(a), r * Math.sin(a)]; return keep(p) ? p : [NaN, NaN]; }, from, to, Math.min(6000, Math.ceil((to - from) * 160)), Math.max(wide, tall) * 4);
    } else if (item.draws == "point") { const p = item.at({}); if (p.every(Number.isFinite) && keep(p)) out.push({ item, point: p }); continue; }
    else if (item.draws == "implicit") lines = sampleZero(item.implicit, xs, ys, Math.ceil(width / 4), Math.ceil(height / 4), test).map(([a, b, c, d]) => [[a, b], [c, d]]);
    else if (item.draws == "area") {
      const edges = item.pairs.map((pair, n) => ({ strict: pair.strict, lines: sampleZero(pair.f, xs, ys, Math.ceil(width / 4), Math.ceil(height / 4), (s) => item.pairs.every((o, m) => m == n || o.f(s) >= 0) && (!test || test(s))).map(([a, b, c, d]) => [[a, b], [c, d]]) }));
      out.push({ item, edges, inside: (s) => item.pairs.every((p) => (p.strict ? p.f(s) > 0 : p.f(s) >= 0)) && (!test || test(s)) });
      continue;
    } else continue;
    out.push({ item, lines });
  }
  return out;
}

/** Draws a 2D graph, and returns what was traced, for pointing at it. */
export function draw2D(ctx, graph, view, width, height, dark) {
  const f = frame(view, width, height), c = ink(dark);
  ctx.save();
  ctx.fillStyle = c.page;
  ctx.fillRect(0, 0, width, height);
  grid2D(ctx, f, c);
  const traces = trace2D(graph, f);
  for (const { item, inside } of traces) if (inside) shade(ctx, f, inside, c[colorOf(item)]);
  ctx.lineJoin = ctx.lineCap = "round";
  const stroke = (lines) => {
    ctx.beginPath();
    const far = (v) => Math.max(-1e5, Math.min(1e5, v)); // canvases give up on enormous numbers
    for (const line of lines) line.forEach(([x, y], n) => { const a = far(f.px(x)), b = far(f.py(y)); if (n) ctx.lineTo(a, b); else ctx.moveTo(a, b); });
    ctx.stroke();
  };
  for (const { item, lines, edges, point } of traces) {
    ctx.strokeStyle = ctx.fillStyle = c[colorOf(item)];
    ctx.lineWidth = 2.2;
    if (lines) stroke(lines);
    if (edges) for (const edge of edges) { ctx.lineWidth = 1.6; ctx.setLineDash(edge.strict ? [6, 5] : []); stroke(join(edge.lines)); ctx.setLineDash([]); }
    if (point) { ctx.beginPath(); ctx.arc(f.px(point[0]), f.py(point[1]), 4.5, 0, 7); ctx.fill(); }
  }
  ctx.restore();
  return { f, traces };
}

/** Joins short segments that meet into longer lines, so dashes come out even. */
function join(segments) {
  const key = ([x, y]) => `${x.toPrecision(7)},${y.toPrecision(7)}`, ends = new Map(), left = new Set(segments);
  for (const s of segments) for (const p of s) { const k = key(p); if (!ends.has(k)) ends.set(k, []); ends.get(k).push(s); }
  const out = [];
  for (const start of segments) {
    if (!left.delete(start)) continue;
    const line = [...start];
    for (const atEnd of [true, false]) {
      for (;;) {
        const tip = atEnd ? line[line.length - 1] : line[0], next = ends.get(key(tip)).find((s) => left.has(s));
        if (!next) break;
        left.delete(next);
        const other = key(next[0]) == key(tip) ? next[1] : next[0];
        if (atEnd) line.push(other); else line.unshift(other);
      }
    }
    out.push(line);
  }
  return out;
}

function grid2D(ctx, f, c) {
  const { width, height } = f, stepX = tickStep(f.xs[1] - f.xs[0], width / 70), stepY = f.sx == f.sy ? stepX : tickStep(f.ys[1] - f.ys[0], height / 50);
  const line = (a, b, d, e) => { ctx.beginPath(); ctx.moveTo(a, b); ctx.lineTo(d, e); ctx.stroke(); };
  const crisp = (v) => Math.round(v) + 0.5;
  ctx.lineWidth = 1;
  for (const [fine, color] of [[5, c.line], [1, c.strong]]) {
    ctx.strokeStyle = color;
    for (const x of ticks(f.xs, stepX / fine)) line(crisp(f.px(x)), 0, crisp(f.px(x)), height);
    for (const y of ticks(f.ys, stepY / fine)) line(0, crisp(f.py(y)), width, crisp(f.py(y)));
  }
  const ax = f.px(0), ay = f.py(0);
  ctx.strokeStyle = c.axis;
  ctx.lineWidth = 1.4;
  if (ax >= 0 && ax <= width) line(crisp(ax), 0, crisp(ax), height);
  if (ay >= 0 && ay <= height) line(0, crisp(ay), width, crisp(ay));
  // Numbers sit beside the axes, or at the edge when an axis is out of view.
  ctx.font = FONT;
  const label = (text, x, y, align, base) => {
    ctx.textAlign = align; ctx.textBaseline = base;
    ctx.lineWidth = 4; ctx.strokeStyle = c.page; ctx.lineJoin = "round"; ctx.strokeText(text, x, y);
    ctx.fillStyle = c.text; ctx.fillText(text, x, y);
  };
  const row = Math.max(3, Math.min(height - 17, ay + 5)), column = Math.max(28, Math.min(width - 4, ax - 6));
  for (const x of ticks(f.xs, stepX)) if (x != 0 && f.px(x) > 12 && f.px(x) < width - 12) label(tickLabel(x, stepX), f.px(x), row, "center", "top");
  for (const y of ticks(f.ys, stepY)) if (y != 0 && f.py(y) > 8 && f.py(y) < height - 8) label(tickLabel(y, stepY), column, f.py(y), "right", "middle");
  if (ax >= 8 && ax <= width && ay >= 0 && ay <= height - 12) label("0", ax - 6, ay + 5, "right", "top");
}

function shade(ctx, f, inside, color) {
  const size = 2, w = Math.ceil(f.width / size), h = Math.ceil(f.height / size), [r, g, b] = rgb(color), s = { x: 0, y: 0 };
  const image = new ImageData(w, h), { data } = image;
  for (let j = 0, n = 0; j < h; j++) {
    s.y = f.y((j + 0.5) * size);
    for (let i = 0; i < w; i++, n += 4) { s.x = f.x((i + 0.5) * size); if (inside(s)) { data[n] = r; data[n + 1] = g; data[n + 2] = b; data[n + 3] = 46; } }
  }
  const layer = document.createElement("canvas");
  layer.width = w; layer.height = h;
  layer.getContext("2d").putImageData(image, 0, 0);
  ctx.drawImage(layer, 0, 0, w * size, h * size);
}
const rgb = (hex) => [1, 3, 5].map((n) => parseInt(hex.slice(n, n + 2), 16));

/** The curve or point nearest to a place on the canvas, within reach: {item, x, y}. */
export function nearest({ f, traces }, px, py, reach = 18) {
  let best = null, least = reach;
  const consider = (item, x, y) => { const d = Math.hypot(f.px(x) - px, f.py(y) - py); if (d < least) { least = d; best = { item, x, y }; } };
  for (const { item, lines, point } of traces) {
    if (point) consider(item, ...point);
    for (const line of lines || []) for (let n = 0; n + 1 < line.length; n++) {
      const [a, b] = line[n], [c, d] = line[n + 1], ax = f.px(a), ay = f.py(b), vx = f.px(c) - ax, vy = f.py(d) - ay, l = vx * vx + vy * vy;
      if (Math.min(ax, ax + vx) > px + reach || Math.max(ax, ax + vx) < px - reach) continue;
      const t = l ? Math.max(0, Math.min(1, ((px - ax) * vx + (py - ay) * vy) / l)) : 0;
      consider(item, a + (c - a) * t, b + (d - b) * t);
    }
  }
  if (best && best.item.draws == "curve") { // exactly on the curve, at the nearest place across
    const along = best.item.over == "x", v = along ? best.x : best.y, w = best.item.run(along ? { x: v } : { y: v });
    if (Number.isFinite(w)) { if (along) best.y = w; else best.x = w; }
  }
  return best;
}
export function mark(ctx, { f }, hit, dark) {
  const c = ink(dark), x = f.px(hit.x), y = f.py(hit.y), show = (n) => String(Number(n.toPrecision(4))).replace("-", "−"), text = `(${show(hit.x)}, ${show(hit.y)})`;
  ctx.save();
  ctx.fillStyle = c[colorOf(hit.item)]; ctx.strokeStyle = c.page; ctx.lineWidth = 2;
  ctx.beginPath(); ctx.arc(x, y, 5, 0, 7); ctx.fill(); ctx.stroke();
  ctx.font = "500 12px -apple-system, sans-serif";
  const w = ctx.measureText(text).width + 14, left = Math.max(4, Math.min(f.width - w - 4, x + 10)), top = y > 34 ? y - 30 : y + 10;
  ctx.fillStyle = c.page; ctx.strokeStyle = c.strong; ctx.lineWidth = 1;
  ctx.beginPath(); ctx.roundRect(left, top, w, 21, 6); ctx.fill(); ctx.stroke();
  ctx.fillStyle = dark ? "#ececee" : "#1f1f23"; ctx.textAlign = "left"; ctx.textBaseline = "middle"; ctx.fillText(text, left + 7, top + 11);
  ctx.restore();
}

/** A height range that shows the curves over the current width. */
export function fitHeights(graph, view, width, height) {
  const f = frame(view, width, height), values = [];
  for (const item of visible(graph)) {
    if (item.draws == "curve" && item.over == "x") for (let n = 0; n <= 400; n++) { const x = view.x[0] + ((view.x[1] - view.x[0]) * n) / 400, y = item.run({ x }); if (Number.isFinite(y) && (!item.test || item.test({ x, y }))) values.push(y); }
    else if (item.draws == "point") values.push(item.at({})[1]);
    else if (item.draws == "path" || item.draws == "polar") for (const t of trace2D({ items: [item] }, f)) for (const l of t.lines) for (const p of l) values.push(p[1]);
  }
  const all = values.filter(Number.isFinite).sort((a, b) => a - b);
  if (!all.length) return null;
  // Leaves out the few enormous values near a pole, which would flatten everything else.
  const at = (p) => all[Math.round(p * (all.length - 1))];
  let low = all[0], high = all[all.length - 1];
  const core = at(0.95) - at(0.05);
  if (core > 0 && high - low > core * 20) { low = at(0.05); high = at(0.95); }
  const room = (high - low || Math.abs(high) || 2) * 0.1;
  return [low - room, high + room];
}

// MARK: 3D

/** Turns a place in the cube into a place on screen (from -1 to 1, up is positive) and how far away it is. */
export function camera(view) {
  const a = (view.turn * Math.PI) / 180, b = (view.tilt * Math.PI) / 180, ca = Math.cos(a), sa = Math.sin(a), cb = Math.cos(b), sb = Math.sin(b), away = 4.8, zoom = 2;
  const right = [ca, -sa, 0], back = [sa * cb, ca * cb, -sb], up = [sa * sb, ca * sb, cb];
  const dot = (m, p) => m[0] * p[0] + m[1] * p[1] + m[2] * p[2];
  return {
    right, up, back, away, zoom,
    project: (p) => { const d = away + dot(back, p); return { x: (zoom * dot(right, p)) / d, y: (zoom * dot(up, p)) / d, d }; },
  };
}

export function buildScene(graph, view, quick = false) {
  const meshes = [], size = quick ? 24 : 44, fine = quick ? 40 : 72;
  for (const item of visible(graph)) {
    const { test } = item;
    let mesh = null;
    if (item.draws == "surface") mesh = surfaceMesh(item.run, view, test, fine);
    else if (item.draws == "patch") mesh = patchMesh(item.at, item.u, item.v, view, test, fine);
    else if (item.implicit) mesh = zeroMesh(item.implicit, view, test, size);
    else if (item.draws == "path") mesh = tubeMesh(samplePath((t) => { const p = item.at({ t }); if (p.length < 3) p.push(0); return test && !test({ x: p[0], y: p[1], z: p[2] }) ? [NaN] : p; }, item.t.from({}), item.t.to({}), 500), view);
    else if (item.draws == "point") { const p = item.at({}); if (p.every(Number.isFinite)) mesh = ballMesh(p.length < 3 ? [...p, 0] : p, view); }
    if (mesh?.points.length) meshes.push({ points: new Float32Array(mesh.points), normals: new Float32Array(mesh.normals), lines: new Float32Array(mesh.lines), color: colorOf(item) });
  }
  return { meshes, buffers: null };
}

const VERTEX = `attribute vec3 p; attribute vec3 n; uniform vec3 R, U, B; uniform vec4 k; varying vec3 at; varying vec3 side;
void main() { float d = k.x + dot(B, p); at = p; side = vec3(dot(R, n), dot(U, n), dot(B, n)); gl_Position = vec4(k.y * dot(R, p) / k.z, k.y * dot(U, p) / k.w, d * 1.105 - 1.05, d); }`;
const FRAGMENT = `precision highp float; uniform vec4 color; uniform float lit; varying vec3 at; varying vec3 side;
void main() { if (max(max(abs(at.x), abs(at.y)), abs(at.z)) > 1.0005) discard;
  float l = 1.0; if (lit > 0.5) { vec3 m = normalize(side); if (m.z > 0.0) m = -m; float s = max(dot(m, normalize(vec3(-0.35, 0.65, -0.7))), 0.0); l = 0.52 + 0.5 * s; float g = pow(s, 24.0) * 0.16; gl_FragColor = vec4(color.rgb * l + g, color.a); } else gl_FragColor = color;
  gl_FragColor.rgb *= gl_FragColor.a; }`;

// One drawing surface for every graph: pages may have only a few, and a note may have many graphs.
let shared = null;
function drawing() {
  if (shared && !shared.gl.isContextLost()) return shared;
  const canvas = document.createElement("canvas"), gl = canvas.getContext("webgl", { antialias: true, alpha: true, premultipliedAlpha: true, preserveDrawingBuffer: true });
  if (!gl) return null;
  const program = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, VERTEX], [gl.FRAGMENT_SHADER, FRAGMENT]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source); gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) { console.error(gl.getShaderInfoLog(shader)); return null; }
    gl.attachShader(program, shader);
  }
  gl.bindAttribLocation(program, 0, "p"); gl.bindAttribLocation(program, 1, "n");
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
  const at = Object.fromEntries(["R", "U", "B", "k", "color", "lit"].map((n) => [n, gl.getUniformLocation(program, n)]));
  return (shared = { canvas, gl, program, at, loose: gl.createBuffer() });
}

export function freeScene(scene) {
  if (scene?.buffers && scene.buffers.gl == shared?.gl) for (const b of scene.buffers.all) shared.gl.deleteBuffer(b);
  if (scene) scene.buffers = null;
}

/** Draws a 3D graph. Returns false if this Mac can't. */
export function draw3D(ctx, scene, view, width, height, dark, scale = 2) {
  const c = ink(dark), d = drawing();
  ctx.save();
  ctx.fillStyle = c.page;
  ctx.fillRect(0, 0, width, height);
  if (!d) { ctx.restore(); return false; }
  const { gl, canvas, at } = d, W = Math.round(width * scale), H = Math.round(height * scale), cam = camera(view), small = Math.min(width, height * 1.25);
  if (canvas.width != W || canvas.height != H) { canvas.width = W; canvas.height = H; }
  const lift = height * 0.035; // the corner nearest to the viewer reaches further down than anything reaches up
  gl.viewport(0, Math.round(lift * scale), W, H);
  gl.clearColor(0, 0, 0, 0);
  gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
  gl.enable(gl.DEPTH_TEST); gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.useProgram(d.program);
  gl.uniform3fv(at.R, cam.right); gl.uniform3fv(at.U, cam.up); gl.uniform3fv(at.B, cam.back);
  gl.uniform4f(at.k, cam.away, cam.zoom, width / small, height / small);
  const paint = (hex, alpha, lit) => { const [r, g, b] = rgb(hex); gl.uniform4f(at.color, r / 255, g / 255, b / 255, alpha); gl.uniform1f(at.lit, lit ? 1 : 0); };
  gl.enableVertexAttribArray(0);

  if (scene.buffers?.gl != gl) {
    const make = (data) => { const b = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, b); gl.bufferData(gl.ARRAY_BUFFER, data, gl.STATIC_DRAW); return b; };
    const list = scene.meshes.map((m) => ({ ...m, p: make(m.points), n: make(m.normals), l: make(m.lines) }));
    scene.buffers = { gl, list, all: list.flatMap((m) => [m.p, m.n, m.l]) };
  }
  gl.enable(gl.POLYGON_OFFSET_FILL);
  gl.polygonOffset(1.5, 2);
  gl.enableVertexAttribArray(1);
  for (const m of scene.buffers.list) {
    gl.bindBuffer(gl.ARRAY_BUFFER, m.p); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    gl.bindBuffer(gl.ARRAY_BUFFER, m.n); gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 0, 0);
    paint(c[m.color], 1, true);
    gl.drawArrays(gl.TRIANGLES, 0, m.points.length / 3);
  }
  gl.disable(gl.POLYGON_OFFSET_FILL);
  gl.disableVertexAttribArray(1);
  gl.vertexAttrib3f(1, 0, 0, 1);
  for (const m of scene.buffers.list) {
    if (!m.lines.length) continue;
    gl.bindBuffer(gl.ARRAY_BUFFER, m.l); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    paint("#000000", dark ? 0.32 : 0.2, false);
    gl.drawArrays(gl.LINES, 0, m.lines.length / 3);
  }
  const loose = (points, hex, alpha) => {
    gl.bindBuffer(gl.ARRAY_BUFFER, d.loose);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(points), gl.DYNAMIC_DRAW);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 0, 0);
    paint(hex, alpha, false);
    gl.drawArrays(gl.LINES, 0, points.length / 3);
  };
  const to = (name, v) => ((v - view[name][0]) / (view[name][1] - view[name][0])) * 2 - 1;
  const steps = Object.fromEntries(["x", "y", "z"].map((n) => [n, tickStep(view[n][1] - view[n][0], 5)]));
  const floor = [], edges = [], axes = [];
  for (const x of ticks(view.x, steps.x)) floor.push(to("x", x), -1, -1, to("x", x), 1, -1);
  for (const y of ticks(view.y, steps.y)) floor.push(-1, to("y", y), -1, 1, to("y", y), -1);
  for (const a of [-1, 1]) for (const b of [-1, 1]) edges.push(-1, a, b, 1, a, b, a, -1, b, a, 1, b, a, b, -1, a, b, 1);
  const zero = ["x", "y", "z"].map((n) => to(n, 0));
  [0, 1, 2].forEach((k) => {
    if (zero.some((v, j) => j != k && Math.abs(v) > 1)) return;
    const a = [...zero], b = [...zero];
    a[k] = -1; b[k] = 1; axes.push(...a, ...b);
  });
  loose(floor, c.axis, 0.35); loose(edges, c.axis, 0.45);
  if (axes.length) loose(axes, dark ? "#ffffff" : "#000000", 0.55);
  ctx.drawImage(canvas, 0, 0, width, height);

  // Numbers, along the edges nearest to the viewer.
  const spot = (p) => { const q = cam.project(p); return { x: width / 2 + (q.x * small) / 2, y: height / 2 - lift - (q.y * small) / 2, d: q.d }; };
  const middle = spot([0, 0, -1]);
  const label = (text, p, push, strong) => {
    const s = spot(p), dx = s.x - middle.x, dy = s.y - middle.y, l = Math.hypot(dx, dy) || 1;
    ctx.font = strong ? "italic 600 14px Georgia, serif" : FONT;
    ctx.textAlign = "center"; ctx.textBaseline = "middle";
    ctx.lineWidth = 3; ctx.lineJoin = "round"; ctx.strokeStyle = c.page;
    const x = s.x + (push[0] ?? dx / l) * 14 * (strong ? 2.3 : 1), y = s.y + (push[1] ?? dy / l) * 12 * (strong ? 2.3 : 1);
    ctx.strokeText(text, x, y);
    ctx.fillStyle = strong ? (dark ? "#e4e4e8" : "#33333a") : c.text;
    ctx.fillText(text, x, y);
  };
  const near = (a, b) => (cam.project(a).d < cam.project(b).d ? a : b), sideY = near([0, -1, -1], [0, 1, -1])[1], sideX = near([-1, 0, -1], [1, 0, -1])[0];
  for (const x of ticks(view.x, steps.x)) label(tickLabel(x, steps.x), [to("x", x), sideY, -1], []);
  for (const y of ticks(view.y, steps.y)) label(tickLabel(y, steps.y), [sideX, to("y", y), -1], []);
  label("x", [0, sideY, -1], [], true); label("y", [sideX, 0, -1], [], true);
  if (Math.abs(view.tilt) < 80) {
    const corner = [[-1, -1], [-1, 1], [1, -1], [1, 1]].sort((a, b) => spot([...a, 0]).x - spot([...b, 0]).x)[0];
    for (const z of ticks(view.z, steps.z)) if (Math.abs(to("z", z) + 1) > 0.08) label(tickLabel(z, steps.z), [...corner, to("z", z)], [-1, 0]);
    label("z", [...corner, 0], [-1, 0], true);
  }
  ctx.restore();
  return true;
}
