// Settings → Code → Long lines → Scroll: a code block's lines stay whole, and the block moves sideways as one.
// Lines can't be put in a box of their own in CodeMirror, so each is clipped and starts further left (--shift).
import { StateEffect, EditorSelection } from "@codemirror/state";
import { EditorView, Decoration, ViewPlugin, WidgetType, keymap } from "@codemirror/view";
import { syntaxTree } from "@codemirror/language";
import { readFence, embedded } from "./syntax.js";
import { codeAt } from "./commands.js";
import { blocksIn, codeLook } from "./preview.js";
import { redraw } from "./context.js";
import { make } from "./dom.js";

const moved = StateEffect.define();
const SLACK = 8, AHEAD = 40; // room after the longest line, and how much is shown beyond the cursor

/** The bar at the bottom of a block, to see where it is and to drag. */
class BarWidget extends WidgetType {
  constructor(plugin, { shift, widest, room }) { super(); this.plugin = plugin; this.shift = shift; this.whole = widest + SLACK; this.room = room; }
  eq(o) { return o.shift == this.shift && o.whole == this.whole && o.room == this.room; }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "cm-code-bar";
    make(dom, "span");
    dom.addEventListener("mousedown", (e) => { e.preventDefault(); e.stopPropagation(); });
    dom.addEventListener("pointerdown", (e) => {
      e.preventDefault();
      const { shift, whole } = dom.memoBar, from = this.plugin.blockAt(view.posAtDOM(dom)), start = e.clientX;
      if (from == null) return;
      dom.setPointerCapture(e.pointerId);
      const move = (m) => this.plugin.scroll(from, shift + ((m.clientX - start) * whole) / dom.clientWidth);
      const up = () => { dom.removeEventListener("pointermove", move); dom.removeEventListener("pointerup", up); dom.removeEventListener("pointercancel", up); };
      dom.addEventListener("pointermove", move);
      dom.addEventListener("pointerup", up);
      dom.addEventListener("pointercancel", up);
    });
    this.updateDOM(dom);
    return dom;
  }
  updateDOM(dom) {
    dom.memoBar = { shift: this.shift, whole: this.whole };
    dom.firstChild.style.left = (100 * this.shift) / this.whole + "%";
    dom.firstChild.style.width = (100 * this.room) / this.whole + "%";
    return true;
  }
  ignoreEvent(e) { return e.type != "wheel"; }
}

const most = (b) => (b.widest > b.room ? Math.ceil(b.widest - b.room) + SLACK : 0);

const plugin = ViewPlugin.fromClass(class {
  constructor(view) {
    this.view = view;
    this.blocks = new Map(); // by where a block starts: {shift, widest, room}, in pixels
    this.decorations = Decoration.none;
    this.follow = false; // whether the cursor moved, so that it has to be in sight
    this.measure = { key: this, read: () => this.read(), write: (found) => this.write(found) };
    view.requestMeasure(this.measure);
  }
  update(u) {
    const has = (kind) => u.transactions.some((tr) => tr.effects.some((e) => e.is(kind))), redrawn = has(redraw);
    if (codeLook.wraps) {
      this.blocks = new Map();
      this.decorations = Decoration.none;
      return;
    }
    if (u.docChanged) this.blocks = new Map([...this.blocks].map(([from, b]) => [u.changes.mapPos(from, 1), b]));
    // Lines out of sight aren't measured, so the longest one seen counts until the text or its size changes.
    if (u.docChanged || redrawn) for (const b of this.blocks.values()) b.widest = 0;
    if (u.docChanged || u.selectionSet) this.follow = true;
    if (!(this.follow || redrawn || u.viewportChanged || u.geometryChanged || has(moved) || syntaxTree(u.startState) != syntaxTree(u.state))) return;
    this.decorations = this.draw();
    this.view.requestMeasure(this.measure);
  }
  /** The code blocks in sight: where each starts, its lines of code, and its closing ``` line. */
  visible() {
    const { state, viewport } = this.view, { doc } = state, out = [];
    const top = doc.lineAt(viewport.from).number, bottom = doc.lineAt(viewport.to).number;
    for (const node of blocksIn(state, viewport.from, viewport.to)) {
      if (node.name != "FencedCode") continue;
      const fence = readFence(node, (a, b) => doc.sliceString(a, b)), first = doc.lineAt(node.from).number, last = doc.lineAt(node.to).number;
      if (embedded(fence.info) || first == last) continue;
      out.push({ from: node.from, first: Math.max(top, first + 1), last: Math.min(bottom, fence.closed ? last - 1 : last), end: fence.closed && last <= bottom ? doc.line(last).to : null });
    }
    return out;
  }
  draw() {
    const { doc } = this.view.state, out = [];
    for (const { from, first, last, end } of this.visible()) {
      const b = this.blocks.get(from);
      if (!b) continue;
      if (b.shift) for (let n = first; n <= last; n++) out.push(Decoration.line({ attributes: { style: `--shift:${b.shift}px` } }).range(doc.line(n).from));
      if (end != null && most(b)) out.push(Decoration.widget({ widget: new BarWidget(this, b), side: 1 }).range(end));
    }
    return Decoration.set(out, true);
  }
  read() {
    if (codeLook.wraps) return null;
    const { view } = this, { doc, selection } = view.state, { head } = selection.main, range = document.createRange(), found = new Map();
    for (const { from, first, last } of this.visible()) {
      const old = this.blocks.get(from) || { shift: 0, widest: 0, room: 0 };
      let { widest } = old, room = 0, left = 0;
      for (let n = first; n <= last; n++) {
        const { node } = view.domAtPos(doc.line(n).from), line = (node.nodeType == 1 ? node : node.parentElement)?.closest(".cm-line");
        if (!line) continue;
        if (!room) {
          const style = getComputedStyle(line), before = parseFloat(style.paddingLeft);
          left = line.getBoundingClientRect().left + line.clientLeft + before;
          room = line.clientWidth - before - parseFloat(style.paddingRight);
        }
        range.selectNodeContents(line);
        widest = Math.max(widest, Math.round(range.getBoundingClientRect().width));
      }
      if (!room) { if (this.blocks.has(from)) found.set(from, old); continue; }
      const b = { shift: old.shift, widest, room: Math.round(room) };
      if (this.follow && head >= doc.line(first).from && head <= doc.line(last).to) {
        const at = view.coordsAtPos(head), x = at && at.left - left + old.shift;
        if (at && x - b.shift > room) b.shift = x - room + AHEAD;
        else if (at && x < b.shift) b.shift = x - AHEAD;
      }
      b.shift = Math.round(Math.max(0, Math.min(most(b), b.shift)));
      found.set(from, b);
    }
    return found;
  }
  write(found) {
    this.follow = false;
    if (!found) return;
    const same = found.size == this.blocks.size && [...found].every(([from, b]) => { const o = this.blocks.get(from); return o && o.shift == b.shift && o.widest == b.widest && o.room == b.room; });
    // Blocks out of sight keep their place.
    this.blocks = new Map([...this.blocks, ...found]);
    if (!same && [...found].some(([from, b]) => b.shift || most(b) || this.drawn?.has(from))) {
      this.drawn = new Set([...found].filter(([, b]) => b.shift || most(b)).map(([from]) => from));
      queueMicrotask(() => this.view.dispatch({ effects: moved.of(null) }));
    }
  }
  /** Where the block starts that `pos` is in. */
  blockAt(pos) {
    const block = blocksIn(this.view.state, pos, pos).find((n) => n.from <= pos && n.to >= pos);
    return block && this.blocks.has(block.from) ? block.from : null;
  }
  scroll(from, to) {
    const b = this.blocks.get(from), shift = b && Math.round(Math.max(0, Math.min(most(b), to)));
    if (!b || shift == b.shift) return;
    this.blocks.set(from, { ...b, shift });
    this.view.dispatch({ effects: moved.of(null) });
  }
}, {
  decorations: (p) => p.decorations,
  eventHandlers: {
    wheel(e, view) {
      if (codeLook.wraps || Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return false;
      const line = e.target.closest?.(".cm-line.cm-code"), from = line ? this.blockAt(view.posAtDOM(line)) : null;
      if (from == null || !most(this.blocks.get(from))) return false;
      this.scroll(from, this.blocks.get(from).shift + e.deltaX);
      return true;
    },
  },
});

// CodeMirror takes the edge of the page for the end of a line, which here may be out of sight.
const inLongLine = (view) => !codeLook.wraps && !!codeAt(view.state, view.state.selection.main.head);
const edgeOf = (state, head, forward) => {
  const line = state.doc.lineAt(head), start = line.from + /^\s*/.exec(line.text)[0].length;
  return forward ? line.to : head == start ? line.from : start;
};
const toEdge = (forward, extend) => (view) => {
  if (!inLongLine(view)) return false;
  const { state } = view;
  const ranges = state.selection.ranges.map((r) => { const at = edgeOf(state, r.head, forward); return extend ? EditorSelection.range(r.anchor, at) : EditorSelection.cursor(at); });
  view.dispatch({ selection: EditorSelection.create(ranges, state.selection.mainIndex), scrollIntoView: true, userEvent: "select" });
  return true;
};
const deleteToEdge = (forward) => (view) => {
  const { head, empty } = view.state.selection.main, line = view.state.doc.lineAt(head), [from, to] = forward ? [head, line.to] : [line.from, head];
  if (!inLongLine(view) || !empty || from == to || view.state.selection.ranges.length > 1) return false;
  view.dispatch({ changes: { from, to }, scrollIntoView: true, userEvent: forward ? "delete.forward" : "delete.backward" });
  return true;
};

export const codeScroll = [plugin, keymap.of([
  { key: "Home", mac: "Cmd-ArrowLeft", run: toEdge(false), shift: toEdge(false, true) }, { key: "End", mac: "Cmd-ArrowRight", run: toEdge(true), shift: toEdge(true, true) },
  { mac: "Home", run: toEdge(false), shift: toEdge(false, true) }, { mac: "End", run: toEdge(true), shift: toEdge(true, true) },
  { mac: "Cmd-Backspace", run: deleteToEdge(false) }, { mac: "Cmd-Delete", run: deleteToEdge(true) },
])];
