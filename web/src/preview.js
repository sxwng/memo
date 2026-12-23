// The live preview: formats Markdown in place and shows the symbols only where the cursor is.
import { StateEffect, StateField } from "@codemirror/state";
import { EditorView, Decoration, ViewPlugin, WidgetType } from "@codemirror/view";
import { syntaxTree, ensureSyntaxTree } from "@codemirror/language";
import { parseLine, parseTable, formatTable, readFence, runnable, known, embedded, languageMenu } from "./syntax.js";
import { resolveLink, splitLabel, headingsOf, headingKey, decode } from "./links.js";
import { equationsIn, labelKey } from "./equations.js";
import { renderMath, mathProblem, unfinishedMath } from "./math.js";
import { replaceInCell } from "./replace.js";
import { folds, sectionOf, ArrowWidget } from "./folds.js";
import { renderInline, readImage, imageURL, headingKeys, headingMark, headingSign } from "./render.js";
import { cells, drawOutput } from "./output.js";
import { EmbedWidget, readEmbed, leaveBlock } from "./embed.js";
import { pictureAfter } from "./pictures.js";
import { context, redraw } from "./context.js";
import { termsOf, usesOf } from "./uses.js";
import { definitionAt } from "./terms.js";
import { readHighlight, highlightClass } from "./highlight.js";
import { escapeHTML } from "./text.js";
import { send } from "./bridge.js";
import { make, tool } from "./dom.js";
import { isWeb, boxHTML, captionHTML, look } from "./webimages.js";

// MARK: where the cursor is, for showing symbols

/** Set while a mouse button is down, so text doesn't shift under a drag; released on mouse up. */
let frozen = false;
export const syncReveal = StateEffect.define();

export const reveal = StateField.define({
  create: () => ({ focused: false, ranges: [] }),
  update(value, tr) {
    for (const e of tr.effects) {
      if (e.is(syncReveal) && !(frozen && !e.value.force)) return { focused: e.value.focused, ranges: tr.state.selection.ranges };
    }
    if (!tr.docChanged && !tr.selection) return value;
    if (frozen && !tr.docChanged) return value;
    return { focused: value.focused, ranges: tr.state.selection.ranges };
  },
});

const freezeWhileDragging = [
  EditorView.domEventHandlers({
    mousedown(event, view) {
      if (event.button) return;
      frozen = true;
      const release = () => {
        window.removeEventListener("mouseup", release, true);
        setTimeout(() => {
          frozen = false;
          view.dispatch({ effects: syncReveal.of({ focused: view.hasFocus, force: true }) });
        }, 0);
      };
      window.addEventListener("mouseup", release, true);
    },
  }),
  EditorView.focusChangeEffect.of((_state, focused) => syncReveal.of({ focused })),
];

const touches = (shown, from, to) => shown.focused && shown.ranges.some((r) => r.from <= to && r.to >= from);

// MARK: code results — where each one belongs

export const placeCell = StateEffect.define({ map: (v, changes) => ({ ...v, pos: changes.mapPos(v.pos, 1) }) });
export const dropCell = StateEffect.define();
export const cellPlaces = StateField.define({
  create: () => [],
  update(places, tr) {
    if (tr.docChanged && places.length) places = places.map((p) => ({ id: p.id, pos: tr.changes.mapPos(p.pos, 1) }));
    for (const e of tr.effects) {
      if (e.is(placeCell)) places = [...places.filter((p) => p.id != e.value.id), e.value];
      if (e.is(dropCell)) places = places.filter((p) => p.id != e.value);
    }
    return places;
  },
});

// MARK: widgets

/** Whether the mouse is on the scroll bar along the bottom of something too wide. One that only shows while scrolling takes no room of its own. */
const onScrollBar = (box, e) => box.scrollWidth > box.clientWidth && e.clientY >= box.getBoundingClientRect().bottom - Math.max(10, box.offsetHeight - box.clientHeight);

class MathWidget extends WidgetType {
  /** `marked` is the equation with its defined symbols marked, from drawMath. `first` has those used here first. */
  constructor(tex, display, editing = false, marked = null, first = null) {
    super(); this.tex = tex; this.display = display; this.editing = editing;
    this.whole = marked?.whole || 0;
    this.html = marked?.html;
    for (const id of first || []) this.html = this.html?.replace(`data-term="${id}"`, `data-term="${id}" data-first`);
    this.isFirst = !!first?.has(this.whole);
  }
  eq(o) { return o.tex == this.tex && o.display == this.display && o.editing == this.editing && o.html == this.html && o.whole == this.whole && o.isFirst == this.isFirst; }
  toDOM(view) {
    const dom = document.createElement(this.display ? "div" : "span");
    dom.className = this.display ? "md-math-block" : "md-math";
    const problem = this.editing && mathProblem(this.tex, this.display);
    if (problem) { dom.classList.add("md-math-problem"); dom.textContent = problem.message; } else dom.innerHTML = this.html ?? (renderMath(this.tex, this.display) || "");
    if (this.whole && !problem) { const box = dom.querySelector(".katex") || dom; box.dataset.term = this.whole; if (this.isFirst) box.dataset.first = ""; }
    dom.addEventListener("mousedown", (e) => {
      if (this.display && onScrollBar(dom, e)) return;
      e.preventDefault();
      const pos = view.posAtDOM(dom);
      view.dispatch({ selection: { anchor: pos + (this.display ? 2 : 1) } });
      view.focus();
    });
    return dom;
  }
  ignoreEvent() { return true; }
}

class BulletWidget extends WidgetType {
  eq() { return true; }
  toDOM() {
    const dom = document.createElement("span");
    dom.className = "md-marker";
    dom.innerHTML = '<span class="md-bullet">•</span>';
    return dom;
  }
  ignoreEvent() { return false; }
}

class CheckWidget extends WidgetType {
  constructor(checked) { super(); this.checked = checked; }
  eq(o) { return o.checked == this.checked; }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "md-marker";
    const box = dom.appendChild(document.createElement("span"));
    box.className = "md-box" + (this.checked ? " on" : "");
    box.setAttribute("role", "checkbox");
    box.setAttribute("aria-checked", String(this.checked));
    box.addEventListener("mousedown", (e) => {
      e.preventDefault();
      e.stopPropagation();
      const line = view.state.doc.lineAt(view.posAtDOM(dom));
      toggleCheck(view, line);
    });
    return dom;
  }
  ignoreEvent() { return true; }
}

/** [-] and [x] swap; a standard "- [ ]" box goes back to [ ]. */
function toggleCheck(view, line) {
  const info = parseLine(line.text);
  if (info.kind != "check") return false;
  const at = line.from + info.box + 1;
  const off = info.bullet ? " " : "-";
  // A cursor resting on the box would make it show as symbols, so it steps to the end of the line.
  const { head } = view.state.selection.main, onBox = head >= line.from && head < line.from + info.markTo;
  view.dispatch({ ...(onBox ? { selection: { anchor: line.to } } : {}), changes: { from: at, to: at + 1, insert: info.checked ? off : "x" }, userEvent: "input.check" });
  return true;
}

class RuleWidget extends WidgetType {
  eq() { return true; }
  toDOM() { const dom = document.createElement("span"); dom.className = "md-rule"; return dom; }
  ignoreEvent() { return false; }
}

class ImageWidget extends WidgetType {
  /** One on a website is a box in its place, and a copy of one has a line above it: see webimages.js. */
  constructor(image) {
    super();
    this.image = image;
    this.url = imageURL(image.src, context.folder);
    this.key = [this.url, image.src, image.width, image.alt].join("\n");
    this.above = isWeb(image.src) ? boxHTML(image.src, true) : image.source ? captionHTML(image.src, image.source) : "";
  }
  eq(o) { return o.key == this.key && o.above == this.above; }
  /** Only the line above it changed: the image stays. */
  updateDOM(dom) {
    if (dom.memoKey != this.key || !dom.memoAbove || !this.above) return false;
    dom.memoAbove.innerHTML = this.above;
    return true;
  }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "md-image-wrap";
    dom.memoKey = this.key;
    if (this.above) { dom.memoAbove = make(dom, "span", "md-image-above"); dom.memoAbove.innerHTML = this.above; }
    if (!this.url) return dom;
    const box = make(dom, "span", "md-image-box");
    const img = box.appendChild(document.createElement("img"));
    img.className = "md-image";
    img.alt = this.image.alt;
    img.draggable = false;
    if (this.image.width) img.style.width = this.image.width + "px";
    img.addEventListener("load", () => view.requestMeasure());
    img.addEventListener("error", () => {
      dom.classList.add("missing");
      box.textContent = `Image not found: ${this.image.src}`;
      view.requestMeasure();
    });
    img.src = this.url;
    const grip = box.appendChild(document.createElement("span"));
    grip.className = "md-image-grip";
    grip.title = "Drag to resize";
    grip.addEventListener("mousedown", (e) => {
      e.preventDefault();
      e.stopPropagation();
      const startX = e.clientX, startWidth = img.getBoundingClientRect().width;
      let width = startWidth;
      const move = (m) => { width = Math.round(Math.max(40, Math.min(view.contentDOM.clientWidth, startWidth + m.clientX - startX))); img.style.width = width + "px"; };
      const up = () => {
        window.removeEventListener("mousemove", move, true);
        window.removeEventListener("mouseup", up, true);
        if (width != startWidth) setImageWidth(view, view.posAtDOM(dom), width);
      };
      window.addEventListener("mousemove", move, true);
      window.addEventListener("mouseup", up, true);
    });
    return dom;
  }
  ignoreEvent(event) { return event.target?.classList?.contains("md-image-grip") ?? false; }
}

function setImageWidth(view, pos, width) {
  const line = view.state.doc.lineAt(pos);
  for (const m of line.text.matchAll(/!\[([^\]\n]*)\]\([^)\n]*\)/g)) {
    const from = line.from + m.index;
    if (pos < from || pos > from + m[0].length) continue;
    const alt = m[1].replace(/\|\d{2,4}(?:x\d+)?$/, "");
    view.dispatch({ changes: { from: from + 2, to: from + 2 + m[1].length, insert: `${alt}|${Math.min(width, 9999)}` }, userEvent: "input.resize" });
    return;
  }
  for (const m of line.text.matchAll(/!\[\[([^[\]\n]*)\]\]/g)) {
    const from = line.from + m.index;
    if (pos < from || pos > from + m[0].length) continue;
    view.dispatch({ changes: { from: from + 3, to: from + 3 + m[1].length, insert: `${m[1].replace(/\|\d{2,4}(?:x\d+)?$/, "")}|${Math.min(width, 9999)}` }, userEvent: "input.resize" });
    return;
  }
}

/** The bar on top of a code block: its language, and Run or Stop. */
class FenceWidget extends WidgetType {
  constructor(info, status, full) { super(); this.info = info; this.status = status; this.full = full; this.missing = codeLook.missing; }
  eq(o) { return o.info == this.info && o.status == this.status && o.full == this.full && o.missing == this.missing; }
  toDOM(view) {
    const dom = document.createElement("span");
    dom.className = "md-fence-bar" + (this.full ? " full" : "");
    const language = runnable(this.info), embed = embedded(this.info);
    const at = () => view.posAtDOM(dom);
    if (this.full) {
      const select = dom.appendChild(document.createElement("select"));
      select.title = "Language of this code block";
      const menu = languageMenu(this.missing), shown = known(this.info) || embed, chosen = shown?.names[0] ?? this.info;
      const option = (value, label) => new Option(label, value, false, value == chosen);
      if (!Object.values(menu).flat().includes(shown)) select.add(option(chosen, shown?.label || chosen || "Plain text"));
      for (const l of menu.ready) select.add(option(l.names[0], l.label));
      for (const [label, languages] of [["Colors only", menu.colored], ["Not installed", menu.missing]]) {
        if (!languages.length) continue;
        const group = select.appendChild(document.createElement("optgroup"));
        group.label = label;
        for (const l of languages) group.append(option(l.names[0], l.label));
      }
      select.addEventListener("change", () => {
        dom.dispatchEvent(new CustomEvent("memo-language", { bubbles: true, detail: select.value }));
        const line = view.state.doc.lineAt(at());
        const ticks = /^\s*(`{3,}|~{3,})/.exec(line.text)?.[0] || "```";
        view.dispatch({ changes: { from: line.from + ticks.length, to: line.to, insert: select.value } });
      });
    }
    make(dom, "span", "grow");
    if (embed) {
      tool(dom, "Done", `Show the ${embed.label.toLowerCase()} (Shift-Return)`, () => leaveBlock(view, syntaxTree(view.state).resolveInner(at(), 1)), "run");
    }
    if (language) {
      const busy = this.status == "running" || this.status == "queued";
      tool(dom, busy ? "Stop" : "Run", busy ? "Stop this block" : `Run this ${language.label} block (Shift-Return)`,
        () => dom.dispatchEvent(new CustomEvent(busy ? "memo-stop" : "memo-run", { bubbles: true, detail: at() })), busy ? "stop" : "run");
    }
    return dom;
  }
  ignoreEvent() { return true; }
}

class OutputWidget extends WidgetType {
  constructor(cell) { super(); this.cell = cell; this.version = cell.version; }
  eq(o) { return o.cell == this.cell && o.version == this.version; }
  get estimatedHeight() { return this.cell.height || 60; }
  toDOM(view) {
    // Padded, not given a margin, so the editor counts the space when it measures the block.
    const slot = document.createElement("div");
    slot.className = "memo-output-slot";
    this.draw(slot, view);
    return slot;
  }
  updateDOM(slot, view, from) {
    if (from && from.cell.id != this.cell.id) return false;
    this.draw(slot, view);
    return true;
  }
  draw(slot, view) {
    const dom = slot.firstChild || slot.appendChild(document.createElement("div"));
    drawOutput(dom, this.cell);
    view.requestMeasure({ read: () => { if (slot.isConnected) this.cell.height = slot.offsetHeight; } });
  }
  ignoreEvent() { return true; }
}

// MARK: tables — cells are edited in place

let focusCell = null; // {from, row, column}: the cell to focus once its table has been redrawn
export let commitCell = () => {};

class TableWidget extends WidgetType {
  /** `links` and `headings` (with the equations) are what its links were found in, and `terms` the definitions; with any different, it is drawn again. */
  constructor(source, links, headings, terms) { super(); this.source = source; this.links = links; this.headings = headings; this.terms = terms; this.look = source.includes("![") ? look.changes : 0; }
  eq(o) { return o.source == this.source && o.links == this.links && o.headings == this.headings && o.terms == this.terms && o.look == this.look; }
  toDOM(view) {
    const table = parseTable(this.source);
    const inline = (text) => renderInline(text, { ...context, live: true, headings: ownHeadings(view.state.doc), equations: () => ownEquations(view.state.doc), ...marking(this.terms) });
    const wrap = document.createElement("div");
    wrap.className = "md-table-wrap";
    const dom = document.createElement("table");
    dom.className = "md-table";
    const from = () => view.posAtDOM(wrap);
    const texts = () => table.rows.map((r) => Array.from({ length: table.columns }, (_, i) => r[i]?.text || ""));

    const rewrite = (change, focus) => {
      const rows = texts(), align = Array.from({ length: table.columns }, (_, i) => table.align[i] || "");
      change(rows, align);
      const start = from();
      focusCell = focus ? { from: start, ...focus } : null;
      const insert = rows.length && rows[0].length ? formatTable(rows, align) : "";
      view.dispatch({ changes: { from: start, to: start + this.source.length, insert }, userEvent: "input.table" });
    };

    let active = null; // {row, column}
    const bar = document.createElement("div");
    bar.className = "md-table-bar";
    const button = (label, title, action) => tool(bar, label, title, () => { const at = active; commitCell(); action(at); });
    const alive = () => view.contentDOM.querySelectorAll(".md-table-wrap");
    // Committing a cell redraws the table, so tools act on the widget that is on the page afterwards.
    const onCurrent = (run) => (at) => {
      const start = from();
      for (const other of alive()) if (view.posAtDOM(other) == start && other.memoRewrite) return run(other.memoRewrite, at);
      run(rewrite, at);
    };
    button("+ Row", "Add a row below", onCurrent((rw, at) => rw((rows) => rows.splice(at.row + 1, 0, Array(rows[0].length).fill("")), { row: at.row + 1, column: at.column })));
    button("+ Column", "Add a column to the right", onCurrent((rw, at) => rw((rows, align) => { rows.forEach((r) => r.splice(at.column + 1, 0, "")); align.splice(at.column + 1, 0, ""); }, { row: at.row, column: at.column + 1 })));
    button("− Row", "Delete this row", onCurrent((rw, at) => rw((rows) => rows.splice(at.row, 1), null)));
    button("− Column", "Delete this column", onCurrent((rw, at) => rw((rows, align) => { rows.forEach((r) => r.splice(at.column, 1)); align.splice(at.column, 1); }, null)));
    button("Edit as text", "Show this table's Markdown", () => { view.dispatch({ selection: { anchor: from() } }); view.focus(); });
    wrap.append(bar, dom);
    wrap.memoRewrite = rewrite;

    const commit = () => {
      if (!active) return;
      const { row, column, td } = active;
      active = null;
      commitCell = () => {};
      wrap.classList.remove("editing");
      td.contentEditable = "false";
      const raw = td.textContent.replace(/[\n\u00a0]+/g, " ").trim();
      const typed = raw.replace(/\\?\|/g, "\\|");
      const before = table.rows[row][column]?.text || "";
      if (typed == before) { td.innerHTML = inline(before); return; }
      const cell = table.rows[row][column];
      const start = from();
      if (cell && cell.text) view.dispatch({ changes: { from: start + cell.from, to: start + cell.to, insert: typed }, userEvent: "input.table" });
      else rewrite((rows) => { rows[row][column] = typed; }, focusCell);
    };
    const edit = (td, row, column) => {
      if (active?.td == td) return;
      commitCell();
      active = { row, column, td };
      commitCell = commit;
      wrap.classList.add("editing");
      td.textContent = (table.rows[row][column]?.text || "").replace(/\\\|/g, "|");
      td.contentEditable = "plaintext-only";
      td.focus();
      const range = document.createRange();
      range.selectNodeContents(td);
      range.collapse(false);
      getSelection().removeAllRanges();
      getSelection().addRange(range);
    };
    const go = (row, column) => {
      const start = from();
      focusCell = { from: start, row, column };
      const version = view.state.doc;
      commit();
      if (view.state.doc == version) { focusCell = null; const td = dom.rows[row]?.cells[column]; if (td) edit(td, row, column); }
    };
    table.rows.forEach((r, row) => {
      const tr = dom.insertRow();
      for (let column = 0; column < table.columns; column++) {
        const td = tr.appendChild(document.createElement(row == 0 ? "th" : "td"));
        if (table.align[column]) td.style.textAlign = table.align[column];
        td.innerHTML = r[column] ? inline(r[column].text) : "";
        td.addEventListener("mousedown", (e) => {
          if (active?.td == td) return;
          const link = e.target.closest?.(".md-link"), tag = e.target.closest?.(".md-tag");
          if (link || tag) { e.preventDefault(); if (link) openLink(view, link.dataset.link || link.getAttribute("href")); else openTag(tag); return; }
          e.preventDefault();
          edit(td, row, column);
        });
        td.addEventListener("blur", () => { if (active?.td == td) commit(); });
        td.addEventListener("keydown", (e) => {
          if (active?.td != td) return;
          const last = table.rows.length - 1;
          if (e.key == "Tab" || e.key == "Enter") replaceInCell("\n", 0);
          if (e.key == "Tab") {
            e.preventDefault();
            const next = row * table.columns + column + (e.shiftKey ? -1 : 1);
            if (next < 0) return;
            if (next < table.rows.length * table.columns) return go(Math.floor(next / table.columns), next % table.columns);
            const typed = td.textContent.trim().replace(/\\?\|/g, "\\|");
            active = null; commitCell = () => {};
            rewrite((rows) => { rows[row][column] = typed; rows.push(Array(rows[0].length).fill("")); }, { row: last + 1, column: 0 });
          } else if (e.key == "Enter") {
            e.preventDefault();
            if (row < last) go(row + 1, column);
            else { commit(); leave(); }
          } else if (e.key == "Escape") { e.preventDefault(); commit(); leave(); }
          else if (e.key == "ArrowDown" && row < last) { e.preventDefault(); go(row + 1, column); }
          else if (e.key == "ArrowUp" && row > 0) { e.preventDefault(); go(row - 1, column); }
          e.stopPropagation();
        });
        td.addEventListener("input", (e) => { if (active?.td == td && e.inputType == "insertText" && !e.isComposing && e.data?.length == 1) replaceInCell(e.data, 1); });
        td.addEventListener("paste", (e) => {
          e.preventDefault(); e.stopPropagation();
          document.execCommand("insertText", false, (e.clipboardData.getData("text/plain") || "").replace(/\s*\n\s*/g, " "));
        });
      }
    });
    /** Puts the cursor on the line after the table, adding one if the note ends here. */
    const leave = () => leaveBlock(view, { to: Math.min(view.state.doc.length, tableEnd(view, wrap.isConnected ? from() : lastStart)) });
    let lastStart = 0;
    queueMicrotask(() => {
      if (!wrap.isConnected) return;
      lastStart = from();
      const target = focusCell;
      if (target && target.from == lastStart) {
        focusCell = null;
        const td = dom.rows[target.row]?.cells[target.column];
        if (td) edit(td, target.row, target.column);
      }
    });
    return wrap;
  }
  ignoreEvent() { return true; }
}

function tableEnd(view, pos) {
  let end = pos;
  syntaxTree(view.state).iterate({ from: pos, to: pos + 1, enter(n) { if (n.name == "Table") end = n.to; } });
  return end;
}

// MARK: links

/** How a table's words and equations are drawn, with the terms in them marked. */
const marking = (terms) => (terms.empty ? {} : {
  mark(text) {
    let out = "", at = 0;
    for (const { from, to, id } of terms.inText(text)) { out += escapeHTML(text.slice(at, from)) + `<span class="md-term" data-term="${id}">${escapeHTML(text.slice(from, to))}</span>`; at = to; }
    return out + escapeHTML(text.slice(at));
  },
  math(tex, display) { const { html, whole } = terms.drawMath(tex, display); return whole ? `<span data-term="${whole}">${html}</span>` : html; },
});
/** Where the note uses what is defined, by line. */
export const usesHere = (doc) => usesOf(doc, (text, double) => !!resolve((double && splitLabel(text, context.folder, context.index)?.target) || text, doc));

/** The keys of the headings in the note being edited, kept for as long as its text stays the same. */
const headingCache = new WeakMap();
function ownHeadings(doc) {
  if (!headingCache.has(doc)) headingCache.set(doc, headingKeys(() => doc.toString()));
  return headingCache.get(doc);
}
/** The note's equations and their numbers, kept in the same way. */
const equationCache = new WeakMap();
export function ownEquations(doc) {
  if (!equationCache.has(doc)) equationCache.set(doc, equationsIn(doc.toString()));
  return equationCache.get(doc);
}
const resolve = (text, doc) => resolveLink(text, context.folder, context.index, ownHeadings(doc), () => ownEquations(doc));

function openLink(view, text) {
  const link = resolve(text, view.state.doc);
  if (link?.kind == "heading") showHeading(view, link.heading);
  else if (link?.kind == "equation") showLine(view, link.row.eq.from, "center");
  else if (link) send("open", link);
}
const openTag = (dom) => send("tag", { tag: dom.textContent.trim().slice(1) });

/** Goes to a line, opening the sections it is collapsed in. In a table or equation only the page moves: a cursor there shows its text. */
export function showLine(view, pos, y = "start") {
  const line = view.state.doc.lineAt(pos), drawn = blocksIn(view.state, line.from, line.to).some((n) => n.name != "FencedCode");
  view.dispatch({ ...(drawn ? {} : { selection: { anchor: line.from } }), effects: EditorView.scrollIntoView(line.from, { y, yMargin: 24 }) });
  view.focus();
}
/** Goes to the first heading called this, or the equation with this label. false if there is neither. */
export function showHeading(view, heading) {
  const all = headingsOf(view.state.doc.toString()), find = (key) => all.find((h) => headingKey(h.text) == key);
  const found = find(headingKey(heading)) || find(headingKey(decode(heading)));
  if (found) { showLine(view, found.from); return true; }
  const { labels } = ownEquations(view.state.doc), row = labels.get(labelKey(heading)) || labels.get(labelKey(decode(heading)));
  if (row) showLine(view, row.eq.from, "center");
  return !!row;
}

/** Stands in for symbols that show as something shorter: the # in a link to a heading, and the :: after a term. */
class SignWidget extends WidgetType {
  constructor(sign) { super(); this.sign = sign; }
  eq(o) { return o.sign == this.sign; }
  toDOM() { const dom = document.createElement("span"); dom.textContent = this.sign; return dom; }
  ignoreEvent() { return false; }
}

/** The number that stands for [#label]. */
class ReferenceWidget extends WidgetType {
  constructor(target, row) { super(); this.target = target; this.number = row.number; this.label = row.labels[0]; }
  eq(o) { return o.target == this.target && o.number == this.number && o.label == this.label; }
  toDOM() { const dom = make(document.createElement("span"), "span", "md-link", this.number); dom.dataset.link = this.target; dom.dataset.equation = this.label; return dom; }
  ignoreEvent() { return false; }
}

const linkClicks = EditorView.domEventHandlers({
  mousedown(event, view) {
    if (event.button) return false;
    const dom = event.target.closest?.("[data-link], .md-tag.closed");
    if (!dom || !view.contentDOM.contains(dom)) return false;
    event.preventDefault();
    if (dom.dataset.link) openLink(view, dom.dataset.link); else openTag(dom);
    return true;
  },
});

// MARK: blocks that replace or follow whole lines

const BLOCKS = new Set(["FencedCode", "BlockMath", "Table"]);

/** The tree's blocks that span lines, without walking into paragraphs. */
export function blocksIn(state, from = 0, to = state.doc.length) {
  const tree = ensureSyntaxTree(state, to, 60) || syntaxTree(state);
  const found = [];
  tree.iterate({
    from, to,
    enter(ref) {
      if (BLOCKS.has(ref.name)) { found.push(ref.node); return false; }
      if (ref.name == "Paragraph" || ref.name.startsWith("ATXHeading")) return false;
    },
  });
  return found;
}

const atom = Decoration.mark({});

/** The block decorations, and the picture lines under graphs and diagrams, which are hidden and skipped over. */
function buildBlocks(state) {
  const shown = state.field(reveal), places = state.field(cellPlaces), doc = state.doc;
  const decorations = [], atoms = [], terms = termsOf(doc), uses = usesHere(doc), equations = ownEquations(doc);
  for (const node of blocksIn(state)) {
    const first = doc.lineAt(node.from), last = doc.lineAt(node.to);
    if (node.name == "Table") {
      if (touches(shown, first.from, last.to) || node.from != first.from) continue;
      const source = doc.sliceString(node.from, node.to), headings = /[[(]#/.test(source) ? [...ownHeadings(doc)(), ...[...equations.labels].map(([key, row]) => "\\" + key + row.number)].join("\n") : "";
      decorations.push(Decoration.replace({ widget: new TableWidget(source, context.index, headings, terms), block: true }).range(node.from, node.to));
    } else if (node.name == "BlockMath") {
      const tex = equations.starts.get(node.from)?.shown ?? doc.sliceString(node.from, node.to).replace(/^\$\$|\$\$\s*$/g, "");
      const widget = new MathWidget(tex, true, false, terms.drawMath(tex, true), uses.get(first.number)?.math.values().next().value);
      if (touches(shown, first.from, last.to)) decorations.push(Decoration.widget({ widget: new MathWidget(tex, true, true), block: true, side: 1 }).range(last.to));
      else decorations.push(Decoration.replace({ widget, block: true }).range(first.from, last.to));
    } else {
      const embed = readEmbed(node, state);
      if (embed) {
        // Shown in place of its text, unless the cursor is in the text; then below it, following along.
        const open = !embed.closed || node.from != first.from || touches(shown, first.from, last.to);
        const widget = new EmbedWidget(embed.kind, embed.source, open);
        // The line under it with its picture for other apps is covered by the block too: a line of no height of its
        // own would catch clicks meant for the line below it.
        const picture = embed.closed && pictureAfter(doc, node, embed.kind);
        if (picture) {
          decorations.push(Decoration.replace({ widget, block: true }).range(open ? picture.from : first.from, picture.to));
          atoms.push(atom.range(last.to, Math.min(doc.length, picture.to + 1)));
        } else decorations.push(open ? Decoration.widget({ widget, block: true, side: 1 }).range(last.to) : Decoration.replace({ widget, block: true }).range(first.from, last.to));
        continue;
      }
      const place = places.find((p) => p.pos == node.from);
      const cell = place && cells.get(place.id);
      if (cell) decorations.push(Decoration.widget({ widget: new OutputWidget(cell), block: true, side: 1 }).range(last.to));
    }
  }
  return { decorations: Decoration.set(decorations, true), atoms: Decoration.set(atoms, true) };
}

const blockField = StateField.define({
  create: (state) => buildBlocks(state),
  update(value, tr) {
    const stale = tr.docChanged || tr.startState.field(reveal) != tr.state.field(reveal)
      || tr.startState.field(cellPlaces) != tr.state.field(cellPlaces)
      || syntaxTree(tr.startState) != syntaxTree(tr.state)
      || tr.effects.some((e) => e.is(redraw));
    return stale ? buildBlocks(tr.state) : value;
  },
  provide: (field) => [EditorView.decorations.from(field, (v) => v.decorations), EditorView.atomicRanges.from(field, (v) => () => v.atoms)],
});
/** Whether [from, to) is in a hidden picture line. */
const inPicture = (state, from, to) => { let found = false; state.field(blockField).atoms.between(from, to, () => { found = true; return false; }); return found; };

// MARK: formatting inside lines

const STYLES = {
  Emphasis: "md-em", StrongEmphasis: "md-strong", Underline: "md-underline",
  Strikethrough: "md-strike", InlineCode: "md-code",
};
const MARKS = new Set(["EmphasisMark", "UnderlineMark", "StrikethroughMark", "CodeMark"]);
const hide = Decoration.replace({});
const dim = Decoration.mark({ class: "md-symbol" });
const mathSource = Decoration.mark({ class: "md-math-source", attributes: { spellcheck: "false" } });

/** Settings → Code: whether lines have numbers, and long ones go on below (see codescroll.js). */
export const codeLook = { numbers: false, wraps: true, missing: [] };

function buildInline(view) {
  const { state } = view, doc = state.doc, shown = state.field(reveal), places = state.field(cellPlaces);
  const out = [], seen = new Set(), blockLines = new Map(), terms = termsOf(doc), uses = usesHere(doc);
  const slice = (a, b) => doc.sliceString(a, b);
  const add = (decoration, from, to) => { if (to > from) out.push(decoration.range(from, to)); };
  const line = (number, spec) => out.push(Decoration.line(spec).range(doc.line(number).from));

  /** Marks in red what is wrong in the LaTeX at [from, to), except a command whose name is still being typed. */
  const badMath = (from, to, display) => {
    const source = slice(from, to), width = source.startsWith("$$") ? 2 : 1;
    const problem = mathProblem(source.slice(width, -width), display || width == 2);
    if (!problem) return;
    const a = from + width + problem.from, b = from + width + problem.to;
    if (/^\\[a-zA-Z]*$/.test(slice(a, b)) && state.selection.main.head == b) return;
    add(Decoration.mark({ class: "md-math-bad", attributes: { title: problem.message } }), a, b);
  };

  for (const { from, to } of view.visibleRanges) {
    for (const node of blocksIn(state, from, to)) {
      const first = doc.lineAt(node.from).number, last = doc.lineAt(node.to).number;
      const digits = codeLook.numbers && node.name == "FencedCode" && !embedded(readFence(node, slice).info) ? String(last - first).length : 0;
      for (let n = first; n <= last; n++) blockLines.set(n, { node, first, last, digits });
    }
    syntaxTree(state).iterate({
      from, to,
      enter(ref) {
        const { name } = ref;
        if (BLOCKS.has(name)) return false;
        const key = name + ref.from;
        if (STYLES[name]) {
          if (seen.has(key)) return;
          seen.add(key);
          add(Decoration.mark({ class: STYLES[name], ...(name == "InlineCode" ? { attributes: { spellcheck: "false" } } : {}) }), ref.from, ref.to);
          const open = touches(shown, ref.from, ref.to);
          for (let c = ref.node.firstChild; c; c = c.nextSibling) if (MARKS.has(c.name)) add(open ? dim : hide, c.from, c.to);
          return;
        }
        if (name == "Highlight") {
          if (seen.has(key)) return;
          seen.add(key);
          const [first, last] = ref.node.getChildren("HighlightMark"), { color, length, hides } = readHighlight(slice(first.to, last.from));
          add(Decoration.mark({ class: highlightClass(color) }), ref.from, ref.to);
          const look = touches(shown, ref.from, ref.to) ? dim : hide;
          add(look, first.from, first.to + (hides ? length : 0));
          add(look, last.from, last.to);
          return;
        }
        if (name == "InlineMath") {
          if (seen.has(key)) return false;
          seen.add(key);
          if (touches(shown, ref.from, ref.to)) { add(mathSource, ref.from, ref.to); badMath(ref.from, ref.to, false); return false; }
          const source = slice(ref.from, ref.to);
          if (source.includes("\n")) return false;
          const tex = source.replace(/^\$+|\$+$/g, ""), at = doc.lineAt(ref.from);
          add(Decoration.replace({ widget: new MathWidget(tex, false, false, terms.drawMath(tex, false), uses.get(at.number)?.math.get(ref.from - at.from)) }), ref.from, ref.to);
          return false;
        }
        if (name == "Image") {
          if (seen.has(key)) return false;
          seen.add(key);
          if (inPicture(state, ref.from, ref.to)) return false;
          const widget = new ImageWidget(readImage(ref.node, slice));
          if (!widget.image.src || slice(ref.from, ref.to).includes("\n")) return false;
          if (touches(shown, ref.from, ref.to)) {
            add(dim, ref.from, ref.to);
            out.push(Decoration.widget({ widget, side: 1 }).range(ref.to));
          } else add(Decoration.replace({ widget }), ref.from, ref.to);
          return false;
        }
        if (name == "NoteLink" || name == "Link") {
          if (seen.has(key)) return;
          seen.add(key);
          let bodyFrom, bodyTo, target, label = null;
          if (name == "NoteLink") {
            const marks = ref.node.getChildren("NoteLinkMark");
            [bodyFrom, bodyTo] = [marks[0].to, marks[1].from];
            target = slice(bodyFrom, bodyTo);
            // [[Note|words]] shows its words.
            label = marks[0].to - marks[0].from == 2 ? splitLabel(target, context.folder, context.index) : null;
            if (label && resolve(label.target, doc)) target = label.target; else label = null;
          } else {
            const marks = ref.node.getChildren("LinkMark"), url = ref.node.getChild("URL");
            if (!url || marks.length < 2) return;
            [bodyFrom, bodyTo] = [marks[0].to, marks[1].from];
            target = slice(url.from, url.to);
          }
          const link = resolve(target, doc);
          if (!link) return;
          const open = touches(shown, ref.from, ref.to);
          if (slice(ref.from, ref.to).includes("\n")) return;
          if (label && !open) bodyFrom += label.from;
          if (link.kind == "equation" && name == "NoteLink" && !label && !open) { add(Decoration.replace({ widget: new ReferenceWidget(target, link.row) }), ref.from, ref.to); return false; }
          add(Decoration.mark({ class: "md-link", attributes: open ? {} : { "data-link": target } }), bodyFrom, bodyTo);
          add(open ? dim : hide, ref.from, bodyFrom);
          add(open ? dim : hide, bodyTo, ref.to);
          const mark = name == "NoteLink" && !label && !open ? headingMark(target, link) : -1;
          if (mark >= 0) add(Decoration.replace({ widget: new SignWidget(headingSign(link)) }), bodyFrom + mark, bodyFrom + mark + 1);
          return name == "Link" ? undefined : false;
        }
        if (name == "URL" && ref.node.parent?.name != "Link" && ref.node.parent?.name != "Image") {
          if (seen.has(key)) return;
          seen.add(key);
          const text = slice(ref.from, ref.to), target = text.includes("@") && !/^\w+:/.test(text) ? "mailto:" + text : text;
          if (resolve(target, doc)) {
            add(Decoration.mark({ class: "md-link", attributes: touches(shown, ref.from, ref.to) ? {} : { "data-link": target } }), ref.from, ref.to);
          }
          return;
        }
        if (name == "Tag" && !seen.has(key)) {
          seen.add(key);
          add(Decoration.mark({ class: "md-tag" + (touches(shown, ref.from, ref.to) ? "" : " closed") }), ref.from, ref.to);
          return;
        }
        if (name == "Escape" && !seen.has(key)) {
          seen.add(key);
          if (!touches(shown, ref.from, ref.to)) add(hide, ref.from, ref.from + 1);
        }
      },
    });

    const lastLine = doc.lineAt(to).number;
    for (let n = doc.lineAt(from).number; n <= lastLine; n++) {
      if (seen.has(n)) continue;
      seen.add(n);
      const block = blockLines.get(n), l = doc.line(n);
      if (block) {
        if (block.node.name != "FencedCode") {
          const math = block.node.name == "BlockMath";
          line(n, { class: "md-source" + (math ? " md-math-lines" : ""), attributes: math ? { spellcheck: "false" } : {} });
          if (math && !seen.has(block.node.from + "$") && touches(shown, doc.line(block.first).from, doc.line(block.last).to)) {
            seen.add(block.node.from + "$");
            badMath(block.node.from, block.node.to, true);
          }
          continue;
        }
        const { node, first, last, digits } = block;
        const fence = n == first || n == last ? readFence(node, slice) : null;
        const isLast = n == last && n != first && fence.closed;
        line(n, { class: "cm-code" + (n == first ? " cm-code-first" : "") + (n == last ? " cm-code-last" : "") + (isLast && !touches(shown, l.from, l.to) ? " cm-code-end" : ""),
          attributes: { spellcheck: "false", ...(digits && n > first && !isLast ? { "data-line": String(n - first), style: `--digits:${digits}` } : {}) } });
        if (n == first) {
          const place = places.find((p) => p.pos == node.from);
          const status = place ? cells.get(place.id)?.status : null;
          const open = touches(shown, l.from, l.to);
          const widget = new FenceWidget(fence.info, status, !open);
          if (open) out.push(Decoration.widget({ widget, side: 1 }).range(l.to));
          else add(Decoration.replace({ widget }), l.from, l.to);
        } else if (isLast && !touches(shown, l.from, l.to)) add(hide, l.from, l.to);
        continue;
      }
      const info = parseLine(l.text), on = touches(shown, l.from, l.to);
      if (on && l.text.includes("$")) {
        const { head } = state.selection.main, start = head >= l.from && head <= l.to ? unfinishedMath(l.text.slice(0, head - l.from)) : -1;
        if (start >= 0 && !seen.has("InlineMath" + (l.from + start))) add(mathSource, l.from + start, head);
      }
      for (const u of uses.get(n)?.words || []) add(Decoration.mark({ class: "md-term", attributes: { "data-term": String(u.id), ...(u.first ? { "data-first": "" } : {}) } }), l.from + u.from, l.from + u.to);
      const head = definitionAt(l.text);
      if (head) {
        // Eigenvalue:: shows as a bold name and one colon, until the cursor is there.
        add(Decoration.mark({ class: "md-defined" }), l.from + head.from, l.from + head.to);
        if (touches(shown, l.from + head.from, l.from + head.at + 2)) add(dim, l.from + head.at, l.from + head.at + 2);
        else add(Decoration.replace({ widget: new SignWidget(":") }), l.from + head.to, l.from + head.at + 2);
      }
      if (info.kind == "heading") {
        line(n, { class: `md-h${info.depth}` });
        if (sectionOf(state, l)) out.push(Decoration.widget({ widget: new ArrowWidget(state.field(folds).lines.includes(l.from)), side: -1 }).range(l.from));
        add(on ? dim : hide, l.from, l.from + info.markTo);
        continue;
      }
      if (info.kind == "quote") {
        line(n, { class: "md-quote" });
        add(on ? dim : hide, l.from, l.from + info.markTo);
        continue;
      }
      if (!info.kind && /^\s*([-*_])[ \t]*(?:\1[ \t]*){2,}$/.test(l.text)) {
        if (!on) add(Decoration.replace({ widget: new RuleWidget() }), l.from, l.to);
        continue;
      }
      if (!info.kind && !info.indent) continue;
      const markText = l.text.slice(info.markFrom, info.markTo).trim();
      const width = !info.kind ? 0 : info.kind == "number" ? Math.max(1.6, markText.length * 0.62 + 0.4) : 1.6;
      line(n, {
        class: (info.kind ? "md-item" : "md-indented") + (info.checked ? " md-done" : "") + (info.level ? " md-guides" : ""),
        attributes: { style: `--level:${info.level};--columns:${info.columns};--marker:${width}em` },
      });
      add(Decoration.mark({ class: "md-indent" }), l.from, l.from + info.indent);
      const a = l.from + info.markFrom, b = l.from + info.markTo;
      if (!info.kind) continue;
      const open = touches(shown, a, b - 1);
      if (info.kind == "number" || open) add(Decoration.mark({ class: "md-marker" + (open && info.kind != "number" ? " md-symbol" : "") }), a, b);
      else add(Decoration.replace({ widget: info.kind == "check" ? new CheckWidget(info.checked) : new BulletWidget() }), a, b);
    }
  }
  return Decoration.set(out, true);
}

const inlinePlugin = ViewPlugin.fromClass(class {
  constructor(view) { this.decorations = buildInline(view); }
  update(update) {
    if (update.docChanged || update.viewportChanged
      || update.startState.field(reveal) != update.state.field(reveal)
      || update.startState.field(folds) != update.state.field(folds)
      || update.startState.field(cellPlaces) != update.state.field(cellPlaces)
      || syntaxTree(update.startState) != syntaxTree(update.state)
      || update.transactions.some((tr) => tr.effects.some((e) => e.is(redraw)))) this.decorations = buildInline(update.view);
  }
}, { decorations: (plugin) => plugin.decorations });

export const preview = [folds, reveal, cellPlaces, blockField, inlinePlugin, linkClicks, freezeWhileDragging];
