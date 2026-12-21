// The panel beside the note: its outline, and what its terms mean.
import { EditorView } from "@codemirror/view";
import { headingsOf } from "./links.js";
import { renderInline, renderNote } from "./render.js";
import { showLine, usesHere } from "./preview.js";
import { definitionsOnPage, termsOf } from "./uses.js";
import { defining } from "./terms.js";
import { context } from "./context.js";
import { make, tool } from "./dom.js";
import { escapeHTML } from "./text.js";
import { send } from "./bridge.js";

const WAIT = 200, NARROW = 200, WIDE = 480, AT_ONCE = 60;
const folderOf = (d) => d.path.slice(0, Math.max(0, d.path.lastIndexOf("/")));
const fold = (text) => text.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
/** A name as it is sorted and searched for: "$\lambda$" by "lambda". */
const plain = (name) => fold(name.replace(/[$\\{}*_=`~]/g, "")).trim();
const shownPath = (path) => path.replaceAll("/", " › ");

/**
 * `view()` gives the editor and `scroller` what the note scrolls in. `go(definition)` opens a definition, `follow(link, folder)`
 * a link in one, `define()` starts one at the cursor, and `figure` draws graphs and diagrams.
 */
export function makePanel({ root, scroller, view, figure, go, follow, define }) {
  let kind = "", everywhere = false, timer = 0, drawn = "", headings = [], limit = AT_ONCE;
  const opened = new Set(), bodies = new Map();

  const grip = make(root, "div", "panel-grip"), top = make(root, "div", "panel-top"), tabs = make(top, "div", "panel-tabs");
  tabs.setAttribute("role", "tablist");
  const choose = (next) => { set({ kind: next }); send("panel", { kind: next }); };
  const buttons = Object.fromEntries([["outline", "Outline"], ["definitions", "Definitions"]].map(([id, label]) => {
    const button = tool(tabs, label, "", () => choose(id));
    button.setAttribute("role", "tab");
    return [id, button];
  }));
  const shut = tool(top, "×", "Close", () => choose(""), "panel-close");
  shut.setAttribute("aria-label", "Close panel");

  const tools = make(root, "div", "panel-tools"), scope = make(tools, "div", "panel-scope");
  const here = tool(scope, "This note", "Terms this note uses or defines", () => show(false)), all = tool(scope, "All notes", "Every term with a definition", () => show(true));
  tool(tools, "+", "New definition, of the word at the cursor", define, "panel-add").setAttribute("aria-label", "New definition");
  const filter = make(tools, "input", "panel-filter");
  Object.assign(filter, { type: "search", placeholder: "Find a term", spellcheck: false });
  filter.setAttribute("aria-label", "Find a term");
  filter.addEventListener("input", () => { limit = AT_ONCE; draw(); });
  filter.addEventListener("keydown", (e) => {
    if (e.key != "Escape") return;
    e.preventDefault();
    if (filter.value) { filter.value = ""; draw(); } else view().focus();
  });
  const list = make(root, "div", "panel-list");
  function show(everything) { everywhere = everything; limit = AT_ONCE; draw(); list.scrollTop = 0; }

  /** Shows a part of the panel, or with kind "" none of it. */
  function set({ kind: next = kind, width }) {
    if (width) document.documentElement.style.setProperty("--panel", width + "px");
    if (next == kind) return;
    kind = next;
    root.hidden = !kind;
    drawn = "";
    draw();
    list.scrollTop = 0;
    view().requestMeasure();
  }

  // MARK: outline

  function drawOutline() {
    headings = headingsOf(view().state.doc.toString());
    const above = [];
    let html = "";
    headings.forEach(({ text, depth }, i) => {
      while (above.length && above[above.length - 1] >= depth) above.pop();
      html += `<button type="button" class="panel-heading" data-at="${i}" style="--level:${above.length}">${renderInline(text, { folder: context.folder, index: context.index })}</button>`;
      above.push(depth);
    });
    put(html || '<div class="panel-empty">The headings of this note show here. Start a line with # and a space to make one.</div>');
    follows();
  }
  /** Marks the heading the cursor is under, or when the cursor has been scrolled away, the one at the top of the page. */
  function follows() {
    if (kind != "outline" || !headings.length) return;
    const v = view(), { head } = v.state.selection.main, box = scroller.getBoundingClientRect(), block = v.lineBlockAt(head), y = v.documentTop + block.top;
    const pos = y + block.height > box.top && y < box.bottom ? head : v.lineBlockAtHeight(box.top + 40 - v.documentTop).from;
    let at = -1;
    while (at + 1 < headings.length && headings[at + 1].from <= pos) at++;
    const old = list.querySelector(".on"), now = list.children[at];
    if (old == now) return;
    old?.classList.remove("on");
    old?.removeAttribute("aria-current");
    if (!now?.dataset.at) return;
    now.classList.add("on");
    now.setAttribute("aria-current", "true");
    if (now.offsetTop < list.scrollTop) list.scrollTop = now.offsetTop - 6;
    else if (now.offsetTop + now.offsetHeight > list.scrollTop + list.clientHeight) list.scrollTop = now.offsetTop + now.offsetHeight - list.clientHeight + 6;
  }

  // MARK: definitions

  let shown = [];
  const keyOf = (d) => d.path + "\n" + d.names.join();
  function row(d) {
    const key = d.path + "\n" + d.names.join() + "\n" + d.body;
    let html = bodies.get(key);
    if (!html) {
      const around = { folder: folderOf(d), index: context.index, partial: true };
      html = `<div class="card-names">${d.names.map((n) => renderInline(n, around)).join(", ")}</div><div class="panel-meaning">${d.body ? renderNote(d.body, around, new Map(), figure) : '<div class="card-empty">Nothing is written after the :: yet.</div>'}</div>`;
      if (bodies.size > 2000) bodies.clear();
      bodies.set(key, html);
    }
    shown.push(d);
    return `<section class="panel-term print version${opened.has(keyOf(d)) ? " open" : ""}" data-at="${shown.length - 1}">${html}<button type="button" class="panel-from" title="Go to this definition">${d.path == context.path ? "This note" : escapeHTML(shownPath(d.path))}</button></section>`;
  }
  function drawDefinitions() {
    const { doc } = view().state, wanted = plain(filter.value);
    here.classList.toggle("on", !everywhere);
    all.classList.toggle("on", everywhere);
    const found = (d) => !wanted || d.names.some((n) => plain(n).includes(wanted)) || fold(d.body).includes(wanted);
    const every = termsOf(doc).definitions, mine = everywhere ? every : definitionsOnPage(doc, usesHere(doc));
    let some = mine.filter(found), html = "", course = null;
    const count = some.length;
    shown = [];
    if (everywhere) {
      const names = new Map(some.map((d) => [d, plain(d.names[0])])), top = (d) => (d.path.includes("/") ? d.path.slice(0, d.path.indexOf("/")) : ""), own = top(context);
      // This note's course comes first, and in each course the terms go from A to Z.
      some.sort((a, b) => (top(b) == own) - (top(a) == own) || top(a).localeCompare(top(b), undefined, { numeric: true }) || names.get(a).localeCompare(names.get(b), undefined, { numeric: true }));
      for (const d of some.slice(0, limit)) {
        if (top(d) != course) { course = top(d); html += `<div class="panel-course">${escapeHTML(course || "Not in a folder")}</div>`; }
        html += row(d);
      }
    } else html = some.slice(0, limit).map(row).join("");
    if (count > limit) html += `<button type="button" class="panel-more">Show ${Math.min(AT_ONCE, count - limit)} more of ${count - limit}</button>`;
    if (!count) html = `<div class="panel-empty">${wanted ? "No term matches." : everywhere ? "Nothing has a definition yet. Write a term, :: and a space, and then what it means." : "This note uses no terms with a definition. Write a term, :: and a space, and then what it means."}</div>`
      + (!everywhere && every.some(found) ? `<button type="button" class="panel-more" data-all>${wanted ? "Look in all notes" : "Show all notes’ terms"}</button>` : "");
    put(html);
    shorten();
    for (const img of list.querySelectorAll("img")) img.addEventListener("load", shorten);
  }
  /** Long meanings are cut short, with a button for the rest. */
  function shorten() {
    for (const term of list.querySelectorAll(".panel-term")) {
      const body = term.querySelector(".panel-meaning"), long = term.classList.contains("open") || body.scrollHeight > body.clientHeight + 6, button = term.querySelector(".panel-rest");
      term.classList.toggle("long", long);
      if (!long) button?.remove();
      else if (!button) { const b = document.createElement("button"); b.type = "button"; b.className = "panel-rest"; body.after(b); }
      const rest = term.querySelector(".panel-rest");
      if (rest) rest.textContent = term.classList.contains("open") ? "Show less" : "Show all";
    }
  }

  // MARK: both

  function put(html) {
    if (html == drawn) return;
    drawn = html;
    const at = list.scrollTop;
    list.innerHTML = html;
    list.scrollTop = at;
  }
  function draw() {
    clearTimeout(timer);
    timer = 0;
    if (!kind) return;
    buttons.definitions.hidden = !defining.on;
    for (const [id, button] of Object.entries(buttons)) { button.classList.toggle("on", id == kind); button.setAttribute("aria-selected", String(id == kind)); }
    tools.hidden = kind != "definitions";
    if (kind == "outline") drawOutline(); else drawDefinitions();
  }
  const soon = () => { if (kind && !timer) timer = setTimeout(draw, WAIT); };

  list.addEventListener("mousedown", (e) => { if (e.target.closest("button, .md-link")) e.preventDefault(); }); // the keyboard stays where it is
  list.addEventListener("click", (e) => {
    const heading = e.target.closest(".panel-heading"), term = e.target.closest(".panel-term"), more = e.target.closest(".panel-more"), d = term && shown[term.dataset.at];
    if (heading) {
      const i = Number(heading.dataset.at);
      if (timer) draw(); // where headings are may have changed since
      if (headings[i]) { showLine(view(), headings[i].from); follows(); }
    } else if (more) { if (more.dataset.all != null) show(true); else { limit += AT_ONCE; draw(); } }
    else if (!d) return;
    else if (e.target.closest(".panel-from")) go(d);
    else if (e.target.closest(".panel-rest")) { if (!opened.delete(keyOf(d))) opened.add(keyOf(d)); term.classList.toggle("open"); shorten(); }
    else { const link = e.target.closest(".md-link"); if (link) { e.preventDefault(); follow(link.dataset.link || link.getAttribute("href"), folderOf(d)); } }
  });
  let waiting = false;
  scroller.addEventListener("scroll", () => { if (!waiting) { waiting = true; requestAnimationFrame(() => { waiting = false; follows(); }); } }, { passive: true });

  grip.addEventListener("pointerdown", (e) => {
    e.preventDefault();
    grip.setPointerCapture(e.pointerId);
    const start = e.clientX, before = root.offsetWidth, at = (m) => Math.round(Math.max(NARROW, Math.min(WIDE, before + start - m.clientX)));
    const move = (m) => { set({ width: at(m) }); view().requestMeasure(); };
    const up = (m) => { grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); if (at(m) != before) send("panel", { width: at(m) }); };
    grip.addEventListener("pointermove", move);
    grip.addEventListener("pointerup", up);
  });

  return { set, draw, soon, watch: EditorView.updateListener.of((update) => { if (update.docChanged) soon(); else if (update.selectionSet) follows(); }) };
}
