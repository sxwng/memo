// Collapsing the part of a note under a heading, up to the next heading of the same or a higher level.
import { StateEffect, StateField, MapMode } from "@codemirror/state";
import { EditorView, Decoration, WidgetType } from "@codemirror/view";
import { syntaxTree } from "@codemirror/language";
import { parseLine } from "./syntax.js";

function headingAt(state, line) {
  if (line.text[0] != "#") return 0;
  const info = parseLine(line.text);
  if (info.kind != "heading") return 0;
  for (let node = syntaxTree(state).resolveInner(line.from, 1); node; node = node.parent) if (/^(FencedCode|BlockMath)$/.test(node.name)) return 0;
  return info.depth;
}

/** What a heading's line hides when collapsed, as {from, to}; null if it isn't a heading or has nothing under it. */
export function sectionOf(state, line) {
  const depth = headingAt(state, line);
  if (!depth) return null;
  let end = null;
  for (let n = line.number + 1; n <= state.doc.lines; n++) {
    const next = state.doc.line(n), other = headingAt(state, next);
    if (other && other <= depth) break;
    if (next.text.trim()) end = next;
  }
  return end && { from: line.to, to: end.to };
}

export const setFolds = StateEffect.define();
class FoldedWidget extends WidgetType {
  eq() { return true; }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "md-folded";
    dom.textContent = "…";
    dom.title = "Show what is under this heading";
    dom.addEventListener("mousedown", (e) => { e.preventDefault(); toggleFold(view, view.state.doc.lineAt(view.posAtDOM(dom)).from); });
    return dom;
  }
  ignoreEvent() { return true; }
}
const folded = Decoration.replace({ widget: new FoldedWidget() });

const build = (state, places) => {
  const lines = [], ranges = [];
  let covered = -1;
  for (const pos of [...new Set(places)].sort((a, b) => a - b)) {
    const line = state.doc.lineAt(pos), section = line.from == pos && sectionOf(state, line);
    if (!section) continue;
    lines.push(pos);
    if (section.from < covered) continue; // inside a collapsed section already
    covered = section.to;
    ranges.push(folded.range(section.from, section.to));
  }
  return { lines, ranges: Decoration.set(ranges) };
};

/** The collapsed headings, by the start of their line. Moving the cursor or typing into one opens it. */
export const folds = StateField.define({
  create: () => ({ lines: [], ranges: Decoration.none }),
  update(value, tr) {
    let { lines } = value;
    if (tr.docChanged) lines = lines.map((p) => tr.changes.mapPos(p, 1, MapMode.TrackAfter)).filter((p) => p != null);
    for (const e of tr.effects) if (e.is(setFolds)) lines = e.value;
    if (!lines.length) return value.lines.length ? { lines, ranges: Decoration.none } : value;
    if (tr.docChanged || lines != value.lines || syntaxTree(tr.startState) != syntaxTree(tr.state)) value = build(tr.state, lines);
    if (tr.selection || tr.docChanged) {
      const { from, to, head, empty } = tr.state.selection.main;
      const typed = tr.docChanged && (tr.isUserEvent("input") || tr.isUserEvent("delete") || tr.isUserEvent("undo") || tr.isUserEvent("redo"));
      const open = value.lines.filter((p) => {
        const s = sectionOf(tr.state, tr.state.doc.lineAt(p));
        return !((head > s.from && head < s.to) || (typed && head > s.from && head <= s.to) || (!empty && from > s.from && to <= s.to));
      });
      if (open.length != value.lines.length) value = build(tr.state, open);
    }
    return value;
  },
  provide: (field) => EditorView.decorations.from(field, (value) => value.ranges),
});

function apply(view, lines) {
  const { state } = view, { head } = state.selection.main;
  // A cursor inside what is being hidden goes to the end of the heading.
  let anchor = null;
  for (const pos of lines) {
    const s = sectionOf(state, state.doc.lineAt(pos));
    if (s && head > s.from && head <= s.to) { anchor = s.from; break; }
  }
  view.dispatch({ effects: setFolds.of(lines), ...(anchor == null ? {} : { selection: { anchor } }) });
  return true;
}

export function toggleFold(view, pos) {
  const { lines } = view.state.field(folds);
  return apply(view, (lines.includes(pos) ? lines.filter((p) => p != pos) : [...lines, pos]).sort((a, b) => a - b));
}

/** Collapses or expands the section the cursor is in. */
export function foldHere(view) {
  const { state } = view;
  for (let n = state.doc.lineAt(state.selection.main.head).number; n >= 1; n--) {
    const line = state.doc.line(n);
    if (sectionOf(state, line)) return toggleFold(view, line.from);
  }
  return false;
}

/** Expands everything if anything is collapsed; otherwise collapses every heading. */
export function foldAll(view) {
  const { state } = view;
  if (state.field(folds).lines.length) return apply(view, []);
  const all = [];
  for (let n = 1; n <= state.doc.lines; n++) { const line = state.doc.line(n); if (line.text[0] == "#" && sectionOf(state, line)) all.push(line.from); }
  return all.length ? apply(view, all) : false;
}

/** The small arrow left of a heading. */
export class ArrowWidget extends WidgetType {
  constructor(closed) { super(); this.closed = closed; }
  eq(o) { return o.closed == this.closed; }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "md-arrow" + (this.closed ? " closed" : "");
    dom.setAttribute("role", "button");
    dom.title = this.closed ? "Expand" : "Collapse";
    dom.setAttribute("aria-label", dom.title);
    dom.addEventListener("mousedown", (e) => { e.preventDefault(); e.stopPropagation(); toggleFold(view, view.state.doc.lineAt(view.posAtDOM(dom)).from); });
    return dom;
  }
  ignoreEvent() { return true; }
}
