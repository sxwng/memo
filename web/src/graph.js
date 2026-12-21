// A graph block: a list of expressions beside their graph. graph-math.js reads them, graph-draw.js draws them.
import { readGraph, splitGraph, joinGraph, splitTags, tickStep, defaultView, COLORS } from "./graph-math.js";
import { frame, draw2D, draw3D, buildScene, freeScene, nearest, mark, fitHeights, colorOf, ink } from "./graph-draw.js";
import { escapeHTML } from "./html.js";
import { toTex, fromTex } from "./graph-tex.js";
import { renderMath } from "./math.js";

const isDark = () => document.documentElement.dataset.theme == "dark";
const make = (parent, tag, className, text) => {
  const el = parent.appendChild(document.createElement(tag));
  if (className) el.className = className;
  if (text != null) el.textContent = text;
  return el;
};
export function tool(parent, label, title, action, className = "") {
  const b = make(parent, "button", className, label);
  b.type = "button"; b.title = title;
  b.addEventListener("mousedown", (e) => e.preventDefault());
  b.addEventListener("click", action);
  return b;
}
const tidy = (n) => Number(n.toPrecision(6));

// Lines are typed in math fields (graph-tex.js turns them into the note's text and back). The fields come from
// mathlive.js, which is loaded once a note shows a graph. Only the line being typed in is a field; the others are
// drawn with KaTeX, which is much quicker for a note with many graphs.
let mathLoad = null, closePairs = true;
export function loadMath() {
  if (globalThis.memoMath) return Promise.resolve(globalThis.memoMath);
  return (mathLoad ||= new Promise((done, failed) => {
    const script = document.createElement("script");
    script.src = "mathlive.js";
    script.onload = () => done(globalThis.memoMath);
    script.onerror = () => { mathLoad = null; failed(new Error("mathlive.js didn't load")); };
    document.head.appendChild(script);
  }));
}
export function setGraphTyping(options) { closePairs = options.closePairs; }
/** "a = 1 [0, 5]": the range is shown by the slider, so the field holds only "a = 1". */
const RANGE = /\s*(\[[^\]]*\])\s*$/;
const isNote = (text) => /^\s*\/\//.test(text);
const VALUE = /^\s*[\p{L}]\w*\s*=\s*[-−]?(\d+\.?\d*|\.\d+)\s*$/u;

export class GraphBlock {
  constructor(dom, source, api) {
    this.dom = dom; this.api = api; this.source = null; this.playing = null; this.dirty = true;
    const bar = make(dom, "div", "embed-bar");
    make(bar, "span", "embed-name", "Graph");
    const modes = make(bar, "span", "embed-modes");
    this.modes = { "2d": tool(modes, "2D", "Draw on a plane", () => this.setMode("2d")), "3d": tool(modes, "3D", "Draw in space", () => this.setMode("3d")) };
    make(bar, "span", "grow");
    tool(bar, "−", "Zoom out", () => this.zoom(1.4));
    tool(bar, "+", "Zoom in", () => this.zoom(1 / 1.4));
    tool(bar, "Fit", "Choose a height that shows the curves", () => this.fit());
    tool(bar, "Reset", "Back to the first view", () => this.setView(defaultView(this.graph.mode, this.now.height)));
    tool(bar, "Edit as text", "Show this graph's text", () => api.edit());
    tool(bar, "✕", "Remove this graph (Undo brings it back)", () => api.remove(), "embed-remove");
    const body = make(dom, "div", "graph-body");
    const side = make(body, "div", "graph-side");
    this.list = make(side, "div", "graph-list");
    tool(side, "+ Add", "Add an expression", () => this.addLine(this.lines.length), "graph-add");
    this.hint = make(side, "div", "graph-hint");
    this.stage = make(body, "div", "graph-stage");
    this.canvas = make(this.stage, "canvas");
    const grip = make(dom, "div", "embed-grip");
    grip.title = "Drag to change the height";
    this.canvas.setAttribute("role", "img");
    this.pointer(grip);
    this.onTheme = () => this.draw();
    document.addEventListener("memo-theme", this.onTheme);
    this.watcher = new ResizeObserver(() => this.draw());
    this.watcher.observe(this.stage);
    // Fields load once the note has settled, so the first click in a line doesn't wait for them.
    setTimeout(() => { if (!this.gone) loadMath().catch(() => {}); }, 1500);
    this.update(source);
  }
  destroy() {
    this.stop();
    this.gone = true;
    this.watcher.disconnect();
    document.removeEventListener("memo-theme", this.onTheme);
    freeScene(this.scene);
    this.scene = null;
  }
  shown() { this.draw(); }
  focus() { this.editRow(this.rows[0]); }
  /** The view as it is drawn: the saved one, or the usual one. */
  get now() { return this.view || defaultView(this.graph?.mode || "2d"); }

  /** The block's text changed, here or elsewhere (typing in the text, undo, another app). */
  update(source) {
    if (source === this.source) return;
    this.stop();
    this.source = source;
    const { lines, view } = splitGraph(source);
    this.view = view;
    const same = this.lines && this.lines.filter((l) => l.text.trim()).length == lines.length;
    if (same) { let n = 0; this.lines = this.lines.map((l) => (l.text.trim() ? lines[n++] : l)); } // keeps empty rows where they are
    else this.lines = lines.length ? lines : [{ text: "", color: null, hidden: false }];
    this.read();
  }
  read() {
    this.graph = readGraph(this.lines, this.view);
    this.dirty = true;
    this.showRows();
    for (const [mode, button] of Object.entries(this.modes)) { button.classList.toggle("on", this.graph.mode == mode); button.setAttribute("aria-pressed", this.graph.mode == mode); }
    this.stage.style.height = this.now.height + "px";
    this.hint.textContent = this.lines.some((l) => l.text.trim()) ? "" : this.graph.mode == "3d" ? "Try z = x^2 − y^2, x^2 + y^2 + z^2 = 9, or (cos t, sin t, t/5)" : "Try y = x^2, a = 1, y = a sin(x), x^2 + y^2 = 9, y > x, r = 1 + cos(θ), or (2, 3)";
    this.draw();
  }
  save(name = "graph") {
    this.source = joinGraph(this.lines, this.view);
    this.api.write(this.source, name);
  }

  // MARK: the list of expressions

  showRows() {
    this.rows ||= [];
    while (this.rows.length > this.lines.length) this.rows.pop().dom.remove();
    while (this.rows.length < this.lines.length) this.rows.push(this.makeRow(this.rows.length));
    this.rows.forEach((row, n) => this.showRow(row, n));
  }
  makeRow(index) {
    const dom = make(this.list, "div", "graph-row"), main = make(dom, "div", "graph-row-main");
    const row = { dom, index };
    row.dot = tool(main, "", "Color, and show or hide", () => this.toggleColors(row), "graph-dot");
    row.box = make(main, "div", "graph-line");
    tool(main, "×", "Remove this expression", () => this.removeLine(row.index), "graph-remove");
    row.extra = make(dom, "div", "graph-extra");
    return row;
  }
  /** Keys that move between lines, the same in a field and in a note's plain text. */
  lineKey(row, e, empty) {
    const n = row.index;
    if (e.key == "Enter" && !e.shiftKey) { e.preventDefault(); e.stopPropagation(); this.addLine(n + 1); }
    else if (e.key == "Backspace" && empty && this.lines.length > 1) { e.preventDefault(); e.stopPropagation(); this.removeLine(n); this.editRow(this.rows[Math.max(0, n - 1)]); }
    else if (e.key == "Escape") { e.preventDefault(); e.stopPropagation(); this.api.leave(); }
    else return false;
    return true;
  }
  /** The line's text changed by typing in it. */
  typed(row, text) {
    const line = this.lines[row.index], tags = splitTags(text);
    line.text = text;
    if (tags.color || tags.hidden) Object.assign(line, tags);
    row.held = line.text;
    this.stop();
    this.save("graph.type");
    this.read();
  }
  /** A note's line ("// …") is plain text. */
  makeNote(row) {
    row.box.replaceChildren();
    row.kind = "note";
    const input = (row.input = make(row.box, "input", "block-input graph-note"));
    Object.assign(input, { type: "text", spellcheck: true, autocomplete: "off" });
    input.setAttribute("aria-label", "Note");
    input.addEventListener("input", () => this.typed(row, "// " + input.value.replace(/^\s*\/\/\s?/, "")));
    input.addEventListener("keydown", (e) => {
      if (e.isComposing || this.lineKey(row, e, !input.value)) return;
      const go = (to) => { if (this.rows[to]) { e.preventDefault(); this.editRow(this.rows[to]); } };
      if (e.key == "ArrowUp") go(row.index - 1);
      else if (e.key == "ArrowDown") go(row.index + 1);
    });
  }
  /** Any other line is math, drawn until it is clicked. */
  makeMath(row) {
    row.box.replaceChildren();
    row.kind = "math";
    row.input = null; row.field = null; row.drawn = null;
    const shown = (row.shown = make(row.box, "div", "block-input graph-tex"));
    shown.tabIndex = 0;
    shown.setAttribute("role", "textbox");
    shown.setAttribute("aria-label", "Expression");
    shown.addEventListener("mousedown", (e) => { if (e.button) return; e.preventDefault(); this.editRow(row, { x: e.clientX, y: e.clientY }); });
    shown.addEventListener("focus", () => this.editRow(row));
  }
  /** Draws a math line that isn't being typed in. */
  drawMath(row, text) {
    const shown = text.replace(RANGE, "");
    if (row.drawn === shown) return;
    row.drawn = shown;
    row.shown.classList.toggle("empty", !shown.trim());
    if (!shown.trim()) { row.shown.textContent = row.index ? "" : "y = …"; return; }
    row.shown.innerHTML = renderMath("\\displaystyle " + toTex(shown, this.names()), false); // full-size fractions, as in the field
  }
  /** Names this graph gives values to, so that "ab = 2" is one name and not a times b. */
  names() {
    return this.lines.map((l) => /^\s*([\p{L}]\w+)\s*(?:\([^()]*\))?\s*=(?!=)/u.exec(l.text)?.[1]).filter((n) => n && !/^[xyzrt]{2}$/.test(n));
  }
  /** Puts the keyboard in a line: a math field (made now) or a note's text. `at` is where it was clicked. */
  async editRow(row, at = null) {
    if (!row || this.gone) return;
    if (row.kind == "note") { row.input.focus(); return; }
    if (row.field) { (row.field.shadowRoot?.querySelector(".ML__keyboard-sink") || row.field).focus(); return; }
    const want = (this.wanted = row);
    let math;
    try { math = await loadMath(); } catch (e) { console.error(e); return; }
    if (this.wanted != want || this.gone || !row.dom.isConnected || row.kind != "math" || row.field) return;
    row.shown.hidden = true;
    const field = (row.field = math.makeField(row.box, { closePairs }));
    const text = this.lines[row.index].text;
    field.classList.add("block-input", "graph-field");
    field.setAttribute("aria-label", "Expression");
    field.placeholder = row.index ? "" : "y=\\ldots";
    field.value = toTex(text.replace(RANGE, ""), this.names());
    row.held = text;
    row.range = RANGE.exec(text)?.[1];
    field.addEventListener("input", () => {
      const now = this.lines[row.index].text;
      let typed = fromTex(field.getValue("latex-unstyled"));
      if (row.range && VALUE.test(typed)) typed += " " + row.range; // kept while the value is retyped
      if (typed != now) this.typed(row, typed);
    });
    field.addEventListener("keydown", (e) => {
      if (e.isComposing) return;
      const empty = !field.value.trim();
      if (this.lineKey(row, e, empty)) return;
      if (e.key == '"' && empty) { // as in Desmos: a line that starts with " is a note
        e.preventDefault(); e.stopPropagation();
        this.lines[row.index].text = "// ";
        this.save("graph.type"); this.read();
        this.editRow(this.rows[row.index]);
      }
    }, { capture: true });
    field.addEventListener("move-out", (e) => {
      const to = e.detail.direction == "upward" ? row.index - 1 : e.detail.direction == "downward" ? row.index + 1 : null;
      if (to != null && this.rows[to]) { e.preventDefault(); this.editRow(this.rows[to]); }
    });
    field.addEventListener("focusout", () => setTimeout(() => { if (row.field == field && document.activeElement != field) this.closeField(row); }, 0));
    // The field's own focus() waits a moment before keys go to it; its keyboard sink takes them at once, so nothing
    // typed straight after Return lands in the line before.
    const sink = field.shadowRoot?.querySelector(".ML__keyboard-sink");
    if (sink) sink.focus(); else field.focus();
    if (at) { const offset = field.getOffsetFromPoint(at.x, at.y); if (offset >= 0) field.position = offset; }
    else field.position = field.lastOffset;
  }
  /** Back to drawing the line, once the keyboard has left it. */
  closeField(row) {
    const field = row.field;
    if (!field) return;
    row.field = null;
    field.remove();
    row.shown.hidden = false;
    row.drawn = null;
    if (this.rows[row.index] == row) this.drawMath(row, this.lines[row.index].text);
  }
  showRow(row, index) {
    const line = this.lines[index], item = this.graph.items[index], focused = !!row.field || (!!row.input && document.activeElement == row.input);
    row.index = index;
    const kind = isNote(line.text) ? "note" : "math";
    if (row.kind != kind) {
      if (kind == "note") this.makeNote(row); else this.makeMath(row);
    }
    if (row.kind == "note") {
      const text = line.text.replace(/^\s*\/\/\s?/, "");
      if (row.input.value != text) row.input.value = text;
      row.input.placeholder = "Note";
    } else if (row.field) {
      // Changed from somewhere else (undo, a slider): the field follows.
      if (line.text != row.held) { row.held = line.text; row.range = RANGE.exec(line.text)?.[1]; row.field.setValue(toTex(line.text.replace(RANGE, ""), this.names()), { silenceNotifications: true }); }
    } else this.drawMath(row, line.text);
    const drawn = !!item.draws;
    row.dot.style.setProperty("--dot", drawn ? ink(isDark())[colorOf(item)] : "transparent");
    row.dot.classList.toggle("off", !!item.hidden);
    row.dot.classList.toggle("none", !drawn);
    row.dom.classList.toggle("wrong", !!item.error);
    // While a line is being written, "missing at the end" is no news.
    const unfinished = focused && /at the end$|needs something|nothing to draw/.test(item.error || "");
    const key = item.slider && !item.error ? "slider" : item.error && !unfinished ? "error:" + item.error : item.elsewhere ? "elsewhere" + item.elsewhere : item.kind == "result" || (item.kind == "value" && !item.slider) ? "value" : "";
    if (row.key != key) { row.key = key; row.extra.replaceChildren(); row.slider = null; row.colors = null; if (key == "slider") this.makeSlider(row); }
    if (key == "slider") this.showSlider(row, item.slider);
    else if (key.startsWith("error")) {
      row.extra.className = "graph-extra graph-error";
      row.extra.textContent = item.error;
      if (item.missing && !item.missing.includes("{")) tool(row.extra, `Add ${item.missing} = 1`, "Gives it a value, with a slider", () => {
        this.lines.splice(row.index + 1, 0, { text: `${item.missing} = 1`, color: null, hidden: false });
        this.save(); this.read();
      });
    } else if (key.startsWith("elsewhere")) {
      row.extra.className = "graph-extra";
      row.extra.textContent = "";
      tool(row.extra, `Show in ${item.elsewhere.toUpperCase()}`, "This can't be drawn here", () => this.setMode(item.elsewhere));
    } else if (key == "value") {
      const value = item.kind == "result" ? item.run({}) : this.graph.values[item.name];
      row.extra.className = "graph-extra graph-value";
      row.extra.textContent = "= " + (Number.isFinite(value) ? String(tidy(value)).replace("-", "−") : Number.isNaN(value) ? "undefined" : value > 0 ? "∞" : "−∞");
    } else row.extra.className = "graph-extra";
  }
  addLine(at) {
    this.lines.splice(at, 0, { text: "", color: null, hidden: false });
    this.read();
    this.editRow(this.rows[at]);
  }
  removeLine(at) {
    this.stop();
    this.lines.splice(at, 1);
    if (!this.lines.length) this.lines.push({ text: "", color: null, hidden: false });
    this.save(); this.read();
  }
  toggleColors(row) {
    if (row.colors) { row.colors.remove(); row.colors = null; return; }
    const item = this.graph.items[row.index], line = this.lines[row.index];
    if (!item.draws) return;
    const box = (row.colors = make(row.dom, "div", "graph-colors"));
    const set = (change) => { Object.assign(line, change); box.remove(); row.colors = null; this.save(); this.read(); };
    for (const color of COLORS) { const b = tool(box, "", color, () => set({ color, hidden: false }), "graph-swatch" + (colorOf(item) == color ? " on" : "")); b.style.background = ink(isDark())[color]; }
    tool(box, line.hidden ? "Show" : "Hide", "Show or hide this in the graph", () => set({ hidden: !line.hidden }));
  }

  // MARK: sliders

  makeSlider(row) {
    row.extra.className = "graph-extra graph-slider";
    const play = tool(row.extra, "▶", "Move it back and forth", () => this.play(row), "graph-play");
    const min = make(row.extra, "input", "graph-bound"), range = make(row.extra, "input"), max = make(row.extra, "input", "graph-bound");
    range.type = "range"; min.type = max.type = "text";
    min.title = "Smallest value"; max.title = "Largest value"; range.setAttribute("aria-label", "Value");
    range.addEventListener("input", () => { this.stop(); this.slide(row.index, Number(range.value)); });
    range.addEventListener("change", () => { this.save("graph.slide"); this.draw(); });
    const bound = () => {
      const { slider, name } = this.graph.items[row.index], a = Number(min.value.replace("−", "-")), b = Number(max.value.replace("−", "-"));
      if (min.value.trim() && max.value.trim() && a < b) this.lines[row.index].text = this.sliderText(name, Math.max(a, Math.min(b, slider.value)), { ...slider, min: a, max: b, ranged: true });
      this.save(); this.read();
    };
    for (const input of [min, max]) { input.addEventListener("change", bound); input.addEventListener("keydown", (e) => { if (e.key == "Enter") { e.preventDefault(); input.blur(); } }); }
    row.slider = { play, min, range, max };
  }
  showSlider(row, slider) {
    const { min, max, range } = row.slider, step = slider.step || tickStep(slider.max - slider.min, 200);
    if (document.activeElement != min) min.value = tidy(slider.min);
    if (document.activeElement != max) max.value = tidy(slider.max);
    range.min = slider.min; range.max = slider.max; range.step = step; range.value = slider.value;
  }
  sliderText(name, value, slider) {
    return `${name} = ${tidy(value)}${slider.ranged ? ` [${tidy(slider.min)}, ${tidy(slider.max)}${slider.step ? `, ${slider.step}` : ""}]` : ""}`;
  }
  /** Moves a slider, redrawing but not yet writing to the note. */
  slide(index, value) {
    const item = this.graph.items[index];
    item.slider.value = value;
    this.lines[index].text = item.text = this.sliderText(item.name, value, item.slider);
    this.graph.values[item.name] = value;
    this.graph.settle();
    this.dirty = true;
    this.rows.forEach((row, n) => { if (n == index || row.key == "value") this.showRow(row, n); });
    this.draw(true);
  }
  play(row) {
    if (this.playing) { const was = this.playing.index; this.stop(); if (was == row.index) return; }
    const { slider } = this.graph.items[row.index], span = slider.max - slider.min, start = performance.now();
    const at = (slider.value - slider.min) / span;
    row.slider.play.textContent = "❚❚";
    const go = (now) => {
      if (!this.playing) return;
      const turn = (at + (now - start) / 6000) % 2;
      const value = slider.min + span * (turn > 1 ? 2 - turn : turn);
      this.slide(row.index, slider.step ? Math.round(value / slider.step) * slider.step : tidy(value));
      this.playing.frame = requestAnimationFrame(go);
    };
    this.playing = { index: row.index, frame: requestAnimationFrame(go) };
  }
  stop() {
    if (!this.playing) return;
    cancelAnimationFrame(this.playing.frame);
    const row = this.rows[this.playing.index];
    this.playing = null;
    if (row?.slider) row.slider.play.textContent = "▶";
    if (!this.gone) { this.save("graph.slide"); this.draw(); }
  }

  // MARK: the view

  setMode(mode) {
    if (this.graph.mode == mode) return;
    const { height } = this.now;
    (this.views ||= {})[this.graph.mode] = this.now; // to come back to
    this.setView({ ...(this.views[mode] || defaultView(mode)), mode, height });
  }
  /** Changes what is shown. With `later`, the note is written once the movement has ended. */
  setView(view, later = false, moved = true) {
    const before = this.graph.mode;
    this.view = view;
    if (moved) this.dirty = true;
    clearTimeout(this.viewTimer);
    if (later) this.viewTimer = setTimeout(() => { if (!this.gone) { this.save("graph.view"); this.dirty ||= moved; this.draw(); } }, 350);
    else this.save("graph.view");
    if (before != view.mode || this.stage.style.height != view.height + "px") this.read(); else this.draw(later);
  }
  zoom(by, px = null, py = null, later = false) {
    const v = this.now, out = { ...v };
    const around = (range, c) => [c + (range[0] - c) * by, c + (range[1] - c) * by], span = (v.x[1] - v.x[0]) * by;
    if (span < 1e-9 || span > 1e9) return;
    if (v.mode == "3d") for (const n of ["x", "y", "z"]) out[n] = around(v[n], (v[n][0] + v[n][1]) / 2);
    else {
      const f = frame(v, this.stage.clientWidth, this.stage.clientHeight);
      out.x = around(v.x, px == null ? (v.x[0] + v.x[1]) / 2 : f.x(px));
      out.y = around(v.y, py == null ? (v.y[0] + v.y[1]) / 2 : f.y(py));
    }
    this.setView(out, later);
  }
  fit() {
    const v = this.now;
    if (v.mode == "3d") {
      let low = Infinity, high = -Infinity;
      for (const item of this.graph.items) if (item.draws == "surface" && !item.error && !item.hidden) for (let i = 0; i <= 40; i++) for (let j = 0; j <= 40; j++) {
        const z = item.run({ x: v.x[0] + ((v.x[1] - v.x[0]) * i) / 40, y: v.y[0] + ((v.y[1] - v.y[0]) * j) / 40 });
        if (Number.isFinite(z)) { low = Math.min(low, z); high = Math.max(high, z); }
      }
      if (low <= high) { const room = (high - low || 2) * 0.05; this.setView({ ...v, z: [low - room, high + room] }); }
      return;
    }
    const y = fitHeights(this.graph, v, this.stage.clientWidth, this.stage.clientHeight);
    if (!y) return;
    const f = frame(v, this.stage.clientWidth, this.stage.clientHeight);
    this.setView({ ...v, x: f.xs, y, free: true });
  }
  pointer(grip) {
    const { canvas } = this;
    let drag = null;
    canvas.addEventListener("pointerdown", (e) => {
      if (e.button) return;
      e.preventDefault();
      if (document.activeElement != document.body) document.activeElement?.blur?.();
      canvas.setPointerCapture(e.pointerId);
      drag = { x: e.clientX, y: e.clientY, view: this.now, moved: false };
      this.hit = null;
    });
    canvas.addEventListener("pointermove", (e) => {
      const box = canvas.getBoundingClientRect();
      if (!drag) {
        if (this.graph.mode != "2d" || !this.drawn) return;
        const hit = nearest(this.drawn, e.clientX - box.left, e.clientY - box.top);
        if (hit || this.hit) { this.hit = hit; this.draw(); }
        return;
      }
      const dx = e.clientX - drag.x, dy = e.clientY - drag.y, v = drag.view;
      if (!drag.moved && Math.hypot(dx, dy) < 3) return;
      drag.moved = true;
      if (v.mode == "3d") this.setView({ ...v, turn: tidy((((v.turn + dx * 0.5) % 360) + 360) % 360), tilt: Math.max(-90, Math.min(90, tidy(v.tilt + dy * 0.4))) }, true, false);
      else { const f = frame(v, box.width, box.height); this.setView({ ...v, x: v.x.map((a) => a - dx / f.sx), y: v.y.map((a) => a + dy / f.sy) }, true); }
    });
    const end = () => { drag = null; };
    canvas.addEventListener("pointerup", end);
    canvas.addEventListener("pointercancel", end);
    canvas.addEventListener("pointerleave", () => { if (this.hit) { this.hit = null; this.draw(); } });
    // Pinching zooms, and so does ⌘ with scrolling. Plain scrolling moves the note.
    canvas.addEventListener("wheel", (e) => {
      if (!e.ctrlKey && !e.metaKey) return;
      e.preventDefault();
      const box = canvas.getBoundingClientRect();
      this.zoom(Math.exp(Math.max(-60, Math.min(60, e.deltaY)) * 0.006), e.clientX - box.left, e.clientY - box.top, true);
    }, { passive: false });
    let scale = 1;
    canvas.addEventListener("gesturestart", (e) => { e.preventDefault(); scale = 1; });
    canvas.addEventListener("gesturechange", (e) => {
      e.preventDefault();
      const box = canvas.getBoundingClientRect();
      this.zoom(scale / e.scale, e.clientX - box.left, e.clientY - box.top, true);
      scale = e.scale;
    });
    dragHeight(grip, () => this.now.height, (height, done) => { this.setView({ ...this.now, height }, !done, false); this.api.resized(); });
  }

  /** Draws soon. `quick` is for while something moves: surfaces that take long to work out are coarser. */
  draw(quick = false) {
    this.quick = quick;
    if (this.waiting || this.gone) return;
    this.waiting = true;
    requestAnimationFrame(() => { this.waiting = false; if (!this.gone) this.drawNow(this.quick); });
  }
  drawNow(quick) {
    const width = this.stage.clientWidth, height = this.stage.clientHeight, dark = isDark(), scale = window.devicePixelRatio || 2;
    if (!width || !height) return;
    if (this.canvas.width != Math.round(width * scale) || this.canvas.height != Math.round(height * scale)) { this.canvas.width = Math.round(width * scale); this.canvas.height = Math.round(height * scale); }
    const ctx = this.canvas.getContext("2d");
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    if (this.graph.mode == "3d") {
      if (this.dirty || !this.scene || (this.scene.quick && !quick)) { freeScene(this.scene); this.scene = buildScene(this.graph, this.now, quick); this.scene.quick = quick; this.dirty = false; }
      this.drawn = null;
      if (!draw3D(ctx, this.scene, this.now, width, height, dark, scale)) { ctx.fillStyle = ink(dark).text; ctx.textAlign = "center"; ctx.fillText("3D graphs can't be drawn on this Mac.", width / 2, height / 2); }
    } else {
      this.drawn = draw2D(ctx, this.graph, this.now, width, height, dark);
      if (this.hit) mark(ctx, this.drawn, this.hit, dark);
    }
    this.canvas.setAttribute("aria-label", "Graph of " + this.lines.map((l) => l.text).filter(Boolean).join(", "));
  }
  command(name) { return name == "undo" || name == "redo" ? "note" : null; }
}

/** Lets a block's bottom edge be dragged. */
export function dragHeight(grip, read, change) {
  grip.addEventListener("pointerdown", (e) => {
    e.preventDefault();
    grip.setPointerCapture(e.pointerId);
    const start = e.clientY, height = read();
    const at = (m) => Math.round(Math.max(160, Math.min(900, height + m.clientY - start)));
    const move = (m) => change(at(m), false);
    const up = (m) => { grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); if (at(m) != height) change(at(m), true); };
    grip.addEventListener("pointermove", move);
    grip.addEventListener("pointerup", up);
  });
}

/** For the PDF: the graph as a picture in light colors, with its expressions. */
export function graphHTML(source) {
  const { lines, view } = splitGraph(source), graph = readGraph(lines, view), now = view || defaultView(graph.mode);
  const width = 640, height = Math.min(now.height, 560), canvas = document.createElement("canvas"), scale = 2;
  canvas.width = width * scale; canvas.height = height * scale;
  const ctx = canvas.getContext("2d");
  ctx.scale(scale, scale);
  if (graph.mode == "3d") { const scene = buildScene(graph, now); draw3D(ctx, scene, now, width, height, false, scale); freeScene(scene); } else draw2D(ctx, graph, now, width, height, false);
  const shown = graph.items.filter((i) => i.text.trim() && !i.hidden).map((i) => `<span class="graph-key"><i style="background:${i.draws && !i.error && !i.elsewhere ? ink(false)[colorOf(i)] : "transparent"}"></i>${escapeHTML(i.text.replace(/^\s*\/\/\s*/, ""))}</span>`);
  return `<div class="memo-embed memo-graph"><img class="graph-picture" decoding="sync" src="${canvas.toDataURL("image/png")}">${shown.length ? `<div class="graph-keys">${shown.join("")}</div>` : ""}</div>`;
}

/** The graph and the list of what it shows, on one canvas, for a picture that stands alone. Always light. */
export function graphPicture(source, scale = 2) {
  const { lines, view } = splitGraph(source), graph = readGraph(lines, view), now = view || defaultView(graph.mode);
  const width = 640, height = Math.min(now.height, 560), c = ink(false);
  const keys = graph.items.filter((i) => i.text.trim() && !i.hidden).slice(0, 40)
    .map((i) => ({ text: i.text.replace(/^\s*\/\/\s*/, ""), color: i.draws && !i.error && !i.elsewhere ? c[colorOf(i)] : null }));
  const ROW = 22, PAD = 12, below = keys.length ? PAD * 2 + keys.length * ROW - 6 : 0;
  const canvas = document.createElement("canvas");
  canvas.width = width * scale; canvas.height = (height + below) * scale;
  const ctx = canvas.getContext("2d");
  ctx.scale(scale, scale);
  if (graph.mode == "3d") { const scene = buildScene(graph, now); draw3D(ctx, scene, now, width, height, false, scale); freeScene(scene); } else draw2D(ctx, graph, now, width, height, false);
  if (keys.length) {
    ctx.fillStyle = c.page;
    ctx.fillRect(0, height, width, below);
    ctx.fillStyle = c.line;
    ctx.fillRect(0, height, width, 1);
    ctx.font = "13px -apple-system, BlinkMacSystemFont, sans-serif";
    ctx.textBaseline = "middle";
    keys.forEach((key, n) => {
      const y = height + PAD + n * ROW + 8;
      if (key.color) { ctx.fillStyle = key.color; ctx.beginPath(); ctx.arc(PAD + 6, y, 5, 0, Math.PI * 2); ctx.fill(); }
      let text = key.text;
      while (text.length > 1 && ctx.measureText(text).width > width - PAD * 2 - 22) text = text.slice(0, -2) + "…";
      ctx.fillStyle = "#1f1f23";
      ctx.fillText(text, PAD + 20, y);
    });
  }
  return canvas;
}
