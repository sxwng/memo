// The panel beside the note, which says what its terms mean.
import { renderInline, renderNote } from "./render.js";
import { usesHere } from "./preview.js";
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
 * `view()` gives the editor. `go(definition)` opens a definition, `follow(link, folder)`
 * a link in one, `define()` starts one at the cursor, and `figure` draws graphs and diagrams.
 */
export function makePanel({ root, view, figure, go, follow, define }) {
  let open = false, everywhere = false, timer = 0, drawn = "", limit = AT_ONCE;
  const opened = new Set(), bodies = new Map();
  /** How the terms of this note are sorted, "name" or "note", and those of all notes, "name" or "folder". */
  const sorts = { sort: "name", sortAll: "name" }, which = () => (everywhere ? "sortAll" : "sort");

  const grip = make(root, "div", "panel-grip"), top = make(root, "div", "panel-top");
  make(top, "div", "panel-title", "Definitions");
  const shut = tool(top, "×", "Close", () => { set({ kind: "" }); send("panel", { kind: "" }); }, "panel-close");
  shut.setAttribute("aria-label", "Close panel");

  const tools = make(root, "div", "panel-tools"), scope = make(tools, "div", "panel-scope");
  const here = tool(scope, "This note", "Terms this note uses or defines", () => show(false)), all = tool(scope, "All notes", "Every term with a definition", () => show(true));
  tool(tools, "+", "New definition, of the word at the cursor", define, "panel-add").setAttribute("aria-label", "New definition");
  const find = make(tools, "div", "panel-find"), filter = make(find, "input", "panel-filter");
  Object.assign(filter, { type: "search", placeholder: "Find a term", spellcheck: false });
  filter.setAttribute("aria-label", "Find a term");
  filter.addEventListener("input", () => { limit = AT_ONCE; draw(); });
  const order = make(find, "select", "panel-order");
  order.title = "Sort the terms";
  order.setAttribute("aria-label", "Sort the terms");
  order.add(new Option("A–Z", "name"));
  order.add(new Option("Order in note", "note"));
  order.addEventListener("change", () => { sorts[which()] = order.value; send("panel", { [which()]: order.value }); limit = AT_ONCE; draw(); list.scrollTop = 0; });
  /** The second choice is another one for all notes. */
  function drawOrder() {
    const [value, name] = everywhere ? ["folder", "By folder"] : ["note", "Order in note"], other = order.options[1];
    if (other.value != value) { other.value = value; other.text = name; }
    order.value = sorts[which()];
  }
  filter.addEventListener("keydown", (e) => {
    if (e.key != "Escape") return;
    e.preventDefault();
    if (filter.value) { filter.value = ""; draw(); } else view().focus();
  });
  const list = make(root, "div", "panel-list");
  function show(everything) { everywhere = everything; limit = AT_ONCE; draw(); list.scrollTop = 0; }

  /** Shows the panel ("definitions") or hides it (""), and sets its width and order. */
  function set({ kind, width, sort, sortAll }) {
    if (width) document.documentElement.style.setProperty("--panel", width + "px");
    if ((sort && sort != sorts.sort) || (sortAll && sortAll != sorts.sortAll)) {
      sorts.sort = sort || sorts.sort; sorts.sortAll = sortAll || sorts.sortAll;
      drawOrder(); drawn = ""; draw();
    }
    if (kind == null || !!kind == open) return;
    open = !!kind;
    root.hidden = !open;
    drawn = "";
    draw();
    list.scrollTop = 0;
    view().requestMeasure();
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
    drawOrder();
    all.classList.toggle("on", everywhere);
    const found = (d) => !wanted || d.names.some((n) => plain(n).includes(wanted)) || fold(d.body).includes(wanted);
    const every = termsOf(doc).definitions, mine = everywhere ? every : definitionsOnPage(doc, usesHere(doc));
    let some = mine.filter(found), html = "", course = null;
    const count = some.length;
    shown = [];
    if (everywhere && sorts.sortAll == "folder") {
      const names = new Map(some.map((d) => [d, plain(d.names[0])])), top = (d) => (d.path.includes("/") ? d.path.slice(0, d.path.indexOf("/")) : ""), own = top(context);
      // This note's course comes first, and in each course the terms go from A to Z.
      some.sort((a, b) => (top(b) == own) - (top(a) == own) || top(a).localeCompare(top(b), undefined, { numeric: true }) || names.get(a).localeCompare(names.get(b), undefined, { numeric: true }));
      for (const d of some.slice(0, limit)) {
        if (top(d) != course) { course = top(d); html += `<div class="panel-course">${escapeHTML(course || "Not in a folder")}</div>`; }
        html += row(d);
      }
    } else {
      if (sorts[which()] == "name") some = some.map((d) => [plain(d.names[0]), d]).sort((a, b) => a[0].localeCompare(b[0], undefined, { numeric: true })).map(([, d]) => d);
      html = some.slice(0, limit).map(row).join("");
    }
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
    if (open && defining.on) drawDefinitions();
  }
  const soon = () => { if (open && !timer) timer = setTimeout(draw, WAIT); };

  list.addEventListener("mousedown", (e) => { if (e.target.closest("button, .md-link")) e.preventDefault(); }); // the keyboard stays where it is
  list.addEventListener("click", (e) => {
    const term = e.target.closest(".panel-term"), more = e.target.closest(".panel-more"), d = term && shown[term.dataset.at];
    if (more) { if (more.dataset.all != null) show(true); else { limit += AT_ONCE; draw(); } }
    else if (!d) return;
    else if (e.target.closest(".panel-from")) go(d);
    else if (e.target.closest(".panel-rest")) { if (!opened.delete(keyOf(d))) opened.add(keyOf(d)); term.classList.toggle("open"); shorten(); }
    else { const link = e.target.closest(".md-link"); if (link) { e.preventDefault(); follow(link.dataset.link || link.getAttribute("href"), folderOf(d)); } }
  });

  grip.addEventListener("pointerdown", (e) => {
    e.preventDefault();
    grip.setPointerCapture(e.pointerId);
    const start = e.clientX, before = root.offsetWidth, at = (m) => Math.round(Math.max(NARROW, Math.min(WIDE, before + start - m.clientX)));
    const move = (m) => { set({ width: at(m) }); view().requestMeasure(); };
    const up = (m) => { grip.removeEventListener("pointermove", move); grip.removeEventListener("pointerup", up); if (at(m) != before) send("panel", { width: at(m) }); };
    grip.addEventListener("pointermove", move);
    grip.addEventListener("pointerup", up);
  });

  return { set, draw, soon };
}
