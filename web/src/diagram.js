// A diagram block: boxes and the lines between them, moved, joined and written on with the mouse and the keyboard.
import { parseDiagram, writeDiagram, placeNodes, drawDiagram, edgeLines, boxOf, bounds, newID, SHAPES, COLORS, diagramHTML } from "./diagram-model.js";
import { tool, dragHeight } from "./graph.js";
export { diagramHTML };

const GRID = 10, HEIGHT = 360;
const snap = (v) => Math.round(v / GRID) * GRID;
const make = (parent, tag, className, text) => { const el = parent.appendChild(document.createElement(tag)); if (className) el.className = className; if (text != null) el.textContent = text; return el; };

export class DiagramBlock {
  constructor(dom, source, api) {
    this.dom = dom; this.api = api; this.source = null; this.selected = new Set(); this.pan = { x: 0, y: 0 }; this.scale = 1; this.shape = "box"; this.fitted = true;
    const bar = make(dom, "div", "embed-bar");
    make(bar, "span", "embed-name", "Diagram");
    tool(bar, "+ Add", "Add a box (or double-click an empty place)", () => this.addHere());
    this.shapes = make(bar, "select", "embed-select");
    this.shapes.title = "Shape";
    for (const [id, label] of SHAPES) this.shapes.add(new Option(label, id));
    this.shapes.addEventListener("change", () => { this.shape = this.shapes.value; this.change((n) => { n.shape = this.shape; n.w = n.h = null; }, null); this.stage.focus(); });
    // For what is selected. It floats over the diagram, so it can come and go without moving it.
    this.tools = document.createElement("div");
    this.tools.className = "embed-bar dg-tools";
    this.colors = make(this.tools, "span", "embed-colors");
    for (const color of COLORS) tool(this.colors, "", color, () => { this.change((n) => { n.color = color; }, (e) => { e.color = color; }); }, "dg-swatch " + color);
    this.arrows = make(this.tools, "select", "embed-select");
    this.arrows.title = "Arrow";
    for (const [id, label] of [["->", "→ one way"], ["<->", "↔ both ways"], ["--", "— no arrow"]]) this.arrows.add(new Option(label, id));
    this.arrows.addEventListener("change", () => { this.change(null, (e) => { e.arrow = this.arrows.value; }); this.stage.focus(); });
    this.dashes = tool(this.tools, "Dashed", "Dashed line", () => { const on = this.edges().every((e) => e.dashed); this.change(null, (e) => { e.dashed = !on; }); });
    tool(this.tools, "Delete", "Delete what is selected", () => this.deleteSelected());
    make(bar, "span", "grow");
    tool(bar, "−", "Zoom out", () => this.zoom(1 / 1.25));
    tool(bar, "+", "Zoom in", () => this.zoom(1.25));
    tool(bar, "Fit", "Show all of it", () => { this.fit(); this.draw(); });
    tool(bar, "Edit as text", "Show this diagram's text", () => api.edit());
    tool(bar, "✕", "Remove this diagram (Undo brings it back)", () => api.remove(), "embed-remove");
    this.stage = make(dom, "div", "dg-stage");
    this.stage.tabIndex = 0;
    this.stage.setAttribute("aria-label", "Diagram");
    dom.append(this.tools);
    this.hint = make(dom, "div", "dg-hint");
    const grip = make(dom, "div", "embed-grip");
    grip.title = "Drag to change the height";
    dragHeight(grip, () => this.height, (height, done) => { this.model.height = height; this.stage.style.height = height + "px"; if (done) this.save(); api.resized(); });
    this.pointer();
    this.stage.addEventListener("keydown", (e) => this.key(e));
    this.watcher = new ResizeObserver(() => { if (this.fitted) this.fit(); this.draw(); });
    this.watcher.observe(this.stage);
    this.update(source);
  }
  destroy() { this.gone = true; this.finishText(false); this.watcher.disconnect(); }
  shown() { if (this.fitted) this.fit(); this.draw(); }
  focus() { this.stage.focus(); }
  get height() { return this.model.height || HEIGHT; }

  update(source) {
    if (source === this.source) return;
    this.finishText(false);
    this.source = source;
    this.model = parseDiagram(source);
    placeNodes(this.model); // written to the note with the next change made here
    for (const key of [...this.selected]) if (!this.has(key)) this.selected.delete(key);
    this.stage.style.height = this.height + "px";
    if (this.fitted) this.fit();
    this.draw();
  }
  save(name = "diagram") {
    this.source = writeDiagram(this.model);
    this.api.write(this.source, name);
  }
  has(key) { return key[0] == "n" ? this.model.nodes.some((n) => "n:" + n.id == key) : Number(key.slice(2)) < this.model.edges.length; }
  nodes() { return this.model.nodes.filter((n) => this.selected.has("n:" + n.id)); }
  edges() { return this.model.edges.filter((_, i) => this.selected.has("e:" + i)); }
  node(id) { return this.model.nodes.find((n) => n.id == id); }

  // MARK: drawing

  draw() {
    if (this.gone) return;
    const { x, y } = this.pan, s = this.scale, link = this.drag?.kind == "link" ? this.drag : null;
    let extra = "";
    if (link?.at) extra += `<path class="dg-link" d="M${link.start.x} ${link.start.y} L${link.at.x} ${link.at.y}"/>`;
    if (this.drag?.kind == "area" && this.drag.box) { const b = this.drag.box; extra += `<rect class="dg-area" x="${b.x}" y="${b.y}" width="${b.w}" height="${b.h}"/>`; }
    const over = link ? link.over : this.over, around = over && this.node(over);
    if (around && !this.drag) extra += this.handles(around);
    if (link?.over) { const b = boxOf(around); extra += `<rect class="dg-target" x="${b.x - 4}" y="${b.y - 4}" width="${b.w + 8}" height="${b.h + 8}" rx="8"/>`; }
    const only = this.nodes();
    if (only.length == 1 && this.selected.size == 1 && !link) { const b = boxOf(only[0]); extra += `<rect class="dg-size" data-size="${only[0].id}" x="${b.x + b.w - 5}" y="${b.y + b.h - 5}" width="10" height="10" rx="2"/>`; }
    const line = this.selected.size == 1 && this.edges().length == 1 ? Number([...this.selected][0].slice(2)) : -1;
    if (line >= 0 && !link) { const l = edgeLines(this.model)[line]; for (const end of ["start", "end"]) extra += `<circle class="dg-end" data-end="${end}" data-of="${line}" cx="${l[end].x}" cy="${l[end].y}" r="6"/>`; }
    this.stage.style.backgroundPosition = `${x}px ${y}px`;
    this.stage.style.backgroundSize = `${GRID * 2 * s}px ${GRID * 2 * s}px`;
    let svg = this.stage.querySelector("svg");
    if (!svg) { this.stage.insertAdjacentHTML("afterbegin", '<svg class="dg"></svg>'); svg = this.stage.querySelector("svg"); }
    svg.innerHTML = `<g transform="translate(${x} ${y}) scale(${s})">${drawDiagram(this.model, { selected: this.selected, editing: this.writing?.key })}${extra}</g>`;

    const nodes = this.nodes(), edges = this.edges();
    this.shapes.value = nodes[0]?.shape || this.shape;
    this.arrows.hidden = this.dashes.hidden = !edges.length;
    if (edges.length) { this.arrows.value = edges[0].arrow; this.dashes.classList.toggle("on", edges.every((e) => e.dashed)); }
    this.tools.hidden = !this.selected.size || !!this.drag?.moved;
    this.hint.textContent = this.model.nodes.length ? "" : "Double-click to add a box. Drag from the dot on a box's side to connect it.";
  }
  handles(node) {
    const b = boxOf(node);
    return [[b.x + b.w / 2, b.y], [b.x + b.w, b.y + b.h / 2], [b.x + b.w / 2, b.y + b.h], [b.x, b.y + b.h / 2]].map(([x, y]) => `<circle class="dg-dot" data-from="${node.id}" cx="${x}" cy="${y}" r="5.5"/>`).join("");
  }
  /** Shows everything, no larger than life. */
  fit() {
    this.fitted = true;
    const b = bounds(this.model), w = this.stage.clientWidth, h = this.stage.clientHeight;
    if (!w || !h) return;
    if (!b) { this.scale = 1; this.pan = { x: 0, y: 0 }; return; }
    this.scale = Math.max(0.1, Math.min(1, (w - 40) / b.w, (h - 40) / b.h));
    this.pan = { x: Math.round((w - b.w * this.scale) / 2 - b.x * this.scale), y: Math.round((h - b.h * this.scale) / 2 - b.y * this.scale) };
  }
  zoom(by, px = this.stage.clientWidth / 2, py = this.stage.clientHeight / 2) {
    const s = Math.max(0.1, Math.min(4, this.scale * by)), k = s / this.scale;
    this.finishText();
    this.pan = { x: px - (px - this.pan.x) * k, y: py - (py - this.pan.y) * k };
    this.scale = s;
    this.fitted = false;
    this.draw();
  }
  /** A mouse position in the diagram's own units. */
  place(e) { const box = this.stage.getBoundingClientRect(); return { x: (e.clientX - box.left - this.pan.x) / this.scale, y: (e.clientY - box.top - this.pan.y) / this.scale }; }
  nodeAt({ x, y }, reach = 0) {
    return this.model.nodes.findLast((n) => { const b = boxOf(n); return x >= b.x - reach && x <= b.x + b.w + reach && y >= b.y - reach && y <= b.y + b.h + reach; });
  }

  // MARK: changing

  change(node, edge) {
    if (!this.selected.size) return;
    if (node) this.nodes().forEach(node);
    if (edge) this.edges().forEach(edge);
    this.save(); this.draw();
  }
  /** Adds a node with its middle at a place, ready for its text. */
  add(at, from = null) {
    const node = { id: newID(this.model), text: "", x: 0, y: 0, w: null, h: null, shape: this.shape, color: "gray" }, { w, h } = boxOf(node);
    node.x = snap(at.x - w / 2); node.y = snap(at.y - h / 2);
    this.model.nodes.push(node);
    if (from) this.model.edges.push({ from, to: node.id, arrow: "->", text: "", dashed: false, color: "gray" });
    this.selected = new Set(["n:" + node.id]);
    this.fitted = false;
    this.save(); this.draw();
    this.write("n:" + node.id);
    return node;
  }
  addHere() {
    const at = { x: (this.stage.clientWidth / 2 - this.pan.x) / this.scale, y: (this.stage.clientHeight / 2 - this.pan.y) / this.scale };
    while (this.model.nodes.some((n) => { const b = boxOf(n); return Math.abs(b.x + b.w / 2 - at.x) < 30 && Math.abs(b.y + b.h / 2 - at.y) < 30; })) { at.x += 40; at.y += 40; }
    this.add(at);
  }
  connect(from, to) {
    this.model.edges.push({ from, to, arrow: "->", text: "", dashed: false, color: "gray" });
    this.selected = new Set(["e:" + (this.model.edges.length - 1)]);
    this.save();
  }
  deleteSelected() {
    if (!this.selected.size) return;
    const gone = new Set(this.nodes().map((n) => n.id)), lines = new Set(this.edges());
    this.model.nodes = this.model.nodes.filter((n) => !gone.has(n.id));
    this.model.edges = this.model.edges.filter((e) => !lines.has(e) && !gone.has(e.from) && !gone.has(e.to));
    this.selected.clear();
    this.over = null;
    this.save(); this.draw();
    this.stage.focus();
  }
  duplicate() {
    const copies = new Map();
    for (const n of this.nodes()) { const copy = { ...n, id: newID(this.model), x: n.x + 30, y: n.y + 30 }; this.model.nodes.push(copy); copies.set(n.id, copy.id); }
    if (!copies.size) return;
    for (const e of [...this.model.edges]) if (copies.has(e.from) && copies.has(e.to)) this.model.edges.push({ ...e, from: copies.get(e.from), to: copies.get(e.to) });
    this.selected = new Set([...copies.values()].map((id) => "n:" + id));
    this.save(); this.draw();
  }
  key(e) {
    if (e.target != this.stage || e.isComposing) return;
    const step = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] }[e.key];
    if (e.key == "Backspace" || e.key == "Delete") { e.preventDefault(); this.deleteSelected(); }
    else if (step && this.nodes().length) { e.preventDefault(); const by = e.shiftKey ? 1 : GRID; for (const n of this.nodes()) { n.x += step[0] * by; n.y += step[1] * by; } this.save("diagram.move"); this.draw(); }
    else if (e.key == "Enter" && this.selected.size == 1) { e.preventDefault(); this.write([...this.selected][0]); }
    else if (e.key == "Escape") { e.preventDefault(); if (this.selected.size) { this.selected.clear(); this.draw(); } else this.api.leave(); }
    else if (e.key == "d" && e.metaKey) { e.preventDefault(); this.duplicate(); }
  }
  /** Menu commands while the diagram has the keyboard. */
  command(name) {
    if (name == "undo" || name == "redo") return "note";
    if (name == "selectAll") { this.selected = new Set([...this.model.nodes.map((n) => "n:" + n.id), ...this.model.edges.map((_, i) => "e:" + i)]); this.draw(); }
    return true;
  }

  // MARK: writing on a node or a line

  write(key) {
    this.finishText();
    const node = key[0] == "n" && this.node(key.slice(2)), edge = !node && this.model.edges[Number(key.slice(2))], target = node || edge;
    if (!target) return;
    const area = make(this.stage, "textarea", "dg-text");
    area.value = target.text;
    area.spellcheck = true;
    this.writing = { key, target, area };
    const size = () => {
      const s = this.scale, b = node ? boxOf({ ...node, text: area.value }) : (({ middle }) => ({ x: middle.x - 80, y: middle.y - 16, w: 160, h: 32 }))(edgeLines(this.model)[Number(key.slice(2))]);
      const rows = area.value.split("\n").length;
      Object.assign(area.style, { left: b.x * s + this.pan.x + "px", width: b.w * s + "px", fontSize: 14 * s + "px", lineHeight: 19 * s + "px" });
      area.style.height = "0px";
      const tall = Math.max(19 * s * rows, area.scrollHeight);
      area.style.height = tall + "px";
      area.style.top = (b.y + b.h / 2) * s + this.pan.y - tall / 2 + "px";
    };
    area.addEventListener("input", size);
    area.addEventListener("blur", () => this.finishText());
    area.addEventListener("keydown", (e) => {
      if (e.isComposing) return;
      if ((e.key == "Enter" && !e.shiftKey) || e.key == "Escape" || e.key == "Tab") { e.preventDefault(); this.finishText(); this.stage.focus(); }
      e.stopPropagation();
    });
    this.draw();
    size();
    area.focus({ preventScroll: true });
    area.select();
  }
  finishText(keep = true) {
    if (!this.writing) return;
    const { area, target } = this.writing, text = area.value.replace(/[ \t]+$/gm, "").trim();
    this.writing = null;
    area.remove();
    if (keep && text != target.text) { target.text = text; this.save("diagram.text"); }
    if (!this.gone) this.draw();
  }

  // MARK: the mouse

  pointer() {
    const { stage } = this;
    const hit = (e) => {
      const at = (name) => e.target.closest?.(`[data-${name}]`);
      const size = at("size"), end = at("end"), dot = at("from"), node = at("node"), edge = at("edge");
      return size ? { kind: "size", id: size.dataset.size } : end ? { kind: "end", end: end.dataset.end, of: Number(end.dataset.of) } : dot ? { kind: "link", from: dot.dataset.from } : node ? { kind: "node", id: node.dataset.node } : edge ? { kind: "edge", index: Number(edge.dataset.edge) } : { kind: "stage" };
    };
    stage.addEventListener("pointerdown", (e) => {
      if (e.button || e.target.closest?.("textarea")) return;
      e.preventDefault();
      this.finishText();
      stage.focus({ preventScroll: true });
      stage.setPointerCapture(e.pointerId);
      const on = hit(e), start = this.place(e), key = on.kind == "node" ? "n:" + on.id : on.kind == "edge" ? "e:" + on.index : null;
      this.drag = { on, kind: on.kind, first: { x: e.clientX, y: e.clientY }, origin: start, moved: false };
      const d = this.drag;
      if (key) {
        if (e.shiftKey) { if (this.selected.has(key)) this.selected.delete(key); else this.selected.add(key); }
        else if (!this.selected.has(key)) this.selected = new Set([key]);
        else d.single = key; // a click, not a drag, leaves only this one selected
        d.boxes = this.nodes().map((n) => ({ n, x: n.x, y: n.y }));
      } else if (on.kind == "size") { const n = this.node(on.id); d.node = n; d.box = boxOf(n); }
      else if (on.kind == "link") { d.from = on.from; d.start = start; }
      else if (on.kind == "end") { const edge = this.model.edges[on.of], l = edgeLines(this.model)[on.of]; Object.assign(d, { kind: "link", edge, end: on.end, start: on.end == "end" ? l.start : l.end }); }
      else if (e.shiftKey) d.kind = "area";
      else { d.pan = { ...this.pan }; if (this.selected.size) this.selected.clear(); }
      this.draw();
    });
    stage.addEventListener("pointermove", (e) => {
      const d = this.drag, at = this.place(e);
      if (!d) {
        const over = this.writing ? null : this.nodeAt(at, 9 / this.scale)?.id ?? null;
        if (over != this.over) { this.over = over; this.draw(); }
        return;
      }
      if (!d.moved && Math.hypot(e.clientX - d.first.x, e.clientY - d.first.y) < 4) return;
      d.moved = true;
      const dx = at.x - d.origin.x, dy = at.y - d.origin.y;
      if (d.kind == "node") for (const { n, x, y } of d.boxes) { n.x = snap(x + dx); n.y = snap(y + dy); }
      else if (d.kind == "size") { d.node.w = Math.max(40, snap(d.box.w + dx)); d.node.h = Math.max(30, snap(d.box.h + dy)); }
      else if (d.kind == "link") { d.at = at; d.over = this.nodeAt(at, 6)?.id ?? null; }
      else if (d.kind == "area") {
        d.box = { x: Math.min(d.origin.x, at.x), y: Math.min(d.origin.y, at.y), w: Math.abs(dx), h: Math.abs(dy) };
        this.selected = new Set(this.model.nodes.filter((n) => { const b = boxOf(n); return b.x < d.box.x + d.box.w && b.x + b.w > d.box.x && b.y < d.box.y + d.box.h && b.y + b.h > d.box.y; }).map((n) => "n:" + n.id));
      } else if (d.kind == "stage") { this.pan = { x: d.pan.x + e.clientX - d.first.x, y: d.pan.y + e.clientY - d.first.y }; this.fitted = false; }
      this.draw();
    });
    const up = () => {
      const d = this.drag;
      if (!d) return;
      this.drag = null;
      if (!d.moved) {
        if (d.single) this.selected = new Set([d.single]);
        // Found here and not with "dblclick": the first click redraws what was clicked, and then that isn't sent.
        const now = performance.now(), again = this.last && now - this.last.time < 450 && Math.hypot(d.first.x - this.last.x, d.first.y - this.last.y) < 6;
        this.last = again ? null : { time: now, ...d.first };
        if (again) { this.draw(); this.open(d.on, d.origin); return; }
      }
      else if (d.kind == "node" || d.kind == "size") { this.fitted = false; this.save("diagram.move"); }
      else if (d.kind == "link" && d.edge) { if (d.over) { d.edge[d.end == "end" ? "to" : "from"] = d.over; this.save(); } }
      else if (d.kind == "link") { if (d.over && d.over != d.from) this.connect(d.from, d.over); else if (d.over == d.from && this.outside(d)) this.connect(d.from, d.from); else if (!d.over) { this.add(d.at, d.from); return; } }
      this.draw();
    };
    stage.addEventListener("pointerup", up);
    stage.addEventListener("pointercancel", () => { this.drag = null; this.source = null; this.update(writeDiagram(this.model)); });
    stage.addEventListener("pointerleave", () => { if (this.over && !this.drag) { this.over = null; this.draw(); } });
    stage.addEventListener("wheel", (e) => {
      if (!e.ctrlKey && !e.metaKey) return;
      e.preventDefault();
      const box = stage.getBoundingClientRect();
      this.zoom(Math.exp(Math.max(-60, Math.min(60, -e.deltaY)) * 0.006), e.clientX - box.left, e.clientY - box.top);
    }, { passive: false });
    let last = 1;
    stage.addEventListener("gesturestart", (e) => { e.preventDefault(); last = 1; });
    stage.addEventListener("gesturechange", (e) => { e.preventDefault(); const box = stage.getBoundingClientRect(); this.zoom(e.scale / last, e.clientX - box.left, e.clientY - box.top); last = e.scale; });
  }
  /** A double-click: writes on what is there, or adds a box where there is nothing. */
  open(on, at) {
    if (on.kind == "edge") this.write("e:" + on.index);
    else if (on.kind == "stage") this.add(at);
    else if (on.kind != "end") this.write("n:" + (on.id || on.from));
  }
  /** Whether a drag that came back to its own node first went well away from it: a loop was meant, not a slip. */
  outside(d) { return Math.hypot(d.at.x - d.start.x, d.at.y - d.start.y) > 30; }
}
