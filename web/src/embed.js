// Graphs and diagrams: fenced blocks that show as something to work with, not as text. What you do there is written
// back into the block's text, so the note stays an ordinary Markdown file, and undo works as for typing.
import { WidgetType } from "@codemirror/view";
import { syntaxTree } from "@codemirror/language";
import { embedded, readFence, dedent } from "./syntax.js";
import { GraphBlock, graphHTML } from "./graph.js";
import { DiagramBlock, diagramHTML } from "./diagram.js";

const BLOCKS = { graph: GraphBlock, diagram: DiagramBlock };
let focusNext = null;
/** The block that starts here takes the keyboard when it appears. */
export const focusWhenShown = (pos) => { focusNext = pos; };

function fenceAt(state, pos) {
  for (let node = syntaxTree(state).resolveInner(pos, 1); node; node = node.parent) if (node.name == "FencedCode") return node;
  return null;
}

export class EmbedWidget extends WidgetType {
  /** `from` is where the block starts; `after` is true when it shows below its text instead of in place of it. */
  constructor(kind, source, after) { super(); this.kind = kind; this.source = source; this.after = after; }
  eq(o) { return o.kind == this.kind && o.source == this.source && o.after == this.after; }
  get estimatedHeight() { return 360; }
  toDOM(view) {
    // The space around it is the slot's padding, not a margin, so the editor counts it when it measures the block.
    const slot = document.createElement("div"), dom = slot.appendChild(document.createElement("div"));
    slot.className = "memo-embed-slot";
    dom.className = "memo-embed memo-" + this.kind;
    dom.contentEditable = "false";
    dom.memoKind = this.kind;
    dom.memoAfter = this.after;
    const node = () => { const pos = view.posAtDOM(dom); return dom.memoAfter ? blockEndingAt(view.state, pos) : fenceAt(view.state, pos); };
    const block = new BLOCKS[this.kind](dom, this.source, {
      write(text, name) {
        const at = node();
        if (at) replaceCode(view, at, text, name);
      },
      /** Shows the block's text, with the cursor in it. */
      edit() {
        const at = node();
        if (!at) return;
        view.dispatch({ selection: { anchor: view.state.doc.lineAt(at.from).to }, scrollIntoView: true });
        view.focus();
      },
      remove() {
        const at = node();
        if (!at) return;
        const last = view.state.doc.lineAt(at.to);
        view.dispatch({ changes: { from: view.state.doc.lineAt(at.from).from, to: Math.min(view.state.doc.length, last.to + 1) }, userEvent: "delete.block" });
        view.focus();
      },
      leave() { const at = node(); if (at) leaveBlock(view, at); },
      resized() { view.requestMeasure(); },
    });
    dom.memoBlock = block;
    slot.memoEmbed = dom;
    queueMicrotask(() => {
      if (!dom.isConnected) return;
      block.shown();
      const at = node();
      if (at && focusNext == at.from) { focusNext = null; block.focus(); }
    });
    return slot;
  }
  updateDOM(slot) {
    const dom = slot.memoEmbed;
    if (!dom || dom.memoKind != this.kind) return false;
    dom.memoAfter = this.after;
    dom.memoBlock.update(this.source);
    return true;
  }
  destroy(slot) { slot.memoEmbed?.memoBlock?.destroy(); }
  ignoreEvent() { return true; }
}

function blockEndingAt(state, pos) {
  let found = null;
  syntaxTree(state).iterate({ from: Math.max(0, pos - 1), to: pos, enter(n) { if (n.name == "FencedCode") found = n.node; } });
  return found;
}

/** Puts the cursor on the line after a block, adding one if the note ends there. */
export function leaveBlock(view, node) {
  const { doc } = view.state, last = doc.lineAt(node.to);
  if (last.number == doc.lines) view.dispatch({ changes: { from: doc.length, insert: "\n" }, selection: { anchor: doc.length + 1 }, scrollIntoView: true });
  else view.dispatch({ selection: { anchor: last.to + 1 }, scrollIntoView: true });
  view.focus();
}

function replaceCode(view, node, text, name = "block") {
  const { doc } = view.state, fence = readFence(node, (a, b) => doc.sliceString(a, b)), first = doc.lineAt(node.from), indent = " ".repeat(node.from - first.from);
  const from = first.to + 1, body = text ? text.split("\n").map((l) => indent + l).join("\n") : "";
  if (!fence.closed) return;
  const end = doc.lineAt(node.to).from; // the closing fence's line
  const old = doc.sliceString(from, end), next = body ? body + "\n" : "";
  if (old == next) return;
  // Only what differs, so a cursor or a result elsewhere stays put.
  let a = 0, b = 0;
  const most = Math.min(old.length, next.length);
  while (a < most && old[a] == next[a]) a++;
  while (b < most - a && old[old.length - 1 - b] == next[next.length - 1 - b]) b++;
  view.dispatch({ changes: { from: from + a, to: end - b, insert: next.slice(a, next.length - b) }, userEvent: "input." + name });
}

/** What a fenced block should show as, or null: {kind, source, closed}. */
export function readEmbed(node, state) {
  const slice = (a, b) => state.doc.sliceString(a, b), fence = readFence(node, slice), kind = embedded(fence.info);
  if (!kind) return null;
  return { kind: kind.id, source: dedent(fence.code, node.from - state.doc.lineAt(node.from).from), closed: fence.closed };
}

/** A graph or diagram as static HTML, for the PDF. */
export const embedHTML = (kind, source) => (kind == "graph" ? graphHTML(source) : diagramHTML(source));
