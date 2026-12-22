// The find bar. It searches the note, and at the same time the PDF beside it, which the app does. Both are counted and gone
// through as one: first what is in the note, then what is in the PDF, and round again.
import { EditorSelection } from "@codemirror/state";
import { EditorView, keymap, runScopeHandlers } from "@codemirror/view";
import { search, searchKeymap, SearchQuery, setSearchQuery, getSearchQuery, searchPanelOpen, openSearchPanel, closeSearchPanel, replaceNext, replaceAll, selectMatches } from "@codemirror/search";
import { make, tool } from "./dom.js";
import { send } from "./bridge.js";

/** Counting stops here. */
const MOST = 10000;
/** The bar while it is open: see createPanel. */
let bar = null;
/** What the app last said about the PDF: {id, count, at}, or null when none is open. */
let pdf = null;
/** The number of the last search the app was asked for, whether it still has to answer, and the step to take then. */
let asked = 0, waiting = false, then = 0;
let replacing = false;

const inView = (view, pos) => {
  const at = view.coordsAtPos(pos), top = bar ? bar.dom.getBoundingClientRect().bottom + 6 : 0;
  return !!at && at.top >= top && at.bottom <= innerHeight - 8;
};

/** Every place in the note, in order. */
function placesIn(state) {
  const query = getSearchQuery(state), found = [];
  if (!query.valid) return found;
  for (const cursor = query.getCursor(state); found.length < MOST && !cursor.next().done;) {
    const { from, to } = cursor.value;
    if (to > from) found.push({ from, to });
  }
  return found;
}

function createPanel(view) {
  const dom = document.createElement("div");
  dom.className = "cm-search";
  const row = make(dom, "div", "find-row"), more = make(dom, "div", "find-row find-replace");
  const open = tool(row, "›", "Replace", () => { replacing = !replacing; drawReplace(); if (replacing) other.focus(); }, "find-more");
  const field = make(row, "input", "cm-textfield"), count = make(row, "span", "find-count");
  field.setAttribute("main-field", "true");
  count.setAttribute("aria-live", "polite");
  const tools = make(row, "span", "find-tools");
  const back = tool(tools, "↑", "Previous (⇧↩)", () => step(view, -1)), on = tool(tools, "↓", "Next (↩)", () => step(view, 1));
  const option = (label, title) => tool(tools, label, title, (e) => { const b = e.currentTarget; b.setAttribute("aria-pressed", b.getAttribute("aria-pressed") != "true"); commit(); }, "find-option");
  const matchCase = option("Aa", "Match capitals"), wholeWord = option("“ab”", "Whole words"), pattern = option(".*", "Pattern (regular expression)");
  tool(tools, "×", "Close", () => closeSearchPanel(view), "find-close");
  const other = make(more, "input", "cm-textfield");
  tool(more, "Replace", "Replace this one and go to the next", () => { replaceNext(view); }, "find-word");
  tool(more, "All", "Replace all in the note", () => { replaceAll(view); }, "find-word");
  tool(more, "Select all", "Select all in the note, to type in them at once", () => { if (selectMatches(view)) view.focus(); }, "find-word");
  for (const [input, name] of [[field, "Find"], [other, "Replace"]]) {
    Object.assign(input, { placeholder: name == "Find" ? "Find" : "Replace in note with", spellcheck: false, autocomplete: "off" });
    input.setAttribute("aria-label", name);
    input.addEventListener("input", commit);
  }
  function drawReplace() { more.hidden = !replacing; open.setAttribute("aria-expanded", replacing); }

  let query, places = [], timer = 0;
  /** Where to start from: where the note was when the bar opened, or where the cursor was put since. */
  let origin = null;
  /** The page can only be measured between changes to the editor, not during them. */
  function settle() {
    if (origin != null) return;
    const { main } = view.state.selection;
    origin = main.empty && !inView(view, main.head) ? view.posAtCoords({ x: innerWidth / 2, y: 60 }, false) : main.from;
  }
  /** Whether the place gone to last is in the PDF. */
  let inPDF = false;

  function show(fresh) {
    query = fresh;
    const pressed = (b, is) => b.setAttribute("aria-pressed", !!is);
    if (field.value != query.search) field.value = query.search;
    if (other.value != query.replace) other.value = query.replace;
    pressed(matchCase, query.caseSensitive); pressed(wholeWord, query.wholeWord); pressed(pattern, query.regexp);
  }
  function commit() {
    const pressed = (b) => b.getAttribute("aria-pressed") == "true";
    // Literal: \n is what a line of LaTeX such as \nabla starts with, not the end of a line.
    const fresh = new SearchQuery({ search: field.value, replace: other.value, caseSensitive: pressed(matchCase), wholeWord: pressed(wholeWord), regexp: pressed(pattern), literal: true });
    if (!fresh.eq(query)) view.dispatch({ effects: setSearchQuery.of(fresh) });
  }
  /** Asks the app to look in the PDF. `reveal` scrolls the PDF to what is found. */
  function ask(reveal) {
    waiting = true;
    send("find", { id: ++asked, text: query.valid ? query.search : "", matchCase: query.caseSensitive, wholeWord: query.wholeWord, pattern: query.regexp, reveal });
  }
  function look(reveal) {
    places = placesIn(view.state);
    inPDF = false; then = 0;
    ask(reveal);
    const mine = asked;
    setTimeout(() => {
      if (bar?.dom != dom) return;
      settle();
      if (!reveal || mine != asked || !places.length || places.some((p) => inView(view, p.from))) return;
      const near = places.find((p) => p.from >= origin) || places[0];
      if (near.to <= view.state.doc.length) view.dispatch({ effects: EditorView.scrollIntoView(near.from, { y: "center" }) });
    });
    draw();
  }
  const here = () => { const { from, to } = view.state.selection.main; return places.findIndex((p) => p.from == from && p.to == to); };
  function draw() {
    view.dom.parentElement?.classList.toggle("find-elsewhere", inPDF); // only one place is the current one
    if (waiting && pdf) return; // the number would jump
    const own = places.length, all = own + (pdf?.count || 0), at = inPDF ? (pdf?.at >= 0 ? own + pdf.at : -1) : here();
    const total = own == MOST ? `${all.toLocaleString()}+` : all.toLocaleString();
    count.textContent = !query.search ? "" : !query.valid ? "Not a pattern" : !all ? "None" : at >= 0 ? `${(at + 1).toLocaleString()} of ${total}` : `${total} found`;
    count.title = pdf && all ? `${own.toLocaleString()} in the note, ${pdf.count.toLocaleString()} in the PDF` : "";
    back.disabled = on.disabled = !all;
  }
  function goNote(i) {
    if (inPDF) send("findGo", { id: asked });
    inPDF = false;
    const { from, to } = places[i];
    view.dispatch({ selection: EditorSelection.single(from, to), userEvent: "select.search" });
    if (!inView(view, from)) view.dispatch({ effects: EditorView.scrollIntoView(from, { y: "center" }) });
    if (document.activeElement == field) field.select();
    draw();
  }
  function goPDF(i) {
    inPDF = true;
    if (i == null) { send("findGo", { id: asked, nearest: true }); return; } // the app says which that is
    pdf.at = i;
    send("findGo", { id: asked, at: i });
    draw();
  }
  function go(by) {
    if (timer) recount();
    settle();
    const own = places.length, there = pdf?.count || 0;
    if (waiting && !own) { then = by; return; }
    if (!own && !there) return;
    let i;
    if (inPDF) i = own + pdf.at + by;
    else {
      const at = here();
      if (at >= 0) i = at + by;
      else if (!own) return goPDF(null);
      else if (by > 0) i = Math.max(0, places.findIndex((p) => p.from >= origin));
      else { i = places.findLastIndex((p) => p.to <= origin); if (i < 0) i = own + there - 1; }
    }
    i = (i + own + there) % (own + there);
    if (i < own) goNote(i); else goPDF(i - own);
  }
  function recount() { clearTimeout(timer); timer = 0; places = placesIn(view.state); draw(); }

  dom.addEventListener("keydown", (e) => {
    if (runScopeHandlers(view, e, "search-panel")) e.preventDefault();
    else if (e.key == "Enter" && e.target == field) { e.preventDefault(); go(e.shiftKey ? -1 : 1); }
    else if (e.key == "Enter" && e.target == other) { e.preventDefault(); replaceNext(view); }
  });

  bar = {
    dom, go, ask, draw,
    found() {
      if (inPDF && !pdf) inPDF = false;
      draw();
      if (then && !waiting) { const by = then; then = 0; go(by); }
    },
  };
  show(getSearchQuery(view.state));
  drawReplace();
  return {
    dom, top: true,
    mount() {
      field.select();
      look(!view.state.selection.main.empty && query.search != "");
    },
    update(u) {
      const changes = u.transactions.flatMap((tr) => tr.effects).filter((e) => e.is(setSearchQuery) && !e.value.eq(query));
      if (changes.length) {
        const fresh = changes.at(-1).value, same = fresh.search == query.search && fresh.caseSensitive == query.caseSensitive && fresh.regexp == query.regexp && fresh.wholeWord == query.wholeWord;
        show(fresh);
        if (!same) return look(true);
      }
      if (u.docChanged) { if (origin != null) origin = u.changes.mapPos(origin); clearTimeout(timer); timer = setTimeout(recount, 120); }
      if (u.selectionSet && !u.transactions.some((tr) => tr.isUserEvent("select.search"))) { origin = u.state.selection.main.from; if (!u.docChanged) { inPDF = false; draw(); } }
    },
    destroy() {
      clearTimeout(timer);
      view.dom.parentElement?.classList.remove("find-elsewhere");
      if (bar?.dom != dom) return;
      bar = null; pdf = null; then = 0;
      send("find", { id: ++asked, text: "" });
    },
  };
}

/** Next and previous, from the editor too. Without a bar it opens first. */
const step = (view, by) => { if (!searchPanelOpen(view.state)) openSearchPanel(view); bar?.go(by); return true; };
const keys = searchKeymap.map((k) => (k.key == "F3" || k.key == "Mod-g" ? { ...k, run: (v) => step(v, 1), shift: (v) => step(v, -1) } : k));
export const findBar = [search({ top: true, literal: true, createPanel }), keymap.of(keys)];

/** Opens the bar, or goes back to it. It looks for `words`, or else what is selected if that is on one line, or else what it looked for last. */
export function openFind(view, words = "") {
  const { main } = view.state.selection, before = getSearchQuery(view.state);
  if (!main.empty && view.state.doc.lineAt(main.from).to < main.to) view.dispatch({ selection: { anchor: main.from } });
  openSearchPanel(view);
  if (words) view.dispatch({ effects: setSearchQuery.of(new SearchQuery({ search: words, replace: before.replace, caseSensitive: before.caseSensitive, wholeWord: before.wholeWord, regexp: false, literal: true })) });
  const field = bar?.dom.querySelector("[main-field]");
  field?.focus(); field?.select();
  return true;
}
/** The app's answer. */
export function foundInPDF(state) {
  if (!bar || (state && state.id != asked)) return;
  waiting = false;
  pdf = state;
  bar.found();
}
/** The PDF beside the note may be another one now. */
export function findAgain() { bar?.ask(false); }
